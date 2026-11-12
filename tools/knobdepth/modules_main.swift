import Foundation
// Every 500-series module: each control at its minimum, middle and maximum, others at their
// defaults; a control that changes the sound by under 1.5 dB / 6 cents is measured again with the
// module's wet and depth controls full up (some controls only act through another).
let only = ProcessInfo.processInfo.environment["KD_ONLY"]
func render(_ d: ProcessorDescriptor, _ values: [ParameterID: Double], _ input: ([Float], [Float])) -> ([Float], [Float]) {
    let p = d.make()
    p.prepare(sampleRate: KD.rate, maximumFrames: KD.frames)
    for s in d.parameters { p.setParameter(s.id, value: values[s.id] ?? s.defaultValue) }
    p.reset()
    var l = input.0, r = input.1
    let fl = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames), fr = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames)
    defer { fl.deallocate(); fr.deallocate() }
    var i = 0
    while i < l.count {
        let n = min(KD.frames, l.count - i)
        for k in 0..<n { fl[k] = l[i + k]; fr[k] = r[i + k] }
        p.process(StereoBlock(left: fl, right: fr, frames: n))
        for k in 0..<n { l[i + k] = fl[k]; r[i + k] = fr[k] }
        i += n
    }
    return (l, r)
}
func measure(_ d: ProcessorDescriptor, _ v: [ParameterID: Double]) -> (KD.Shot, KD.Tone) {
    let m = render(d, v, KD.music), s = render(d, v, KD.sine), z = render(d, v, KD.silence)
    var t = KD.tone(s.0, s.1)
    t.floor = KD.floor(z.0, z.1)
    return (KD.shot(m.0, m.1), t)
}
func mid(_ s: ParameterSpec) -> Double {
    if s.unit == .steps { return (s.minimum + s.maximum / 2).rounded() }
    if s.taper == .logarithmic && s.minimum > 0 { return sqrt(s.minimum * s.maximum) }
    return (s.minimum + s.maximum) / 2
}
let wetWords = ["MIX", "DEPTH", "AMOUNT", "WET", "BLEND", "INTENSITY", "FEEDBACK", "REPEATS", "LEVEL", "DRIVE", "GAIN", "INPUT"]
var weak: [String] = []
for d in EffectCatalog.loadable where only == nil || d.displayName == only || d.typeID == only {
    let listed = EffectCatalog.all.contains { $0.typeID == d.typeID }
    print("== \(d.displayName) (\(d.typeID))\(listed ? "" : " [retired]")")
    for s in d.parameters {
        if s.label.contains("BYPASS") || s.label == "TAP" { continue }
        let lo = measure(d, [s.id: s.minimum]), md = measure(d, [s.id: mid(s)]), hi = measure(d, [s.id: s.maximum])
        var full = KD.delta(lo, hi)
        let half = KD.delta(lo, md)
        var ctx = ""
        if full.score < 3 {
            // Some controls only act through another (a filter's Q with its gain up): try the
            // other controls' settings, keep the one where this control does the most.
            var wet: [ParameterID: Double] = [:]
            for o in d.parameters where o.id != s.id && o.unit != .toggle && o.unit != .steps && wetWords.contains(where: { o.label.contains($0) }) {
                wet[o.id] = o.unit == .decibels ? min(o.maximum, o.defaultValue + 6) : o.maximum
            }
            // Greedy, two deep: the best single setting, then the best second one on top of it.
            let options = KD.contexts(d.parameters, except: s.id, wet: wet)
            var chosen: (String, [ParameterID: Double])? = nil
            for depth in 0..<2 where full.score < 3 {
                let start = chosen
                for (name, extra) in options {
                    var base = start?.1 ?? [:]
                    if let start, extra.keys.contains(where: { start.1[$0] != nil }) { continue }
                    for (k, v) in extra { base[k] = v }
                    var a = base, b = base; a[s.id] = s.minimum; b[s.id] = s.maximum
                    let alt = KD.delta(measure(d, a), measure(d, b))
                    if alt.score > full.score { full = alt; chosen = ((start.map { $0.0 + ", " } ?? "") + name, base); ctx = " (with \(chosen!.0))" }
                    if full.score >= 3 { break }
                }
                if depth == 0 && chosen == nil { break }
            }
        }
        let flag = full.score < 1.5 ? "WEAK" : (full.score < 3 ? "low " : "    ")
        print("  \(flag) \(s.label.padding(toLength: 14, withPad: " ", startingAt: 0)) min→max: \(full.text)  | min→mid score \(String(format: "%.1f", half.score))\(ctx)")
        if full.score < 3 { weak.append("\(d.displayName)\(listed ? "" : " [retired]") \(s.label): score \(String(format: "%.2f", full.score))  \(full.text)\(ctx)") }
    }
}
print("\nWEAK / LOW (score under 3: dB, or cents/4):")
for w in weak { print("  " + w) }
