// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the kit instruments and effects (R KIT)
//
// Real DSP in 128-frame blocks at 48 kHz: every effect must pass sound without NaNs or
// runaway levels and do its job (TRUEPHASE: flat = a delayed wire, a cut cuts; OFFSET: exact
// sample delays; TAPGRID: taps where they are set; HALO: a tail that decays and FREEZE that
// holds; QUADPRESS: flat bands sum back, compression reduces; MANGLE and FINISHER: bounded,
// the limiter holds its ceiling); every instrument must sound on a note, stop after the
// release, follow pitch and survive all-notes-off. Pure: also run on Linux by tools/kit/check.sh.

enum KitSelfTest {
    static let rate = 48_000.0
    static let block = 128

    /// Runs `seconds` of `signal` through an effect with `values` (at `sampleRate`, 48 kHz unless
    /// given); returns (left, right).
    static func runEffect(_ dsp: KitEffectDSP, _ index: KitIndex, _ set: [String: Double] = [:], seconds: Double, sampleRate: Double = rate,
                          change: (seconds: Double, values: [String: Double])? = nil,
                          signal: (Int) -> (Float, Float)) -> ([Float], [Float]) {
        var values = index.defaults
        for (k, v) in set { values[index[k]] = v }
        let mailbox = KitMailbox(values: values)
        dsp.prepare(sampleRate: sampleRate, maximumFrames: block)
        if let effect = dsp as? KitClockedEffect {
            let clock = HostClockBox()
            clock.tempo = 120
            clock.playing = false
            effect.transportClock = clock
        }
        let total = Int(seconds * sampleRate)
        var outL = [Float](), outR = [Float]()
        outL.reserveCapacity(total); outR.reserveCapacity(total)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var n = 0
        while n < total {
            let frames = min(block, total - n)
            if let change, n <= Int(change.seconds * sampleRate), n + frames > Int(change.seconds * sampleRate) {
                for (k, v) in change.values { values[index[k]] = v }
                mailbox.publish(values)
            }
            for i in 0..<frames { let s = signal(n + i); l[i] = s.0; r[i] = s.1 }
            let v = mailbox.pull { dsp.take($0) }
            dsp.process(StereoBlock(left: l, right: r, frames: frames), v)
            for i in 0..<frames { outL.append(l[i]); outR.append(r[i]) }
            n += frames
        }
        return (outL, outR)
    }

    static func sine(_ hz: Double, _ amp: Float = 0.5) -> (Int) -> (Float, Float) {
        { i in let s = amp * Float(sin(2 * Double.pi * hz * Double(i) / rate)); return (s, s) }
    }

    static func rms(_ x: ArraySlice<Float>) -> Float {
        guard !x.isEmpty else { return 0 }
        return sqrtf(x.reduce(0) { $0 + $1 * $1 } / Float(x.count))
    }

    static func sane(_ x: [Float], limit: Float = 8) -> Bool { x.allSatisfy { $0.isFinite && abs($0) < limit } }

    static func run(_ check: (Bool, String) -> Void) {
        stockReadouts(check)
        effects(check)
        vocalFormant(check)
        instruments(check)
        keyswitches(check)
        sleeping(check)
        faces(check)
        analyzer(check)
        lockstepCapture(check)
        tempoSync(check)
    }

    /// Actual stock parameter specs and the same formatter used by native face HUDs,
    /// automation and accessibility. A unitless number must not masquerade as a quantity.
    static func stockReadouts(_ check: (Bool, String) -> Void) {
        let samples: [(KitIndex, String, Double, String)] = [
            (Shapeshift.ix, "shape.fine", -25, "-25 ct"),
            (Shapeshift.ix, "shape.dbl.detune", 8, "8 ct"),
            (Shapeshift.ix, "shape.formant", 3, "+3 st"),
            (Shapeshift.ix, "shape.leadpan", -25, "-25 %"),
            (Dust.ix, "dust.fine", 25, "+25 ct"),
            (Dust.ix, "dust.density", 16, "16.0 /s"),
            (Dust.ix, "dust.pscatter", 12, "12.0 st"),
            (Shrapnel.ix, "shrapnel.width", 4, "4.0 oct"),
            (Shrapnel.ix, "shrapnel.depth", 1, "±1.0 oct"),
            (Scanner.ix, "scanner.phase", 90, "90°"),
            (StockFlanger.ix, "flanger.stereo", 90, "90°"),
            (SuperSampler.ix, "ss.input", -24, "-24.0 dB"),
            (SuperSampler.ix, "ss.output", 6, "+6.0 dB"),
            (SuperSampler.ix, "ss.drv.drive", 12, "+12.0 dB"),
            (SuperSampler.ix, "ss.noise", -60, "-60.0 dB"),
            (SuperSampler.ix, "ss.bits", 13.5, "13.5 bit"),
            (Wiretap.ix, "wiretap.q", 1.4, "Q 1.40"),
            (Resonance.ix, "rs.voices", 1, "1 voice"),
            (Resonance.ix, "rs.voices", 8.7, "9 voices"),
            (CompOpto.ix, "opto.peak", 0, "OFF"),
        ]
        for (index, id, value, expected) in samples {
            let spec = index.params[index[id]].spec, shown = spec.formatted(value)
            check(shown == expected, "\(id) \(value) readout: \(shown), expected \(expected)")
        }
        for n in 1...4 {
            for (suffix, value, expected) in [("formant", -5.0, "-5 st"), ("pan", 25.0, "+25 %")] {
                let id = "shape.h\(n).\(suffix)"
                check(Shapeshift.ix.params[Shapeshift.ix[id]].spec.formatted(value) == expected, "\(id) readout")
            }
        }
        // PHASER's phase offset is stored in physical degrees (DSP divides by 360).
        // Exercise every percentage of the actual spec: the display must not change
        // the existing 0...180 value law or conceal its degree unit.
        let stereoPhase = StockPhaser.ix.params[StockPhaser.stereo].spec
        for p in 0...100 {
            let travel = Double(p) / 100, degrees = 180 * travel
            let actual = stereoPhase.denormalized(travel)
            check(abs(actual - degrees) < 1e-10 && stereoPhase.formatted(actual) == String(format: "%.0f°", degrees),
                  "PHASER stereo phase is physical degrees across travel (\(p) %)" )
        }
        let peak = CompOpto.ix.params[CompOpto.peak].spec
        for p in 1...100 {
            check(peak.formatted(Double(p)) == ParameterDisplay.db(CompOpto.sideChainDB(Double(p))), "OPTO peak displays side-chain gain, not signal-dependent reduction (\(p))")
        }
    }

    /// Native Lockstep's live track/key capture is bounded and stops on window close.
    static func lockstepCapture(_ check: (Bool, String) -> Void) {
        let capture = LockstepCapture()
        check(capture.read(10).track.isEmpty, "LOCKSTEP: empty capture has no fake samples")
        for i in 0..<70_000 { capture.write(Float(i), -Float(i)) }
        let wave = capture.read(2000)
        check(wave.track.count == 2000 && wave.key.count == 2000 && wave.track.first == 68_000 && wave.track.last == 69_999 && wave.key.last == -69_999,
              "LOCKSTEP: paired capture wraps without losing channel identity")
        capture.stop(); capture.write(1, 2)
        check(capture.read(1).track == [69_999], "LOCKSTEP: closed face stops capturing")
        // At 96 kHz the 65,536-sample ring cannot hold a full second; use the maximum
        // safe window and recover a known 2 ms late track from real paired samples.
        let highRate = 96_000.0, lag = 192
        let fastCapture = LockstepCapture()
        var seed: UInt32 = 12345
        var key = [Float]()
        key.reserveCapacity(LockstepCapture.size)
        for i in 0..<LockstepCapture.size {
            seed = seed &* 1664525 &+ 1013904223
            let v = Float(seed >> 8) / Float(1 << 24) * 2 - 1
            key.append(v)
            fastCapture.write(i >= lag ? key[i-lag] : 0, v)
        }
        let high = fastCapture.read(LockstepCapture.size)
        let required = LockstepCapture.minimumAnalysisSamples(at: highRate)
        check(high.track.count >= required && required < Int(highRate), "LOCKSTEP: 96 kHz analysis can reach its minimum window")
        let found = Lockstep.analyse(track: high.track, key: high.key, rate: highRate)
        check(found.map { abs($0.delayMs + 2) < 0.03 && !$0.invert && $0.match > 0.90 } ?? false,
              "LOCKSTEP: 96 kHz analysis recovers a 192-sample lag")
    }

    /// The shared note values: 4 bars to 1/64, phase from the song position, rate from the tempo.
    /// (PLATINUM SYNTH's synced LFOs and arpeggiator: Tests/PlatinumSelfTest.swift.)
    static func tempoSync(_ check: (Bool, String) -> Void) {
        let n = TempoSync.names, b = TempoSync.lengths
        check(n.count == 19 && b.count == n.count && n.first == "4 BARS" && n.last == "1/64",
              "R KIT SYNC: note values run 4 BARS … 1/64 (\(n.count))")
        check(TempoSync.beats(TempoSync.index("1/4")) == 1 && TempoSync.beats(TempoSync.index("1/4D")) == 1.5
              && abs(TempoSync.beats(TempoSync.index("1/4T")) - 2.0 / 3) < 1e-12 && TempoSync.beats(TempoSync.index("1/64")) == 0.0625
              && TempoSync.beats(TempoSync.index("4 BARS")) == 16 && zip(b, b.dropFirst()).allSatisfy { $0 > $1 },
              "R KIT SYNC: dotted, straight and triplet lengths, longest first")
        check(TempoSync.phase(beat: 2.5, division: TempoSync.index("1/4")) == 0.5 && TempoSync.phase(beat: 3, division: TempoSync.index("1 BAR")) == 0.75
              && abs(TempoSync.seconds(tempo: 120, division: TempoSync.index("1/4")) - 0.5) < 1e-12
              && abs(TempoSync.hz(tempo: 120, division: TempoSync.index("1/8")) - 4) < 1e-12,
              "R KIT SYNC: phase follows the song position, rate and time follow the tempo")
    }

    /// The faces' live spectrum: the loudest band follows the tone, attack is instant, release
    /// falls at its rate, peaks hold then sink, and silence ends the drawing.
    static func analyzer(_ check: (Bool, String) -> Void) {
        var a = KitAnalyzer(bins: 160, sampleRate: 48_000)
        let tone = (0..<2048).map { Float(0.5 * sin(2 * Double.pi * 1000 * Double($0) / 48_000)) }
        check(a.update(tone), "R KIT ANALYZER: sound is something to draw")
        let loudest = a.levels.indices.max { a.levels[$0] < a.levels[$1] } ?? 0
        let hz = KitAnalyzer.hz(Double(loudest), 160)
        check(hz > 900 && hz < 1100, "R KIT ANALYZER: a 1 kHz tone peaks at 1 kHz (\(Int(hz)) Hz)")
        check(a.levels[loudest] > -12 && a.levels[loudest] < 0, "R KIT ANALYZER: a −6 dBFS tone reads about −6 dB (\(a.levels[loudest]))")
        let far = a.levels[20]
        check(far < a.levels[loudest] - 30, "R KIT ANALYZER: bands far from the tone stay low (\(far))")
        check(a.energy > 0, "R KIT ANALYZER: sound gives the picture energy")
        let top = a.levels[loudest]
        a.update(nil)
        check(abs(a.levels[loudest] - (top - a.fall)) < 1e-3, "R KIT ANALYZER: release falls by its rate per frame")
        check(a.peaks[loudest] == top, "R KIT ANALYZER: the peak holds")
        a.update(tone)
        check(abs(a.levels[loudest] - top) < 0.01, "R KIT ANALYZER: attack is instant")
        var frames = 0
        while a.update(nil) && frames < 1000 { frames += 1 }
        check(frames < 400, "R KIT ANALYZER: silence ends the drawing (\(frames) frames)")
        check(a.levels.allSatisfy { $0 == KitAnalyzer.floorDB } && a.energy == 0, "R KIT ANALYZER: everything back at the floor")
        let silence = [Float](repeating: 0, count: 2048)
        a.update(silence)
        check(a.levels.allSatisfy { $0 == KitAnalyzer.floorDB }, "R KIT ANALYZER: digital silence reads the floor")
    }

    /// What the instrument faces read: the scope ring's running count (only new samples), the
    /// note telemetry (meters 61 – 63), the offline preview of every instrument, the picture
    /// helpers.
    static func faces(_ check: (Bool, String) -> Void) {
        // Scope ring: readNew returns exactly what came since the mark.
        let ring = KitScopeRing()
        var mark = -1
        check(ring.readNew(since: &mark).isEmpty && mark == 0, "R KIT FACES: first readNew only sets the mark")
        let a = (0..<300).map { Float($0) }, z = [Float](repeating: 0, count: 300)
        a.withUnsafeBufferPointer { ap in z.withUnsafeBufferPointer { zp in ring.write(ap.baseAddress!, zp.baseAddress!, frames: 300) } }
        let got = ring.readNew(since: &mark)
        check(got.count == 300 && abs(got[0]) < 1e-6 && abs(got[299] - 149.5) < 1e-3 && mark == 300, "R KIT FACES: readNew returns the new samples in order")
        check(ring.readNew(since: &mark).isEmpty, "R KIT FACES: nothing new, nothing read")
        let big = [Float](repeating: 0.25, count: 9000)
        big.withUnsafeBufferPointer { bp in ring.write(bp.baseAddress!, bp.baseAddress!, frames: 9000) }
        check(ring.readNew(since: &mark).count == KitScopeRing.size, "R KIT FACES: more than the ring holds = the newest ring's worth")

        // The comparison face must receive two independent streams from one effect slot.
        let tap = KitFaceTap()
        let first = tap.open(), second = tap.open()
        check(first.input === second.input && first.output === second.output,
              "R KIT FACES: two windows share one slot's pre/post tap")
        var tapL = [Float](repeating: 0.25, count: block)
        var tapR = [Float](repeating: -0.25, count: block)
        var postL = [Float](repeating: 0.5, count: block)
        var postR = [Float](repeating: -0.5, count: block)
        let copied = UnsafeMutablePointer<Float>.allocate(capacity: 2 * block)
        defer { copied.deallocate() }
        var preMark = -1, postMark = -1
        check(first.input.copyNew(since: &preMark, into: copied, maxPairs: block) == 0
              && first.output.copyNew(since: &postMark, into: copied, maxPairs: block) == 0,
              "R KIT FACES: pre/post streams attach without stale audio")
        tapL.withUnsafeMutableBufferPointer { left in tapR.withUnsafeMutableBufferPointer { right in
            tap.writeInput(StereoBlock(left: left.baseAddress!, right: right.baseAddress!, frames: block))
        } }
        postL.withUnsafeMutableBufferPointer { left in postR.withUnsafeMutableBufferPointer { right in
            tap.writeOutput(StereoBlock(left: left.baseAddress!, right: right.baseAddress!, frames: block))
        } }
        let preCount = first.input.copyNew(since: &preMark, into: copied, maxPairs: block)
        check(preCount == block && copied[0] == 0.25 && copied[1] == -0.25,
              "R KIT FACES: pre spectrum reads the unprocessed stereo samples")
        let postCount = first.output.copyNew(since: &postMark, into: copied, maxPairs: block)
        check(postCount == block && copied[0] == 0.5 && copied[1] == -0.5,
              "R KIT FACES: post spectrum reads only the processed stereo samples")
        tap.close()
        check(second.output.copyNew(since: &postMark, into: copied, maxPairs: block) == 0,
              "R KIT FACES: closing one window keeps the other attached")
        tap.close()

        // Note telemetry through the host: keyswitches are not notes.
        let host = KitSynthHost(index: Hornline.ix, dsp: HornlineSynth(), mailbox: KitMailbox(values: Hornline.ix.defaults))
        let clock = HostClockBox()
        host.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 4)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        func play(_ note: UInt8, _ vel: UInt8) {
            events[0] = .init(sampleOffset: 0, length: 3, b0: 0x90, b1: note, b2: vel)
            host.render(StereoBlock(left: l, right: r, frames: block), midi: events, midiCount: 1)
        }
        play(UInt8(KitKeyswitch.first + 1), 100)
        check(host.mailbox.meters[KitFaceMeters.notes] == 0, "R KIT FACES: a keyswitch is not a note")
        play(62, 90)
        check(host.mailbox.meters[KitFaceMeters.notes] == 1 && host.mailbox.meters[KitFaceMeters.lastNote] == 62
              && abs(host.mailbox.meters[KitFaceMeters.lastVelocity] - 90.0 / 127) < 1e-4, "R KIT FACES: a note moves the count, note and velocity")
        check(host.mailbox.meters[2] == 1, "R KIT FACES: HORNLINE reports the keyswitched articulation")
        // CHAMBER's screen and ARTICULATION keys read the articulation playing now (meter 2).
        let strings = KitSynthHost(index: Chamber.ix, dsp: ChamberSynth(), mailbox: KitMailbox(values: Chamber.ix.defaults))
        strings.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
        events[0] = .init(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(KitKeyswitch.first + 4), b2: 100)
        strings.render(StereoBlock(left: l, right: r, frames: block), midi: events, midiCount: 1)
        check(strings.mailbox.meters[2] == 4, "R KIT FACES: CHAMBER E0 shows MARCATO as the articulation playing")

