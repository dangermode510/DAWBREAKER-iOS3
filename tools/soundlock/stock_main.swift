import Foundation
// R SOUND LOCK, stock plug-ins (Engine/Kit, PRISM EQ, DOWNSHIFT, Q-Sampler): each built and
// driven through its real host (KitEffectProcessor / KitSynthHost and their mailbox, the
// processors' own automation path), at its defaults and every control at 27 % and 73 %, each
// signal (effects) or MIDI script (instruments) rendered in the uneven block pattern. Then every
// rig of the plug-in DSP self-test (its own states: MIRROR's learned spectra, FINISHER's modules
// on, MOTION PAD held …) rendered as that test renders it. SL_ONLY=NAME for one plug-in.
AudioRandom.fixedSeed = 0x5_70C
let only = ProcessInfo.processInfo.environment["SL_ONLY"]
let rate = SoundLock.rate, block = SoundLock.maxBlock
let t0 = Date()
var plugins = 0, lines = 0
func wanted(_ name: String) -> Bool { only == nil || only == name }

/// What an instance builds on the main thread from its playing values (as the self-test's rigs do).
let designs: [String: (KitEffectDSP, [Double], KitExtras) -> Void] = [
    "TRUEPHASE EQ": { dsp, v, _ in dsp.take(TruePhaseEQ.kernel(v, sampleRate: rate)) },
    "MIRROR EQ": { dsp, v, x in dsp.take(MirrorEQ.kernel(curve: MirrorEQ.curve(values: v, extras: x), sampleRate: rate)) },
    "TIMEBOMB": { dsp, v, x in dsp.take(Timebomb.program(values: v, extras: x)) },
    "FRACTURE": { dsp, _, x in dsp.take(Fracture.program(extras: x)) },
]

// Kit effects.
for (name, make, index) in KitSelfTest.allEffects where wanted(name) {
    plugins += 1
    for setting in SoundLock.settings {
        let values = index.params.map { SoundLock.value($0.spec, setting.travel) }
        let entries = SoundLock.signals.map { sig -> String in
            let dsp = make()
            let proc = KitEffectProcessor(typeID: "soundlock", index: index, dsp: dsp, mailbox: KitMailbox(values: values))
            proc.prepare(sampleRate: rate, maximumFrames: block)
            designs[name]?(dsp, values, KitExtras())
            return SoundLock.effect(sig) { l, r, n in proc.process(StereoBlock(left: l, right: r, frames: n)) }
        }
        SoundLock.line("kit/\(name)", setting.name, entries); lines += 1
    }
}

// Kit instruments: drum kits play the drum script, the rest the phrase and the range.
for (name, make, index, pitch) in KitInstrumentList.all where wanted(name) {
    plugins += 1
    let scripts = SoundLock.scripts.filter { pitch == nil ? $0.name == "drums" : $0.name != "drums" }
    for setting in SoundLock.settings {
        let values = index.params.map { SoundLock.value($0.spec, setting.travel) }
        let entries = scripts.map { script -> String in
            let host = KitSynthHost(index: index, dsp: make(), mailbox: KitMailbox(values: values))
            let clock = HostClockBox()
            clock.sampleRate = rate
            host.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
            return SoundLock.instrument(script) { l, r, n, ev, c in host.render(StereoBlock(left: l, right: r, frames: n), midi: ev, midiCount: c) }
        }
        SoundLock.line("kit/\(name)", setting.name, entries); lines += 1
    }
}

/// The 27 % / 73 % settings for a processor driven through its automation path.
func automatedValues(_ specs: [ParameterSpec], _ travel: Double?) -> [(ParameterID, Double)]? {
    travel.map { t in specs.map { ($0.id, SoundLock.value($0, t)) } }
}

