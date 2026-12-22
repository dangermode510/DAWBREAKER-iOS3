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

print("3. Note HUD and keys (Editors/NoteHUD.swift)")
// Every ring writes what it reads, from its first step to its last, on one note or many.
var ringMiss: [String] = []
for p in NoteParam.allCases {
    let r = p.range
    for t in [0.0, 0.01, 0.37, 0.5, 1.0] {
        let v = r.lowerBound + t * (r.upperBound - r.lowerBound)
        var n = n0
        p.apply(v, from: n0, primary: n0, to: &n)
        if abs(p.value(n) - v) > 1e-9 { ringMiss.append("\(p.rawValue) \(v) reads \(p.value(n))") }
    }
}
report("Rings read back what they set (\(NoteParam.allCases.count) rings × 5 places)", ringMiss.isEmpty ? "all" : ringMiss.joined(separator: ", "))
require(ringMiss.isEmpty, "HUD rings: \(ringMiss)")
// Pitch and Time move every picked note alike; the rest set one value on all of them.
var chord = n1; chord.pitchShift = 0.5; chord.move = 0.02
var moved = chord
NoteParam.pitch.apply(2, from: chord, primary: n0, to: &moved)
NoteParam.time.apply(0.05, from: moved, primary: n0, to: &moved)
var drifted = chord
NoteParam.drift.apply(0.25, from: chord, primary: n0, to: &drifted)
report("Pitch +2 / Time +50 ms on a second picked note (was +0.5 st, +20 ms)", "\(f(moved.pitchShift, 2)) st, \(f(moved.move * 1000, 0)) ms; Drift sets \(f(drifted.drift, 2))")
require(abs(moved.pitchShift - 2.5) < 1e-9 && abs(moved.move - 0.07) < 1e-9 && drifted.drift == 0.25, "HUD relative rings")
// The Pitch ring lands the note to the cent: +0.37 st heard as +0.37 st.
let fine = render(edited(0) { NoteParam.pitch.apply(0.37, from: $0, primary: $0, to: &$0) })
let fineHeard = midi(fine, 0.25, 0.6, near: n0.pitch + 0.37) - n0.pitch
report("Pitch ring +0.37 st heard as", "\(f(fineHeard * 100, 1)) c")
require(abs(fineHeard - 0.37) < 0.03, "HUD Pitch +0.37: \(fineHeard)")
// ↑ ↓ and ▲ ▼: snap off moves exactly a semitone (cents kept); semitone snap lands on the next
// note; scale snap on the next note of the scale; ⇧ an octave exactly.
var up = doc; up.nudgePitch([ids[0]], steps: 1, snap: false)
var upSnap = doc; upSnap.nudgePitch([ids[0]], steps: 1, snap: true)
var downSnap = doc; downSnap.nudgePitch([ids[0]], steps: -1, snap: true)
var upScale = doc; upScale.nudgePitch([ids[0]], steps: 1, snap: true, mask: cMinor)
var oct = doc; oct.nudgePitch([ids[0]], steps: 12, snap: false)
let ups = [up, upSnap, downSnap, upScale, oct].map { $0.notes[0].targetPitch }
report("A3 +30 c: ↑ free / ↑ semi / ↓ semi / ↑ C minor (B♭) / ⇧↑", ups.map { f($0, 2) }.joined(separator: " / "))
require(abs(ups[0] - (n0.pitch + 1)) < 1e-9 && ups[1] == 58 && ups[2] == 57 && ups[3] == 58 && abs(ups[4] - (n0.pitch + 12)) < 1e-9,
        "nudge: \(ups)")
