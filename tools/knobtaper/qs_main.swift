import Foundation
// QUICK SAMPLER: each continuous knob (QSAuto, the knobs the face, Quick Track and automation
// share) audited by Taper (READOUT, TRAVEL, EVEN, RESPONSE) on the real engine, as the app runs
// it: a turn becomes a new patch published to the engine (QuickSamplerInstance.update), 256-frame
// blocks. The sample has a saw's harmonics at scattered phases (so every millisecond has
// some energy above 8 kHz for the click test to compare) with a forward loop, so held notes sustain; a
// four-note chord is struck every 0.23 s and held 0.22 s. The modulation slots are routed (velocity
// to volume, LFO 1 to pan, key to pitch, filter envelope to volume) so each AMOUNT has a target.
// KT_ONLY=key[,key…] (e.g. cutoff) for some knobs, KT_SKIP=travel|response to leave a part out.
let env = ProcessInfo.processInfo.environment
AudioRandom.fixedSeed = 1
let only = env["KT_ONLY"].map { $0.split(separator: ",").map(String.init) }, skipPart = env["KT_SKIP"] ?? ""

let sample: ClipBuffer = {
    let n = 48_000
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    // One 400-frame cycle (120 Hz) with a saw's harmonics (1/n, up to 20 kHz) at scattered
    // phases: the loop holds whole cycles, so it wraps without a step, and the top harmonics are
    // spread over the cycle instead of lining up into one edge.
    var cycle = [Double](repeating: 0, count: 400)
    var seed: UInt64 = 1
    for h in 1...166 {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let phase = Double(seed >> 11) / Double(1 << 53) * 2 * Double.pi
        for k in 0..<400 { cycle[k] += sin(2 * Double.pi * Double(h * k) / 400 + phase) / Double(h) }
    }
    // The level swells and falls once over the loop (the same at both loop points), so where a
    // note starts and where the region ends are heard.
    for i in 0..<n {
        let swell = Float(0.6 + 0.4 * cos(2 * Double.pi * Double(i - 9600) / 28_800))
        l[i] = Float(cycle[i % 400] * 0.25) * swell
        r[i] = Float(cycle[(i + 100) % 400] * 0.22) * swell
    }
    return ClipBuffer(frames: n, left: l, right: r)
}()
let runtime = QSRuntime(buffer: sample, sliceFrames: [])
/// For the click test: the same loop as a pure 120 Hz sine, so a step in level, pan or tone shows
/// above 8 kHz instead of hiding under the saw's own top harmonics (as effects play Taper.lowSine).
let sineRuntime: QSRuntime = {
    let n = sample.frames
    let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
    for i in 0..<n { let x = Float(sin(2 * Double.pi * Double(i % 400) / 400) * 0.25); l[i] = x; r[i] = x }
    return QSRuntime(buffer: ClipBuffer(frames: n, left: l, right: r), sliceFrames: [])
}()

let basePatch: QSPatch = {
    var p = QSPatch()
    p.mode = .classic
    p.loop = .forward; p.loopStart = 0.2; p.loopEnd = 0.8
    p.cutoff = 2000          // the filter stays off until a knob needs it; then it has room both ways
    let routes: [(QSModSource, QSModTarget)] = [(.velocity, .volume), (.lfo1, .pan), (.keyPosition, .pitch), (.filterEnv, .volume)]
    for (i, r) in routes.enumerated() { p.mods[i].source = r.0; p.mods[i].target = r.1; p.mods[i].amount = 0 }
    p.sanitize()
    return p
}()
let specs = QSAuto.specs
func patch(_ values: [Double]) -> QSPatch {
    var p = basePatch
    for a in QSAuto.allCases { a.set(values[a.rawValue], in: &p) }
    return p
}

/// The notes over the render, by block: struck every 0.23 s (on C, then F) and held 0.22 s, so a
/// chord is sounding at full level when the knob jumps (0.4 s) and none starts or ends within 45 ms of it.
let played: [Int: [AUv3Unit.MIDIEventBytes]] = {
    var out: [Int: [AUv3Unit.MIDIEventBytes]] = [:]
    func add(_ frame: Int, _ status: UInt8, _ key: Int, _ vel: Int) {
        out[frame / Taper.frames, default: []].append(.init(sampleOffset: Int32(frame % Taper.frames), length: 3, b0: status, b1: UInt8(key), b2: UInt8(vel)))
    }
    var f = 0, strike = 0
    while f < Taper.count {
        for key in [48, 55, 60, 64].map({ $0 + (strike % 2) * 5 }) { add(f, 0x90, key, 100); if f + 10_500 < Taper.count { add(f + 10_500, 0x80, key, 0) } }
        f += 11_000; strike += 1
    }
    for k in out.keys { out[k]!.sort { $0.sampleOffset < $1.sampleOffset } }
    return out
}()