// PRISM EQ: the self-test's two bands, and a patch with every kind of band (dynamic and spectral
// among them), each at its own settings, plus the linear-phase and natural-phase modes.
if wanted("PRISM EQ") {
    plugins += 1
    var two = PrismPatch()
    two.bands[0].used = true; two.bands[0].shape = .bell; two.bands[0].frequency = 1000; two.bands[0].gain = 6; two.bands[0].q = 1
    two.bands[1].used = true; two.bands[1].shape = .lowCut; two.bands[1].frequency = 80
    var every = PrismPatch()
    let shapes: [(PrismShape, Double, Double, Double)] = [(.lowCut, 40, 0, 0.7), (.lowShelf, 120, 4, 0.7), (.bell, 400, -5, 2), (.notch, 2_500, 0, 8),
                                                          (.bell, 3_000, 6, 1), (.highShelf, 8_000, -3, 0.7), (.highCut, 16_000, 0, 0.7), (.tiltShelf, 1_000, 3, 0.7),
                                                          (.bandPass, 700, 0, 0.5), (.allPass, 1_500, 0, 1)]
    for (k, s) in shapes.enumerated() {
        every.bands[k].used = true; every.bands[k].shape = s.0; every.bands[k].frequency = s.1; every.bands[k].gain = s.2; every.bands[k].q = s.3
    }
    every.bands[6].slope = 48
    every.bands[2].dynamic = true; every.bands[2].threshold = -30; every.bands[2].dynamicRange = -8
    every.bands[4].dynamic = true; every.bands[4].spectral = true; every.bands[4].threshold = -36
    var linear = two; linear.linearPhase = true
    var natural = every; natural.naturalPhase = true; natural.character = 1
    for (label, patch) in [("two bands", two), ("every band", every), ("linear phase", linear), ("natural phase", natural)] {
        let specs = PrismParam.specs(for: patch)
        for setting in SoundLock.settings where setting.travel == nil || label == "two bands" || label == "every band" {
            let entries = SoundLock.signals.map { sig -> String in
                let proc = PrismEQProcessor()
                proc.prepare(sampleRate: rate, maximumFrames: block)
                proc.publish(patch, solo: nil)
                if let set = automatedValues(specs, setting.travel) {
                    proc.mailbox.setAutomated(Set(set.map(\.0)))
                    for (id, v) in set { proc.setParameter(id, value: v) }
                }
                return SoundLock.effect(sig) { l, r, n in proc.process(StereoBlock(left: l, right: r, frames: n)) }
            }
            SoundLock.line("stock/PRISM EQ", "\(label) \(setting.name)", entries); lines += 1
        }
    }
}

// DOWNSHIFT, playing at 120 BPM from the top of the song.
if wanted("DOWNSHIFT") {
    plugins += 1
    for setting in SoundLock.settings {
        let entries = SoundLock.signals.map { sig -> String in
            let proc = DownshiftProcessor()
            let clock = HostClockBox()
            clock.tempo = 120; clock.playing = true; clock.beat = 0; clock.sampleRate = rate
            proc.transportClock = clock
            proc.mailbox.publish(DownshiftPatch())
            proc.prepare(sampleRate: rate, maximumFrames: block)
            if let set = automatedValues(DownshiftParam.specs, setting.travel) {
                proc.mailbox.setAutomated(Set(set.map(\.0)))
                for (id, v) in set { proc.setParameter(id, value: v) }
            }
            return SoundLock.effect(sig) { l, r, n in
                proc.process(StereoBlock(left: l, right: r, frames: n))
                clock.beat += Double(n) / (rate * 60 / clock.tempo)
            }
        }
        SoundLock.line("stock/DOWNSHIFT", setting.name, entries); lines += 1
    }
}

// Q-Sampler playing the self-test's sample: the default patch and the self-test's patch with
// everything engaged, at their own settings (SAMPLE START and END stay where the patch has them:
// both at one travel would leave no sample to play).
if wanted("Q-SAMPLER") {
    plugins += 1
    let sample = PluginDSPSelfTest.sample
    let engaged = QSPatch.decoded(PluginDSPSelfTest.quickSampler().base)
    for (label, patch) in [("plain", QSPatch()), ("engaged", engaged)] {
        for setting in SoundLock.settings {
            let entries = SoundLock.scripts.filter { $0.name != "drums" }.map { script -> String in
                let e = QuickSamplerEngine()
                let clock = HostClockBox()
                clock.sampleRate = rate
                e.prepare(sampleRate: rate, maximumFrames: block, clock: clock)
                e.publish(QSParams(patch, frames: sample.frames), runtime: QSRuntime(buffer: sample, sliceFrames: []))
                if let set = automatedValues(QSAuto.specs.filter { $0.id.rawValue != QSAuto.start.id && $0.id.rawValue != QSAuto.end.id }, setting.travel) {
                    e.setAutomated(Set(set.map(\.0.rawValue)))
                    for (id, v) in set { e.setAutomatedValue(id.rawValue, v) }
                }
                return SoundLock.instrument(script) { l, r, n, ev, c in e.render(StereoBlock(left: l, right: r, frames: n), midi: ev, midiCount: c) }
            }
            SoundLock.line("stock/Q-SAMPLER", "\(label) \(setting.name)", entries); lines += 1
        }
    }
}

// The plug-in DSP self-test's rigs, each in the state it tests from.
for rig in PluginDSPSelfTest.rigs where wanted(rig.name) {
    var h = SoundLock.Hash()
    for x in rig.render(rig.base, nil) { h.add(x) }
    SoundLock.line("rig/\(rig.name)", "selftest", [h.entry]); lines += 1
}
SoundLock.done("stock", plugins, lines, since: t0)
