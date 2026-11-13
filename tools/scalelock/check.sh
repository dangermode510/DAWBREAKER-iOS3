#!/bin/sh
# Scale Lock in the piano roll on Linux (no Xcode): the pure rules in Model/Scales.swift that
# decide where a moved, transposed or drawn note lands (R ROLL SCALE), source rules that every
# piano roll track snaps (Step Sequencer lane clips included) while a key change never
# re-pitches a lane, then times a large move drag (CPU).
# Usage: tools/scalelock/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{ echo "import Foundation"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  cat <<'SWIFT'
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }
let cMaj = MusicScale.named("major").mask(root: 0)
let dMin = MusicScale.named("minor").mask(root: 2)
func allIn(_ ps: [Int], _ m: UInt16) -> Bool { ps.allSatisfy { MusicScale.inScale($0, mask: m) } }
// Every drag distance, up and down, from every pitch: the notes land in the scale, never move
// against the finger, and a one-row drag always moves an in-scale note.
for m in [cMaj, dMin] {
    for p in 0...127 where MusicScale.inScale(p, mask: m) {
        for d in -24...24 {
            let q = MusicScale.movedPitches([p], by: d, mask: m)[0]
            if !MusicScale.inScale(q, mask: m) { check(false, "R ROLL SCALE: \(p) moved \(d) rows landed off the scale on \(q)"); continue }
            if p + d >= 0 && p + d <= 127 && ((d > 0 && q < p + d) || (d < 0 && q > p + d)) {
                check(false, "R ROLL SCALE: \(p) moved \(d) rows went against the finger to \(q)"); continue
            }
            if d != 0 && q == p && p + d >= 0 && p + d <= 127 { check(false, "R ROLL SCALE: \(p) moved \(d) rows stuck on its old pitch"); continue }
            passed += 1
        }
    }
}
// A chord moved together keeps its shape as closely as the scale allows.
check(MusicScale.movedPitches([60, 64, 67], by: 2, mask: cMaj) == [62, 67, 69], "R ROLL SCALE: C E G up two rows must land D G A")
check(MusicScale.movedPitches([60, 64, 67], by: 7, mask: cMaj) == [67, 71, 74], "R ROLL SCALE: C E G up a fifth stays a triad G B D")
check(MusicScale.movedPitches([60, 64], by: 1, mask: cMaj) == [62, 65], "R ROLL SCALE: C E up one row must land D F")
check(MusicScale.movedPitches([62, 65], by: -1, mask: cMaj) == [60, 64], "R ROLL SCALE: D F down one row must land C E")
check(MusicScale.movedPitches([61], by: 0, mask: cMaj) == [60], "R ROLL SCALE: an off-scale note moved sideways goes to the nearest scale note")
check(MusicScale.movedPitches([61, 63], by: 0, mask: 0) == [61, 63], "R ROLL SCALE: Scale Lock off leaves pitches alone")
check(MusicScale.movedPitches([60], by: 1, mask: 0) == [61], "R ROLL SCALE: Scale Lock off moves row by row")
check(MusicScale.movedPitches([127], by: 5, mask: cMaj) == [127], "R ROLL SCALE: moves stay in MIDI range at the top")
check(MusicScale.movedPitches([1], by: -5, mask: cMaj) == [0], "R ROLL SCALE: moves stay in MIDI range at the bottom")
// Arrow keys (one scale step) and drawn notes (nearest) use the same scale.
check(MusicScale.directedPitch(61, up: true, mask: cMaj) == 62 && MusicScale.directedPitch(61, up: false, mask: cMaj) == 60,
      "R ROLL SCALE: an arrow step walks to the next scale note its way")
check(MusicScale.directedPitch(127, up: true, mask: dMin) == 127 || MusicScale.inScale(MusicScale.directedPitch(127, up: true, mask: dMin), mask: dMin),
      "R ROLL SCALE: an arrow step past the top still lands in the scale")
check(MusicScale.fitPitch(61, mask: cMaj, previous: nil, taken: { $0 == 60 }) == 62, "R ROLL SCALE: a drawn C# on a sounding C goes up to D")
// Highlight and snap are one switch.
var k = MusicalKey(); k.root = 0; k.minor = false; k.scaleLock = false
check(k.highlightMask == 0, "R ROLL SCALE: Scale Lock off lights no rows")
k.scaleLock = true
check(k.highlightMask == cMaj, "R ROLL SCALE: Scale Lock on lights the key's rows")
print("scale lock: \(passed) passed, \(failed.count) failed")
for f in failed.prefix(20) { print("  FAIL " + f) }
// CPU: a 512-note selection dragged across 2,000 rows changes (UI thread, per drag step).
let chord = (0..<512).map { 24 + ($0 * 7) % 80 }
let t0 = Date()
var sink = 0
for s in 0..<2000 { sink &+= MusicScale.movedPitches(chord, by: (s % 49) - 24, mask: dMin).reduce(0, &+) }
let ms = Date().timeIntervalSince(t0) * 1000
print(String(format: "scale lock CPU: 512 notes x 2,000 drag steps in %.1f ms (%.4f ms per step; 60 Hz frame = 16.7 ms) [%d]", ms, ms / 2000, sink % 7))
if !failed.isEmpty || ms / 2000 > 1 { exit(1) }
SWIFT
} > "$work/main.swift"
"$swiftc" -O "$app/Model/Scales.swift" "$work/main.swift" -o "$work/scalelock"
"$work/scalelock"

# Source rules: the piano roll snaps every track it shows (its mask is the highlight mask, so a
# Step Sequencer lane clip lights AND snaps); a key change never re-pitches a sequencer lane; the
# move drag, arrows, Pencil, paste and stamp all read that mask.
bad=0
notes="$app/Model/Session+Notes.swift"; grid="$app/Editors/RollNoteGrid.swift"
grep -q 'func scaleLockMask(for trackID: UUID) -> UInt16 { project.key.highlightMask }' "$notes" || { echo "  FAIL R ROLL SCALE: scaleLockMask must equal the highlighted rows for every track"; bad=1; }
grep -q 'for t in p.tracks where !p.isSequencerRow(t.id)' "$notes" || { echo "  FAIL R ROLL SCALE: a key change must not re-pitch sequencer lanes"; bad=1; }
grep -q 'MusicScale.movedPitches(moved.map(\\.pitch), by: dPitch, mask: mask)' "$grid" || { echo "  FAIL R ROLL SCALE: the move drag must use movedPitches"; bad=1; }
grep -q 'MusicScale.directedPitch' "$notes" || { echo "  FAIL R ROLL SCALE: arrow transpose must use directedPitch"; bad=1; }
for f in addNote pasteNotes; do grep -A4 "func $f" "$notes" | grep -q 'scaleLock' || { echo "  FAIL R ROLL SCALE: $f must snap under Scale Lock"; bad=1; }; done
[ $(grep -c 'session.scaleLock' "$grid") -ge 4 ] || { echo "  FAIL R ROLL SCALE: Pencil, paint, stamp and move must read Scale Lock"; bad=1; }
echo "scale lock source rules: $([ $bad = 0 ] && echo passed || echo FAILED)"
exit $bad
