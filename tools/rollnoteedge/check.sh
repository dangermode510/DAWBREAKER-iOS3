#!/bin/sh
# Pure note-edge regression; Linux or macOS.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
app="$root/DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{ echo 'import Foundation'; awk '/^struct MidiNote: /,/^}/' "$app/Model/Regions.swift"; } > "$work/Notes.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
func n(_ pitch: Int, _ start: Double, _ end: Double) -> MidiNote {
    MidiNote(pitch: pitch, startBeats: start, lengthBeats: end - start, velocity: 93)
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a-b) < 1e-6 }
func check(_ value: Bool, _ name: String) { precondition(value, name) }
let a = n(60, 1.0, 2.0), b = n(64, 1.12, 2.2), c = n(67, 1.25, 2.1)
let ids = Set([a.id,b.id,c.id])
func run(_ notes: [MidiNote], _ edge: RollNoteEdge.Edge, step: Double = 0.25, offset: Double = 0, lower: Double = 0, upper: Double = 4, selected: Set<UUID> = ids) -> [MidiNote] {
    RollNoteEdge.aligned(notes, selected: selected, edge: edge, step: step, songOffset: offset, lower: lower, upper: upper)
}
let original = [a,b,c]
let starts = run(original, .start)
check(starts.allSatisfy { near($0.startBeats, 0.75) }, "aligned starts")
check(zip(starts,original).allSatisfy { near($0.0.endBeats,$0.1.endBeats) }, "ends preserved")
check(run(starts,.start).allSatisfy { near($0.startBeats,0.5) }, "repeated start")
let ends = run(original,.end)
check(ends.allSatisfy { near($0.endBeats,2.25) }, "aligned ends")
check(zip(ends,original).allSatisfy { near($0.0.startBeats,$0.1.startBeats) && $0.0.id == $0.1.id && $0.0.velocity == $0.1.velocity && $0.0.pitch == $0.1.pitch }, "identity and starts preserved")
check(run(ends,.end).allSatisfy { near($0.endBeats,2.5) }, "repeated end")
let prev = n(64,0.25,0.9), next = n(67,2.23,2.75)
let clampedStart = run(original + [prev],.start)
check(clampedStart.prefix(3).allSatisfy { near($0.startBeats,0.9) } && clampedStart.last == prev, "previous collision")
check(run(clampedStart,.start) == clampedStart, "start stop")
let clampedEnd = run(original + [next],.end)
check(clampedEnd.prefix(3).allSatisfy { near($0.endBeats,2.23) } && clampedEnd.last == next, "next collision")
check(run(clampedEnd,.end) == clampedEnd, "end stop")
let triplet = run(original,.start,step: 1.0/3,offset: 0.1)
check(near(triplet[0].startBeats,0.9), "song-relative triplet grid")
check(run(original,.start,lower: 0.95).allSatisfy { near($0.startBeats,0.95) }, "region start")
check(run(original,.end,upper: 2.21).allSatisfy { near($0.endBeats,2.21) }, "region end")
let duplicate = n(60,3,3.5)
check(run(original + [duplicate],.start,selected: ids.union([duplicate.id])) == original + [duplicate], "same-pitch selection safe")
check(run(original,.end,selected: []).elementsEqual(original), "empty selection")
check(near(run(original,.start,selected: [a.id])[0].startBeats,0.75), "single note")
print("R NOTE EDGES: alignment, repeats, collisions, triplets, bounds and identity pass")
SWIFT
"${SWIFTC:-swiftc}" -O "$work/Notes.swift" "$app/Model/RollNoteEdge.swift" "$work/main.swift" -o "$work/check"
"$work/check"
grep -Fq 'label: "Shift-["' "$app/UI/Shortcuts.swift"
grep -Fq 'label: "Shift-]"' "$app/UI/Shortcuts.swift"
grep -Fq 'step: rollCommandStep' "$app/Model/Session+Notes.swift"
