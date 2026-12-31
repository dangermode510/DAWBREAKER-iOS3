// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: every host control reaches the sound (R PLUGIN DSP)
//
// For each stock plug-in whose state the song keeps (PRISM EQ, DOWNSHIFT, Q-Sampler and every
// kit effect and instrument, PITCHLINE included) and for every parameter the Quick Track cards,
// the generic list and Learn MIDI can move:
//   1. CARD: the value written by `StockStateWriter` (the same call `Session.setPluginControl`
//      makes), decoded the way the plug-in's instance decodes it, rendered through the real DSP,
//      must sound different from the plug-in left alone (sample by sample).
//   2. AUTOMATION: the same value played by an automation lane (the audio thread's
//      `setParameter` / `setAutomatedValue`, over the untouched state) must sound like the card's move.
//   3. RECALL: the written state saved and read back (a preset or the song reopened) must sound
//      exactly like it did before the save.
// Real DSP in 128-frame blocks at 48 kHz, a fixed noise + tone input (instruments: overlapping notes,
// a bend and the mod wheel; drum kits every pad). Pure: run on Linux by tools/plugindsp/check.sh (about half a minute of
// rendering, so it is not part of the launch self-test; the Session-level checks are R PLUGIN
// CONTROLS DSP in Tests/PluginControlsSessionSelfTest.swift).

enum PluginDSPSelfTest {
    static let rate = 48_000.0
    static let block = 128

    /// One plug-in under test: its parameters, the state it starts from, and how it renders a
    /// state (optionally with one parameter automated over it).
    struct Rig {
        let name: String
        let typeID: String
        let params: [ParameterSpec]
        let base: Data?
        let seconds: Double
        /// A parameter's value in a state (where the candidates start from).
        let current: (_ state: Data?, _ id: ParameterID) -> Double?
        let render: (_ state: Data?, _ automated: (ParameterID, Double)?) -> [Float]
    }

    /// Parameters a fixed test input cannot hear, with the reason (each is checked another way).
    static let inaudible: [String: String] = [
        "prismeq.1.key": "the band's key input: heard only with a sidechain (R PRISM SIDECHAIN)",
        "pitchline.songkey": "follows the song's key, which the host sets (R KIT PITCHLINE)",
        "rs.songkey": "follows the song key through host state (tools/projectkey exercises changing key, disabling and re-enabling follow)",
        "shape.songkey": "follows the song's key, which the host sets (tools/shapeshift FOLLOW PROJECT KEY line)",
        "downshift.fadein": "heard only while POWER switches on (R DOWNSHIFT fade checks)",
        "downshift.fadeout": "heard only while POWER switches off (R DOWNSHIFT fade checks)",
        "dust.source": "SAMPLE with no sound loaded reads the input, as INPUT does (tools/dust SAMPLE lines)",
        "dust.scan": "moves only through a frozen ring or a sound (tools/dust SCAN line)",
        "dust.rate": "GRID is heard only with SYNC on (tools/dust SYNC lines)",
        "ph.fade": "acts only when FREEZE is pressed or let go (tools/phantom FREEZE FADE line)",
        "det.keythreshold": "acts only with a connected external key (the dedicated DETONATOR KEY THRESHOLD checks below)",
        "pu.threshold": "acts only with TRIGGER on AUDIO or SIDECHAIN, at the level the hits reach; the test's sound sits on one side of it (tools/pulse AUDIO, THRESHOLD and SIDECHAIN lines)",
        "mem.dropRate": "dropouts come at random, about two a second at most: the short test may hear none (tools/memoryfx DROPOUTS and DROP RATE 0 lines)",
        "mem.dropDepth": "acts only inside a dropout, which the short test may not reach (tools/memoryfx DROP DEPTH line)",
        "ph.res": "sets the frame and the delay, chosen before the song plays; the sound at rest is the same at every RESOLUTION (tools/phantom RESOLUTION lines)",
        "mp.release": "acts only after the finger lifts; the test holds the pad (tools/motionpad RELEASE line)",
        "mp.hold": "plays only what TOUCH already plays in the test (tools/motionpad HOLD line)",
        "mp.xtarget": "X's control in CUSTOM only (tools/motionpad CUSTOM line)",
        "mp.ytarget": "Y's control in CUSTOM only (tools/motionpad CUSTOM line)",
        "mp.gesture": "RECORD and PLAY act over bars (tools/motionpad GESTURE lines)",
        "mp.gestureLen": "the GESTURE loop's length (tools/motionpad GESTURE lines)",
        "finisher.lufs": "FINISHER's TARGET: heard only through TARGET LOCK's ride, after a second of sound and at 1 dB a second (tools/finisher TARGET LOCK lines)",
        "ss.bclink": "SUPER SAMPLER's BIT STEREO: heard only with BITS and DITHER both on (tools/supersampler BIT STEREO lines)",
    ]

