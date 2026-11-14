import Foundation
// RED CLIP and CONSOLE E: each continuous control audited by Taper (READOUT, TRAVEL, EVEN,
// RESPONSE) on the real DSP (ClipDSP through its shared parameter memory, as the face writes it;
// ChannelStripDSP through setParameter, as its processor does), 256-frame blocks, the program
// material in. The readout is the face's own (`RedClipStock.text`, `ConsoleEStock.text`), the
// travel the host's (`RedClipStock.parameters`, `ConsoleEStock.parameters`).
// KT_ONLY=RED CLIP|CONSOLE E for one, KT_SKIP=travel|response to leave a part out.
let env = ProcessInfo.processInfo.environment
let only = env["KT_ONLY"], skipPart = env["KT_SKIP"] ?? ""

/// One plug-in: its specs, its readout, a render, and its extra settings for a knob that does
/// nothing at the defaults.
struct Rig {
    let name: String
    let specs: [ParameterSpec]
    let text: (Int, Double) -> String
    let render: ([Double], (Int, Double)?, ([Float], [Float]), Bool) -> ([Float], [Float])
}

func blocks(_ input: ([Float], [Float]), jumpAt: Int, _ run: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int, Bool) -> Void) -> ([Float], [Float]) {
    var l = input.0, r = input.1
    let fl = UnsafeMutablePointer<Float>.allocate(capacity: Taper.frames), fr = UnsafeMutablePointer<Float>.allocate(capacity: Taper.frames)
    defer { fl.deallocate(); fr.deallocate() }
    var i = 0
    while i < l.count {
        let n = min(Taper.frames, l.count - i)
        for k in 0..<n { fl[k] = l[i + k]; fr[k] = r[i + k] }
        run(fl, fr, n, i == jumpAt)
        for k in 0..<n { l[i + k] = fl[k]; r[i + k] = fr[k] }
        i += n
    }
    return (l, r)
}

let redClip = Rig(name: "RED CLIP", specs: RedClipStock.parameters, text: { i, v in RedClipStock.text(Param(rawValue: i)!, Float(v)) }) { values, jump, input, instant in
    let shared = SharedState()
    for (i, v) in values.enumerated() { shared[Param(rawValue: i)!] = Float(v) }
    let dsp = ClipDSP(sampleRate: Taper.rate, shared: shared)
    dsp.songTime = -1; dsp.timelineFrame = -1
    return blocks(input, jumpAt: Taper.jumpFrame) { l, r, n, now in
        if now, let (k, v) = jump { shared[Param(rawValue: k)!] = Float(v); if instant { dsp.skipGlide() } }
        dsp.process(inL: UnsafePointer(l), inR: UnsafePointer(r), outL: l, outR: r, frames: n, gliding: 0)
    }
}

let consoleE = Rig(name: "CONSOLE E", specs: ConsoleEStock.parameters, text: { i, v in ConsoleEStock.text(StripParameter(rawValue: i)!, Float(v)) }) { values, jump, input, instant in
    let dsp = ChannelStripDSP(sampleRate: Taper.rate)
    for (i, v) in values.enumerated() { dsp.setParameter(StripParameter(rawValue: i)!, value: Float(v)) }
    dsp.reset()
    return blocks(input, jumpAt: Taper.jumpFrame) { l, r, n, now in
        if now, let (k, v) = jump { dsp.setParameter(StripParameter(rawValue: k)!, value: Float(v)); if instant { dsp.skipGlide() } }
        for i in 0..<n { let o = dsp.process(left: l[i], right: r[i]); l[i] = o.0; r[i] = o.1 }
        dsp.resetMeters()
    }
}

