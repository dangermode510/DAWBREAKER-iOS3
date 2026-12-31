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
// Inward trims are the exactly selected note edges (not a snap line).
let outside = n(72, 0.1, 3.0)
var expressive = b
expressive.velocity = 117; expressive.chance = 0.6; expressive.midi2OnWord1 = 0x8fff0000
expressive.muted = true; expressive.channel = 4; expressive.ratchetBeats = 0.125
let input = [a, expressive, outside, c]
let trimStarts = RollNoteEdge.trimmed(input, selected: ids, edge: .start)
let trimEnds = RollNoteEdge.trimmed(input, selected: ids, edge: .end)
check(trimStarts.filter { ids.contains($0.id) }.allSatisfy { near($0.startBeats, 1.25) }, "latest start, not shortest duration or snap")
check(trimEnds.filter { ids.contains($0.id) }.allSatisfy { near($0.endBeats, 2.0) }, "earliest end, not shortest duration or snap")
for (new, old) in zip(trimStarts, input) {
    var restored = new; restored.startBeats = old.startBeats; restored.lengthBeats = old.lengthBeats
    check(restored == old && near(new.endBeats, old.endBeats) && new.startBeats >= old.startBeats && new.lengthBeats <= old.lengthBeats, "start trim preserves all metadata and opposite edge")
}
for (new, old) in zip(trimEnds, input) {
    var restored = new; restored.lengthBeats = old.lengthBeats
    check(restored == old && new.startBeats == old.startBeats && new.lengthBeats <= old.lengthBeats, "end trim preserves all metadata and opposite edge")
}
check(trimStarts[2] == outside && trimEnds[2] == outside, "unselected untouched")
check(RollNoteEdge.trimmed(trimStarts, selected: ids, edge: .start) == trimStarts, "start idempotent")
check(RollNoteEdge.trimmed(trimEnds, selected: ids, edge: .end) == trimEnds, "end idempotent")
for edge in [RollNoteEdge.Edge.start, .end] {
    let disjoint = [a, duplicate]
    check(RollNoteEdge.trimmed(disjoint, selected: Set(disjoint.map(\.id)), edge: edge) == disjoint, "disjoint notes unchanged")
    let touching = [a, n(66, 2.0, 3.0)]
    check(RollNoteEdge.trimmed(touching, selected: Set(touching.map(\.id)), edge: edge) == touching, "touching notes unchanged")
    let tooShort = [a, n(66, 1.98, 3.0)]
    check(RollNoteEdge.trimmed(tooShort, selected: Set(tooShort.map(\.id)), edge: edge) == tooShort, "subminimum overlap unchanged")
    let short = [a, n(67, 1.02, 1.04)]
    let shortened = RollNoteEdge.trimmed(short, selected: Set(short.map(\.id)), edge: edge)
    check(shortened[1] == short[1], "short imported note never forced shorter")
    check(RollNoteEdge.trimmed(input, selected: [], edge: edge) == input, "empty selection unchanged")
    check(RollNoteEdge.trimmed(input, selected: [a.id], edge: edge) == input, "single note unchanged")
}
// Many off-grid selections; verify no original note can be lengthened or clipped away.
for i in 0..<1024 {
    let t = Double(i) * 0.137
    let chord = [n(60, t, t + 1.91), n(63, t + 0.123, t + 1.55), n(67, t + 0.27, t + 1.82)]
    let picked = Set(chord.map(\.id))
    let l = RollNoteEdge.trimmed(chord, selected: picked, edge: .start)
    let r = RollNoteEdge.trimmed(chord, selected: picked, edge: .end)
    check(l.count == 3 && r.count == 3 && l.allSatisfy { near($0.startBeats,t + 0.27) } && r.allSatisfy { near($0.endBeats,t + 1.55) }, "off-grid edge alignment")
    check(zip(l,chord).allSatisfy { near($0.0.endBeats,$0.1.endBeats) && $0.0.lengthBeats <= $0.1.lengthBeats }, "left trim inward only")
    check(zip(r,chord).allSatisfy { $0.0.startBeats == $0.1.startBeats && $0.0.lengthBeats <= $0.1.lengthBeats }, "right trim inward only")
}
print("R NOTE EDGES: 3,072 off-grid cases plus metadata and edge safety passed")
print("R NOTE EDGES: alignment, repeats, collisions, triplets, bounds and identity pass")
SWIFT
"${SWIFTC:-swiftc}" -O "$work/Notes.swift" "$app/Model/RollNoteEdge.swift" "$work/main.swift" -o "$work/check"
"$work/check"
grep -Fq 'label: "Shift-["' "$app/UI/Shortcuts.swift"
grep -Fq 'label: "Shift-]"' "$app/UI/Shortcuts.swift"
grep -Fq 'step: rollCommandStep' "$app/Model/Session+Notes.swift"

grep -Fq '"Align and Trim Note Starts (piano roll)", "/", .shift' "$app/UI/Shortcuts.swift"
grep -Fq '"Align and Trim Note Ends (piano roll)", "\\", .shift' "$app/UI/Shortcuts.swift"
grep -Fq 'session.trimSelectedNoteEdge' "$app/UI/Shortcuts.swift"
grep -Fq 'let result = RollNoteEdge.trimmed(r.notes, selected: ids, edge: edge)' "$app/Model/Session+Notes.swift"
grep -Fq 'edit(edge == .start ? "Align and Trim Note Starts" : "Align and Trim Note Ends")' "$app/Model/Session+Notes.swift"