let upHeard = midi(render(upSnap), 0.25, 0.6, near: 58)
report("↑ semi heard at", "\(f(upHeard, 3)) (58)")
require(abs(upHeard - 58) < 0.05, "↑ heard at \(upHeard)")
// The HUD sits under the notes; with no room under, beside them; never over a picked note.
let area = CGSize(width: 800, height: 400), hudBox = CGSize(width: 372, height: 150)
let mid = CGRect(x: 100, y: 120, width: 80, height: 14)
let low = CGRect(x: 100, y: 330, width: 80, height: 14)
let lowRight = CGRect(x: 600, y: 330, width: 150, height: 14)
let placed = [[mid], [low], [lowRight], [mid, low]].map { NoteHUDPlace.origin(notes: $0, hud: hudBox, area: area)! }
let covers = zip([[mid], [low], [lowRight], [mid, low]], placed).contains { notes, o in
    notes.contains { $0.intersects(CGRect(origin: o, size: hudBox)) }
}
let gone = NoteHUDPlace.origin(notes: [CGRect(x: 900, y: 10, width: 40, height: 14)], hud: hudBox, area: area)
report("HUD under / beside right / beside left / under a chord; off screen", placed.map { "(\(Int($0.x)), \(Int($0.y)))" }.joined(separator: " ") + "; \(gone == nil ? "hidden" : "shown")")
require(!covers && placed[0].y > mid.maxY && placed[1].x > low.maxX && placed[2].x + hudBox.width < lowRight.minX && gone == nil, "HUD place: \(placed)")

print("4. Flex Pitch (Model/FlexPitch.swift): fine pitch, drift in / out, hot spots, resets, MIDI")
// Fine: the cents inside the semitone, set absolutely on every picked note, heard to the cent.
var fineNote = n0
NoteParam.fine.apply(-20, from: n0, primary: n0, to: &fineNote)
let fineTarget = n0.pitch.rounded() - 0.20
let fineHeardAt = midi(render(edited(0) { NoteParam.fine.apply(-20, from: $0, primary: $0, to: &$0) }), 0.25, 0.6, near: fineTarget)
report("Fine −20 ¢ on A3 +30 ¢: target / heard", "\(f(fineNote.targetPitch, 3)) / \(f(fineHeardAt, 3)) (\(f(fineTarget, 3)))")
require(abs(fineNote.targetPitch - fineTarget) < 1e-9 && abs(fineNote.fineCents + 20) < 1e-9 && abs(fineHeardAt - fineTarget) < 0.03,
        "Fine: \(fineNote.targetPitch) heard \(fineHeardAt)")
var fineChord = n1; fineChord.pitchShift = 0.5
var fineChordSet = fineChord
NoteParam.fine.apply(10, from: fineChord, primary: n0, to: &fineChordSet)
require(abs(fineChordSet.fineCents - 10) < 1e-9 && abs(fineChordSet.targetPitch.rounded() - fineChord.targetPitch.rounded()) < 1e-9,
        "Fine on a second note keeps its semitone: \(fineChordSet.targetPitch)")
// Drift in / out: a note scooping up 100 ¢ into A3 over 100 ms, then steady, then falling 100 ¢.
let hop = NoteTuneDoc.standardHop
var scoopCents: [Int16] = []
for i in 0..<60 {
    let t = Double(i) * hop
    let c: Double = t < 0.1 ? 5600 + 1000 * t : (t > 0.5 ? 5700 - 1000 * (t - 0.5) : 5700)
    scoopCents.append(Int16(c.rounded()))
}
var scoop = TunedNote(start: 0, end: 0.6, pitch: 57, cents: scoopCents)
func dev(_ n: TunedNote, _ i: Int) -> Double { abs((n.editedLine(hop: hop)[i] ?? 57) - 57) }
let asSung = (dev(scoop, 1), dev(scoop, 30), dev(scoop, 58))
scoop.driftIn = 0; scoop.driftOut = 2
let shaped = (dev(scoop, 1), dev(scoop, 30), dev(scoop, 58))
report("Scoop / middle / fall off centre: as sung → Drift In 0, Out 200 %",
       "\(f(asSung.0 * 100, 0)) / \(f(asSung.1 * 100, 0)) / \(f(asSung.2 * 100, 0)) ¢ → \(f(shaped.0 * 100, 0)) / \(f(shaped.1 * 100, 0)) / \(f(shaped.2 * 100, 0)) ¢")
