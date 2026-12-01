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
  awk '/^enum ScaleFit/,/^}/' "$app/Model/ScaleFit.swift"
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
// Drawn notes (Pencil, Paint: fitPitch; Stamp Chord, paste: ScaleFit) in EVERY scale, every
// root, every row from 0 to 127, whatever is already sounding beside them and whichever way the
// melody went: the note lands in the scale, in MIDI range, on the nearest scale row.
struct MidiNote: Equatable { var id = UUID(); var pitch: Int; var startBeats: Double; var lengthBeats: Double; var velocity: Int
    var endBeats: Double { startBeats + lengthBeats } }
var drawn = 0
for sc in MusicScale.all {
    for root in 0..<12 {
        let m = sc.mask(root: root)
        let rows = (0...127).filter { MusicScale.inScale($0, mask: m) }
        for p in 0...127 {
            let nearest = rows.map { abs($0 - p) }.min() ?? 0
            for takenCase in 0..<4 {
                for previous in [nil, p - 5, p + 5] as [Int?] {
                    let q = MusicScale.fitPitch(p, mask: m, previous: previous) { t in
                        (takenCase & 1 != 0 && t < p) || (takenCase & 2 != 0 && t > p)
                    }
                    drawn += 1
                    if !(0...127).contains(q) || !MusicScale.inScale(q, mask: m) || abs(q - p) != nearest {
                        check(false, "R ROLL SCALE DRAW: \(sc.id) root \(root): a note drawn on row \(p) landed on \(q)")
                    }
                }
            }
        }
        // A stamped chord / pasted notes from any rows: every note ends in the scale.
        for low in stride(from: 0, through: 120, by: 7) {
            let chord = [0, 1, 4, 6, 7].map { MidiNote(pitch: min(127, low + $0), startBeats: 0, lengthBeats: 1, velocity: 100) }
            let fitted = ScaleFit.fit(chord, targets: Set(chord.map(\.id)), mask: m).notes
            if !fitted.allSatisfy({ MusicScale.inScale($0.pitch, mask: m) && (0...127).contains($0.pitch) }) {
                check(false, "R ROLL SCALE DRAW: \(sc.id) root \(root): a stamped / pasted chord from \(low) left a note off the scale")
            }
        }
    }
}
check(drawn > 0, "R ROLL SCALE DRAW: no drawn notes were checked")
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
grep -qF '(project.playsBreaKing(trackID) || project.playsQuickSamplerSlices(trackID)) ? 0 : project.key.highlightMask' "$notes" || { echo "  FAIL R ROLL SCALE: scaleLockMask must equal the highlighted rows for every track except BreaKing and Karate Sampler (their notes address pads)"; bad=1; }
grep -q 'for t in p.tracks where !p.isPadTrack(t.id)' "$notes" || { echo "  FAIL R ROLL SCALE: a key change must not re-pitch sequencer lanes or BreaKing's pads"; bad=1; }
grep -q 'MusicScale.movedPitches(moved.map(\\.pitch), by: dPitch, mask: mask)' "$grid" || { echo "  FAIL R ROLL SCALE: the move drag must use movedPitches"; bad=1; }
grep -q 'MusicScale.directedPitch' "$notes" || { echo "  FAIL R ROLL SCALE: arrow transpose must use directedPitch"; bad=1; }
for f in addNote pasteNotes; do grep -A4 "func $f" "$notes" | grep -q 'scaleLock' || { echo "  FAIL R ROLL SCALE: $f must snap under Scale Lock"; bad=1; }; done
[ $(grep -c 'session.scaleLock' "$grid") -ge 4 ] || { echo "  FAIL R ROLL SCALE: Pencil, paint, stamp and move must read Scale Lock"; bad=1; }
# Every way the roll puts a note down goes through Scale Lock: Pencil (tap and drawn), Paint,
# Stamp Chord (the outline before the lift too), paste, and Session.addNote.
grep -q 'p = session.scaleLockPitch(p, startBeats: start' "$grid" || { echo "  FAIL R ROLL SCALE: a Pencil note must snap"; bad=1; }
grep -q 'c.pitch = session.scaleLockPitch(c.pitch' "$grid" || { echo "  FAIL R ROLL SCALE: a painted note must snap"; bad=1; }
grep -q 'return ScaleFit.fit(raw, targets: Set(raw.map(\\.id)), mask: session.scaleLockMask(for: track.id)).notes' "$grid" || { echo "  FAIL R ROLL SCALE: Stamp Chord must fit its notes"; bad=1; }
grep -q 'for p in Set(stampNotes(at).map(\\.pitch))' "$grid" || { echo "  FAIL R ROLL SCALE: the Stamp Chord outline must show where the notes land"; bad=1; }
grep -q 'if mask != 0 { r.notes = ScaleFit.fit(r.notes, targets: Set(pasted.map' "$notes" || { echo "  FAIL R ROLL SCALE: pasted notes must fit the scale"; bad=1; }
echo "scale lock source rules: $([ $bad = 0 ] && echo passed || echo FAILED)"
exit $bad