        // Every instrument previews offline: sound while held, bounded, and the pictures work.
        for (name, make, index, pitch) in allInstruments {
            let note = pitch ?? 38
            let x = KitPreview.render(make, values: index.defaults, note: note, seconds: 0.5, hold: 0.3, sampleRate: rate)
            check(x.count == Int(0.5 * rate), "R KIT FACES: \(name) preview length")
            check(sane(x, limit: 4) && rms(x[0..<Int(0.3 * rate)]) > 1e-4, "R KIT FACES: \(name) preview sounds and stays bounded")
            let env = KitPreview.envelope(x, columns: 120)
            check(env.count == 240 && zip(stride(from: 0, to: 240, by: 2), stride(from: 1, to: 240, by: 2)).allSatisfy { env[$0] <= env[$1] },
                  "R KIT FACES: \(name) envelope min ≤ max")
        }
        let sineWave = (0..<4800).map { Float(sin(2 * Double.pi * 220 * Double($0) / rate)) }
        let cyc = KitPreview.cycles(sineWave, from: 100, count: 1000)
        check(cyc.count == 1000 && cyc[0] > 0 && cyc[0] < 0.05, "R KIT FACES: cycles start on an upward zero crossing")
        var hit = [Float](repeating: 0, count: 1000)
        for i in 400..<1000 { hit[i] = Float(0.8 * sin(Double(i) * 0.3)) }
        check(abs(KitPreview.onset(hit) - 400) <= 3, "R KIT FACES: onset finds where the note starts")

    }

    /// Every instrument sleeps two seconds after its last sound (no work while silent) and
    /// wakes on the very block the next note arrives.
    static func sleeping(_ check: (Bool, String) -> Void) {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 2)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        for (name, make, index, pitchNote) in allInstruments {
            let host = KitSynthHost(index: index, dsp: make(), mailbox: KitMailbox(values: index.defaults))
            let clock = HostClockBox()
            clock.sampleRate = rate
            host.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
            let note = UInt8(pitchNote ?? 38)
            func render(_ status: UInt8?) -> Float {
                var count = 0
                if let status { events[0] = .init(sampleOffset: 0, length: 3, b0: status, b1: note, b2: status == 0x90 ? 100 : 0); count = 1 }
                host.render(StereoBlock(left: l, right: r, frames: block), midi: events, midiCount: count)
                var e: Float = 0
                for i in 0..<block { e += l[i] * l[i] + r[i] * r[i] }
                return e
            }
            _ = render(0x90)
            for _ in 0..<40 { _ = render(nil) }
            _ = render(0x80)
            let blocks = Int(14 * rate) / block
            var asleepAt = -1
            for b in 0..<blocks {
                _ = render(nil)
                if host.isAsleep && asleepAt < 0 { asleepAt = b }
            }
            check(asleepAt >= 0, "R KIT: \(name) sleeps after its sound ends (\(asleepAt >= 0 ? String(format: "%.1f", Double(asleepAt * block) / rate) + " s" : "never"))")
            var woke = render(0x90)
            for _ in 0..<8 { woke += render(nil) }
            check(woke > 1e-4 && !host.isAsleep, "R KIT: \(name) wakes on the next note (\(woke))")
        }
    }

    // MARK: Effects

    static func effects(_ check: (Bool, String) -> Void) {
        pitchLine(check)
        defuse(check)
        timebomb(check)
        newEffects(check)
        studioEffects(check)
        // TRUEPHASE: identity until a curve arrives, then the curve.
        do {
            let dsp = TruePhaseDSP()
            let lat = dsp.latencySamples
            let (l, _) = runEffect(dsp, TruePhaseEQ.ix, seconds: 0.3) { i in i == 100 ? (1, 1) : (0, 0) }
            check(abs(l[100 + lat] - 1) < 1e-3 && abs(l[99 + lat]) < 1e-3, "R KIT: TRUEPHASE flat is a wire delayed by its latency (\(lat))")
            var v = TruePhaseEQ.ix.defaults
            v[TruePhaseEQ.ix["truephase.on8"]] = 1
            v[TruePhaseEQ.ix["truephase.freq8"]] = 1000
            let k = TruePhaseEQ.kernel(v, sampleRate: rate)
            let at200 = KitFIRDesign.response(k.taps, hz: 200, sampleRate: rate), at8k = KitFIRDesign.response(k.taps, hz: 8000, sampleRate: rate)
            check(abs(at200 - 1) < 0.05 && at8k < 0.01, "R KIT: TRUEPHASE high cut at 1 kHz passes 200 Hz (\(at200)) and cuts 8 kHz (\(at8k))")
            let dsp2 = TruePhaseDSP()
            dsp2.prepare(sampleRate: rate, maximumFrames: block)
            dsp2.take(k)
            let (o, _) = runEffect(dsp2, TruePhaseEQ.ix, seconds: 0.5, signal: sine(8000))
            check(rms(o[20_000...]) < 0.01, "R KIT: TRUEPHASE high cut removes an 8 kHz sine (\(rms(o[20_000...])))")
            let curveDB = TruePhaseEQ.db(at: 1000, { var x = TruePhaseEQ.ix.defaults; x[TruePhaseEQ.ix["truephase.gain4"]] = 6; x[TruePhaseEQ.ix["truephase.freq4"]] = 1000; return x }(), sampleRate: rate)
            check(abs(curveDB - 6) < 0.1, "R KIT: TRUEPHASE bell +6 dB at its frequency (\(curveDB))")
        }
        // MIRROR: equal spectra make a flat curve; a darker reference cuts the top.
        do {
            let flat = [Double](repeating: 1, count: MirrorEQ.bands)
            let dark = (0..<MirrorEQ.bands).map { MirrorEQ.bandHz($0) > 2000 ? 0.01 : 1 }
            let c0 = MirrorEQ.curve(reference: flat, current: flat, amount: 100, smoothing: 0.4, range: 12, low: 20, high: 20000)
            let c1 = MirrorEQ.curve(reference: dark, current: flat, amount: 100, smoothing: 0, range: 12, low: 20, high: 20000)
            check(c0.allSatisfy { abs($0) < 1e-9 }, "R KIT: MIRROR identical spectra = flat")
            check(c1[MirrorEQ.bands - 10] < c1[10] - 6, "R KIT: MIRROR a darker reference cuts the top")
            let dsp = MirrorDSP()
            let (o, _) = runEffect(dsp, MirrorEQ.ix, ["mirror.learn": 2], seconds: 0.5, signal: sine(440))
            check(sane(o) && dsp.analyser.frames > 10, "R KIT: MIRROR learns while LEARN is on (\(dsp.analyser.frames) frames)")
            let spec = dsp.analyser.average
            let peak = spec.indices.max { spec[$0] < spec[$1] } ?? 0
            check(abs(MirrorEQ.bandHz(peak) - 440) < 60, "R KIT: MIRROR's analyser finds a 440 Hz sine (\(MirrorEQ.bandHz(peak)))")
        }
        // OFFSET: exact delays.
        do {
            let (l, r) = runEffect(OffsetDSP(), Offset.ix, ["offset.left": 37, "offset.right": 0, "offset.flipR": 1], seconds: 0.02) { i in i == 10 ? (1, 1) : (0, 0) }
            check(l[47] == 1 && l[46] == 0 && r[10] == -1, "R KIT: OFFSET delays the left by 37 samples and flips the right")
        }
        // TAPGRID: a single tap at 100 ms (unsynced) lands there.
        do {
            let (l, _) = runEffect(TapGridDSP(), TapGrid.ix, ["tapgrid.taps": 1, "tapgrid.sync": 0, "tapgrid.time1": 100, "tapgrid.level1": 0,
                                                             "tapgrid.pan1": 0, "tapgrid.mix": 100, "tapgrid.feedback": 0,
                                                             "tapgrid.lowcut": 20, "tapgrid.highcut": 20000], seconds: 0.2) { i in i == 0 ? (1, 1) : (0, 0) }
            let at = l.indices.max { abs(l[$0]) < abs(l[$1]) } ?? 0
            check(abs(at - 4800) < 20, "R KIT: TAPGRID tap at 100 ms (peak at \(at))")
            let synced = TapGrid.playedMs(260, sync: true, grid: 7, tempo: 120)
            check(abs(synced - 500) < 1e-9, "R KIT: TAPGRID sync snaps to the grid (\(synced))")
            let (fb, _) = runEffect(TapGridDSP(), TapGrid.ix, ["tapgrid.taps": 26, "tapgrid.feedback": 95, "tapgrid.pitch3": 7, "tapgrid.pitch5": -12], seconds: 3, signal: sine(220))
            check(sane(fb, limit: 4), "R KIT: TAPGRID 26 taps, pitch and 95 % feedback stay bounded")
        }
        // HALO: a tail that decays; FREEZE holds.
        do {
            let (l, _) = runEffect(HaloDSP(), Halo.ix, ["halo.decay": 1.0, "halo.mix": 100, "halo.predelay": 0], seconds: 3) { i in i < 480 ? (0.5, 0.5) : (0, 0) }
            let early = rms(l[4800..<14_400]), late = rms(l[120_000..<144_000])
            check(sane(l) && early > 0.001 && late < early * 0.01, "R KIT: HALO tail decays (early \(early), late \(late))")
            let (f, _) = runEffect(HaloDSP(), Halo.ix, ["halo.decay": 1.0, "halo.mix": 100, "halo.predelay": 0], seconds: 3,
                                   change: (1.2, ["halo.freeze": 1])) { i in (i < 48_000 ? 0.3 : 0, i < 48_000 ? 0.3 : 0) }
            let held = rms(f[Int(2.5 * rate)...])
            check(sane(f) && held > 0.005, "R KIT: HALO FREEZE holds the tail (\(held))")
            for room in 0..<Halo.rooms.count {
                let (x, _) = runEffect(HaloDSP(), Halo.ix, ["halo.room": Double(room), "halo.decay": 30, "halo.mix": 100], seconds: 1, signal: sine(300))
                check(sane(x), "R KIT: HALO \(Halo.rooms[room]) at 30 s decay stays bounded")
            }
        }
        // QUADPRESS: with no compression the bands sum back to the input level.
        do {
            for hz in [60.0, 500, 3000, 12000] {
                let (l, _) = runEffect(QuadPressDSP(), QuadPress.ix, ["quadpress.thresh1": 0, "quadpress.thresh2": 0, "quadpress.thresh3": 0, "quadpress.thresh4": 0,
                                                                     "quadpress.ratio1": 1, "quadpress.ratio2": 1, "quadpress.ratio3": 1, "quadpress.ratio4": 1],
                                       seconds: 0.5, signal: sine(hz, 0.25))
                let level = rms(l[12_000...]) / (0.25 / sqrtf(2))
                check(abs(level - 1) < 0.08, "R KIT: QUADPRESS bands sum flat at \(Int(hz)) Hz (\(level))")
            }
            let dsp = QuadPressDSP()
            let (c, _) = runEffect(dsp, QuadPress.ix, ["quadpress.thresh2": -30, "quadpress.ratio2": 8], seconds: 0.5, signal: sine(500, 0.5))
            check(rms(c[12_000...]) < 0.25 && dsp.gainReductionDB < -6, "R KIT: QUADPRESS compresses its band (GR \(dsp.gainReductionDB) dB)")
        }
        // MANGLE: every drive type and filter mode bounded.
        do {
            for t in 0..<Mangle.drives.count {
                for m in 0..<Mangle.modes.count {
                    let (l, _) = runEffect(MangleDSP(), Mangle.ix, ["mangle.drive": Double(t), "mangle.mode": Double(m), "mangle.amount": 100,
                                                                   "mangle.reso": 100, "mangle.lfoamt": 100, "mangle.envamt": 100, "mangle.thump": 12],
                                           seconds: 0.2, signal: sine(110, 0.8))
                    check(sane(l, limit: 6), "R KIT: MANGLE \(Mangle.drives[t]) / \(Mangle.modes[m]) bounded")
                }
            }
            // ORDER: all 24 orders of DRIVE, FILTER, SQUASH and THUMP, each a different sound.
            let names = Mangle.orderNames
            check(names.count == 24 && Set(names).count == 24 && names[0] == "DRIVE › FILTER › SQUASH › THUMP"
                  && names[1] == "FILTER › DRIVE › SQUASH › THUMP", "R KIT: MANGLE ORDER lists all 24 orders, the first two as before")
            var renders: [[Float]] = []
            for k in 0..<24 {
                let (l, _) = runEffect(MangleDSP(), Mangle.ix, ["mangle.order": Double(k), "mangle.drive": 2, "mangle.amount": 60, "mangle.mode": 0,
                                                               "mangle.cutoff": 1500, "mangle.reso": 70, "mangle.squash": 80, "mangle.thump": 12],
                                       seconds: 0.2, signal: { i in
                    // Loud bursts of a low tone plus a bright one, quiet between: every stage has work.
                    let t = Double(i) / rate, env = i % 4800 < 900 ? 1.0 : 0.2
                    let x = Float(env * (0.5 * sin(2 * .pi * 80 * t) + 0.4 * sin(2 * .pi * 2500 * t))); return (x, x) })
                check(sane(l, limit: 6), "R KIT: MANGLE order \(names[k]) bounded")
                renders.append(Array(l[4800...]))
            }
            // FILTER and THUMP are both plain filters: side by side, either one first is the same sound
            // (rounding aside). Every other change of order must change it.
            func swapsFilterThump(_ a: Int, _ b: Int) -> Bool {
                let x = Mangle.stageOrder(a), y = Mangle.stageOrder(b)
                let p = [x.0, x.1, x.2, x.3], q = [y.0, y.1, y.2, y.3]
                let d = (0..<4).filter { p[$0] != q[$0] }
                return d.count == 2 && d[1] == d[0] + 1 && Set([p[d[0]], p[d[1]]]) == [1, 3] && p[d[0]] == q[d[1]]
            }
            var alike: [String] = []
            for a in 0..<24 {
                for b in (a + 1)..<24 {
                    let same = zip(renders[a], renders[b]).map({ abs($0 - $1) }).max() ?? 0 < 1e-3
                    if same && !swapsFilterThump(a, b) { alike.append(names[a] + " = " + names[b]) }
                }
            }
            check(alike.isEmpty, "R KIT: MANGLE every ORDER changes the sound (\(alike.count) pairs alike: \(alike.joined(separator: "; ")))")
        }
        // FINISHER: the limiter holds its ceiling; LISTEN measures loudness.
        do {
            let dsp = FinisherDSP()
            let (l, _) = runEffect(dsp, Finisher.ix, ["finisher.gain": 18, "finisher.ceiling": -1, "finisher.analyze": 1], seconds: 2, signal: sine(100, 0.5))
            let peak = l[4800...].map { abs($0) }.max() ?? 0
            check(peak <= KitMath.dbGain(-1) + 1e-4, "R KIT: FINISHER limiter holds −1 dB (\(20 * log10(peak)) dB)")
            let heard = dsp.heard()
            check(heard.lufs > -20 && heard.lufs < 0, "R KIT: FINISHER measures loudness (\(heard.lufs) LUFS)")
            let s = Finisher.settings(spectrum: heard.spectrum, integratedLUFS: -20, character: 0, target: 1)
            check(abs(s.gain - 6) < 0.6 && s.eq.count == 6, "R KIT: FINISHER sets the gain for −14 LUFS from −20 (\(s.gain))")
            // BS.1770: a 997 Hz sine at −20 dBFS in both channels is −20.0 LUFS, heard and on the
            // LOUDNESS meter (momentary, power off so the output is the input).
            let meterDSP = FinisherDSP()
            _ = runEffect(meterDSP, Finisher.ix, ["finisher.analyze": 1, "finisher.on": 0], seconds: 3, signal: sine(997, 0.1))
            let lufs = meterDSP.heard().lufs, momentary = meterDSP.readout
            check(abs(lufs - (-20)) < 0.1 && abs(momentary - (-20)) < 0.1,
                  "R KIT: FINISHER reads BS.1770 loudness exactly (heard \(lufs), momentary \(momentary) LUFS for −20)")
        }
        // TRUEPHASE: a 24 dB/oct low cut keeps cutting below 20 Hz, and the drawn curve (the bands
        // plus the FIR's own deviation) is what the FIR does.
        do {
            var v = TruePhaseEQ.ix.defaults
            v[TruePhaseEQ.ix["truephase.on1"]] = 1
            v[TruePhaseEQ.ix["truephase.freq1"]] = 30
            v[TruePhaseEQ.ix["truephase.gain1"]] = 2
            v[TruePhaseEQ.ix["truephase.on4"]] = 1
            v[TruePhaseEQ.ix["truephase.gain4"]] = 9
            v[TruePhaseEQ.ix["truephase.freq4"]] = 1000
            let k = TruePhaseEQ.kernel(v, sampleRate: rate)
            let at10 = 20 * log10(KitFIRDesign.response(k.taps, hz: 10, sampleRate: rate))
            var worst = 0.0
            for hz in [20.0, 25, 30, 40, 60, 200, 1000, 3000, 12000] {
                let drawn = TruePhaseEQ.db(at: hz, v, sampleRate: rate) + KitEQGrid.lookup(k.deviation, hz: hz)
                let real = 20 * log10(KitFIRDesign.response(k.taps, hz: hz, sampleRate: rate))
                worst = max(worst, abs(drawn - real))
            }
            check(at10 < -25 && worst < 0.3, "R KIT: TRUEPHASE low cut keeps cutting under 20 Hz (\(at10) dB at 10 Hz) and draws what it does (off by \(worst) dB)")
        }
    }

    // MARK: Instruments

    /// Plays `notes` (note, start s, length s, velocity) through an instrument; returns left.
    /// `transport`: the song plays from `beat` at `tempo` (nil = stopped at 120 BPM).
    static func play(_ dsp: KitSynthDSP, _ index: KitIndex, _ set: [String: Double] = [:], seconds: Double,
                     notes: [(Int, Double, Double, Int)], transport: (beat: Double, tempo: Double)? = nil) -> [Float] {
        var values = index.defaults
        for (k, v) in set { values[index[k]] = v }
        let mailbox = KitMailbox(values: values)
        let host = KitSynthHost(index: index, dsp: dsp, mailbox: mailbox)
        let clock = HostClockBox()
        clock.sampleRate = rate
        host.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
        if let transport { clock.playing = true; clock.tempo = transport.tempo }
        let total = Int(seconds * rate)
        var out = [Float]()
        out.reserveCapacity(total)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        var n = 0
        while n < total {
            let frames = min(block, total - n)
            var count = 0
            for (note, start, length, vel) in notes {
                let on = Int(start * rate), off = Int((start + length) * rate)
                if on >= n && on < n + frames { events[count] = .init(sampleOffset: Int32(on - n), length: 3, b0: 0x90, b1: UInt8(note), b2: UInt8(vel)); count += 1 }
                if off >= n && off < n + frames { events[count] = .init(sampleOffset: Int32(off - n), length: 3, b0: 0x80, b1: UInt8(note), b2: 0); count += 1 }
            }
            // Events in time order.
            if count > 1 {
                var sorted = (0..<count).map { events[$0] }
                sorted.sort { $0.sampleOffset < $1.sampleOffset }
                for i in 0..<count { events[i] = sorted[i] }
            }
            if let transport { clock.beat = transport.beat + Double(n) / rate * transport.tempo / 60 }
            host.render(StereoBlock(left: l, right: r, frames: frames), midi: events, midiCount: count)
            for i in 0..<frames { out.append(l[i]) }
            n += frames
        }
        return out
    }

    /// The fundamental of a stretch (normalised autocorrelation; the first lag within 90 % of
    /// the best, so a strong octave never wins over the fundamental).
    static func pitch(_ x: ArraySlice<Float>) -> Double {
        let a = Array(x)
        let minLag = Int(rate / 1000), maxLag = min(Int(rate / 50), a.count / 2)
        guard maxLag > minLag else { return 0 }
        var scores = [Double](repeating: 0, count: maxLag + 1)
        let n = a.count - maxLag
        for lag in minLag...maxLag {
            var s = 0.0, e1 = 0.0, e2 = 0.0
            for i in 0..<n { s += Double(a[i] * a[i + lag]); e1 += Double(a[i] * a[i]); e2 += Double(a[i + lag] * a[i + lag]) }
            scores[lag] = s / max(sqrt(e1 * e2), 1e-12)
        }
        let best = scores.max() ?? 0
        guard best > 0.3 else { return 0 }
        var lag = minLag
        for l in minLag...maxLag where scores[l] >= best * 0.9 {
            // The top of this first peak.
            var k = l
            while k + 1 <= maxLag && scores[k + 1] > scores[k] { k += 1 }
            lag = k
            break
        }
        return rate / Double(lag)
    }

    static func instruments(_ check: (Bool, String) -> Void) {
        for (name, make, index, pitchNote) in KitSelfTest.allInstruments {
            let note = pitchNote ?? 38
            let out = play(make(), index, seconds: 3, notes: [(note, 0.1, 1.0, 100)])
            let during = rms(out[Int(0.12 * rate)..<Int(0.6 * rate)])
            let after = rms(out[Int(2.6 * rate)...])
            check(sane(out, limit: 4), "R KIT: \(name) stays bounded")
            check(during > 0.003, "R KIT: \(name) sounds on a note (\(during))")
            check(after < max(during * 0.05, 0.0005), "R KIT: \(name) stops after the release (\(after))")
            if pitchNote != nil {
                let f = pitch(out[Int(0.4 * rate)..<Int(0.8 * rate)])
                check(abs(f - 220) < 12, "R KIT: \(name) plays A3 at 220 Hz (\(f))")
            } else {
                // Every mapped note from 35 to 81 sounds and stays bounded.
                var silent: [Int] = []
                let hits = (35...81).map { ($0, Double($0 - 35) * 0.05, 0.04, 110) }
                let all = play(make(), index, seconds: 5, notes: hits)
                for n in 35...81 {
                    let at = Int(Double(n - 35) * 0.05 * rate)
                    if rms(all[at..<min(all.count, at + 2400)]) < 0.0005 { silent.append(n) }
                }
                check(sane(all, limit: 6), "R KIT: \(name) every piece stays bounded")
                check(silent.count < 12, "R KIT: \(name) most notes 35–81 sound (silent: \(silent))")
            }
            let chord = play(make(), index, seconds: 1, notes: [(48, 0, 0.5, 90), (55, 0, 0.5, 90), (60, 0, 0.5, 90), (64, 0, 0.5, 90), (67, 0, 0.5, 90), (72, 0, 0.5, 127)])
            check(sane(chord, limit: 6), "R KIT: \(name) chord stays bounded")
        }
    }

    /// Keyswitches pick the articulation; face notes play through the mailbox.
    static func keyswitches(_ check: (Bool, String) -> Void) {
        // CHAMBER: D0 picks pizzicato, which dies away while the key is still held.
        let held = play(ChamberSynth(), Chamber.ix, seconds: 3, notes: [(57, 0.1, 2.8, 100)])
        let pizz = play(ChamberSynth(), Chamber.ix, seconds: 3, notes: [(KitKeyswitch.first + 2, 0.02, 0.05, 100), (57, 0.1, 2.8, 100)])
        let heldLate = rms(held[Int(2.4 * rate)..<Int(2.8 * rate)]), pizzLate = rms(pizz[Int(2.4 * rate)..<Int(2.8 * rate)])
        check(heldLate > 0.003 && pizzLate < heldLate * 0.1, "R KIT: CHAMBER D0 keyswitch plays pizzicato (\(pizzLate) vs \(heldLate))")
        check(rms(pizz[0..<Int(0.09 * rate)]) < 1e-5, "R KIT: CHAMBER keyswitch notes make no sound")
        // HORNLINE: C#0 picks STAB, which stops while the key is held.
        let horn = play(HornlineSynth(), Hornline.ix, seconds: 2, notes: [(KitKeyswitch.first + 1, 0.02, 0.05, 100), (57, 0.1, 1.8, 100)])
        check(rms(horn[Int(1.2 * rate)..<Int(1.8 * rate)]) < 0.001, "R KIT: HORNLINE C#0 keyswitch plays a stab")
        // A note from the face (its keys) sounds through the host.
        let mailbox = KitMailbox(values: Platinum.ix.defaults)
        let host = KitSynthHost(index: Platinum.ix, dsp: PlatinumSynth(), mailbox: mailbox)
        let clock = HostClockBox()
        clock.sampleRate = rate
        host.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        mailbox.audition(0x90, 57, 110)
        var energy: Float = 0
        for _ in 0..<20 {
            host.render(StereoBlock(left: l, right: r, frames: block), midi: events, midiCount: 0)
            for i in 0..<block { energy += l[i] * l[i] }
        }
        check(energy > 0.01, "R KIT: a key played on the face sounds (\(energy))")
    }

    /// CPU: seconds of work per second of audio at 48 kHz, 256-frame blocks. Instruments play
    /// an 8-note chord (drums: hits every 1/16 at 120 BPM); effects run on noise. Returns
    /// (name, percent of one core).
    static func cpu(seconds: Double = 4) -> [(String, Double)] {
        var out: [(String, Double)] = []
        let only: String? = ProcessInfo.processInfo.environment["KIT_CPU_ONLY"].flatMap { $0 == "ALL" ? nil : $0 }
        let idle: Bool = ProcessInfo.processInfo.environment["KIT_IDLE"] != nil
        for (name, make, index, pitchNote) in allInstruments where only == nil || only == name {
            var notes: [(Int, Double, Double, Int)] = []
            if pitchNote != nil {
                let length: Double = seconds - 0.5
                for key in [48, 52, 55, 59, 60, 64, 67, 71] { notes.append((key, 0.0, length, 100)) }
            } else {
                let hits: Int = Int(seconds * 8)
                for hit in 0..<hits {
                    let key: Int = 36 + (hit * 5) % 24
                    let start: Double = Double(hit) * 0.125
                    notes.append((key, start, 0.1, 110))
                }
            }
            out.append((name, renderCPU(make, index, notes: notes, seconds: seconds)))
            if idle {
                // Silent: eight seconds after the last note (tails done), timed for `seconds`.
                let one: [(Int, Double, Double, Int)] = [(60, 0.0, 0.1, 100)]
                out.append((name + " idle", renderCPU(make, index, notes: one, seconds: seconds, skip: 8)))
            }
        }
        var rng = UInt32(1)
        for (name, make, index) in allEffects where only == nil || only == name {
            let t0 = Date()
            _ = runEffect(make(), index, seconds: seconds) { _ in
                rng = rng &* 1_664_525 &+ 1_013_904_223
                let x = Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.3
                return (x, x)
            }
            out.append((name, Date().timeIntervalSince(t0) / seconds * 100))
        }
        // FORMANT with every stage on (its defaults run no FFT at all).
        if only == nil || only == "FORMANT ON" {
            let t0 = Date()
            _ = runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.shift": 7, "formant.tilt": 40, "formant.drive": 60, "formant.mix": 80],
                          seconds: seconds) { _ in
                rng = rng &* 1_664_525 &+ 1_013_904_223
                let x = Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.3
                return (x, x)
            }
            out.append(("FORMANT ON", Date().timeIntervalSince(t0) / seconds * 100))
        }
        // PITCHLINE at 192 kHz: four times the samples of 48 kHz, every mode.
        for mode in 0..<PitchLine.modes.count {
            let name = "PITCHLINE \(["LIVE", "LOW", "HQ"][mode]) 192k"
            guard only == nil || only == name || only == "PITCHLINE 192k" else { continue }
            let t0 = Date()
            _ = runEffect(PitchLineDSP.inMode(mode), PitchLine.ix, seconds: seconds, sampleRate: 192_000) { _ in
                rng = rng &* 1_664_525 &+ 1_013_904_223
                let x = Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.3
                return (x, x)
            }
            out.append((name, Date().timeIntervalSince(t0) / seconds * 100))
        }
        if only == nil || only == "ANALYZER" {
            // A face's live spectrum: 60 frames a second, each a 2048-sample FFT into 160 bands.
            var a = KitAnalyzer(bins: 160, sampleRate: 48_000)
            var noise = UInt32(7)
            let x = (0..<2048).map { _ -> Float in noise = noise &* 1_664_525 &+ 1_013_904_223; return Float(Int32(bitPattern: noise)) / Float(Int32.max) * 0.3 }
            let frames = Int(seconds * 60)
            let t0 = Date()
            for _ in 0..<frames { a.update(x) }
            out.append(("ANALYZER 60/s", Date().timeIntervalSince(t0) / seconds * 100))
        }
        return out
    }

    /// Percent of one core the instrument's render takes (only `render` is timed; best of three
    /// runs; 256-frame blocks at 48 kHz).
    static func renderCPU(_ make: () -> KitSynthDSP, _ index: KitIndex, _ set: [String: Double] = [:],
                          notes: [(Int, Double, Double, Int)], seconds: Double, skip: Double = 0) -> Double {
        let frames = 256
        var values = index.defaults
        for (k, v) in set { values[index[k]] = v }
        let skipped = Int(skip * rate) / frames
        let total = Int((seconds + skip) * rate) / frames
        // Events per block, built before timing.
        var perBlock = [[AUv3Unit.MIDIEventBytes]](repeating: [], count: total)
        for (note, start, length, vel) in notes {
            let on = Int(start * rate), off = Int((start + length) * rate)
            if on / frames < total { perBlock[on / frames].append(.init(sampleOffset: Int32(on % frames), length: 3, b0: 0x90, b1: UInt8(note), b2: UInt8(vel))) }
            if off / frames < total { perBlock[off / frames].append(.init(sampleOffset: Int32(off % frames), length: 3, b0: 0x80, b1: UInt8(note), b2: 0)) }
        }
        for i in perBlock.indices { perBlock[i].sort { $0.sampleOffset < $1.sampleOffset } }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
        defer { l.deallocate(); r.deallocate(); events.deallocate() }
        var best = Double.infinity
        for _ in 0..<3 {
            let host = KitSynthHost(index: index, dsp: make(), mailbox: KitMailbox(values: values))
            let clock = HostClockBox()
            clock.sampleRate = rate
            host.prepare(sampleRate: rate, maximumFrames: frames, clock: clock)
            var spent = 0.0
            for b in 0..<total {
                let ev = perBlock[b]
                for (i, e) in ev.enumerated() { events[i] = e }
                let t0 = DispatchTime.now().uptimeNanoseconds
                host.render(StereoBlock(left: l, right: r, frames: frames), midi: events, midiCount: ev.count)
                if b >= skipped { spent += Double(DispatchTime.now().uptimeNanoseconds - t0) }
            }
            best = min(best, spent / 1e9 / (Double((total - skipped) * frames) / rate) * 100)
        }
        return best
    }

    /// Every kit effect: name, factory, parameters.
    static var allEffects: [(String, () -> KitEffectDSP, KitIndex)] {
        [("TRUEPHASE EQ", { TruePhaseDSP() }, TruePhaseEQ.ix), ("MIRROR EQ", { MirrorDSP() }, MirrorEQ.ix),
         ("QUADPRESS", { QuadPressDSP() }, QuadPress.ix), ("HALO", { HaloDSP() }, Halo.ix),
         ("TAPGRID", { TapGridDSP() }, TapGrid.ix), ("OFFSET", { OffsetDSP() }, Offset.ix),
         ("MANGLE", { MangleDSP() }, Mangle.ix), ("FINISHER", { FinisherDSP() }, Finisher.ix),
         ("PITCHLINE", { PitchLineDSP() }, PitchLine.ix),
         ("FORMANT", { VocalFormantDSP() }, VocalFormant.ix),
         ("PITCHLINE LOW", { PitchLineDSP.inMode(1) }, PitchLine.ix), ("PITCHLINE HQ", { PitchLineDSP.inMode(2) }, PitchLine.ix),
         ("PITCHLINE CLASSIC", { PitchLineDSP.inMode(0, classic: true) }, PitchLine.ix),
         ("DEFUSE", { DefuseDSP() }, Defuse.ix), ("TIMEBOMB", { TimebombDSP.playing("Beat One Four Times") }, Timebomb.ix),
         ("SUPER SAMPLER", { SuperSamplerDSP() }, SuperSampler.ix),
         ("SHAPESHIFT", { ShapeshiftDSP() }, Shapeshift.ix), ("SHAPESHIFT MIX", { ShapeshiftDSP.inMode(1) }, Shapeshift.ix),
         ("DUST", { DustDSP() }, Dust.ix), ("FRACTURE", { FractureDSP() }, Fracture.ix), ("MOTION PAD", { MotionPadDSP() }, MotionPad.ix), ("PHANTOM", { PhantomDSP() }, Phantom.ix),
         ("MEMORY", { MemoryDSP() }, Memory.ix), ("AFTERLIFE", { AfterlifeDSP() }, Afterlife.ix), ("IMPACT", { ImpactDSP() }, Impact.ix), ("PULSE", { PulseDSP() }, Pulse.ix), ("RESONANCE", { ResonanceDSP() }, Resonance.ix), ("SCORCH", { ScorchDSP() }, Scorch.ix), ("HUSH", { HushDSP() }, Hush.ix), ("LOCKSTEP", { LockstepDSP() }, Lockstep.ix), ("SPECTRAL PRESS", { SpectralPressDSP() }, SpectralPress.ix), ("MIC CHECK", { MicCheckDSP() }, MicCheck.ix),
         ("LEVEL METER", { LevelMeterDSP() }, LevelMeter.ix),
         ("EXCITER", { StockExciterDSP() }, StockExciter.ix),
         ("CHORUS", { StockChorusDSP() }, StockChorus.ix),
         ("FLANGER", { StockFlangerDSP() }, StockFlanger.ix), ("PHASER", { StockPhaserDSP() }, StockPhaser.ix),
         ("ENSEMBLE", { StockEnsembleDSP() }, StockEnsemble.ix),
         ("BPM COUNTER", { StudioBPMDSP() }, StudioAnalyzers.bpmParamsIndex),
         ("CORRELATION", { StudioCorrelationDSP() }, StudioAnalyzers.correlationParamsIndex),
         ("PHASE DISTORTION", { StudioPhaseDistortionDSP() }, KitIndex(StudioPhaseDistortion.params)),
         ("LUFS METER", { LufsMeterDSP() }, LufsMeter.ix), ("SCANNER", { ScannerDSP() }, Scanner.ix),
         ("BUNKER", { BunkerDSP() }, Bunker.ix), ("BLAST RADIUS", { BlastRadiusDSP() }, BlastRadius.ix),
         ("SHRAPNEL", { ShrapnelDSP() }, Shrapnel.ix), ("DETONATOR", { DetonatorDSP() }, Detonator.ix),
         ("WIRETAP", { WiretapDSP() }, Wiretap.ix), ("SWINGSHIFT", { SwingShiftDSP() }, SwingShift.ix),
         ("OUTPOST", { OutpostDSP(io: OutboardIO()) }, Outpost.ix),
         ("OPTO", { CompOptoDSP() }, CompOpto.ix), ("FET", { CompFetDSP() }, CompFet.ix),
         ("VCA", { CompVcaDSP() }, CompVca.ix), ("RED COMP", { CompRedDSP() }, CompRed.ix),
         ("BUS COMP", { CompBusDSP() }, CompBus.ix), ("OPTICAL", { OpticalDSP() }, Optical.ix)]
    }

    /// FORMANT: independent pitch/formant movement, LINK and ROBOT, aligned dry path,
    /// SHIFT, TILT and DRIVE; every rate stays finite.
    static func vocalFormant(_ check: (Bool, String) -> Void) {
        let d = VocalFormantDSP()
        d.prepare(sampleRate: rate, maximumFrames: block)
        let lat = d.latencySamples
        check(lat == VocalFormant.latency(sampleRate: rate) && lat == 1024 + PitchLineShifter.baseDelay(rate) - 1 + Oversampler2x.latency,
              "R FORMANT: latency includes window, pitch shifter and 2x drive (\(lat) samples at 48 kHz)")
        // A 200 Hz voice with formants at 800 Hz and 1.8 kHz.
        let source: (Int) -> (Float, Float) = { i in
            let phase = 2 * Double.pi * 200 * Double(i) / rate
            var x: Double = 0
            for h in 1...40 {
                let f = Double(h * 200)
                let envelope = 0.03 + exp(-pow((f - 800) / 250, 2)) + 0.7 * exp(-pow((f - 1800) / 350, 2))
                x += sin(phase * Double(h)) * envelope
            }
            let y = Float(x * 0.12)
            return (y, y * 0.9)
        }
        let delayed: (Int) -> (Float, Float) = { $0 < lat ? (0, 0) : source($0 - lat) }
        let wire = runEffect(VocalFormantDSP(), VocalFormant.ix, seconds: 0.2, signal: source)
        check(wire.0.indices.allSatisfy { wire.0[$0] == delayed($0).0 && wire.1[$0] == delayed($0).1 },
              "R FORMANT: at rest it is a bit-exact wire, delayed by its latency")
        let dry = runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.shift": 8, "formant.mix": 0], seconds: 0.2, signal: source)
        check(dry.0.indices.allSatisfy { dry.0[$0] == delayed($0).0 }, "R FORMANT: MIX 0 is a bit-exact delayed wire")
        let raised = runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.pitch": 12], seconds: 1,
                               signal: sine(220)).0
        check(sane(raised) && abs(pitchOf(raised) - 440) < 12,
              "R FORMANT: PITCH raises the voice without requiring a formant shift")
        let robot = runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.robot": 1], seconds: 1,
                              signal: sine(223)).0
        check(sane(robot) && abs(pitchOf(robot) - 220) < 6,
              "R FORMANT: ROBOT snaps a tracked voice toward its nearest chromatic note")
        let linked = runEffect(VocalFormantDSP(), VocalFormant.ix,
                               ["formant.pitch": 7, "formant.link": 1], seconds: 0.8, signal: source).0
        let unlinked = runEffect(VocalFormantDSP(), VocalFormant.ix,
                                 ["formant.pitch": 7], seconds: 0.8, signal: source).0
        let linkDifference = zip(linked.suffix(9_600), unlinked.suffix(9_600)).reduce(0.0) { $0 + Double(abs($1.0 - $1.1)) }
        check(sane(linked) && linkDifference > 1,
              "R FORMANT: LINK moves the formant envelope with pitch; off keeps it independent")
        // Harmonic levels over the last 0.2 s (Goertzel at each harmonic of 200 Hz).
        func harmonics(_ x: [Float]) -> [Double] {
            let tail = x.suffix(9_600)
            return (1...40).map { h -> Double in
                let w = 2 * Double.pi * Double(h * 200) / rate
                var re = 0.0, im = 0.0, t = 0.0
                for v in tail { re += Double(v) * cos(w * t); im -= Double(v) * sin(w * t); t += 1 }
                return sqrt(re * re + im * im)
            }
        }
        func centroid(_ a: [Double]) -> Double {
            let sum = a.reduce(0, +)
            return sum > 0 ? a.enumerated().reduce(0) { $0 + Double($1.offset + 1) * 200 * $1.element } / sum : 0
        }
        func strongest(_ a: [Double], below hz: Double) -> Double {
            var best = 0, level = -1.0
            for (k, v) in a.enumerated() where Double(k + 1) * 200 < hz && v > level { best = k; level = v }
            return Double(best + 1) * 200
        }
        let base = harmonics(runEffect(VocalFormantDSP(), VocalFormant.ix, seconds: 0.8, signal: source).0)
        let c0 = centroid(base), f1 = strongest(base, below: 1300)
        for shift in [-12.0, -6, 6, 12] {
            let out = runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.shift": shift], seconds: 0.8, signal: source).0
            let h = harmonics(out)
            let c = centroid(h), peak = strongest(h, below: shift > 0 ? 2400 : 1300)
            let want = f1 * pow(2, shift / 12)
            check(sane(out) && rms(out.suffix(9_600)) > 0.01 && (shift > 0 ? c > c0 * 1.12 : c < c0 * 0.88),
                  "R FORMANT: SHIFT \(shift) moves the voice's centre (\(Int(c0)) → \(Int(c)) Hz)")
            check(abs(log2(peak / want)) < 0.3, "R FORMANT: SHIFT \(shift) moves the first formant (\(Int(f1)) → \(Int(peak)) Hz, wanted \(Int(want)))")
            // The pitch stays: the output repeats every 200 Hz period, as the input did.
            let period = Int(rate / 200)
            var cross = 0.0, a = 0.0, b = 0.0
            for i in (out.count - 9_600)..<(out.count - period) {
                let x = Double(out[i]), y = Double(out[i + period])
                cross += x * y; a += x * x; b += y * y
            }
            check(cross / max(1e-12, sqrt(a * b)) > 0.9, "R FORMANT: SHIFT \(shift) keeps the pitch")
        }
        let bright = harmonics(runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.tilt": 100], seconds: 0.8, signal: source).0)
        let dark = harmonics(runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.tilt": -100], seconds: 0.8, signal: source).0)
        check(centroid(bright) > c0 * 1.1 && centroid(dark) < c0 * 0.9,
              "R FORMANT: TILT brightens and darkens (\(Int(centroid(dark))) · \(Int(c0)) · \(Int(centroid(bright))) Hz)")
        let driven = runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.drive": 100], seconds: 0.4, signal: source).0
        let diff = driven.indices.dropFirst(lat).reduce(Float(0)) { $0 + abs(driven[$1] - delayed($1).0) }
        check(sane(driven, limit: 1.5) && diff > 1, "R FORMANT: DRIVE saturates and stays bounded")
        // A move while it plays: no jump bigger than the signal's own steps.
        let moved = runEffect(VocalFormantDSP(), VocalFormant.ix, seconds: 0.8, change: (0.3, ["formant.shift": 9, "formant.tilt": -60]), signal: source).0
        let step = zip(moved.dropFirst(), moved).map { abs($0 - $1) }.max() ?? 9
        let ownStep = (1..<9_600).map { abs(source($0).0 - source($0 - 1).0) }.max() ?? 0
        check(sane(moved) && step < ownStep * 2.5, "R FORMANT: turning it on mid-play has no click (step \(step), signal \(ownStep))")
        for sr in [44_100.0, 96_000.0, 192_000.0] {
            let active = runEffect(VocalFormantDSP(), VocalFormant.ix, ["formant.shift": 12, "formant.tilt": 100, "formant.drive": 50],
                                   seconds: 0.3, sampleRate: sr) { i in
                let x = Float(sin(2 * Double.pi * 220 * Double(i) / sr)) * 0.2
                return (x, x)
            }.0
            check(sane(active) && rms(active.suffix(2_000)) > 0.005, "R FORMANT: sound out at \(Int(sr)) Hz")
        }
    }

    /// DEFUSE: DEPTH 0 is a wire delayed by its latency; a ring in noise is cut by DEPTH while the
    /// noise around it stays; DELTA plus the normal output is the input. The full audit (every
    /// knob across its range, every CHANNELS mode and rate) is tools/defuse/check.sh.
    static func defuse(_ check: (Bool, String) -> Void) {
        var seed = UInt32(5)
        var noise = [Float](repeating: 0, count: Int(rate * 1.2))
        for i in noise.indices { seed = seed &* 1_664_525 &+ 1_013_904_223; noise[i] = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.05 }
        let ring: (Int) -> (Float, Float) = { i in
            let s = noise[min(i, noise.count - 1)] + 0.3 * Float(sin(2 * Double.pi * 3000 * Double(i) / rate))
            return (s, s)
        }
        let lat = DefuseDSP().latencySamples
        let (wire, _) = runEffect(DefuseDSP(), Defuse.ix, ["defuse.depth": 0], seconds: 1.2, signal: ring)
        var worst: Float = 0
        for i in lat + 2000..<wire.count { worst = max(worst, abs(wire[i] - ring(i - lat).0)) }
        check(worst < 1e-4, "R KIT: DEFUSE DEPTH 0 is a wire delayed \(lat) samples (error \(worst))")
        /// The level of `hz` over the last half second (dB).
        func level(_ x: [Float], _ hz: Double) -> Double {
            let n = Int(rate / 2), start = x.count - n
            var re = 0.0, im = 0.0
            for j in 0..<n {
                let ph = 2 * Double.pi * hz * Double(start + j) / rate
                re += Double(x[start + j]) * cos(ph); im += Double(x[start + j]) * sin(ph)
            }
            return 20 * log10(max(2 * (re * re + im * im).squareRoot() / Double(n), 1e-12))
        }
        let (cut, _) = runEffect(DefuseDSP(), Defuse.ix, ["defuse.depth": 9], seconds: 1.2, signal: ring)
        let ringCut = level(wire, 3000) - level(cut, 3000)
        check(ringCut > 8 && ringCut < 9.5, "R KIT: DEFUSE cuts a ring by DEPTH (9 dB: \(ringCut))")
        let (delta, _) = runEffect(DefuseDSP(), Defuse.ix, ["defuse.depth": 9, "defuse.delta": 1], seconds: 1.2, signal: ring)
        worst = 0
        for i in lat + 2000..<cut.count { worst = max(worst, abs(cut[i] + delta[i] - wire[i])) }
        check(worst < 1e-4, "R KIT: DEFUSE DELTA + output = the input (error \(worst))")
    }

    /// TIMEBOMB: flat lines pass the input bit for bit; a beat repeated four times plays the
    /// bar's first beat four times (at 120 BPM, song stopped: the pattern runs on its own from
    /// beat 0). The full audit (timing, clicks, every shape and knob, CPU) is tools/timebomb/check.sh.
    static func timebomb(_ check: (Bool, String) -> Void) {
        let ramp: (Int) -> (Float, Float) = { i in let s = Float(i % 48_000) / 48_000 - 0.5; return (s, -s) }
        let (wire, wireR) = runEffect(TimebombDSP(), Timebomb.ix, seconds: 2.2, signal: ramp)
        var worst: Float = 0
        for i in wire.indices { worst = max(worst, abs(wire[i] - ramp(i).0), abs(wireR[i] - ramp(i).1)) }
        check(worst == 0, "R KIT: TIMEBOMB flat passes the input bit for bit (error \(worst))")
        let beat = Int(rate / 2)
        let (rep, _) = runEffect(TimebombDSP.playing("Beat One Four Times"), Timebomb.ix, seconds: 3.6, signal: ramp)
        // Bar 2, beat 3 plays bar 2, beat 1 (measured away from the crossfades).
        let bar2 = 4 * beat
        var off: Float = 0
        for j in 2000..<(beat - 2000) { off = max(off, abs(rep[bar2 + 2 * beat + j] - ramp(bar2 + j).0)) }
        check(off < 1e-3, "R KIT: TIMEBOMB Beat One Four Times plays beat 1 again on beat 3 (error \(off))")
    }

    /// The pitch of the last half second of a signal (the shared tracker), in Hz (0 = none).
    static func pitchOf(_ x: [Float], sampleRate: Double = rate) -> Float {
        var t = PitchTracker()
        t.prepare(sampleRate: sampleRate)
        var sum: Float = 0, n: Float = 0
        let start = max(0, x.count - Int(sampleRate / 2))
        for i in start..<x.count {
            t.push(x[i])
            if (i - start) % 512 == 511 && t.hz > 0 && t.confidence > 0.5 { sum += t.hz; n += 1 }
        }
        return n > 0 ? sum / n : 0
    }

    static func cents(_ hz: Float, _ ref: Float) -> Float { hz > 0 && ref > 0 ? 1200 * log2f(hz / ref) : 9999 }

    /// PITCHLINE: low latency, pulls a sharp voice to the note, leaves bypassed notes and
    /// far-off bends (FLEX TUNE) alone, transposes, KEEP VIBRATO lets a wobble ride around the
    /// corrected note, MIX 0 is a delayed wire, every VOICE range tracks its own singer.
    static func pitchLine(_ check: (Bool, String) -> Void) {
        let ix = PitchLine.ix
        let chromatic = Double(MusicScale.all.firstIndex { $0.id == "chromatic" } ?? 12)
        let base: [String: Double] = ["pitchline.scale": chromatic, "pitchline.speed": 0, "pitchline.songkey": 0]
        func run(_ set: [String: Double], _ hz: Double, seconds: Double = 1.5) -> [Float] {
            var all = base
            for (k, v) in set { all[k] = v }
            return runEffect(PitchLineDSP(), ix, all, seconds: seconds, signal: sine(hz, 0.4)).0
        }
        let dsp = PitchLineDSP()
        dsp.prepare(sampleRate: rate, maximumFrames: block)
        let lat = dsp.latencySamples
        check(lat > 0 && Double(lat) / rate < 0.001, "R KIT: PITCHLINE runs under 1 ms behind (\(lat) samples)")
        // MIX 0: the input, delayed by exactly the reported latency.
        let (wire, _) = runEffect(PitchLineDSP(), ix, ["pitchline.mix": 0], seconds: 0.1) { i in i == 100 ? (1, 1) : (0, 0) }
        check(abs(wire[100 + lat] - 1) < 1e-4 && abs(wire[99 + lat]) < 1e-4, "R KIT: PITCHLINE MIX 0 is the input delayed by its latency")
        // 445 Hz is 19.6 cents sharp of A4: corrected to 440.
        let fixed = pitchOf(run([:], 445))
        check(abs(cents(fixed, 440)) < 4, "R KIT: PITCHLINE pulls a sharp A to 440 Hz (\(fixed) Hz)")
        let none = pitchOf(run(["pitchline.amount": 0], 445))
        check(abs(cents(none, 445)) < 4, "R KIT: PITCHLINE AMOUNT 0 leaves the voice as sung (\(none) Hz)")
        let bypassed = pitchOf(run(["pitchline.bypass9": 1], 445))
        check(abs(cents(bypassed, 445)) < 4, "R KIT: PITCHLINE a bypassed note is left as sung (\(bypassed) Hz)")
        // FLEX TUNE never stops the correction: a held voice 20 cents off still lands at 100 %.
        let flexed = pitchOf(run(["pitchline.flex": 100], 445))
        check(abs(cents(flexed, 440)) < 3, "R KIT: PITCHLINE FLEX TUNE still lands a held note 20 cents off (\(flexed) Hz)")
        let nearFlex = pitchOf(run(["pitchline.flex": 100], 441))
        check(abs(cents(nearFlex, 440)) < 3, "R KIT: PITCHLINE FLEX TUNE still corrects a voice close to the note (\(nearFlex) Hz)")
        let up = pitchOf(run(["pitchline.transpose": 12], 440))
        check(abs(cents(up, 880)) < 6, "R KIT: PITCHLINE TRANSPOSE +12 is an octave up (\(up) Hz)")
        let detuned = pitchOf(run(["pitchline.detune": 20], 440))
        check(abs(cents(detuned, 445.1)) < 5, "R KIT: PITCHLINE DETUNE +20 cents moves the note grid (\(detuned) Hz)")
        // Key: C major pulls a G#4 (415.3 Hz) to G or A.
        let keyed = pitchOf(run(["pitchline.scale": 0, "pitchline.root": 0], 415.3))
        check(abs(cents(keyed, 392)) < 6 || abs(cents(keyed, 440)) < 6, "R KIT: PITCHLINE C major moves G# into the key (\(keyed) Hz)")
        // Each voice range finds its own singer.
        for (v, hz) in [(0, 660.0), (0, 196.0), (1, 330.0), (1, 110.0), (2, 165.0), (2, 65.4), (3, 82.4), (3, 880.0)] {
            let got = pitchOf(run(["pitchline.range": Double(v), "pitchline.amount": 0], hz))
            check(abs(cents(got, Float(hz))) < 5, "R KIT: PITCHLINE \(PitchLine.voices[v]) tracks \(hz) Hz (\(got) Hz)")
        }
        // KEEP VIBRATO: a 6 Hz, ±40 cent vibrato around a sharp A keeps its depth, centred on 440.
        let vib: (Int) -> (Float, Float) = { i in
            let t = Double(i) / rate
            // f(t) = 445 · (1 + a·sin 2π6t), a = ln 2 · 40 / 1200; its phase in closed form.
            let a = log(2.0) * 40 / 1200
            let phase = 2 * Double.pi * 445 * t - 2 * Double.pi * 445 * a / (2 * Double.pi * 6) * cos(2 * Double.pi * 6 * t)
            let s = Float(0.4 * sin(phase))
            return (s, s)
        }
        var keep = base
        keep["pitchline.vibrato"] = 100
        keep["pitchline.speed"] = 30
        let (kept, _) = runEffect(PitchLineDSP(), ix, keep, seconds: 2, signal: vib)
        let sung = depth((0..<Int(2 * rate)).map { vib($0).0 })
        let centre = pitchOf(kept)
        check(abs(depth(kept) - sung) < sung * 0.25 && abs(cents(centre, 440)) < 8,
              "R KIT: PITCHLINE KEEP VIBRATO keeps the wobble (\(depth(kept)) of \(sung) cents) around the note (\(centre) Hz)")
        // HUMANIZE and every knob at once: sound stays sane.
        var wild = base
        wild["pitchline.humanize"] = 100; wild["pitchline.flex"] = 50; wild["pitchline.vibrato"] = 50; wild["pitchline.transpose"] = -7
        let (w, _) = runEffect(PitchLineDSP(), ix, wild, seconds: 1, signal: vib)
        check(sane(w, limit: 2), "R KIT: PITCHLINE HUMANIZE with every knob moved stays in bounds (peak \(w.map(abs).max() ?? 0))")
        let history = PitchLineDSP()
        _ = runEffect(history, ix, base, seconds: 0.5, signal: sine(445, 0.4))
        let records = history.history.read(20)
        check(history.history.written > 50 && records.last.map { $0.sung > 69 && $0.sung < 70 && $0.target == 69 } == true,
              "R KIT: PITCHLINE's screen gets the sung pitch and its note (\(records.last.map { "\($0.sung) → \($0.target)" } ?? "none"))")
        pitchLineModes(check)
        pitchLineStyles(check)
        pitchLineDecisions(check)
    }

    /// The correction's decisions: the tracker hears a new note on the newest samples (quickly,
    /// sooner for a narrow voice range), the scale note is the nearest to the pitch itself, a
    /// voice on the edge between notes does not flip, HUMANIZE relaxes held notes on hard tune,
    /// and FLEX TUNE is heard across the whole knob.
    static func pitchLineDecisions(_ check: (Bool, String) -> Void) {
        for (name, low, high, limit) in [("INSTRUMENT", Float(40), Float(1200), 32.0), ("ALTO", 150, 900, 16)] {
            var t = PitchLineTracker()
            t.prepare(sampleRate: rate)
            t.setRange(low: low, high: high)
            var phase = 0.0, heard = -1
            let step = Int(0.5 * rate)
            for i in 0..<Int(rate) {
                phase += 2 * Double.pi * (i < step ? 440 : 493.88) / rate
                t.push(Float(0.4 * sin(phase)))
                if i >= step, heard < 0, t.hz > 0, abs(cents(t.hz, 493.88)) < 15 { heard = i - step }
            }
            let ms = Double(heard) / rate * 1000
            check(heard >= 0 && ms < limit, "R KIT: PITCHLINE's tracker (\(name)) hears a new note in \(String(format: "%.1f", ms)) ms (under \(Int(limit)))")
        }
        let cMajor: UInt16 = 0b1010_1011_0101
        check(PitchLineCorrector.nearest(61.4, mask: cMajor) == 62 && PitchLineCorrector.nearest(60.9, mask: cMajor) == 60
              && PitchLineCorrector.nearest(64.6, mask: cMajor) == 65 && PitchLineCorrector.nearest(69.2, mask: 0xFFF) == 69,
              "R KIT: PITCHLINE pulls to the scale note nearest the sung pitch (61.4 in C major → D, not C)")
        // A voice wavering on the edge between A and B♭ (±8 cents round 69.5) stays on one note.
        var c = PitchLineCorrector()
        c.prepare(sampleRate: rate)
        c.setSpeed(milliseconds: 0)
        var p2 = 0.0, targets = Set<Int>()
        for i in 0..<Int(rate) {
            let midi = 69.5 + 0.08 * sin(2 * Double.pi * 5 * Double(i) / rate)
            p2 += 2 * Double.pi * 440 * pow(2, (midi - 69) / 12) / rate
            if c.push(Float(0.4 * sin(p2))), i > Int(0.3 * rate), c.target >= 0 { targets.insert(c.target) }
        }
        check(targets.count == 1, "R KIT: PITCHLINE a voice on the edge between two notes stays on one (\(targets.sorted()))")
        // HUMANIZE on hard tune: a held note with vibrato keeps more of it.
        let ix = PitchLine.ix
        let chromatic = Double(MusicScale.all.firstIndex { $0.id == "chromatic" } ?? 12)
        let wobble: (Int) -> (Float, Float) = { i in
            let t = Double(i) / rate
            let a = log(2.0) * 30 / 1200
            let ph = 2 * Double.pi * 442 * t - 2 * Double.pi * 442 * a / (2 * Double.pi * 5.5) * cos(2 * Double.pi * 5.5 * t)
            let s = Float(0.4 * sin(ph))
            return (s, s)
        }
        func spread(_ set: [String: Double]) -> Float {
            var all: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.speed": 0, "pitchline.range": 1]
            for (k, v) in set { all[k] = v }
            return depth(runEffect(PitchLineDSP(), ix, all, seconds: 2, signal: wobble).0)
        }
        let hard = spread([:]), human = spread(["pitchline.humanize": 100])
        check(human > hard * 2, "R KIT: PITCHLINE HUMANIZE lets a held note breathe on hard tune (\(human) vs \(hard) cents)")
        // FLEX TUNE: a held voice 30 cents off lands at every setting; the wide wobble is left as sung.
        func sharpBy30(_ flex: Double) -> Float {
            let all: [String: Double] = ["pitchline.scale": chromatic, "pitchline.songkey": 0, "pitchline.speed": 0, "pitchline.flex": flex]
            return cents(pitchOf(runEffect(PitchLineDSP(), ix, all, seconds: 1.5, signal: sine(447.7, 0.4)).0), 440)
        }
        let f25 = sharpBy30(25), f50 = sharpBy30(50)
        // VOICE starts on INSTRUMENT (wide range); LEARN listens to three seconds and picks the range.
        check(PitchLine.ix.defaults[PitchLine.voice] == 3, "R KIT: PITCHLINE's VOICE starts on INSTRUMENT")
        let meters = UnsafeMutablePointer<Float>.allocate(capacity: KitMailbox.meterCount)
        defer { meters.deallocate() }
        for (hz, want) in [(659.3, 0), (220.0, 1), (98.0, 2)] {
            let dsp = PitchLineDSP()
            _ = runEffect(dsp, ix, ["pitchline.learn": 1, "pitchline.songkey": 0], seconds: 4, signal: sine(hz, 0.4))
            dsp.meter(meters)
            check(Int(meters[PitchLine.Meter.learned]) == want,
                  "R KIT: PITCHLINE LEARN hears \(hz) Hz and picks \(PitchLine.voices[want]) (picked \(meters[PitchLine.Meter.learned]))")
        }
        var old: [String: Double] = ["pitchline.voice": 4]
        PitchLine.migrate(&old)
        check(old["pitchline.range"] == 2, "R KIT: PITCHLINE songs saved with BASS open on LOW MALE")
        check(abs(f25) < 3 && abs(f50) < 3, "R KIT: PITCHLINE FLEX TUNE lands a held note (30 cents sharp: \(f25) at 25 %, \(f50) at 50 %)")
        let flexWide = spread(["pitchline.flex": 100])
        check(flexWide > hard * 2, "R KIT: PITCHLINE FLEX TUNE leaves a wide move as sung (\(flexWide) vs \(hard) cents)")
    }

    /// A sung vowel at `f0`: harmonics up to 8 kHz shaped by two formants (`formants` Hz).
    static func vowel(_ f0: Double, formants: (Double, Double) = (800, 1200), amp: Float = 0.3) -> (Int) -> (Float, Float) {
        let count = Int(8000 / f0)
        let gains: [Double] = (1...count).map { k in
            let f = Double(k) * f0
            return 1 / (1 + pow((f - formants.0) / 150, 2)) + 0.5 / (1 + pow((f - formants.1) / 200, 2)) + 0.02
        }
        let norm = Float(1 / gains.reduce(0, +))
        return { i in
            let t = 2 * Double.pi * f0 * Double(i) / rate
            var s = 0.0
            for k in 0..<count { s += gains[k] * sin(Double(k + 1) * t) }
            let x = Float(s) * norm * amp * 4
            return (x, x)
        }
    }

    /// Where a signal's sound sits: the power-weighted mean frequency of its last half second
    /// (every 2 Hz bin up to 8 kHz, so no harmonic falls between bins), and the share above 3 kHz.
    static func spectrum(_ x: [Float]) -> (centroid: Double, top: Double) {
        let n = Int(rate / 2), start = max(0, x.count - n)
        let windowed: [Double] = (start..<x.count).map { i in
            Double(x[i]) * (0.5 - 0.5 * cos(2 * Double.pi * Double(i - start) / Double(n)))
        }
        var weighted = 0.0, total = 0.0, high = 0.0
        for f in stride(from: 2.0, through: 8000, by: rate / Double(n)) {
            // Goertzel: one bin's power.
            let c = 2 * cos(2 * Double.pi * f / rate)
            var s1 = 0.0, s2 = 0.0
            for v in windowed { let s0 = v + c * s1 - s2; s2 = s1; s1 = s0 }
            let p = s1 * s1 + s2 * s2 - c * s1 * s2
            weighted += f * p; total += p
            if f >= 3000 { high += p }
        }
        return (total > 0 ? weighted / total : 0, total > 0 ? high / total : 0)
    }

    /// PITCHLINE's STYLE and FORMANT: FORMANT on keeps a vowel's colour through a correction,
    /// FORMANT SHIFT moves the colour without moving the note, CLASSIC is LIVE in every MODE,
    /// ignores FLEX TUNE and is brighter.
    static func pitchLineStyles(_ check: (Bool, String) -> Void) {
        let ix = PitchLine.ix
        let chromatic = Double(MusicScale.all.firstIndex { $0.id == "chromatic" } ?? 12)
        let base: [String: Double] = ["pitchline.scale": chromatic, "pitchline.speed": 0, "pitchline.songkey": 0]
        func run(_ dsp: PitchLineDSP, _ set: [String: Double], _ signal: @escaping (Int) -> (Float, Float)) -> [Float] {
            var all = base
            for (k, v) in set { all[k] = v }
            return runEffect(dsp, ix, all, seconds: 1.5, signal: signal).0
        }
        // 225 Hz is 39 cents sharp of A3: pulled to 220 with and without FORMANT.
        let sung = vowel(225)
        let dry = spectrum(run(PitchLineDSP(), ["pitchline.mix": 0], sung)).centroid
        for on in [0.0, 1.0] {
            let o = run(PitchLineDSP(), ["pitchline.formanton": on], sung)
            let hz = pitchOf(o)
            check(abs(cents(hz, 220)) < 6 && sane(o, limit: 2),
                  "R KIT: PITCHLINE FORMANT \(on > 0 ? "on" : "off") pulls a sharp vowel to 220 Hz (\(hz) Hz, peak \(o.map(abs).max() ?? 0))")
        }
        // A fifth up and down, every MODE: FORMANT on keeps the vowel's colour (and its
        // loudness) far closer to the singer's than off.
        let level = rms(run(PitchLineDSP(), ["pitchline.mix": 0], sung)[36_000...])
        for mode in 0..<PitchLine.modes.count {
            for fifth in [7.0, -7.0] {
                let o = run(PitchLineDSP.inMode(mode), ["pitchline.transpose": fifth, "pitchline.amount": 0], sung)
                let kept = spectrum(o).centroid, loud = rms(o[36_000...]) / level
                let moved = spectrum(run(PitchLineDSP.inMode(mode), ["pitchline.transpose": fifth, "pitchline.amount": 0, "pitchline.formanton": 0], sung)).centroid
                check(abs(kept - dry) < abs(moved - dry) * 0.6 && loud > 0.7 && loud < 1.4 && sane(o, limit: 2),
                      "R KIT: PITCHLINE \(PitchLine.modes[mode]) FORMANT keeps the timbre \(fifth > 0 ? "a fifth up" : "a fifth down") (sung \(Int(dry)) Hz, kept \(Int(kept)) Hz, without \(Int(moved)) Hz, level \(loud))")
            }
        }
        // FORMANT SHIFT: ±12 moves the colour, the note stays.
        for (shift, up) in [(12.0, true), (-12.0, false)] {
            let o = run(PitchLineDSP(), ["pitchline.formant": shift, "pitchline.amount": 0], sung)
            let c = spectrum(o).centroid, hz = pitchOf(o)
            check((up ? c > dry * 1.25 : c < dry * 0.8) && abs(cents(hz, 225)) < 6 && sane(o, limit: 2),
                  "R KIT: PITCHLINE FORMANT SHIFT \(Int(shift)) moves the colour (\(Int(dry)) → \(Int(c)) Hz) and keeps the note (\(hz) Hz)")
        }
        // CLASSIC: LIVE latency whatever MODE says, no FLEX TUNE, brighter, still in tune.
        for mode in 0..<PitchLine.modes.count {
            let d = PitchLineDSP.inMode(mode, classic: true)
            d.prepare(sampleRate: rate, maximumFrames: block)
            check(d.latencySamples == PitchLine.latency(mode: 0, sampleRate: rate),
                  "R KIT: PITCHLINE CLASSIC with MODE \(PitchLine.modes[mode]) runs LIVE (\(d.latencySamples) samples)")
        }
        let flexed = pitchOf(run(PitchLineDSP.inMode(0, classic: true), ["pitchline.flex": 100], sine(445, 0.4)))
        check(abs(cents(flexed, 440)) < 4, "R KIT: PITCHLINE CLASSIC hard-tunes past FLEX TUNE (\(flexed) Hz)")
        let modern = spectrum(run(PitchLineDSP(), ["pitchline.formanton": 0], sung)).top
        let classic = spectrum(run(PitchLineDSP.inMode(0, classic: true), [:], sung)).top
        check(classic > modern * 1.15, "R KIT: PITCHLINE CLASSIC is brighter (top share \(classic) vs \(modern))")
    }

    /// PITCHLINE's MODEs at every sample rate from 44.1 to 192 kHz: the delay each reports is the
    /// delay its sound really has (an impulse through the shifter), LIVE stays under 1 ms, each
    /// mode corrects a sharp A, and the tracker hears a bass voice at 192 kHz.
    static func pitchLineModes(_ check: (Bool, String) -> Void) {
        let ix = PitchLine.ix
        let chromatic = Double(MusicScale.all.firstIndex { $0.id == "chromatic" } ?? 12)
        let base: [String: Double] = ["pitchline.scale": chromatic, "pitchline.speed": 0, "pitchline.songkey": 0]
        for sr in [44_100.0, 48_000, 88_200, 96_000, 176_400, 192_000] {
            for mode in 0..<PitchLine.modes.count {
                let dsp = PitchLineDSP.inMode(mode)
                dsp.prepare(sampleRate: sr, maximumFrames: block)
                let lat = dsp.latencySamples
                let at = 2000
                var set = base
                set["pitchline.amount"] = 0
                // FORMANT levels the voice to the singer's loudness: an impulse is no voice
                // (the timbre tests below cover FORMANT in every mode).
                set["pitchline.formanton"] = 0
                let (o, _) = runEffect(dsp, ix, set, seconds: Double(at + lat + 200) / sr, sampleRate: sr) { i in i == at ? (1, 1) : (0, 0) }
                let peak = o.indices.max { abs(o[$0]) < abs(o[$1]) } ?? 0
                let ms = Double(lat) / sr * 1000
                let measured = peak - at
                // The shifted sound lands on the reported delay: one impulse of full height.
                check(measured == lat && abs(o[peak] - 1) < 0.02,
                      "R KIT: PITCHLINE \(PitchLine.modes[mode]) at \(sr / 1000) kHz: reports \(lat) samples (\(String(format: "%.2f", ms)) ms), sound arrives \(measured) later, height \(o[peak])")
                if mode == 0 { check(ms < 1, "R KIT: PITCHLINE LIVE stays under 1 ms at \(sr / 1000) kHz (\(String(format: "%.3f", ms)) ms)") }
            }
        }
        for mode in 0..<PitchLine.modes.count {
            let (o, _) = runEffect(PitchLineDSP.inMode(mode), ix, base, seconds: 1.5, signal: sine(445, 0.4))
            let hz = pitchOf(o)
            check(abs(cents(hz, 440)) < 4, "R KIT: PITCHLINE \(PitchLine.modes[mode]) pulls a sharp A to 440 Hz (\(hz) Hz)")
        }
        let hi = 192_000.0
        let tone: (Double) -> (Int) -> (Float, Float) = { hz in { i in let s = Float(0.4 * sin(2 * Double.pi * hz * Double(i) / hi)); return (s, s) } }
        let (fixed, _) = runEffect(PitchLineDSP.inMode(0), ix, base, seconds: 1.5, sampleRate: hi, signal: tone(445))
        let f = pitchOf(fixed, sampleRate: hi)
        check(abs(cents(f, 440)) < 4, "R KIT: PITCHLINE LIVE at 192 kHz pulls a sharp A to 440 Hz (\(f) Hz)")
        var bass = base
        bass["pitchline.range"] = 2; bass["pitchline.amount"] = 0
        let (low, _) = runEffect(PitchLineDSP.inMode(0), ix, bass, seconds: 1.5, sampleRate: hi, signal: tone(82.4))
        let b = pitchOf(low, sampleRate: hi)
        check(abs(cents(b, 82.4)) < 5, "R KIT: PITCHLINE BASS at 192 kHz hears an 82 Hz voice (\(b) Hz)")
    }

    /// The spread of pitch (cents, 10th to 90th percentile) across a signal's last second.
    static func depth(_ x: [Float]) -> Float {
        var t = PitchTracker()
        t.prepare(sampleRate: rate)
        var cents: [Float] = []
        let start = max(0, x.count - Int(rate))
        for i in start..<x.count {
            t.push(x[i])
            if (i - start) % 256 == 255 && t.hz > 0 && t.confidence > 0.5 { cents.append(1200 * log2f(t.hz / 440)) }
        }
        guard cents.count > 10 else { return 0 }
        cents.sort()
        return cents[cents.count * 9 / 10] - cents[cents.count / 10]
    }

    /// Every kit instrument: name, factory, parameters, whether it plays a steady pitch.
    static var allInstruments: [(String, () -> KitSynthDSP, KitIndex, Int?)] { KitInstrumentList.all }
}