func render(_ base: [Double], _ set: (Int, Double)?, jump: (Int, Double)? = nil, instant: Bool = false, sine: Bool = false) -> ([Float], [Float]) {
    let runtime = sine ? sineRuntime : runtime
    var values = base
    if let (i, v) = set { values[i] = v }
    let e = QuickSamplerEngine()
    let clock = HostClockBox()
    clock.sampleRate = Taper.rate
    e.prepare(sampleRate: Taper.rate, maximumFrames: Taper.frames, clock: clock)
    e.publish(QSParams(patch(values), frames: sample.frames), runtime: runtime)
    var l = [Float](repeating: 0, count: Taper.count), r = l
    let fl = UnsafeMutablePointer<Float>.allocate(capacity: Taper.frames), fr = UnsafeMutablePointer<Float>.allocate(capacity: Taper.frames)
    let ev = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 64)
    defer { fl.deallocate(); fr.deallocate(); ev.deallocate() }
    var i = 0
    while i < Taper.count {
        if let (k, v) = jump, i == Taper.jumpFrame {
            values[k] = v
            e.publish(QSParams(patch(values), frames: sample.frames), runtime: runtime)
            if instant { e.skipGlide() }
        }
        let n = min(Taper.frames, Taper.count - i)
        let m = played[i / Taper.frames] ?? []
        for (k, x) in m.enumerated() { ev[k] = x }
        e.render(StereoBlock(left: fl, right: fr, frames: n), midi: ev, midiCount: m.count)
        for k in 0..<n { l[i + k] = fl[k]; r[i + k] = fr[k] }
        i += n
    }
    return (l, r)
}

/// The settings a knob is heard in: the defaults, or with FILTER on, or another knob at an end.
func context(_ pi: Int) -> ([Double], String?) {
    let s = specs[pi]
    func heard(_ base: [Double]) -> Bool {
        let a = render(base, (pi, s.minimum)), b = render(base, (pi, s.maximum))
        return KD.db(Taper.power(b, minus: a) / max(Taper.power(a), 1e-12)) > -60
    }
    let defaults = QSAuto.allCases.map { $0.value(in: basePatch) }
    if heard(defaults) { return (defaults, nil) }
    var tries: [(Int, Double)] = specs.indices.filter { $0 != pi && specs[$0].isSwitch }.map { ($0, defaults[$0] >= 0.5 ? 0 : 1) }
    tries += specs.indices.filter { $0 != pi && !specs[$0].isSwitch }.flatMap { j in [specs[j].maximum, specs[j].minimum].filter { $0 != defaults[j] }.map { (j, $0) } }
    let filter = QSAuto.filterOn.rawValue
    for (j, v) in tries {
        var b = defaults
        b[j] = v
        if heard(b) { return (b, "\(specs[j].label) \(specs[j].formatted(v))") }
        if j != filter && defaults[filter] < 0.5 {        // a filter knob that needs the filter on too
            b[filter] = 1
            if heard(b) { return (b, "FILTER ON, \(specs[j].label) \(specs[j].formatted(v))") }
        }
    }
    return (defaults, nil)
}

var failed: [String] = []
var audited = 0, notesCount = 0
print("== QUICK SAMPLER")
for a in QSAuto.allCases where only == nil || only!.contains(a.key) {
    let s = a.spec
    guard !s.isSwitch else { continue }
    let pi = a.rawValue
    audited += 1
    var problems = Taper.readout(s)
    var line = "  reads " + [0.0, 0.5, 1.0].map { Taper.text(s, s.denormalized($0), context: nil) }.joined(separator: " | ")
    let even = KnobClass.isAmount(s)
    let (base, with) = context(pi)
    if let with { line += "  (with \(with))" }
    if !skipPart.contains("travel") {
        let sw = Taper.sweep(even: even) { u in render(base, (pi, s.denormalized(u))) }
        if sw.silent { line += "  travel n/a (no change on held notes at the other defaults)" } else {
            line += "  moved " + sw.line
            for q in sw.problems {
                if let why = KnobClass.travelExcuse(q, s, even: even, context: nil, renderSeconds: 0.25) { line += " (\(q): \(why))"; notesCount += 1; continue }
                if let why = KnobClass.evenByConstruction[s.id], q.hasPrefix("uneven") || q.hasPrefix("dead low") || q.hasPrefix("falls back") { line += " (\(q): \(why))"; notesCount += 1; continue }
                if !even, let why = KnobClass.quietByDesign[s.id], q.hasPrefix("flat") || q.hasPrefix("1 %") { line += " (\(q): \(why))"; notesCount += 1; continue }
                problems.append(q)
            }
        }
    }
    if !skipPart.contains("response") {
        var rs = Taper.response { x, y, instant, input in
            render(base, (pi, s.denormalized(x)), jump: y.map { (pi, s.denormalized($0)) }, instant: instant, sine: input.0 == Taper.lowSine.0)
        }
        line += rs.ms.map { String(format: "  response %.1f ms", $0) } ?? "  response n/a (keeps memory)"
        if rs.clickDB > -100 { line += String(format: " click %+.0f dB", rs.clickDB) }
        if let why = KnobClass.glideByDesign[s.id], !rs.problems.isEmpty { line += " (glide by design: \(why))"; rs.problems.removeAll() }
        for q in rs.problems {
            if q.hasPrefix("slow") && KnobClass.setsATime(s) { line += " (sets a time)"; continue }
            if q.hasPrefix("slow") && KnobClass.setsAPitch(s) { line += " (sets a pitch: heard at once; the sample's playback phase keeps the move)"; continue }
            if q.hasPrefix("slow"), let why = KnobClass.settlesByDesign[s.id] { line += " (settles: \(why))"; continue }
            if let why = KnobClass.clickByDesign[s.id] { line += " (by design: \(why))"; continue }
            problems.append(q)
        }
    }
    print("  \(problems.isEmpty ? "ok  " : "FAIL") \(s.label) [\(s.id.rawValue)]\(even ? " (amount)" : "")\(line)")
    for q in problems { print("         \(q)") }
    if !problems.isEmpty { failed.append("QUICK SAMPLER \(s.label) [\(s.id.rawValue)]") }
}
print("R KNOB TAPER (QUICK SAMPLER): \(audited) knobs, \(failed.count) failing, \(notesCount) notes\(failed.isEmpty ? ": pass" : "")")
if !failed.isEmpty { exit(1) }