require(shaped.0 < asSung.0 * 0.15 && abs(shaped.1 - asSung.1) < 1e-9 && shaped.2 > asSung.2 * 1.7 && scoop.soundEdited,
        "drift in / out: \(asSung) → \(shaped)")
// The renderer hears them: the E4 note's control line changes at its edges, not in its middle.
let frames = phrase.count
let e4 = doc.notes[2]
var edges = doc; edges.update([e4.id]) { $0.driftIn = 0; $0.driftOut = 2 }
let plain = NoteTuneDSP.controls(doc: edited(2) { $0.pitchShift = 1e-5 }, frames: frames, sampleRate: rate)
let shapedC = NoteTuneDSP.controls(doc: edges, frames: frames, sampleRate: rate)
func hopAt(_ s: Double) -> Int { Int(s * rate) / NoteTuneDSP.controlHop }
let edgeMoved = abs(shapedC.semis[hopAt(e4.start + 0.03)] - plain.semis[hopAt(e4.start + 0.03)])
    + abs(shapedC.semis[hopAt(e4.end - 0.03)] - plain.semis[hopAt(e4.end - 0.03)])
let midMoved = abs(shapedC.semis[hopAt((e4.start + e4.end) / 2)] - plain.semis[hopAt((e4.start + e4.end) / 2)])
report("E4 Drift In 0 / Out 200 %: control moved at edges / middle", "\(f(Double(edgeMoved) * 100, 1)) / \(f(Double(midMoved) * 100, 2)) ¢")
require(edgeMoved > 0.02 && midMoved < 0.002, "drift edges in the renderer: edges \(edgeMoved), middle \(midMoved)")
// Split keeps the scoop on the first half, the fall on the second; join takes the last fall.
var sd = NoteTuneDoc(); sd.notes = [scoop]
let halfID = sd.split(scoop.id, at: 0.3)
require(halfID != nil && sd.notes[0].driftIn == 0 && sd.notes[0].driftOut == 1 && sd.notes[1].driftIn == 1 && sd.notes[1].driftOut == 2,
        "split drift edges")
_ = sd.join(Set(sd.notes.map(\.id)))
require(sd.notes.count == 1 && sd.notes[0].driftIn == 0 && sd.notes[0].driftOut == 2, "join drift edges")
// Songs saved before drift in / out open with both as sung.
var legacy = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(n0)) as! [String: Any]
legacy["driftIn"] = nil; legacy["driftOut"] = nil
let opened = try? JSONDecoder().decode(TunedNote.self, from: JSONSerialization.data(withJSONObject: legacy))
require(opened?.driftIn == 1 && opened?.driftOut == 1 && opened?.pitch == n0.pitch && opened?.cents == n0.cents, "old notes decode")
report("Split / join keep the scoop and the fall; old songs open", "yes")
// Every Reset item takes off exactly its own edit; Reset All every one.
var busy = n0
busy.pitchShift = 2; busy.drift = 0.3; busy.driftIn = 0.2; busy.driftOut = 1.8; busy.vibrato = 0; busy.formant = 3; busy.gain = -6; busy.move = 0.05; busy.stretch = 1.5
var resetMiss: [String] = []
for r in NoteReset.allCases {
    var n = busy; r.apply(to: &n)
    let ok: Bool
    switch r {
    case .pitch: ok = n.pitchShift == 0 && n.formant == 3 && n.gain == -6
    case .drift: ok = n.drift == 1 && n.driftIn == 1 && n.driftOut == 1 && n.pitchShift == 2
    case .vibrato: ok = n.vibrato == 1 && n.drift == 0.3
    case .formant: ok = n.formant == 0 && n.gain == -6
    case .gain: ok = n.gain == 0 && n.formant == 3
    case .time: ok = n.move == 0 && n.stretch == 1 && n.pitchShift == 2
    case .all: ok = !n.isEdited
    }
    if !ok || !r.applies(to: busy) || r.applies(to: n) { resetMiss.append(r.rawValue) }
}
report("Reset items (\(NoteReset.allCases.count)) each take off their own edit", resetMiss.isEmpty ? "all" : resetMiss.joined(separator: ", "))
require(resetMiss.isEmpty, "resets: \(resetMiss)")
// Hot spots: six on a block big enough, each where it belongs, none on a small block.
let block = CGRect(x: 100, y: 100, width: 160, height: 16)
let spotsHit = FlexHotSpot.allCases.allSatisfy { FlexHotSpot.at($0.point(in: block), in: block) == $0 }
let middle = FlexHotSpot.at(CGPoint(x: block.midX, y: block.midY), in: block)
let small = FlexHotSpot.at(FlexHotSpot.fine.point(in: CGRect(x: 0, y: 0, width: 40, height: 16)), in: CGRect(x: 0, y: 0, width: 40, height: 16))
let corners = FlexHotSpot.driftIn.point(in: block).y == block.minY && FlexHotSpot.formant.point(in: block).x > block.midX
    && FlexHotSpot.level.point(in: block).y == block.maxY