// MARK: - LUFS METER, SCANNER, BUNKER, BLAST RADIUS, SHRAPNEL, DETONATOR (2026-11-18)

extension KitSelfTest {
    /// The level of one frequency in a stretch of output (Goertzel, as a sine's amplitude).
    static func toneLevel(_ x: ArraySlice<Float>, hz: Double) -> Double {
        let w = 2 * Double.pi * hz / rate, c = 2 * cos(w)
        var s1 = 0.0, s2 = 0.0
        for v in x { let s0 = Double(v) + c * s1 - s2; s2 = s1; s1 = s0 }
        let power = s1 * s1 + s2 * s2 - c * s1 * s2
        return 2 * sqrt(max(power, 0)) / Double(x.count)
    }

    static func newEffects(_ check: (Bool, String) -> Void) {
        // LUFS METER: a −20 dBFS 1 kHz sine on both sides reads −20 LUFS everywhere and passes untouched.
        do {
            let dsp = LufsMeterDSP()
            let amp = Float(pow(10, -20.0 / 20))
            let (o, _) = runEffect(dsp, LufsMeter.ix, seconds: 6, signal: sine(1000, amp))
            let l = dsp.loudness
            check(abs(l.integrated + 20) < 0.15 && abs(l.momentary + 20) < 0.15 && abs(l.shortTerm + 20) < 0.15,
                  "R KIT: LUFS METER −20 dBFS 1 kHz stereo sine = −20 LUFS (I \(l.integrated), M \(l.momentary), S \(l.shortTerm))")
            let tp = 20 * log10f(max(l.peakL, l.peakR))
            check(abs(tp + 20) < 0.3, "R KIT: LUFS METER true peak of a −20 dBFS sine (\(tp) dBTP)")
            check(l.range < 0.5, "R KIT: LUFS METER a steady tone has no loudness range (\(l.range) LU)")
            let input = (0..<o.count).map { sine(1000, amp)($0).0 }
            check(zip(o, input).allSatisfy { abs($0 - $1) < 1e-7 }, "R KIT: LUFS METER passes the sound untouched")
            // Ten seconds at −20 then ten at −30: a loudness range near 10 LU; RESET starts again.
            let two = LufsMeterDSP()
            _ = runEffect(two, LufsMeter.ix, seconds: 20) { i in
                let a: Float = i < Int(rate * 10) ? amp : amp / 3.1623
                let s = a * Float(sin(2 * Double.pi * 1000 * Double(i) / rate)); return (s, s)
            }
            check(abs(two.loudness.range - 10) < 1.2, "R KIT: LUFS METER range of −20 then −30 LUFS ≈ 10 LU (\(two.loudness.range))")
            check(two.loudness.integrated > -24 && two.loudness.integrated < -21,
                  "R KIT: LUFS METER integrated of −20 / −30 halves (gated) (\(two.loudness.integrated))")
            two.take(LufsMeter.Reset())
            check(two.loudness.integrated == LufsMeter.silent && two.loudness.peakL == 0, "R KIT: LUFS METER RESET clears every reading")
            let paused = LufsMeterDSP()
            _ = runEffect(paused, LufsMeter.ix, ["lufs.pause": 1], seconds: 2, signal: sine(1000, amp))
            check(paused.loudness.integrated == LufsMeter.silent, "R KIT: LUFS METER PAUSE adds nothing")
        }
        // SCANNER: V3 moves a sine (pitch wobble) at about the same level; C mode with CHORUS MIX 0 is the dry.
        do {
            let input = (0..<Int(rate)).map { sine(1000)($0).0 }
            let (v3, _) = runEffect(ScannerDSP(), Scanner.ix, ["scanner.mode": 2, "scanner.tone": 12000], seconds: 1, signal: sine(1000))
            let inRMS = rms(input[4800...]), outRMS = rms(v3[4800...])
            let diff = rms(ArraySlice(zip(v3, input).map { $0 - $1 }[4800...]))
            check(abs(20 * log10f(outRMS / inRMS)) < 1.5 && diff > 0.03,
                  "R KIT: SCANNER V3 keeps the level (\(20 * log10f(outRMS / inRMS)) dB) and moves the sound (\(diff))")
            let (v1, _) = runEffect(ScannerDSP(), Scanner.ix, ["scanner.mode": 0, "scanner.tone": 12000], seconds: 1, signal: sine(1000))
            let diff1 = rms(ArraySlice(zip(v1, input).map { $0 - $1 }[4800...]))
            check(diff1 < diff, "R KIT: SCANNER V1 moves it less than V3 (\(diff1) < \(diff))")
            let (dry, _) = runEffect(ScannerDSP(), Scanner.ix, ["scanner.mode": 5, "scanner.chorus": 0], seconds: 0.5, signal: sine(1000))
            check(zip(dry, input).allSatisfy { abs($0 - $1) < 1e-5 }, "R KIT: SCANNER C3 with CHORUS MIX 0 is the dry")
            let (st, sr) = runEffect(ScannerDSP(), Scanner.ix, ["scanner.phase": 180], seconds: 0.5, signal: sine(1000))
            check(rms(ArraySlice(zip(st, sr).map { $0 - $1 }[4800...])) > 0.01, "R KIT: SCANNER STEREO PHASE sets the sides apart")
        }
        // BUNKER: a 110 Hz bass gets 55 Hz under it (27.5 Hz at −2 OCT); silence stays silent.
        do {
            let bass: (Int) -> (Float, Float) = { i in
                let s = 0.4 * Float(sin(2 * Double.pi * 110 * Double(i) / rate)) + 0.1 * Float(sin(2 * Double.pi * 220 * Double(i) / rate))
                return (s, s)
            }
            let dsp = BunkerDSP()
            let (o, _) = runEffect(dsp, Bunker.ix, ["bunker.dry": 0, "bunker.shape": 0], seconds: 2, signal: bass)
            let sub = toneLevel(o[48_000...], hz: 55), off = toneLevel(o[48_000...], hz: 70)
            let meters = UnsafeMutablePointer<Float>.allocate(capacity: 64)
            defer { meters.deallocate() }
            dsp.meter(meters)
            check(sub > 0.2 && sub > off * 10, "R KIT: BUNKER plays 55 Hz under a 110 Hz bass (\(sub), 70 Hz \(off))")
            check(abs(meters[Bunker.Meter.hz] - 55) < 1.5, "R KIT: BUNKER tracks the octave below (\(meters[Bunker.Meter.hz]) Hz)")
            let (two, _) = runEffect(BunkerDSP(), Bunker.ix, ["bunker.dry": 0, "bunker.octave": 1, "bunker.shape": 0], seconds: 2, signal: bass)
            check(toneLevel(two[48_000...], hz: 27.5) > 0.15, "R KIT: BUNKER −2 OCT plays 27.5 Hz (\(toneLevel(two[48_000...], hz: 27.5)))")
            let (quiet, _) = runEffect(BunkerDSP(), Bunker.ix, seconds: 1) { _ in (0, 0) }
            check(quiet.allSatisfy { $0 == 0 }, "R KIT: BUNKER adds nothing to silence")
            let (dryOnly, _) = runEffect(BunkerDSP(), Bunker.ix, ["bunker.sub": -30], seconds: 0.5, signal: bass)
            check(zip(dryOnly, (0..<dryOnly.count).map { bass($0).0 }).allSatisfy { abs($0 - $1) < 1e-6 }, "R KIT: BUNKER SUB off is the dry")
        }
        // BLAST RADIUS: every band at 100 % keeps the level; every band at 0 % is mono; correlation reads it.
        do {
            var seed = UInt32(9)
            let noise = (0..<Int(rate)).map { _ -> (Float, Float) in
                seed = seed &* 1_664_525 &+ 1_013_904_223; let a = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.3
                seed = seed &* 1_664_525 &+ 1_013_904_223; let b = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.3
                return (a, b)
            }
            var flat: [String: Double] = [:]
            for b in 1...4 { flat["blast.width\(b)"] = 100 }
            let (fl, fr) = runEffect(BlastRadiusDSP(), BlastRadius.ix, flat, seconds: 1) { noise[$0] }
            let inRMS = rms(ArraySlice(noise.map(\.0))[4800...]), outRMS = rms(fl[4800...])
            check(abs(20 * log10f(outRMS / inRMS)) < 0.3, "R KIT: BLAST RADIUS at 100 % keeps the level (\(20 * log10f(outRMS / inRMS)) dB)")
            var mono: [String: Double] = [:]
            for b in 1...4 { mono["blast.width\(b)"] = 0 }
            let dsp = BlastRadiusDSP()
            let (ml, mr) = runEffect(dsp, BlastRadius.ix, mono, seconds: 1) { noise[$0] }
            check(zip(ml, mr).allSatisfy { abs($0 - $1) < 1e-6 }, "R KIT: BLAST RADIUS at 0 % is mono")
            check((0..<4).allSatisfy { dsp.correlation($0) > 0.99 }, "R KIT: BLAST RADIUS correlation reads mono as +1")
            var wide = flat
            wide["blast.width4"] = 200
            let (wl, wr) = runEffect(BlastRadiusDSP(), BlastRadius.ix, wide, seconds: 1) { noise[$0] }
            let side = { (l: [Float], r: [Float]) in rms(ArraySlice(zip(l, r).map { $0 - $1 })[4800...]) }
            check(side(wl, wr) > side(fl, fr) * 1.1, "R KIT: BLAST RADIUS HIGH at 200 % widens (\(side(wl, wr)) > \(side(fl, fr)))")
            var solo = flat
            solo["blast.solo1"] = 1
            let (sl, _) = runEffect(BlastRadiusDSP(), BlastRadius.ix, solo, seconds: 1, signal: sine(5000))
            check(rms(sl[4800...]) < 0.02, "R KIT: BLAST RADIUS SOLO LOW leaves out a 5 kHz tone (\(rms(sl[4800...])))")
        }
        // SHRAPNEL: every level at 0 dB is a wire delayed by its latency; SUB off removes a quiet tone, keeps a loud one.
        do {
            let lat = ShrapnelDSP().latencySamples
            let (w, _) = runEffect(ShrapnelDSP(), Shrapnel.ix, ["shrapnel.sub": 0], seconds: 1, signal: sine(1000))
            var worst: Float = 0
            for i in (lat + 2048)..<w.count { worst = max(worst, abs(w[i] - sine(1000)(i - lat).0)) }
            check(worst < 1e-3, "R KIT: SHRAPNEL all at 0 dB is a wire delayed \(lat) samples (error \(worst))")
            let (q, _) = runEffect(ShrapnelDSP(), Shrapnel.ix, ["shrapnel.threshold": -30], seconds: 1, signal: sine(1000, 0.002))
            let (loud, _) = runEffect(ShrapnelDSP(), Shrapnel.ix, ["shrapnel.threshold": -30], seconds: 1, signal: sine(1000, 0.5))
            check(rms(q[9600...]) < 0.002 * 0.707 * 0.05, "R KIT: SHRAPNEL SUB off removes a tone under THRESHOLD (\(rms(q[9600...])))")
            check(abs(rms(loud[9600...]) - 0.5 * 0.707) < 0.02, "R KIT: SHRAPNEL keeps a tone over THRESHOLD (\(rms(loud[9600...])))")
            let (outside, _) = runEffect(ShrapnelDSP(), Shrapnel.ix, ["shrapnel.center": 8000, "shrapnel.width": 1, "shrapnel.outside": -60, "shrapnel.sub": 0],
                                         seconds: 1, signal: sine(500, 0.5))
            check(rms(outside[9600...]) < 0.01, "R KIT: SHRAPNEL OUTSIDE off removes what is out of the band (\(rms(outside[9600...])))")
        }
        // DETONATOR: GATE steps 1 then 0 at 1/16 (6000 samples at 120 BPM): the first step plays, the second is silent.
        do {
            var set: [String: Double] = ["det.filter.on": 0, "det.gate.glide": 0]
            set["det.gate.s1"] = 100; set["det.gate.s2"] = 0
            let (g, _) = runEffect(DetonatorDSP(), Detonator.ix, set, seconds: 0.5, signal: sine(440))
            check(rms(g[600..<5400]) > 0.3 && rms(g[6600..<11400]) < 0.01,
                  "R KIT: DETONATOR GATE plays step 1 (\(rms(g[600..<5400]))) and silences step 2 (\(rms(g[6600..<11400])))")
            let (pl, pr) = runEffect(DetonatorDSP(), Detonator.ix, ["det.filter.on": 0, "det.gate.on": 0, "det.pan.on": 1, "det.pan.glide": 0,
                                                                     "det.pan.s1": -100], seconds: 0.2, signal: sine(440))
            check(rms(pr[600..<5400]) < 0.01 && rms(pl[600..<5400]) > 0.3, "R KIT: DETONATOR PAN −100 % puts step 1 on the left")
            let (f, _) = runEffect(DetonatorDSP(), Detonator.ix, ["det.gate.on": 0, "det.filter.glide": 0, "det.filter.s1": 0, "det.resonance": 0],
                                   seconds: 0.2, signal: sine(4000))
            check(rms(f[2000..<5400]) < 0.02, "R KIT: DETONATOR FILTER step at 0 % closes a low pass on 4 kHz (\(rms(f[2000..<5400])))")
            let (d, _) = runEffect(DetonatorDSP(), Detonator.ix, ["det.gate.on": 0, "det.filter.on": 0, "det.drive.on": 1, "det.drive.glide": 0,
                                                                   "det.drive.s1": 100, "det.drivemax": 36], seconds: 0.2, signal: sine(200, 0.3))
            check(toneLevel(d[2000..<5400], hz: 600) > 0.02, "R KIT: DETONATOR DRIVE adds harmonics (\(toneLevel(d[2000..<5400], hz: 600)))")
        }
        wiretap(check)
        swingShift(check)
        outpost(check)
    }

