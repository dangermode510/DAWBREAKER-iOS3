#!/bin/sh
# Paint tool, the pure rules, on Linux (no Xcode): compiles Model/PaintStroke.swift and
# Tests/PaintStrokeSelfTest.swift, runs them, then times a long stroke (CPU).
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