    /// Plug-ins that only measure: their controls change the readings, never the sound (R KIT
    /// checks that the sound passes untouched and that the readings follow the controls).
    static let meterOnly: Set<String> = ["danger.lufsmeter"]
    /// Plug-ins whose sound goes through the audio interface (OUTPOST: out to the gear and back).
    /// With no interface here their routing and levels can't be heard; R KIT checks them on a
    /// loopback (the send played straight back into the return).
    static let throughHardware: Set<String> = ["danger.outpost"]
    /// Plug-ins whose every control is played by their own check, because a control is only heard
    /// with its source, element and sounds in place: PLATINUM SYNTH (tools/platinum, R PLATINUM
    /// CONTROLS: each automatable control moved with its source and element on, sounds loaded).
    static let ownCheck: Set<String> = ["danger.platinum"]

    /// How long a rig renders when its controls act later than the usual 0.75 s (DETONATOR's
    /// steps 13–16 at 1/32 start after 0.75 s at 120 BPM).
    static let longer: [String: Double] = ["DETONATOR": 1.6]

    // MARK: Inputs

    /// Deterministic noise (a small LCG) with a 220 Hz tone under it; left and right differ.
    static func input(_ i: Int) -> (Float, Float) {
        func noise(_ n: Int, _ seed: UInt32) -> Float {
            var x = UInt32(truncatingIfNeeded: n) &* 1_664_525 &+ seed
            x ^= x >> 13; x = x &* 1_274_126_177; x ^= x >> 16
            return Float(x) / Float(UInt32.max) * 2 - 1
        }
        let tone = 0.3 * Float(sin(2 * Double.pi * 220 * Double(i) / rate))
        // Bursts every quarter second so dynamics, gates and envelopes have something to follow.
        let burst: Float = (i / 12_000) % 2 == 0 ? 0.25 : 0.05
        return (tone + burst * noise(i, 1013904223), tone * 0.8 + burst * noise(i, 22_695_477))
    }

    static func reverbInput(_ i: Int) -> (Float, Float) {
        let phase = i % 38_400
        let sample = input(i)
        let gain: Float = phase < 9_600 ? 1 : (phase < 16_800 ? 0.06 : 0)
        return (sample.0 * gain, sample.1 * gain)
    }

    // MARK: Renders

    static func effect(_ seconds: Double, stimulus: (Int) -> (Float, Float) = PluginDSPSelfTest.input, _ process: (StereoBlock) -> Void) -> [Float] {
        let total = Int(seconds * rate)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var out: [Float] = []
        out.reserveCapacity(total * 2)
        var n = 0
        while n < total {
            let frames = min(block, total - n)
            for i in 0..<frames { let s = stimulus(n + i); l[i] = s.0; r[i] = s.1 }
            process(StereoBlock(left: l, right: r, frames: frames))
            for i in 0..<frames { out.append(l[i]); out.append(r[i]) }
            n += frames
        }
        return out
    }

    /// What instruments play: C3 held, E3 joining it (legato, glide, voices), a bend up and the
    /// mod wheel while they sound, then G3 under the bend; drum kits get every piece (notes 35 … 62) in turn.
    static func midi(drums: Bool) -> [(at: Int, bytes: (UInt8, UInt8, UInt8))] {
        if drums {
            return (35...62).flatMap { n -> [(at: Int, bytes: (UInt8, UInt8, UInt8))] in
                let at = (n - 35) * 1_600
                return [(at, (0x90, UInt8(n), 110)), (at + 1_200, (0x80, UInt8(n), 0))]
            }
        }
        return [(0, (0x90, 48, 100)), (6_000, (0xB0, 1, 100)), (20_000, (0x90, 52, 90)), (26_000, (0xE0, 0, 96)),
                (30_000, (0x80, 48, 0)), (38_000, (0x90, 55, 100)), (40_000, (0x80, 52, 0)), (46_000, (0x80, 55, 0))]
    }