report("Hot spots: each found where drawn / middle of block / small block", "\(spotsHit ? "yes" : "no") / \(middle == nil ? "none" : "hit") / \(small == nil ? "none" : "hit")")
require(spotsHit && middle == nil && small == nil && corners, "hot spots")
// Create MIDI Track from Flex Pitch Data: each sung note on its edited semitone, time and length,
// once per pass, cut to the region; velocity from loudness.
var midiDoc = doc
midiDoc.update([ids[0]]) { $0.pitchShift = 2 }        // A3 +30 ¢ → B3 +30 ¢ → MIDI 59
midiDoc.update([ids[1]]) { $0.move = 0.1 }
let bps = 2.0 // 120 BPM: two beats a second
let one = FlexPitchMIDI.notes(midiDoc, beat: { 4 + $0 * bps }, shifts: [0], lo: 4, hi: 4 + 4 * bps)
let pitches = one.map(\.pitch)
let c4Moved = one.count > 1 ? one[1].startBeats - (4 + doc.notes[1].start * bps) : 0
let looped = FlexPitchMIDI.notes(midiDoc, beat: { 4 + $0 * bps }, shifts: [0, 8], lo: 4, hi: 4 + 1.5 * bps + 8)
report("MIDI notes / pitches / C4 moved 0.1 s (beats) / looped + cut", "\(one.count) / \(pitches) / \(f(c4Moved, 3)) / \(looped.count)")
require(pitches == [59, 60, 64, 55] && abs(c4Moved - 0.2) < 1e-9 && one.allSatisfy { $0.velocity >= 1 && $0.velocity <= 127 && $0.lengthBeats > 0 },
        "MIDI: \(one)")
// Looped twice and cut 1.5 s into the second pass: all four notes of the first, A3 and C4 (cut) of the second.
require(looped.allSatisfy { $0.startBeats + $0.lengthBeats <= 4 + 1.5 * bps + 8 + 1e-9 && $0.startBeats >= 4 } && looped.count == 6,
        "MIDI looped/cut: \(looped.map { ($0.pitch, $0.startBeats) })")
require(FlexPitchMIDI.velocity(levelDB: 0, gainDB: 0) == 127 && FlexPitchMIDI.velocity(levelDB: -48, gainDB: 0) == 1
        && FlexPitchMIDI.velocity(levelDB: -12, gainDB: -12) == FlexPitchMIDI.velocity(levelDB: -24, gainDB: 0), "MIDI velocity")
// The mode menu: Flex Pitch shows notes; the four Flex Time modes keep the waveform.
require(FlexEditorMode.pitch.showsNotes && FlexEditorMode.timeModes.count == 4 && !FlexEditorMode.timeModes.contains { $0.showsNotes },
        "Flex modes")

print(String(format: "audit took %.0f s", Date().timeIntervalSince(start)))
if failures.isEmpty { print("notespage: all limits met") } else {
    print("notespage: \(failures.count) limits missed")
    for m in failures { print("  FAIL " + m) }
}
exit(failures.isEmpty ? 0 : 1)