    /// OUTPOST on a loopback (each block's send played straight back into the return, one block
    /// late): PING measures that round trip; with LATENCY set to it the return lines up with the
    /// delayed dry (MIX never combs), INVERT flips it; offline renders play the dry, delayed.
    static func outpost(_ check: (Bool, String) -> Void) {
        func loopback(_ set: [String: Double], ping: Bool, offline: Bool = false, seconds: Double = 0.5) -> (out: [Float], dsp: OutpostDSP) {
            let io = OutboardIO()
            let dsp = OutpostDSP(io: io)
            dsp.use(send: Int(set["outpost.send"] ?? 0), ret: Int(set["outpost.return"] ?? 1))
            let outL = UnsafeMutablePointer<Float>.allocate(capacity: 16 * block)
            outL.initialize(repeating: 0, count: 16 * block)
            defer { outL.deallocate() }
            RenderContext.offline = offline
            defer { RenderContext.offline = false }
            let (o, _) = runEffect(dsp, Outpost.ix, set, seconds: seconds) { i in
                if i % block == 0 {
                    if i > 0 {
                        // The device: what went out of each pair comes straight back in.
                        outL.update(repeating: 0, count: 16 * block)
                        io.copySends(into: { c in outL + c * block }, frames: block)
                        io.pushReturns(channels: 16, frames: block) { c in UnsafePointer(outL + c * block) }
                    } else if ping {
                        dsp.take(Outpost.Ping())
                    }
                    io.beginCallback(frames: block)
                }
                return sine(440)(i)
            }
            return (o, dsp)
        }
        let meters = UnsafeMutablePointer<Float>.allocate(capacity: 64)
        defer { meters.deallocate() }
        let pinged = loopback([:], ping: true).dsp
        pinged.meter(meters)
        check(meters[Outpost.Meter.ping] == Outpost.PingState.heard && Int(meters[Outpost.Meter.measured]) == block,
              "R KIT: OUTPOST PING times the loopback's round trip (\(meters[Outpost.Meter.measured]) samples, one \(block)-sample block)")
        let input = (0..<Int(rate * 0.5)).map { sine(440)($0).0 }
        func lined(_ out: [Float]) -> Float {
            var worst: Float = 0
            for i in 4800..<out.count { worst = max(worst, abs(out[i] - input[i - block])) }
            return worst
        }
        let wet = loopback(["outpost.latency": Double(block)], ping: false).out
        check(lined(wet) < 1e-4, "R KIT: OUTPOST with LATENCY at the round trip plays the return on the delayed dry's time (off by \(lined(wet)))")
        let half = loopback(["outpost.latency": Double(block), "outpost.mix": 50], ping: false).out
        check(lined(half) < 1e-4, "R KIT: OUTPOST MIX 50 % blends dry and return without combing (off by \(lined(half)))")
        let flipped = loopback(["outpost.latency": Double(block), "outpost.invert": 1], ping: false).out
        let flipError = zip(flipped[4800...], wet[4800...]).reduce(Float(0)) { max($0, abs($1.0 + $1.1)) }
        check(flipError < 1e-5, "R KIT: OUTPOST INVERT flips the return's polarity (off by \(flipError))")
        let louder = loopback(["outpost.latency": Double(block), "outpost.returnlevel": 6], ping: false).out
        check(abs(20 * log10f(rms(louder[4800...]) / rms(wet[4800...])) - 6) < 0.1, "R KIT: OUTPOST RETURN LEVEL +6 dB is 6 dB louder")
        let other = loopback(["outpost.latency": Double(block), "outpost.return": 2], ping: false).out
        check(rms(other[4800...]) < 1e-6, "R KIT: OUTPOST hears nothing on an input pair the send doesn't reach")
        let bounce = loopback(["outpost.latency": Double(block), "outpost.returnlevel": 6], ping: false, offline: true).out
        check(lined(bounce) < 1e-6, "R KIT: OUTPOST in an offline render plays the dry, delayed by LATENCY (off by \(lined(bounce)))")
    }