    static func instrument(_ seconds: Double, drums: Bool = false,
                           _ render: (StereoBlock, UnsafePointer<AUv3Unit.MIDIEventBytes>, Int) -> Void) -> [Float] {
        let total = Int(seconds * rate)
        let notes = midi(drums: drums)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 16)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        var out: [Float] = []
        out.reserveCapacity(total * 2)
        var n = 0
        while n < total {
            let frames = min(block, total - n)
            var count = 0
            for e in notes where e.at >= n && e.at < n + frames && count < 16 {
                events[count] = AUv3Unit.MIDIEventBytes(sampleOffset: Int32(e.at - n), length: 3, b0: e.bytes.0, b1: e.bytes.1, b2: e.bytes.2)
                count += 1
            }
            render(StereoBlock(left: l, right: r, frames: frames), UnsafePointer(events), count)
            for i in 0..<frames { out.append(l[i]); out.append(r[i]) }
            n += frames
        }
        return out
    }

    // MARK: The plug-ins

    static func prism() -> Rig {
        // Two bands in use (a bell and a low cut), so every band field has something to change.
        var p = PrismPatch()
        p.bands[0].used = true; p.bands[0].shape = .bell; p.bands[0].frequency = 1000; p.bands[0].gain = 6; p.bands[0].q = 1
        p.bands[1].used = true; p.bands[1].shape = .lowCut; p.bands[1].frequency = 80
        let base = p.encodedSorted()
        return Rig(name: "PRISM EQ", typeID: PrismEQProcessor.stockTypeID, params: PrismParam.specs(for: p), base: base, seconds: 0.5,
                   current: { state, id in PrismParam.index(of: id).map { PrismParam.value($0, in: PrismPatch.decoded(state)) } }) { state, auto in
            let proc = PrismEQProcessor()
            proc.prepare(sampleRate: rate, maximumFrames: block)
            proc.publish(PrismPatch.decoded(state), solo: nil)
            if let (id, v) = auto { proc.mailbox.setAutomated([id]); proc.setParameter(id, value: v) }
            return effect(0.5) { proc.process($0) }
        }
    }

    static func downshift() -> Rig {
        Rig(name: "DOWNSHIFT", typeID: DownshiftProcessor.stockTypeID, params: DownshiftParam.specs, base: nil, seconds: 1.5,
                   current: { state, id in DownshiftParam.index(of: id).map { DownshiftParam.value($0, in: DownshiftPatch.decoded(state)) } }) { state, auto in
            let proc = DownshiftProcessor()
            let clock = HostClockBox()
            clock.tempo = 120; clock.playing = true; clock.beat = 0; clock.sampleRate = rate
            proc.transportClock = clock
            proc.mailbox.publish(DownshiftPatch.decoded(state))
            proc.prepare(sampleRate: rate, maximumFrames: block)
            if let (id, v) = auto { proc.mailbox.setAutomated([id]); proc.setParameter(id, value: v) }
            return effect(1.5) { b in
                proc.process(b)
                clock.beat += Double(b.frames) / (rate * 60 / clock.tempo)
            }
        }
    }

    /// One second of a decaying, bright test sample (a saw with a falling envelope).
    static let sample: ClipBuffer = {
        let n = 48_000
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n {
            let ph = (Double(i) * 130.8128 / rate).truncatingRemainder(dividingBy: 1)
            let env = Float(exp(-Double(i) / 30_000))
            l[i] = env * Float(ph * 2 - 1) * 0.5
            r[i] = env * Float(ph * 2 - 1) * 0.45 + 0.02 * Float(sin(Double(i) * 0.37))
        }
        return ClipBuffer(frames: n, left: l, right: r)
    }()

    static func quickSampler() -> Rig {
        // Everything engaged, so every knob has something to act on: a forward loop, the filter
        // with its envelope, both LFOs and the four modulation slots routed.
        var p = QSPatch()
        p.loop = .forward; p.loopStart = 0.2; p.loopEnd = 0.4
        p.filterOn = true; p.cutoff = 2500; p.filterEnvDepth = 0.6; p.filterEnv.sustain = 0.3
        p.lfo1.on = true; p.lfo1.amount = 0.3; p.lfo2.amount = 0.3; p.ampEnv.sustain = 0.6
        let routes: [(QSModSource, QSModTarget)] = [(.lfo1, .cutoff), (.lfo2, .pan), (.velocity, .volume), (.modWheel, .pitch)]
        for (i, r) in routes.enumerated() { p.mods[i].source = r.0; p.mods[i].target = r.1; p.mods[i].amount = 0.3 }
        p.sanitize()
        return Rig(name: "Q-SAMPLER", typeID: QuickSamplerEngine.stockTypeID, params: QSAuto.specs, base: p.encodedSorted(), seconds: 1.0,
                   current: { state, id in QSAuto.byID[id.rawValue]?.value(in: QSPatch.decoded(state)) }) { state, auto in
            let e = QuickSamplerEngine()
            let clock = HostClockBox()
            clock.sampleRate = rate
            e.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
            e.publish(QSParams(QSPatch.decoded(state), frames: sample.frames), runtime: QSRuntime(buffer: sample, sliceFrames: []))
            if let (id, v) = auto { e.setAutomated([id.rawValue]); e.setAutomatedValue(id.rawValue, v) }
            return instrument(1.0) { e.render($0, midi: $1, midiCount: $2) }
        }
    }

    /// The values a kit instance plays for a saved state (KitDefinition.values without migrations).
    static func kitValues(_ index: KitIndex, _ state: Data?) -> [Double] { index.values(from: KitState.decoded(state)?.values ?? [:]) }

    /// A kit effect. `base` is the state it starts from; `design` builds what the instance builds
    /// on the main thread from the playing values (TRUEPHASE and MIRROR's filters).
    static func kitEffect(_ name: String, _ typeID: String, base: KitState? = nil,
                          design: ((KitEffectDSP, [Double], KitExtras) -> Void)? = nil, duckFixture: Bool = false, keyFixture: Bool = false, _ make: @escaping () -> KitEffectDSP) -> Rig {
        let index = KitParamCatalog.byType[typeID]!
        let seconds = duckFixture ? 1.6 : (longer[name] ?? 0.75)
        return Rig(name: name, typeID: typeID, params: index.params.filter(\.automatable).map(\.spec), base: base?.encoded(), seconds: seconds,
                   current: { state, id in index.lookup(id.rawValue).map { kitValues(index, state)[$0] } }) { state, auto in
            var values = kitValues(index, state)
            let mailbox = KitMailbox(values: values)
            let dsp = make()
            let proc = KitEffectProcessor(typeID: typeID, index: index, dsp: dsp, mailbox: mailbox)
            proc.prepare(sampleRate: rate, maximumFrames: block)
            if let (id, v) = auto, let i = index.lookup(id.rawValue) {
                mailbox.setAutomated(index.params.map { $0.spec.id == id })
                proc.setParameter(id, value: v)
                values[i] = index.params[i].spec.clamped(v)       // what the instance designs from (`playingValues`)
            }
            design?(dsp, values, KitState.decoded(state)?.extras ?? KitExtras())
            if keyFixture {
                // A 0.20 peak crosses -24 dB but not -12 dB. Non-grid pulses
                // make the sequencer retrigger unmistakably (not at beat zero).
                let key = UnsafeMutablePointer<Float>.allocate(capacity: block)
                defer { key.deallocate() }
                var absolute = 0
                return effect(seconds) { b in
                    for i in 0..<b.frames {
                        let phase = (absolute + i) % 10_943
                        key[i] = phase >= 2_001 && phase < 2_241 ? 0.20 : 0
                    }
                    proc.setSidechain(left: key, right: key, frames: b.frames)
                    proc.process(b)
                    absolute += b.frames
                }
            }
            // A ducked tail needs an actual quiet interval to expose the release.
            return effect(seconds, stimulus: duckFixture ? reverbInput : input) { proc.process($0) }
        }
    }

    static func kitInstrument(_ name: String, _ typeID: String, drums: Bool, base: KitState? = nil, _ make: @escaping () -> KitSynthDSP) -> Rig {
        let index = KitParamCatalog.byType[typeID]!
        return Rig(name: name, typeID: typeID, params: index.params.filter(\.automatable).map(\.spec), base: base?.encoded(), seconds: 1.0,
                   current: { state, id in index.lookup(id.rawValue).map { kitValues(index, state)[$0] } }) { state, auto in
            let mailbox = KitMailbox(values: kitValues(index, state))
            let host = KitSynthHost(index: index, dsp: make(), mailbox: mailbox)
            let clock = HostClockBox()
            clock.sampleRate = rate
            host.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
            if let (id, v) = auto {
                mailbox.setAutomated(index.params.map { $0.spec.id == id })
                host.setAutomatedValue(id.rawValue, v)
            }
            return instrument(1.0, drums: drums) { host.render($0, midi: $1, midiCount: $2) }
        }
    }

    static var rigs: [Rig] { makeRigs(duckFixture: false) }

    // Keep historical fingerprint and mix-sweep stimuli unchanged; the ducking
    // audit needs a tail with an actual release interval, not constant tone.
    static func makeRigs(duckFixture: Bool) -> [Rig] {
        let effectTypes = ["TRUEPHASE EQ": "danger.truephase", "MIRROR EQ": "danger.mirror", "QUADPRESS": "danger.quadpress",
                           "HALO": "danger.halo", "TAPGRID": "danger.tapgrid", "OFFSET": "danger.offset", "MANGLE": "danger.mangle",
                           "FINISHER": "danger.finisher", "PITCHLINE": "danger.pitchline", "DEFUSE": "danger.defuse", "SUPER SAMPLER": SuperSampler.typeID, "SHAPESHIFT": Shapeshift.typeID, "DUST": Dust.typeID, "FRACTURE": Fracture.typeID, "MOTION PAD": MotionPad.typeID, "PHANTOM": Phantom.typeID, "MEMORY": Memory.typeID, "AFTERLIFE": Afterlife.typeID, "IMPACT": Impact.typeID, "PULSE": Pulse.typeID, "RESONANCE": Resonance.typeID, "SCORCH": Scorch.typeID, "HUSH": Hush.typeID, "LOCKSTEP": Lockstep.typeID, "SPECTRAL PRESS": SpectralPress.typeID, "MIC CHECK": MicCheck.typeID,
                           "TIMEBOMB": Timebomb.typeID, "SCANNER": "danger.scanner", "BUNKER": "danger.bunker",
                           "BLAST RADIUS": "danger.blastradius", "SHRAPNEL": "danger.shrapnel", "DETONATOR": "danger.detonator",
                           "WIRETAP": "danger.wiretap", "SWINGSHIFT": "danger.swingshift",
                           "FLANGER": StockFlanger.typeID, "PHASER": StockPhaser.typeID, "ENSEMBLE": StockEnsemble.typeID,
                           "OPTO": "danger.opto", "FET": "danger.fet", "VCA": "danger.vca", "RED COMP": "danger.redcomp",
                           "BUS COMP": "danger.buscomp", "OPTICAL": Optical.typeID]
        // LUFS METER is left out: it only measures (its controls change the readings, never the
        // sound); R KIT checks its readings, PAUSE and RESET.
        // PLATINUM SYNTH is left out (`ownCheck`).
        let instrumentTypes = ["CHAMBER": "danger.chamber", "HORNLINE": "danger.hornline"]
        // MIRROR with learned spectra (a darker reference), so its curve has something to shape.
        var mirror = KitState()
        mirror.extras.numbers["reference"] = (0..<MirrorEQ.bands).map { MirrorEQ.bandHz($0) > 2000 ? 0.01 : 1 }
        mirror.extras.numbers["current"] = [Double](repeating: 1, count: MirrorEQ.bands)
        // FRACTURE with every move in the first six steps (all inside the render), so PITCH,
        // FILTER, RESONANCE, SCRATCH and REPEAT each have a step to act on.
        var fracture = KitState()
        fracture.extras.numbers[Fracture.patternKey(0)] = Fracture.numbers((0..<Fracture.maxSteps).map { i in
            let order: [Fracture.Move] = [.pitchUp, .filter, .scratch, .repeatSlice, .stutter, .tapeStop, .reverse, .pitchDown]
            return Fracture.Step(move: order[i % order.count].rawValue, chance: 100, ratchet: 1)
        })
        // TAPGRID on a 1/16 grid, so all eight taps and the feedback land inside the render.
        func state(_ values: [String: Double]) -> KitState { var k = KitState(); k.values = values; return k }
        var tapValues = ["tapgrid.grid": Double(TapGrid.grids.firstIndex(of: "1/32") ?? 1), "tapgrid.sync": 0]
        for t in 1...8 { tapValues["tapgrid.time\(t)"] = Double(25 * t) }
        var finisherValues: [String: Double] = ["finisher.dyn.on": 1, "finisher.exc.on": 1, "finisher.img.on": 1]
        for b in 1...4 {
            finisherValues["finisher.dyn.cthr\(b)"] = -36; finisherValues["finisher.dyn.lthr\(b)"] = -24
            finisherValues["finisher.exc.amount\(b)"] = 4; finisherValues["finisher.img.width\(b)"] = 150
        }
        // Controls that act through another: the envelope and LFO of MANGLE's filter.
        let bases: [String: KitState] = [
            "MIRROR EQ": mirror, "TAPGRID": state(tapValues), "FRACTURE": fracture,
            // MOTION PAD held down in DUB (FILTER on X, ECHO feedback on Y), X off centre.
            "MOTION PAD": state(["mp.touch": 1, "mp.mode": 5, "mp.x": 25, "mp.y": 60]),
            "MANGLE": state(["mangle.envamt": 60, "mangle.lfoamt": 60, "mangle.lfosync": 0]),
            // DUST reading the newest sound (the render is shorter than POSITION's default
            // reach), two voices and a little pitch scatter so CHORD and SNAP are heard.
            "DUST": state(["dust.position": 0, "dust.voices": 2, "dust.pscatter": 3]),
            // TIMEBOMB with a beat repeat and a pumping volume line in slot 1, so SMOOTH, the MIX
            // knobs, ATTACK, RELEASE and TENSION have something to act on.
            "TIMEBOMB": state(["timebomb.time1": 1, "timebomb.vol1": 10]),
            // SCANNER on C3 so CHORUS MIX is heard; SHRAPNEL sweeping so SWEEP DEPTH is; BUNKER
            // listening around the test's 220 Hz tone; DETONATOR with every lane on.
            "SCANNER": state(["scanner.mode": 5, "scanner.chorus": 70]),
            "SHRAPNEL": state(["shrapnel.rate": 2]),
            "BUNKER": state(["bunker.focus": 200]),
            "DETONATOR": state(["det.drive.on": 1, "det.pan.on": 1, "det.filter.rate": 3, "det.drive.rate": 3, "det.pan.rate": 3, "det.gate.rate": 3]),
            // FINISHER with DYNAMICS, EXCITER and IMAGER on and working in every band (each band
            // compressing and limiting, exciting, wider than it came), so their controls are heard.
            "FINISHER": state(finisherValues),
        ]
        let designs: [String: (KitEffectDSP, [Double], KitExtras) -> Void] = [
            "TRUEPHASE EQ": { dsp, v, _ in dsp.take(TruePhaseEQ.kernel(v, sampleRate: rate)) },
            "MIRROR EQ": { dsp, v, x in dsp.take(MirrorEQ.kernel(curve: MirrorEQ.curve(values: v, extras: x), sampleRate: rate)) },
            "TIMEBOMB": { dsp, v, x in dsp.take(Timebomb.program(values: v, extras: x)) },
            "FRACTURE": { dsp, _, x in dsp.take(Fracture.program(extras: x)) },
        ]
        var out = [prism(), downshift(), quickSampler()]
        for (name, make, _) in KitSelfTest.allEffects {
            if let t = effectTypes[name] {
                let duck = duckFixture && (name == "HALO" || name == "AFTERLIFE")
                let base = duck ? state([name == "HALO" ? "halo.duck" : "al.duck": 12]) : bases[name]
                out.append(kitEffect(name, t, base: base, design: designs[name], duckFixture: duck, make))
            }
        }
        for (name, make, _, pitch) in KitInstrumentList.all {
            if let t = instrumentTypes[name] { out.append(kitInstrument(name, t, drums: pitch == nil, base: bases[name], make)) }
        }
        return out
    }

    // MARK: Measuring

    /// RMS of the difference between two renders, in dB below full scale.
    static func differenceDB(_ a: [Float], _ b: [Float]) -> Double {
        var s = 0.0
        for i in 0..<min(a.count, b.count) { let d = Double(a[i] - b[i]); s += d * d }
        return 10 * log10(max(s / Double(max(1, a.count)), 1e-30))
    }

    /// Values to try, most different from the value now first.
    static func candidates(_ spec: ParameterSpec, from now: Double?) -> [Double] {
        let d = now ?? spec.defaultValue, lo = spec.minimum, hi = spec.maximum
        var out = spec.stepNames.count > 1 ? (0..<spec.stepNames.count).map { lo + Double($0) }
                                           : [hi, lo, lo + (hi - lo) * 0.5, lo + (hi - lo) * 0.25, lo + (hi - lo) * 0.75]
        out.sort { abs($0 - d) > abs($1 - d) }
        return out.map { spec.clamped($0) }.filter { abs($0 - d) > 1e-9 }
    }

    /// Controls checked, and how many needed another control set first (for the check's report).
    static var lastCounts = (controls: 0, withContext: 0)
    /// Seconds each plug-in's sweep took (the check prints them).
    static var timings: [(String, Double)] = []

    /// The level a difference must reach to count as a change of sound (−80 dBFS).
    static let audible = -80.0

    /// A control moved from `base`: the first of its two most different values that changes the
    /// sound, its state and render (nil: neither did).
    static func hear(_ rig: Rig, _ spec: ParameterSpec, base: Data?, plain: [Float], tries: Int = 2) -> (value: Double, state: Data, moved: [Float])?? {
        for v in candidates(spec, from: rig.current(base, spec.id)).prefix(tries) {
            guard let state = StockStateWriter.write(typeID: rig.typeID, spec.id, v, into: base) else { return .some(nil) }
            let moved = rig.render(state, nil)
            if differenceDB(moved, plain) > audible { return (v, state, moved) }
        }
        return nil
    }

    static func run(_ check: (Bool, String) -> Void) {
        let was = AudioRandom.fixedSeed
        AudioRandom.fixedSeed = 0x5EED_DA7A
        defer { AudioRandom.fixedSeed = was }
        let rigs = makeRigs(duckFixture: true)
        let wanted = 3 + KitParamCatalog.byType.count - meterOnly.count - throughHardware.count - ownCheck.count
        check(rigs.count == wanted,
              "R PLUGIN DSP: every stock plug-in whose state the song keeps is under test (\(rigs.count) of \(wanted))")
        var checkedParams = 0, withContext = 0
        for rig in rigs {
            let started = Date()
            defer { timings.append((rig.name, Date().timeIntervalSince(started))) }
            let plain = rig.render(rig.base, nil)
            check(plain.allSatisfy(\.isFinite), "R PLUGIN DSP: \(rig.name) renders clean audio")
            check(differenceDB(plain, rig.render(rig.base, nil)) < -200, "R PLUGIN DSP: \(rig.name) renders the same twice (the test is fair)")
            var silent: [String] = [], unlike: [String] = [], unsaved: [String] = [], refused: [String] = []
            // Other controls set (for controls that only act with another one: a filter's
            // resonance with the filter on), rendered once each.
            var contexts: [(state: Data, plain: [Float])]? = nil
            func allContexts() -> [(state: Data, plain: [Float])] {
                if let contexts { return contexts }
                var out: [(state: Data, plain: [Float])] = []
                for q in rig.params {
                    // A selector tries every position (an engine, a filter mode); a knob its far end.
                    for v in candidates(q, from: rig.current(rig.base, q.id)).prefix(q.stepNames.isEmpty ? 1 : 32) {
                        if let st = StockStateWriter.write(typeID: rig.typeID, q.id, v, into: rig.base) { out.append((st, rig.render(st, nil))) }
                    }
                }
                contexts = out
                return out
            }
            for spec in rig.params {
                let key = spec.id.rawValue
                checkedParams += 1
                guard inaudible[key] == nil else { continue }
                var found = hear(rig, spec, base: rig.base, plain: plain)
                var base = rig.base
                if found == nil {
                    for c in allContexts() where rig.current(c.state, spec.id) == rig.current(rig.base, spec.id) {
                        if let f = hear(rig, spec, base: c.state, plain: c.plain, tries: 1) { found = f; base = c.state; withContext += 1; break }
                    }
                }
                guard let heard = found else { silent.append(key); continue }
                // 1. CARD: the host's write reached the DSP and changed the sound.
                guard let (v, state, moved) = heard else { refused.append(key); continue }
                // 2. AUTOMATION: the same value from a lane sounds the same as the card's move.
                let automated = rig.render(base, (spec.id, v))
                // After the lane's value has glided in (automation is smoothed; a state is not).
                let half = moved.count / 2
                let gap = differenceDB(Array(automated[half...]), Array(moved[half...])), change = differenceDB(moved, rig.render(base, nil))
                if gap > change - 20 { unlike.append("\(key) (\(Int(gap)) vs \(Int(change)) dB)") }
                // 3. RECALL: saved and read back, the same sound to the sample.
                let reread = StockStateWriter.write(typeID: rig.typeID, spec.id, v, into: state)
                let again = differenceDB(rig.render(reread, nil), moved)
                if reread != state || again > -200 { unsaved.append("\(key) = \(v)" + (reread != state ? " (state changed)" : " (\(Int(again)) dB)")) }
            }
            check(refused.isEmpty, "R PLUGIN DSP: \(rig.name): the host's controls can write every parameter (refused: \(refused.joined(separator: ", ")))")
            check(silent.isEmpty, "R PLUGIN DSP: \(rig.name): every control changes the sound (no change: \(silent.joined(separator: ", ")))")
            check(unlike.isEmpty, "R PLUGIN DSP: \(rig.name): automation sounds like the control moved by hand (\(unlike.joined(separator: ", ")))")
            check(unsaved.isEmpty, "R PLUGIN DSP: \(rig.name): a moved control comes back the same after saving (\(unsaved.joined(separator: ", ")))")
        }
        // Exercise KEY THRESHOLD through the same production host, not a silent
        // exemption in the generic no-sidechain input sweep.
        let detector = kitEffect("DETONATOR", "danger.detonator", keyFixture: true) { DetonatorDSP() }
        let keyID = Detonator.ix.params[Detonator.keyThreshold].spec.id
        let baseRender = detector.render(detector.base, nil)
        if let highState = StockStateWriter.write(typeID: detector.typeID, keyID, 4, into: detector.base) {
            let high = detector.render(highState, nil)
            let change = differenceDB(baseRender, high)
            check(change > audible, "R PLUGIN DSP: DETONATOR KEY THRESHOLD changes sound with a real connected key")
            let automated = detector.render(detector.base, (keyID, 4))
            let half = high.count / 2
            check(differenceDB(Array(automated[half...]), Array(high[half...])) <= change - 20,
                  "R PLUGIN DSP: DETONATOR KEY THRESHOLD automation matches the card")
            let recalled = StockStateWriter.write(typeID: detector.typeID, keyID, 4, into: highState)
            check(recalled == highState && differenceDB(detector.render(recalled, nil), high) < -200,
                  "R PLUGIN DSP: DETONATOR KEY THRESHOLD recall matches the card")
        } else { check(false, "R PLUGIN DSP: DETONATOR KEY THRESHOLD accepts host state write") }
        lastCounts = (checkedParams, withContext)
        check(checkedParams > 300, "R PLUGIN DSP: \(checkedParams) controls checked")
        // A write to something that is not the plug-in's parameter changes nothing.
        check(StockStateWriter.write(typeID: "danger.halo", "nothing.here", 1, into: nil) == nil
              && StockStateWriter.write(typeID: "danger.unknown", "halo.mix", 1, into: nil) == nil
              && StockStateWriter.write(typeID: "danger.halo", "halo.mix", .nan, into: nil) == nil,
              "R PLUGIN DSP: unknown plug-ins, unknown parameters and non-numbers are refused")
        // A kit write keeps the plug-in's extras (samples, curves) and its other values.
        var kept = KitState(); kept.values = ["halo.mix": 30, "halo.freeze": 1]; kept.extras.strings["sample"] = "kept.wav"
        let written = KitState.decoded(StockStateWriter.write(typeID: "danger.halo", "halo.mix", 80, into: kept.encoded()))
        check(written?.values["halo.mix"] == 80 && written?.values["halo.freeze"] == 1 && written?.extras.strings["sample"] == "kept.wav",
              "R PLUGIN DSP: a kit control keeps the plug-in's other values and its extras")
    }
}
