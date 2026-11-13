import Foundation
// Every 500-series module (listed and retired): its own MIX knob and the rack slot's Dry/Wet
// (the real SlotNode), swept by MixSweep. A module that leaves the sound unchanged at its defaults
// is swept with its wet / depth controls up, or one other control at an end, whichever moves the
// sound most. KD_ONLY=NAME for one module.
let only = ProcessInfo.processInfo.environment["KD_ONLY"]
let mixWords = ["MIX", "BLEND", "WET", "DRY"]
let wetWords = ["DEPTH", "AMOUNT", "INTENSITY", "FEEDBACK", "REPEATS", "DRIVE", "GAIN", "INPUT", "FORMANT", "SEMITONES", "DETUNE", "SUSTAIN", "ATTACK"]
func run(_ d: ProcessorDescriptor, _ values: [ParameterID: Double], dryWet: Double?) -> ([Float], [Float]) {
    let p = d.make()
    p.prepare(sampleRate: KD.rate, maximumFrames: KD.frames)
    for s in d.parameters { p.setParameter(s.id, value: values[s.id] ?? s.defaultValue) }
    p.reset()
    let slot = SlotNode(instanceID: UUID(), processor: p, correlated: d.dryWetIsCorrelated, maximumFrames: KD.frames)
    slot.configureSmoothing(sampleRate: KD.rate)
    slot.dryWet.set(dryWet ?? 1); slot.dryWet.snap()
    var l = KD.music.0, r = KD.music.1
    let fl = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames), fr = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames)
    defer { fl.deallocate(); fr.deallocate() }
    var i = 0
    while i < l.count {
        let n = min(KD.frames, l.count - i)
        for k in 0..<n { fl[k] = l[i + k]; fr[k] = r[i + k] }
        slot.process(StereoBlock(left: fl, right: fr, frames: n))
        for k in 0..<n { l[i + k] = fl[k]; r[i + k] = fr[k] }
        i += n
    }
    return (l, r)
}
/// The sweep at the defaults, or (when that leaves the sound unchanged) at the other settings that
/// move it most.
func sweep(_ d: ProcessorDescriptor, except: ParameterID?, _ render: @escaping ([ParameterID: Double], Double) -> ([Float], [Float])) -> (MixSweep.Result, String) {
    var best = MixSweep.run { render([:], $0) }
    guard best.silent else { return (best, "") }
    var wet: [ParameterID: Double] = [:]
    for o in d.parameters where o.id != except && o.unit != .toggle && o.unit != .steps && wetWords.contains(where: { o.label.contains($0) }) {
        wet[o.id] = o.unit == .decibels ? min(o.maximum, o.defaultValue + 12) : o.minimum + (o.maximum - o.minimum) * 0.8
    }
    var name = ""
    for (label, extra) in KD.contexts(d.parameters, except: except ?? "", wet: wet) {
        let r = MixSweep.run { render(extra, $0) }
        if r.swingDB > best.swingDB { best = r; name = " (with \(label))" }
        if !best.silent && best.swingDB > -30 { break }
    }
    return (best, name)
}
var failed: [String] = []
var swept = 0
for d in EffectCatalog.loadable where only == nil || d.displayName == only || d.typeID == only {
    let retired = EffectCatalog.all.contains { $0.typeID == d.typeID } ? "" : " [retired]"
    for s in d.parameters where s.unit != .toggle && s.unit != .steps && mixWords.contains(where: { s.label.uppercased().contains($0) }) {
        let (r, ctx) = sweep(d, except: s.id) { extra, x in var v = extra; v[s.id] = s.minimum + x * (s.maximum - s.minimum); return run(d, v, dryWet: nil) }
        let name = "\(d.displayName)\(retired) \(s.label)"
        swept += 1
        if r.silent { print("  n/a  \(name): passes the sound unchanged at every setting tried"); continue }
        print("  \(r.problems.isEmpty ? "ok  " : "FAIL") \(name)\(ctx)  \(r.line)")
        for p in r.problems { print("         \(p)") }
        if !r.problems.isEmpty { failed.append(name) }
    }
    let (r, ctx) = sweep(d, except: nil) { extra, x in run(d, extra, dryWet: x) }
    let name = "\(d.displayName)\(retired) rack DRY/WET\(d.dryWetIsCorrelated ? "" : " (equal power)")"
    swept += 1
    if r.silent { print("  n/a  \(name): passes the sound unchanged at every setting tried"); continue }
    print("  \(r.problems.isEmpty ? "ok  " : "FAIL") \(name)\(ctx)  \(r.line)")
    for p in r.problems { print("         \(p)") }
    if !r.problems.isEmpty { failed.append(name) }
}
print("R MIX KNOBS (500-series + rack Dry/Wet): \(swept) swept, \(failed.isEmpty ? "pass" : "FAIL: " + failed.joined(separator: ", "))")
if !failed.isEmpty { exit(1) }