    /// A voice stand-in: a 220 Hz saw (every harmonic, falling 6 dB an octave).
    static func saw(_ hz: Double, _ amp: Float = 0.3) -> (Int) -> (Float, Float) {
        { i in
            let p = Double(i) * hz / rate
            let s = amp * Float(2 * (p - floor(p)) - 1)
            return (s, s)
        }
    }

    /// WIRETAP: the SYNTH carrier speaks at the voice's pitch (an octave up with TRANSPOSE +12);
    /// silence stays silent; MIX 0 is the voice; the SIDECHAIN carrier plays the key's notes and is
    /// silent without one; NOISE has no pitch.
    static func wiretap(_ check: (Bool, String) -> Void) {
        let voice = saw(220)
        let dsp = WiretapDSP()
        let (o, _) = runEffect(dsp, Wiretap.ix, ["wiretap.unvoiced": -60], seconds: 1.5, signal: voice)
        let at220 = toneLevel(o[48_000...], hz: 220), between = toneLevel(o[48_000...], hz: 300)
        check(rms(o[48_000...]) > 0.02 && at220 > between * 5,
              "R KIT: WIRETAP SYNTH speaks at the voice's pitch (220 Hz \(at220), 300 Hz \(between), level \(rms(o[48_000...])))")
        let meters = UnsafeMutablePointer<Float>.allocate(capacity: 64)
        defer { meters.deallocate() }
        dsp.meter(meters)
        check(abs(meters[Wiretap.Meter.pitch] - 220) < 3, "R KIT: WIRETAP hears 220 Hz (\(meters[Wiretap.Meter.pitch]))")
        let (up, _) = runEffect(WiretapDSP(), Wiretap.ix, ["wiretap.unvoiced": -60, "wiretap.transpose": 12], seconds: 1.5, signal: voice)
        check(toneLevel(up[48_000...], hz: 440) > toneLevel(up[48_000...], hz: 220) * 4,
              "R KIT: WIRETAP TRANSPOSE +12 moves the carrier an octave up (440 Hz \(toneLevel(up[48_000...], hz: 440)), 220 Hz \(toneLevel(up[48_000...], hz: 220)))")
        let (quiet, _) = runEffect(WiretapDSP(), Wiretap.ix, seconds: 1) { _ in (0, 0) }
        check(quiet.allSatisfy { abs($0) < 1e-6 }, "R KIT: WIRETAP adds nothing to silence")
        let (dry, _) = runEffect(WiretapDSP(), Wiretap.ix, ["wiretap.mix": 0], seconds: 0.5, signal: voice)
        check(zip(dry, (0..<dry.count).map { voice($0).0 }).allSatisfy { abs($0 - $1) < 1e-6 }, "R KIT: WIRETAP MIX 0 is the voice")
        // The sidechain: a 330 Hz key carries the voice's shape.
        let total = Int(rate * 1.5)
        let key = UnsafeMutablePointer<Float>.allocate(capacity: total)
        defer { key.deallocate() }
        for i in 0..<total { key[i] = saw(330, 0.3)(i).0 }
        let side = WiretapDSP()
        let (sc, _) = runEffect(side, Wiretap.ix, ["wiretap.carrier": 1, "wiretap.unvoiced": -60], seconds: 1.5) { i in
            if i % block == 0 { side.setSidechain(left: UnsafePointer(key + i), right: UnsafePointer(key + i), frames: min(block, total - i)) }
            return voice(i)
        }
        check(toneLevel(sc[48_000...], hz: 330) > toneLevel(sc[48_000...], hz: 220) * 4,
              "R KIT: WIRETAP SIDECHAIN plays the key's 330 Hz (\(toneLevel(sc[48_000...], hz: 330))), not the voice's 220 Hz")
        let (none, _) = runEffect(WiretapDSP(), Wiretap.ix, ["wiretap.carrier": 1, "wiretap.unvoiced": -60], seconds: 0.5, signal: voice)
        check(rms(none[4800...]) < 1e-6, "R KIT: WIRETAP SIDECHAIN with no key is silent")
        let (nz, _) = runEffect(WiretapDSP(), Wiretap.ix, ["wiretap.carrier": 2, "wiretap.unvoiced": -60], seconds: 1, signal: voice)
        check(rms(nz[24_000...]) > 0.01 && toneLevel(nz[24_000...], hz: 220) < Double(rms(nz[24_000...])) * 0.5,
              "R KIT: WIRETAP NOISE whispers (level \(rms(nz[24_000...])), no 220 Hz tone \(toneLevel(nz[24_000...], hz: 220)))")
    }

