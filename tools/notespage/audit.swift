// The NOTES page measured through the note model and the renderer it plays (see check.sh).
// A sung-style phrase (NoteTuneSelfTest.voice: a buzzy source through vowel formants) has four
// notes: A3 sung 30 cents sharp and steady, C4 with a ±40 cent vibrato, E4 with a slow ±35 cent
// drift, and a short G3 that starts off the grid. Each inspector knob is turned the way the page
// turns it (the knob's travel mapped onto the note's range) and the clip is rendered and measured.
import Foundation

typealias T = NoteTuneSelfTest
let rate = T.rate
var failures: [String] = []
func report(_ name: String, _ value: String) { print("  " + name.padding(toLength: 58, withPad: " ", startingAt: 0) + value) }
func require(_ ok: Bool, _ msg: String) { if !ok { failures.append(msg) } }
func f(_ x: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f", x) }

let a3 = 220 * pow(2, 0.30 / 12)
let phrase = T.voice([
    .init(start: 0.10, length: 0.60, hz: a3),
    .init(start: 0.80, length: 0.80, hz: 261.63, vibHz: 5.5, vibCents: 40),
    .init(start: 1.70, length: 0.80, hz: 329.63, vibHz: 1.25, vibCents: 35),
    .init(start: 2.66, length: 0.25, hz: 196.0)
], seconds: 4.0)
guard let (doc, analysis) = T.detect(phrase) else { print("notespage: detection failed"); exit(1) }
let start = Date()
print("NOTES page audit (\(Int(rate)) Hz)")
report("Notes found (4 sung)", "\(doc.notes.count): " + doc.notes.map { "\(NoteTuneDoc.name(Int($0.pitch.rounded()))) \(f($0.start, 2))–\(f($0.end, 2)) s" }.joined(separator: ", "))
guard doc.notes.count == 4 else { print("notespage: expected 4 notes"); exit(1) }
let ids = doc.notes.map(\.id)
func idx(_ s: Double) -> Int { Int(s * rate) }

/// Pitch (MIDI) of x[from ..< from + 2048]: YIN (cumulative-mean-normalised difference, first dip
/// under 0.15, parabola through it), exact to a fraction of a cent on these voices.
func yin(_ x: [Float], _ from: Int, near: Double) -> Double {
    let hz = 440 * pow(2, (near - 69) / 12)
    let w = 2048, lo = Int(rate / (hz * 1.5)), hi = Int(rate / (hz / 1.5))
    var d = [Double](repeating: 0, count: hi + 2)
    for lag in 1...(hi + 1) {
        var s = 0.0
        for i in 0..<w { let v = Double(x[from + i] - x[from + i + lag]); s += v * v }
        d[lag] = s
    }
    var run = 0.0
    var c = [Double](repeating: 1, count: hi + 2)
    for lag in 1...(hi + 1) { run += d[lag]; c[lag] = run > 0 ? d[lag] * Double(lag) / run : 1 }
    var lag = lo
    while lag < hi && !(c[lag] < 0.15 && c[lag] <= c[lag + 1]) { lag += 1 }
    if lag >= hi { lag = (lo...hi).min { c[$0] < c[$1] }! }
    let a = c[lag - 1], b = c[lag], e = c[lag + 1]
    let den = a - 2 * b + e
    let shift = abs(den) > 1e-12 ? 0.5 * (a - e) / den : 0
    return T.midi(rate / (Double(lag) + shift))
}
/// Median pitch (MIDI) of `x` between two seconds.
func midi(_ x: [Float], _ a: Double, _ b: Double, near: Double) -> Double {
    var ps: [Double] = []
    var k = idx(a)
    while k + 2048 + Int(rate / 60) + 2 < idx(b) { ps.append(yin(x, k, near: near)); k += 300 }
    return ps.sorted()[ps.count / 2]
}
/// The pitch movement (rms cents) inside a span: 46 ms windows every 7 ms.
func movement(_ x: [Float], _ a: Double, _ b: Double, near: Double) -> Double {
    var ps: [Double] = []
    var k = idx(a)
    while k + 2048 + Int(rate / 60) + 2 < idx(b) { ps.append(yin(x, k, near: near)); k += 300 }
    let m = ps.reduce(0, +) / Double(ps.count)
    return (ps.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(ps.count)).squareRoot() * 100
}
/// Where the sound in [a, b) first rises over / last falls under 20 dB below its loudest 5 ms.
func span(_ x: [Float], _ a: Double, _ b: Double) -> (on: Double, off: Double) {
    let w = idx(0.005)
    var lv: [Double] = []
    var k = idx(a)
    while k + w <= idx(b) { lv.append(T.rms(x, from: k, to: k + w)); k += w }
    let top = lv.max() ?? 0
    let on = lv.firstIndex { $0 > top * 0.1 } ?? 0, off = lv.lastIndex { $0 > top * 0.1 } ?? 0
    return (a + Double(on * w) / rate, a + Double((off + 1) * w) / rate)
}
func render(_ d: NoteTuneDoc) -> [Float] { d.audible ? T.render(phrase, d, analysis) : phrase }
func edited(_ i: Int, _ change: (inout TunedNote) -> Void) -> NoteTuneDoc { var d = doc; d.update([ids[i]], change); return d }
func diffDB(_ x: [Float], _ y: [Float]) -> Double {
    var e = 0.0, r = 0.0
    for i in x.indices { let d = Double(x[i] - y[i]); e += d * d; r += Double(x[i] * x[i]) }
    return 10 * log10(max(e, 1e-30) / max(r, 1e-30))
}
let travel = stride(from: 0.0, through: 1.0, by: 0.05).map { $0 }
let shown = [0.0, 0.01, 0.25, 0.5, 0.75, 1.0]
/// A knob swept over its travel: `measure` at every 5 % and at 1 %, and the render at 1 % against 0 %.
func sweep(_ name: String, note: Int, set: (Double, inout TunedNote) -> Void, measure: ([Float], Double) -> Double,
           expect: (Double) -> Double, tolerance: Double, unit: String, rising: Bool = true, every: Int = 1) {
    var values: [Double: Double] = [:]
    var renders: [Double: [Float]] = [:]
    for t in Set(travel + shown) {
        let y = render(edited(note) { set(t, &$0) })
        values[t] = measure(y, t); renders[t] = y
    }
    report("\(name) at " + shown.map { "\(Int($0 * 100))" }.joined(separator: "/") + " %",
           shown.map { f(values[$0]!) }.joined(separator: " / ") + " " + unit)
    let curve = stride(from: 0, to: travel.count, by: every).map { values[travel[$0]]! }
    let steady = zip(curve, curve.dropFirst()).filter { rising ? $1 > $0 : $1 < $0 }.count
    let worst = (travel + shown).map { abs(values[$0]! - expect($0)) }.max()!
    let first = diffDB(renders[0.01]!, renders[0]!)
    report("   every \(5 * every) % step moves it / worst miss / 1 % vs 0 %", "\(steady) of \(curve.count - 1) / \(f(worst, 2)) \(unit) / \(f(first)) dB")
    require(steady == curve.count - 1, "\(name): only \(steady) of \(curve.count - 1) steps move it (" + curve.map { f($0, 2) }.joined(separator: " ") + ")")
    require(worst <= tolerance, "\(name): lands \(f(worst, 2)) \(unit) from where its readout says (limit \(tolerance))")
    require(first > -70, "\(name): 1 % sounds the same as 0 % (\(f(first)) dB)")
}

print("1. Inspector knobs (the selected note's values), whole travel")
let n0 = doc.notes[0], n1 = doc.notes[1], n2 = doc.notes[2], n3 = doc.notes[3]
// PITCH: −12 … +12 semitones; heard as exactly that interval from the note as sung.
sweep("PITCH (st from sung)", note: 0, set: { t, n in n.pitchShift = -12 + 24 * t },
      measure: { y, t in midi(y, 0.25, 0.6, near: n0.pitch - 12 + 24 * t) - n0.pitch }, expect: { -12 + 24 * $0 }, tolerance: 0.08, unit: "st")
let sungDrift = movement(phrase, 1.85, 2.45, near: n2.pitch), sungVib = movement(phrase, 0.95, 1.5, near: n1.pitch)
report("As sung: E4 drift / C4 vibrato movement", "\(f(sungDrift)) / \(f(sungVib)) c rms")
// DRIFT: 0 … 150 % of the slow movement.
sweep("DRIFT (c rms kept)", note: 2, set: { t, n in n.drift = 1.5 * t },
      measure: { y, _ in movement(y, 1.85, 2.45, near: n2.pitch) }, expect: { 1.5 * $0 * sungDrift }, tolerance: 0.3 * sungDrift + 3, unit: "c")
// VIBRATO: 0 … 200 % of the wobble.
sweep("VIBRATO (c rms kept)", note: 1, set: { t, n in n.vibrato = 2 * t },
      measure: { y, _ in movement(y, 0.95, 1.5, near: n1.pitch) }, expect: { 2 * $0 * sungVib }, tolerance: 0.25 * sungVib + 3, unit: "c")
// FORMANT: −12 … +12; the brightness moves, the pitch does not.
var formantPitch = 0.0
let c0 = T.centroid(phrase, from: idx(0.25))
sweep("FORMANT (brightness, % of sung)", note: 0, set: { t, n in n.formant = -12 + 24 * t },
      measure: { y, _ in formantPitch = max(formantPitch, abs(midi(y, 0.25, 0.6, near: n0.pitch) - n0.pitch) * 100); return T.centroid(y, from: idx(0.25)) / c0 * 100 },
      expect: { _ in 100 }, tolerance: 1000, unit: "%", every: 2)
let resynth = render(edited(0) { $0.pitchShift = 0.001 })
let resynthBright = T.centroid(resynth, from: idx(0.25)) / c0 * 100
report("   Re-synthesised but unchanged: brightness kept", "\(f(resynthBright)) %")
require(abs(resynthBright - 100) < 2, "re-synthesis changes the brightness: \(resynthBright) %")
report("   FORMANT: the pitch moves at most", "\(f(formantPitch)) c")
require(formantPitch < 8, "FORMANT moves the pitch \(formantPitch) c")
// LEVEL: −30 … +12 dB.
let r0 = T.rms(phrase, from: idx(0.25), to: idx(0.6))
sweep("LEVEL (dB)", note: 0, set: { t, n in n.gain = -30 + 42 * t },
      measure: { y, _ in 20 * log10(T.rms(y, from: idx(0.25), to: idx(0.6)) / r0) }, expect: { -30 + 42 * $0 }, tolerance: 0.5, unit: "dB")
// LENGTH: 25 … 400 % (the knob is in octaves of length: 50 % = as sung).
let sung3 = span(phrase, 2.55, 3.95)
sweep("LENGTH (% of sung)", note: 3, set: { t, n in n.stretch = pow(2, -2 + 4 * t) },
      measure: { y, _ in let s = span(y, 2.55, 3.95); return (s.off - s.on) / (sung3.off - sung3.on) * 100 },
      expect: { pow(2, -2 + 4 * $0) * 100 }, tolerance: 22, unit: "%")

print("2. Toolbar")
// SNAP / PITCH · TIME double tap: the note's centre onto the nearest semitone or scale note.
var snapped = doc; snapped.snapPitch([ids[0]], mask: 0)
let semi = midi(render(snapped), 0.25, 0.6, near: 57)
var minor = doc; let cMinor: UInt16 = [0, 2, 3, 5, 7, 8, 10].reduce(0) { $0 | 1 << UInt16($1) }
minor.snapPitch([ids[0]], mask: cMinor)
let inScale = midi(render(minor), 0.25, 0.6, near: 58)
report("SNAP SEMITONE (A3 +30 c) / SNAP SCALE C minor", "\(f(semi, 3)) (57) / \(f(inScale, 3)) (58, B♭3)")
require(abs(semi - 57) < 0.05 && abs(inScale - 58) < 0.05, "SNAP: \(semi), \(inScale)")
var dragSnap = doc
let dragged = NoteTuneDoc.nearest(n0.targetPitch + 2.3, mask: 0) - n0.targetPitch
dragSnap.update([ids[0]]) { $0.pitchShift += dragged }
let dragGoal = NoteTuneDoc.nearest(n0.targetPitch + 2.3, mask: 0)
report("SNAP on: a drag of 2.3 rows from A3 +30 c lands on", "\(f(midi(render(dragSnap), 0.25, 0.6, near: dragGoal), 3)) (\(Int(dragGoal)))")
require(abs(midi(render(dragSnap), 0.25, 0.6, near: dragGoal) - dragGoal) < 0.05, "SNAP drag")
// CORRECT: CENTRE and STRAIGHTEN across their travel, applied.
var centreLeft: [Double] = []
for c in travel { var d = doc; d.correct([ids[0]], centre: c, straighten: 0, mask: 0); centreLeft.append((midi(render(d), 0.25, 0.6, near: 57.2) - 57) * 100) }
report("CORRECT CENTRE 0/25/50/75/100 %: cents left of 30", [0, 5, 10, 15, 20].map { f(centreLeft[$0]) }.joined(separator: " / "))
let centreMiss = travel.indices.map { abs(centreLeft[$0] - (n0.pitch - 57) * 100 * (1 - travel[$0])) }.max()!
require(zip(centreLeft, centreLeft.dropFirst()).allSatisfy { $1 < $0 } && centreMiss < 3, "CORRECT CENTRE: \(centreLeft)")
var straightLeft: [Double] = []
for s in travel { var d = doc; d.correct([ids[2]], centre: 0, straighten: s, mask: 0); straightLeft.append(movement(render(d), 1.85, 2.45, near: n2.pitch)) }
report("CORRECT STRAIGHTEN 0/25/50/75/100 %: drift left (c)", [0, 5, 10, 15, 20].map { f(straightLeft[$0]) }.joined(separator: " / "))
require(zip(straightLeft, straightLeft.dropFirst()).allSatisfy { $1 < $0 + 0.3 } && straightLeft.last! < sungDrift * 0.3, "CORRECT STRAIGHTEN: \(straightLeft)")
// QUANTIZE: each GRID at 120 BPM, STRENGTH across its travel (G3 starts at 2.66 s).
for (name, grid) in [("1/4", 0.5), ("1/8", 0.25), ("1/16", 0.125), ("1/32", 0.0625)] {
    var starts: [Double] = []
    for k in [0.0, 0.25, 0.5, 0.75, 1.0] {
        var d = doc
        d.quantize([ids[3]], strength: k) { ($0 / grid).rounded() * grid }
        starts.append(span(render(d), 2.505, 3.95).on)
    }
    let goal = (n3.start / grid).rounded() * grid
    let off = span(phrase, 2.505, 3.95).on - n3.start
    report("QUANTIZE \(name) STRENGTH 0/25/50/75/100 %: start (s)", starts.map { f($0 - off, 3) }.joined(separator: " / ") + " → \(f(goal, 3))")
    let even = zip(starts, starts.dropFirst()).allSatisfy { goal > n3.start ? $1 > $0 : $1 < $0 }
    require(even && abs(starts.last! - off - goal) < 0.008, "QUANTIZE \(name): \(starts) to \(goal)")
}
// JOIN: two notes become one; a pitch move then moves both parts.
var joined = doc
let j = joined.join([ids[0], ids[1]])
if let j { joined.update([j]) { $0.pitchShift += 2 } }
let ja = midi(render(joined), 0.25, 0.6, near: n0.pitch + 2) - n0.pitch, jb = midi(render(joined), 1.0, 1.4, near: n1.pitch + 2) - n1.pitch
report("JOIN A3 + C4, then +2 st: both parts move", "\(joined.notes.count) notes, \(f(ja, 2)) / \(f(jb, 2)) st")
require(j != nil && joined.notes.count == 3 && abs(ja - 2) < 0.1 && abs(jb - 2) < 0.15, "JOIN: \(joined.notes.count), \(ja), \(jb)")
// SPLIT: the second half moves alone.
var split = doc
let half = split.split(ids[1], at: 1.2)
if let half { split.update([half]) { $0.pitchShift = -1 } }
let sa = midi(render(split), 0.9, 1.08, near: n1.pitch) - midi(phrase, 0.9, 1.08, near: n1.pitch)
let sb = midi(render(split), 1.27, 1.55, near: n1.pitch - 1) - midi(phrase, 1.27, 1.55, near: n1.pitch)
report("SPLIT C4 at 1.2 s, second half −1 st", "\(split.notes.count) notes, \(f(sa, 2)) / \(f(sb, 2)) st")
require(half != nil && split.notes.count == 5 && abs(sa) < 0.05 && abs(sb + 1) < 0.08, "SPLIT: \(sa), \(sb)")
// RESET: every edit off, the recording bit for bit.
var everything = doc
everything.update(Set(ids)) { $0.pitchShift = 1; $0.drift = 0.2; $0.vibrato = 1.7; $0.formant = 3; $0.gain = -4; $0.move = 0.02; $0.stretch = 1.3 }
var reset = everything; reset.reset(Set(ids))
let resetSame = render(reset) == phrase
report("RESET after every kind of edit: plays the recording", resetSame ? "bit-exact" : "differs")
require(resetSame && !reset.hasEdits, "RESET")
// A / B: A plays the recording, B the edits, which are kept.
var a = everything; a.bypass = true
let aSame = render(a) == phrase, bBack = diffDB(render(everything), phrase) > -20
report("A · ORIGINAL / B · EDITED", "\(aSame ? "recording" : "differs") / \(bBack ? "edits" : "no edits")")
require(aSame && bBack && a.hasEdits, "A/B")
// DETECT AGAIN: the same notes, no edits.
if let (again, _) = T.detect(phrase) {
    report("DETECT AGAIN: notes / edits", "\(again.notes.count) / \(again.hasEdits ? "kept" : "cleared")")
    require(again.notes.count == doc.notes.count && !again.hasEdits, "DETECT AGAIN")
}
// Double taps per tool: TIME back in place, DRIFT and VIBRATO toggle straight / as sung,
// FORMANT and LEVEL back to 0.
var t = everything; t.update(Set(ids)) { $0.move = 0; $0.stretch = 1 }
let timeBack = t.notes.allSatisfy { !$0.timeEdited }
var dr = doc; dr.update([ids[2]]) { $0.drift = $0.drift > 0.5 ? 0 : 1 }
let driftFlat = movement(render(dr), 1.85, 2.45, near: n2.pitch)
dr.update([ids[2]]) { $0.drift = $0.drift > 0.5 ? 0 : 1 }
let driftBack = render(dr) == phrase
var vb = doc; vb.update([ids[1]]) { $0.vibrato = $0.vibrato > 0.5 ? 0 : 1 }
let vibFlat = movement(render(vb), 0.95, 1.5, near: n1.pitch)
vb.update([ids[1]]) { $0.vibrato = $0.vibrato > 0.5 ? 0 : 1 }
let vibBack = render(vb) == phrase
var fl = everything; fl.update(Set(ids)) { $0.formant = 0; $0.gain = 0 }
let fgBack = fl.notes.allSatisfy { $0.formant == 0 && $0.gain == 0 }
report("Double tap: TIME back / DRIFT straight→sung / VIBRATO flat→sung",
       "\(timeBack ? "yes" : "no") / \(f(driftFlat)) c→\(driftBack ? "sung" : "differs") / \(f(vibFlat)) c→\(vibBack ? "sung" : "differs")")
report("Double tap: FORMANT and LEVEL back to 0", fgBack ? "yes" : "no")
require(timeBack && driftFlat < sungDrift * 0.3 && driftBack && vibFlat < sungVib * 0.45 && vibBack && fgBack, "double taps")

print(String(format: "audit took %.0f s", Date().timeIntervalSince(start)))
if failures.isEmpty { print("notespage: all limits met") } else {
    print("notespage: \(failures.count) limits missed")
    for m in failures { print("  FAIL " + m) }
}
exit(failures.isEmpty ? 0 : 1)
