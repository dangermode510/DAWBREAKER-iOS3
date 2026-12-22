import Foundation
// R SOUND LOCK, RED CLIP and CONSOLE E: their DSP as the plug-ins run it (ClipDSP through its
// shared parameter memory, as the face writes it; ChannelStripDSP through setParameter, as the
// mixer strip and the CHANNEL STRIP plug-in do), at the defaults and every control at 27 % and
// 73 % (bypass switches stay off, so the sound is locked, not the bypass), RED CLIP also at each
// oversampling factor, each signal rendered in the uneven block pattern. SL_ONLY=NAME for one.
let only = ProcessInfo.processInfo.environment["SL_ONLY"]
let t0 = Date()
var lines = 0, plugins = 0

/// A setting's values for a list of specs; bypass switches keep their defaults.
func values(_ specs: [ParameterSpec], _ travel: Double?) -> [Double] {
    specs.map { s in s.label.uppercased().contains("BYPASS") ? s.defaultValue : SoundLock.value(s, travel) }
}

if only == nil || only == "RED CLIP" {
    plugins += 1
    let oversampling = Param.oversampling.rawValue
    var settings: [(String, [Double])] = SoundLock.settings.map { ($0.name, values(RedClipStock.parameters, $0.travel)) }
    for (k, label) in [(0, "1x"), (2, "4x")] {   // 2x is the default
        var v = values(RedClipStock.parameters, nil)
        v[oversampling] = Double(k)
        settings.append(("default \(label)", v))
    }
    for (name, v) in settings {
        let entries = SoundLock.signals.map { sig -> String in
            let shared = SharedState()
            for (i, x) in v.enumerated() { shared[Param(rawValue: i)!] = Float(x) }
            let dsp = ClipDSP(sampleRate: SoundLock.rate, shared: shared)
            dsp.songTime = -1; dsp.timelineFrame = -1
            return SoundLock.effect(sig) { l, r, n in dsp.process(inL: UnsafePointer(l), inR: UnsafePointer(r), outL: l, outR: r, frames: n, gliding: 0) }
        }
        SoundLock.line("redclip/RED CLIP", name, entries); lines += 1
    }
}

if only == nil || only == "CONSOLE E" {
    plugins += 1
    for setting in SoundLock.settings {
        let v = values(ConsoleEStock.parameters, setting.travel)
        let entries = SoundLock.signals.map { sig -> String in
            let dsp = ChannelStripDSP(sampleRate: SoundLock.rate)
            for (i, x) in v.enumerated() { dsp.setParameter(StripParameter(rawValue: i)!, value: Float(x)) }
            dsp.reset()
            return SoundLock.effect(sig) { l, r, n in
                for i in 0..<n { let o = dsp.process(left: l[i], right: r[i]); l[i] = o.0; r[i] = o.1 }
                dsp.resetMeters()
            }
        }
        SoundLock.line("consolee/CONSOLE E", setting.name, entries); lines += 1
    }
}
SoundLock.done("RED CLIP and CONSOLE E", plugins, lines, since: t0)