    /// SWINGSHIFT: the map lands the off-beat at SWING; 50 % is a wire; TAPE moves an off-beat
    /// click to 2/3 of the pair at 66.7 %; STRETCH keeps a tone's pitch.
    static func swingShift(_ check: (Bool, String) -> Void) {
        let t = 6000.0
        check(abs(SwingShift.inputTime(2 * t * 2 / 3, step: t, swing: 2.0 / 3) - t) < 1e-6
              && abs(SwingShift.inputTime(2 * t - 1e-9, step: t, swing: 0.62) - 2 * t) < 1e-3
              && (0..<100).allSatisfy { k in let u = Double(k) * 120; return SwingShift.inputTime(u, step: t, swing: 0.7) <= u + 1e-9 },
              "R KIT: SWINGSHIFT map puts the off-beat at SWING, ends the pair on time, never reads ahead")
        let (w, _) = runEffect(SwingShiftDSP(), SwingShift.ix, ["swing.amount": 50], seconds: 0.5, signal: sine(1000))
        check(zip(w, (0..<w.count).map { sine(1000)($0).0 }).allSatisfy { abs($0 - $1) < 1e-4 }, "R KIT: SWINGSHIFT at 50 % is a wire")
        // 1/16 at 120 BPM: steps of 6000 samples. A click on every step; at 66.7 % TAPE the
        // off-beat click comes out 8000 samples into the pair.
        let clicks: (Int) -> (Float, Float) = { i in i % 6000 == 0 ? (1, 1) : (0, 0) }
        let (c, _) = runEffect(SwingShiftDSP(), SwingShift.ix, ["swing.amount": 66.6667, "swing.mode": 1], seconds: 1, signal: clicks)
        let pair = Array(c[24_000..<36_000])
        let found = pair.indices.dropFirst(1000).max { abs(pair[$0]) < abs(pair[$1]) } ?? 0
        check(abs(found - 8000) <= 3, "R KIT: SWINGSHIFT TAPE 66.7 % plays the off-beat at 2/3 of the pair (at \(found) of 12000)")
        check(abs(pair[0]) > 0.5, "R KIT: SWINGSHIFT keeps the downbeat on time (\(pair[0]))")
        let (st, _) = runEffect(SwingShiftDSP(), SwingShift.ix, ["swing.amount": 70], seconds: 1, signal: sine(1000))
        let keep = toneLevel(st[12_000...], hz: 1000)
        let (tp, _) = runEffect(SwingShiftDSP(), SwingShift.ix, ["swing.amount": 70, "swing.mode": 1], seconds: 1, signal: sine(1000))
        check(keep > 0.35 && keep > toneLevel(tp[12_000...], hz: 1000) * 1.5,
              "R KIT: SWINGSHIFT STRETCH keeps the pitch (1 kHz \(keep)); TAPE bends it (\(toneLevel(tp[12_000...], hz: 1000)))")
    }
}