/// The settings a knob is heard in: the defaults, or the first single switch flip, then the
/// first other knob at an end, that brings it in (a compressor needs its threshold down, a
/// gate its range, an EQ band its gain).
func context(_ rig: Rig, _ pi: Int) -> ([Double], String?) {
    let s = rig.specs[pi]
    func heard(_ base: [Double]) -> Bool {
        var lo = base, hi = base
        lo[pi] = s.minimum; hi[pi] = s.maximum
        let x = rig.render(lo, nil, Taper.music, false), y = rig.render(hi, nil, Taper.music, false)
        return KD.db(Taper.power(y, minus: x) / max(Taper.power(x), 1e-12)) > -60
    }
    let defaults = rig.specs.map(\.defaultValue)
    if heard(defaults) { return (defaults, nil) }
    let stem = String(s.label.prefix(3))
    let order = rig.specs.indices.filter { $0 != pi }.sorted { (rig.specs[$0].label.hasPrefix(stem) ? 0 : 1) < (rig.specs[$1].label.hasPrefix(stem) ? 0 : 1) }
    for j in order where rig.specs[j].isSwitch {
        let o = rig.specs[j]
        for v in stride(from: o.minimum, through: o.maximum, by: 1) where v != defaults[j] {
            var b = defaults; b[j] = v
            if heard(b) { return (b, "\(o.label) \(rig.text(j, v))") }
        }
    }
    for j in order where !rig.specs[j].isSwitch {
        let o = rig.specs[j]
        for v in [o.maximum, o.minimum] where v != defaults[j] {
            var b = defaults; b[j] = v
            if heard(b) { return (b, "\(o.label) \(rig.text(j, v))") }
        }
    }
    return (defaults, nil)
}

var failed: [String] = []
var audited = 0, notesCount = 0
for rig in [redClip, consoleE] where only == nil || only == rig.name {
    print("== \(rig.name)")
    Taper.face = { s, v, _ in rig.specs.firstIndex(of: s).map { rig.text($0, v) } ?? s.formatted(v) }
    for (pi, s) in rig.specs.enumerated() where !s.isSwitch && s.unit != .steps {
        audited += 1
        var problems = Taper.readout(s)
        var line = "  reads " + [0.0, 0.5, 1.0].map { Taper.text(s, s.denormalized($0), context: nil) }.joined(separator: " | ")
        let even = KnobClass.isAmount(s)
        let (base, with) = context(rig, pi)
        if let with { line += "  (with \(with))" }
        if !skipPart.contains("travel") {
            let sw = Taper.sweep(even: even) { u in var b = base; b[pi] = s.denormalized(u); return rig.render(b, nil, Taper.music, false) }
            if sw.silent { line += "  travel n/a (no change on the program at the other defaults)" } else {
                line += "  moved " + sw.line
                for q in sw.problems {
                    if let why = KnobClass.travelExcuse(q, s, even: even, context: nil, renderSeconds: Double(Taper.count) / Taper.rate) { line += " (\(q): \(why))"; notesCount += 1; continue }
                    if let why = KnobClass.evenByConstruction[s.id], q.hasPrefix("uneven") || q.hasPrefix("dead low") || q.hasPrefix("falls back") { line += " (\(q): \(why))"; notesCount += 1; continue }
                    if !even, let why = KnobClass.quietByDesign[s.id], q.hasPrefix("flat") || q.hasPrefix("1 %") { line += " (\(q): \(why))"; notesCount += 1; continue }
                    problems.append(q)
                }
            }
        }
        if !skipPart.contains("response") {
            var rs = Taper.response { a, b, instant, input in
                var v = base; v[pi] = s.denormalized(a)
                return rig.render(v, b.map { (pi, s.denormalized($0)) }, input, instant)
            }
            line += rs.ms.map { String(format: "  response %.1f ms", $0) } ?? "  response n/a (keeps memory)"
            if rs.clickDB > -100 { line += String(format: " click %+.0f dB", rs.clickDB) }
            if let why = KnobClass.glideByDesign[s.id], !rs.problems.isEmpty { line += " (glide by design: \(why))"; rs.problems.removeAll() }
            for q in rs.problems {
                if q.hasPrefix("slow") && KnobClass.setsATime(s) { line += " (sets a time)"; continue }
                if q.hasPrefix("slow"), let why = KnobClass.settlesByDesign[s.id] { line += " (settles: \(why))"; continue }
                if let why = KnobClass.clickByDesign[s.id] { line += " (by design: \(why))"; continue }
                problems.append(q)
            }
        }
        print("  \(problems.isEmpty ? "ok  " : "FAIL") \(s.label) [\(s.id.rawValue)]\(even ? " (amount)" : "")\(line)")
        for q in problems { print("         \(q)") }
        if !problems.isEmpty { failed.append("\(rig.name) \(s.label) [\(s.id.rawValue)]") }
    }
}
print("R KNOB TAPER (RED CLIP, CONSOLE E): \(audited) knobs, \(failed.count) failing, \(notesCount) notes\(failed.isEmpty ? ": pass" : "")")
if !failed.isEmpty { exit(1) }
