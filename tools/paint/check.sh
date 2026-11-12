#!/bin/sh
# Paint tool, the pure rules, on Linux (no Xcode): compiles Model/PaintStroke.swift and
# Tests/PaintStrokeSelfTest.swift, runs them, then times a long stroke (CPU).
# Also R ROLL TAP (RollGeometry.noteTap: Pencil tap removes a note, only the Pointer plays one, the Pointer never deletes).
# And R ROLL TRIM (RollGeometry.trimZone / noteGrab: a trim area inside each end of every note).
# Usage: tools/paint/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
PaintStrokeSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("paint: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
// CPU: a 64-bar stroke at 1/64 notes, in 1,000 finger moves, against a busy region (4,096 notes
// checked per step, the worst case the roll's linear search meets). UI thread work, not audio.
var notes: [(Int, Double, Double)] = []
for i in 0..<4096 { notes.append((36 + i % 48, Double(i) * 0.0625, Double(i) * 0.0625 + 0.0625)) }
let t0 = Date()
var painter = PaintStroke.NotePainter(step: 0.0625, length: 0.0625, regionStart: 0, regionEnd: 256)
var last = 0.0, added = 0
for k in 1...1000 {
    let b = Double(k) * 0.256
    for c in PaintStroke.cells(fromBeat: last, pitch: 60, toBeat: b, pitch: 60 + k % 24, step: 0.0625) {
        if case .add = painter.paint(c, taken: { p, s, e in notes.contains { $0.0 == p && $0.1 < e && $0.2 > s } }) { added += 1 }
    }
    last = b
}
let ms = Date().timeIntervalSince(t0) * 1000
print(String(format: "paint CPU: %d notes painted, 1,000 moves in %.1f ms (%.3f ms per move; 60 Hz frame = 16.7 ms)", added, ms, ms / 1000))
if !failed.isEmpty || ms / 1000 > 2 { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/PaintStroke.swift" "$app/Tests/PaintStrokeSelfTest.swift" "$work/main.swift" -o "$work/paint"
"$work/paint"

# R ROLL TAP: a tap on a note with the Pencil removes it; only the Pointer plays a tapped note
# (RollGeometry.noteTap, Editors/RollKeyboard.swift; EditTool from Model/Regions.swift).
{ echo "import Foundation"
  awk '/^enum EditTool/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum RollGeometry/,/^}/' "$app/Editors/RollKeyboard.swift"
  cat <<'SWIFT'
var bad: [String] = []
if RollGeometry.noteTap(tool: .pencil) != .delete { bad.append("a Pencil tap on a note must remove it") }
if RollGeometry.noteTap(tool: .pointer) != .select(audition: true) { bad.append("a Pointer tap must select and play the note, never delete it") }
if EditTool.allCases.contains(where: { $0 != .pencil && RollGeometry.noteTap(tool: $0) == .delete }) { bad.append("only the Pencil may remove a tapped note") }
if EditTool.allCases.contains(where: { $0 != .pointer && RollGeometry.noteTap(tool: $0) == .select(audition: true) }) { bad.append("only the Pointer may play a tapped note") }
for b in bad { print("  FAIL R ROLL TAP: " + b) }
print("roll note taps: \(4 - bad.count) passed, \(bad.count) failed")
if !bad.isEmpty { exit(1) }
SWIFT
} > "$work/rolltap.swift"
"$swiftc" -O "$work/rolltap.swift" -o "$work/rolltap"
"$work/rolltap"

# R ROLL TRIM: every note has a trim area inside its start and end (a fingertip wide, at most a
# third of the note, so a tiny note still trims from both ends), wide notes draw their bands
# (RollGeometry.trimZone / noteGrab / showsTrimBands, Editors/RollKeyboard.swift).
{ echo "import Foundation"
  awk '/^enum EditTool/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum RollGeometry/,/^}/' "$app/Editors/RollKeyboard.swift"
  cat <<'SWIFT'
var bad: [String] = []
func expect(_ ok: Bool, _ msg: String) { if !ok { bad.append(msg) } }
expect(RollGeometry.trimZone(width: 60) == 16 && RollGeometry.trimZone(width: 12) == 4 && RollGeometry.trimZone(width: -5) == 0,
       "the trim area must be 16 pt, at most a third of the note, never negative")
expect(RollGeometry.noteGrab(x: 101, headX: 100, tailX: 200) == .head && RollGeometry.noteGrab(x: 115, headX: 100, tailX: 200) == .head,
       "a press inside the first 16 pt must trim the start")
expect(RollGeometry.noteGrab(x: 199, headX: 100, tailX: 200) == .tail && RollGeometry.noteGrab(x: 185, headX: 100, tailX: 200) == .tail,
       "a press inside the last 16 pt must trim the end")
expect(RollGeometry.noteGrab(x: 150, headX: 100, tailX: 200) == .body && RollGeometry.noteGrab(x: 117, headX: 100, tailX: 200) == .body,
       "the middle of a note must move it")
expect(RollGeometry.noteGrab(x: 105, headX: 100, tailX: 106) == .tail && RollGeometry.noteGrab(x: 101, headX: 100, tailX: 106) == .head, "a tiny note must still trim from both ends")
// Every note width 3 … 400 pt: head, body and tail areas meet in order and the body keeps a third.
for w in stride(from: 3.0, through: 400, by: 1) {
    let z = RollGeometry.trimZone(width: w)
    if z > w / 3 + 1e-9 || RollGeometry.noteGrab(x: w / 2, headX: 0, tailX: w) != .body { bad.append("width \(w): the middle third must move the note"); break }
}
expect(RollGeometry.showsTrimBands(width: 40) && !RollGeometry.showsTrimBands(width: 12), "wide notes show their trim bands, tiny ones don't")
// CPU: the hover test runs on every pointer move (UI thread).
let t0 = Date(); var n = 0
for i in 0..<2_000_000 { if RollGeometry.noteGrab(x: Double(i % 300), headX: 100, tailX: 200) == .tail { n += 1 } }
let ns = Date().timeIntervalSince(t0) / 2_000_000 * 1e9
if ns > 200 { bad.append("noteGrab took \(ns) ns a call (budget 200 ns)") }
for b in bad { print("  FAIL R ROLL TRIM: " + b) }
print("roll trim areas: \(bad.isEmpty ? "all" : "some") passed, \(bad.count) failed (noteGrab \(String(format: "%.1f", ns)) ns a call, \(n) tails)")
if !bad.isEmpty { exit(1) }
SWIFT
} > "$work/rolltrim.swift"
"$swiftc" -O "$work/rolltrim.swift" -o "$work/rolltrim"
"$work/rolltrim"