// MARK: - Standalone stock Audio FX: correctness and stereo pass-through
extension KitSelfTest {
    static func studioEffects(_ check: (Bool, String) -> Void) {
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: KitMailbox.meterCount)
        samples.initialize(repeating: 0, count: KitMailbox.meterCount)
        defer {
            samples.deinitialize(count: KitMailbox.meterCount)
            samples.deallocate()
        }

        // PEAK, RMS, 0dB clipping, hold and Reset are actual audio measurements;
        // every incoming sample passes completely untouched.
        do {
            let meter = LevelMeterDSP()
            let amp: Float = 0.5
            let (l, r) = runEffect(meter, LevelMeter.ix, seconds: 0.8, signal: sine(1000, amp))
            meter.meter(samples)
            let peak = samples[LevelMeter.Meter.peakL]
            let rmsDB = samples[LevelMeter.Meter.rmsL]
            check(abs(peak + 6.02) < 0.3 && abs(rmsDB + 9.03) < 0.65,
                  "R STOCK: Level Meter peak = −6 dBFS and RMS = −9 dBFS for a half-scale sine")
            check(zip(l, r).allSatisfy { $0 == $1 } &&
                  l.indices.allSatisfy { abs(l[$0] - sine(1000, amp)($0).0) < 1e-7 },
                  "R STOCK: Level Meter never changes or delays its input")
            meter.take(LevelMeter.Reset())
            meter.meter(samples)
            check(samples[LevelMeter.Meter.holdL] <= -115 && samples[LevelMeter.Meter.clipL] == 0,
                  "R STOCK: reset clears Level Meter peak hold and clipping")
            _ = runEffect(meter, LevelMeter.ix, seconds: 0.1) { _ in (1.2, 1.1) }
            meter.meter(samples)
            check(samples[LevelMeter.Meter.clipL] == 1 && samples[LevelMeter.Meter.clipR] == 1,
                  "R STOCK: true-peak overs are retained as latched clips")
        }

        // The Exciter is not a second fixed EQ: its harmonic controls change
        // the waveform. Zero harmonics must be exact dry after the reported FIR delay.
        do {
            let input = sine(1200, 0.35)
            let exciter = StockExciterDSP()
            let (dry, _) = runEffect(exciter, StockExciter.ix,
                                      ["exciter.harmonics": 0, "exciter.output": 0],
                                      seconds: 0.20, signal: input)
            let latency = exciter.latencySamples
            check(latency == Oversampler2x.latency && dry.indices.allSatisfy {
                abs(dry[$0] - ($0 < latency ? 0 : input($0 - latency).0)) < 1e-6
            }, "R STOCK: Exciter 0 harmonics is exact dry at its reported FIR latency")
            let (wet, _) = runEffect(StockExciterDSP(), StockExciter.ix,
                                      ["exciter.harmonics": 100, "exciter.drive": 80,
                                       "exciter.frequency": 1800, "exciter.output": 0],
                                      seconds: 0.20, signal: input)
            let harmonicDifference = zip(wet, dry).map { $0 - $1 }
            check(sane(wet) && rms(harmonicDifference[2400...]) > 0.0001,
                  "R STOCK: Exciter harmonics produce real signal alteration without NaNs")
        }

        // Conventional stereo chorus, not the organ SCANNER or any rack chorus.
        do {
            let input = sine(440, 0.3)
            let (dry, _) = runEffect(StockChorusDSP(), StockChorus.ix,
                                      ["chorus.mix": 0], seconds: 0.3, signal: input)
            check(dry.indices.allSatisfy { abs(dry[$0] - input($0).0) < 1e-6 },
                  "R STOCK: Chorus 0 mix is an untouched wire")
            let (l, r) = runEffect(StockChorusDSP(), StockChorus.ix,
                                     ["chorus.depth": 80, "chorus.mix": 70, "chorus.width": 100],
                                     seconds: 0.4, signal: input)
            let diff = zip(l, r).map { $0 - $1 }
            check(sane(l) && sane(r) && rms(diff[4000...]) > 0.002,
                  "R STOCK: Chorus has audible stereo modulation, no NaNs")
        }

        // The host advances continuous controls in 16-frame slices; a chorus delay
        // must interpolate its swept read address within each slice, not jump it.
        // Exercise both modulation modes and both directions through the real host.
        do {
            for sr in [44_100.0, 48_000.0, 96_000.0] {
                for mode in [0.0, 1.0] {
                    for initialDepth in [0.0, 100.0] {
                        let index = StockChorus.ix
                        var values = index.defaults
                        values[StockChorus.rate] = 0.55
                        values[StockChorus.width] = 0
                        values[StockChorus.feedback] = 0
                        values[StockChorus.mix] = 100
                        values[StockChorus.mode] = mode
                        values[StockChorus.depth] = initialDepth
                        let mailbox = KitMailbox(values: values)
                        let processor = KitEffectProcessor(typeID: "danger.chorus", index: index,
                                                           dsp: StockChorusDSP(), mailbox: mailbox)
                        let blockSize = 256, changeAt = 24_064, end = changeAt + 1_024
                        processor.prepare(sampleRate: sr, maximumFrames: blockSize)
                        let l = UnsafeMutablePointer<Float>.allocate(capacity: blockSize)
                        let r = UnsafeMutablePointer<Float>.allocate(capacity: blockSize)
                        defer { l.deallocate(); r.deallocate() }
                        let hz = 110.0
                        var boundary: Float = 0, interior: Float = 0, previous: Float = 0
                        for start in stride(from: 0, to: end, by: blockSize) {
                            if start == changeAt {
                                values[StockChorus.depth] = 100 - initialDepth
                                mailbox.publish(values)
                            }
                            for i in 0..<blockSize {
                                let x = 0.2 * Float(sin(Double(start + i) * 2 * Double.pi * hz / sr))
                                l[i] = x; r[i] = x
                            }
                            processor.process(StereoBlock(left: l, right: r, frames: blockSize))
                            for i in 0..<blockSize {
                                let delta = abs(l[i] - previous)
                                if start + i >= changeAt {
                                    if i % KitMailbox.sliceFrames == 0 { boundary = max(boundary, delta) }
                                    else { interior = max(interior, delta) }
                                }
                                previous = l[i]
                            }
                        }
                        let ratio = boundary / max(interior, 1e-8)
                        check(ratio < 1.25 && boundary < 0.05 && interior > 0.001,
                              String(format: "R STOCK: CHORUS depth %.0f→%.0f at %.0f Hz, mode %.0f: no slice-edge click (edge %.4f, interior %.4f, ratio %.2f)",
                                     initialDepth, 100-initialDepth, sr, mode, boundary, interior, ratio))
                    }
                }
            }
        }

        // Analysis is transparent; stereo polarity goes from +1 to −1.
        do {
            let tone: (Int) -> (Float, Float) = { i in
                let x = 0.4 * Float(sin(2 * Double.pi * 900 * Double(i) / rate))
                return (x, x)
            }
            let meter = StudioCorrelationDSP()
            let (out, _) = runEffect(meter, StudioAnalyzers.correlationParamsIndex,
                                       seconds: 0.4, signal: tone)
            meter.meter(samples)
            check(samples[0] > 0.98 && sane(out), "R STOCK: identical left/right channels correlate +1")
            let anti = StudioCorrelationDSP()
            _ = runEffect(anti, StudioAnalyzers.correlationParamsIndex, seconds: 0.4) { i in
                let (x, _) = tone(i); return (x, -x)
            }
            anti.meter(samples)
            check(samples[0] < -0.98, "R STOCK: opposite polarity correlates −1")
        }

        do {
            let input = sine(440, 0.25)
            let (dry, _) = runEffect(StudioPhaseDistortionDSP(), KitIndex(StudioPhaseDistortion.params),
                                      ["studiophase.mix": 0, "studiophase.output": 0], seconds: 0.2, signal: input)
            check(dry.indices.allSatisfy { abs(dry[$0] - input($0).0) < 1e-6 },
                  "R STOCK: Phase Distortion mix 0 keeps dry audio")
            let (warped, _) = runEffect(StudioPhaseDistortionDSP(), KitIndex(StudioPhaseDistortion.params),
                                         ["studiophase.warp": 90, "studiophase.mix": 100], seconds: 0.2, signal: input)
            let phaseDifference = zip(dry, warped).map { $0 - $1 }
            check(sane(warped) && rms(phaseDifference[...]) > 0.01,
                  "R STOCK: Phase Distortion performs phase-domain waveshaping")
        }

        do {
            let tap: (Int) -> (Float, Float) = { i in
                let click: Float = i % 24000 < 700 ? 0.6 : 0
                return (click, click)
            }
            let counter = StudioBPMDSP()
            let (pass, _) = runEffect(counter, StudioAnalyzers.bpmParamsIndex,
                                      seconds: 5, signal: tap)
            counter.meter(samples)
            check(sane(pass) && abs(samples[0] - 120) < 3 && samples[1] >= 0.1,
                  "R STOCK: transient BPM counter estimates a steady 120 BPM pulse")
        }
    }
}
