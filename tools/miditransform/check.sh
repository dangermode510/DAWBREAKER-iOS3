#!/bin/sh
# Batch MIDI Transform regression using the production model (with the real Scale Lock snap), on Linux or macOS.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{ echo 'import Foundation'; awk '/^struct MidiNote: /,/^}/' "$root/DAWBREAKER.swiftpm/Model/Regions.swift"
  awk '/^struct MusicScale: /,/^}/' "$root/DAWBREAKER.swiftpm/Model/Scales.swift"; } > "$work/Notes.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var failures: [String] = []
func check(_ result: Bool, _ name: String) {
    if !result { failures.append(name); print("FAIL: \(name)") }
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }
var first = MidiNote(pitch: 60, startBeats: 0.125, lengthBeats: 0.5, velocity: 120)
first.chance = 0.5; first.ratchetBeats = 1.0 / 12
let second = MidiNote(pitch: 65, startBeats: 2, lengthBeats: 0.25, velocity: 64)
let original = [first, second]
check(MIDITransform().applying(to: original, selected: []) == original, "identity leaves every note unchanged")
let edit = MIDITransform(semitones: 12, timingTicks: -240, durationPercent: 150, velocityOffset: 20)
let one = edit.applying(to: original, selected: [first.id])
check(one[1] == second, "unselected notes stay unchanged")
check(one[0].id == first.id && one[0].chance == first.chance && one[0].ratchetBeats == first.ratchetBeats,
      "performance data and identity survive")
check(one[0].pitch == 72 && near(one[0].startBeats, 0) && near(one[0].lengthBeats, 0.75) && one[0].velocity == 127,
      "pitch, timing, duration and velocity apply together with bounds")
let both = edit.applying(to: original, selected: [])
check(both[1].pitch == 77 && near(both[1].startBeats, 1.75) && near(both[1].lengthBeats, 0.375) && both[1].velocity == 84,
      "empty selection transforms all notes")
let low = MIDITransform(semitones: -100, timingTicks: 0, durationPercent: 0, velocityOffset: -200).applying(to: first)
check(low.pitch == 0 && near(low.lengthBeats, 1.0 / 960) && low.velocity == 1, "lower bounds")
let encoded = try JSONEncoder().encode(both)
check(try JSONDecoder().decode([MidiNote].self, from: encoded) == both, "transformed notes persist")
let third = MidiNote(pitch: 67, startBeats: 1, lengthBeats: 0.5, velocity: 42)
let chord = MidiNote(pitch: 72, startBeats: 1, lengthBeats: 0.5, velocity: 88)
let curve = MIDITransform(velocityCurve: MIDIVelocityCurve(start: 30, end: 110, shape: .linear))
let graded = curve.applying(to: [first, third, chord, second], selected: [])
check(graded.map(\.velocity) == [30, 67, 67, 110], "linear velocity curve follows onset, with chords together")
let picked = curve.applying(to: [first, third, chord, second], selected: [first.id, second.id])
check(picked.map(\.velocity) == [30, 42, 88, 110], "curve endpoints use only selected notes")
let sameBeat = curve.applying(to: [third, chord], selected: [])
check(sameBeat.map(\.velocity) == [30, 30], "one onset uses the first velocity")
check(near(MIDIVelocityCurve.Shape.linear.position(0.5), 0.5)
      && near(MIDIVelocityCurve.Shape.easeIn.position(0.5), 0.25)
      && near(MIDIVelocityCurve.Shape.easeOut.position(0.5), 0.75)
      && near(MIDIVelocityCurve.Shape.sCurve.position(0.25), 0.15625), "curve shapes and midpoint")
let shifted = MIDITransform(timingTicks: 240, velocityOffset: 30,
                            velocityCurve: MIDIVelocityCurve(start: 100, end: 120))
let shiftedNotes = shifted.applying(to: [first, second], selected: [])
check(shiftedNotes.map(\.velocity) == [127, 127] && near(shiftedNotes[0].startBeats, 0.375),
      "curve is bounded after offset and timing still moves notes")
check(try JSONDecoder().decode([MidiNote].self, from: JSONEncoder().encode(graded)) == graded,
      "curved velocities persist with notes")
// Scale fold and range fold.
let cMajor: UInt16 = 0b1010_1011_0101          // C D E F G A B
let chromatic = (60...71).map { MidiNote(pitch: $0, startBeats: Double($0 - 60), lengthBeats: 0.5) }
let folded = MIDITransform(scaleMask: cMajor).applying(to: chromatic, selected: [])
check(folded.map(\.pitch) == [60, 60, 62, 62, 64, 65, 65, 67, 67, 69, 69, 71], "scale fold: each note to the nearest scale note, ties down")
check(folded.map(\.id) == chromatic.map(\.id) && folded.map(\.startBeats) == chromatic.map(\.startBeats), "scale fold keeps timing and identity")
check(MIDITransform(semitones: 1, scaleMask: cMajor).applying(to: [MidiNote(pitch: 64, startBeats: 0, lengthBeats: 1)], selected: [])[0].pitch == 65,
      "transpose first, then the scale (E + 1 = F, in the scale)")
let ranged = MIDITransform(foldRange: 48...72).applying(to: [24, 47, 48, 72, 73, 100, 127].map { MidiNote(pitch: $0, startBeats: 0, lengthBeats: 1) }, selected: [])
check(ranged.map(\.pitch) == [48, 59, 48, 72, 61, 64, 67], "range fold: outside notes move by octaves into the range, inside notes stay")
check(ranged.allSatisfy { $0.pitch % 12 == [24, 47, 48, 72, 73, 100, 127][ranged.firstIndex(of: $0)!] % 12 }, "range fold keeps every note's name")
check(MIDIPitchFold.intoRange(66, 60...64) == 64 && MIDIPitchFold.intoRange(68, 60...64) == 60 && MIDIPitchFold.intoRange(62, 60...64) == 62,
      "a range under an octave sends what can't fit to the nearer edge")
let both2 = MIDITransform(scaleMask: cMajor, foldRange: 60...72).applying(to: [MidiNote(pitch: 85, startBeats: 0, lengthBeats: 1)], selected: [])
check(both2[0].pitch == 72, "scale then range: C#6 → C6 → C5, still in the scale")
check(!MIDITransform(scaleMask: cMajor).isIdentity && !MIDITransform(foldRange: 0...127).isIdentity, "a fold alone is an edit")
let pickedFold = MIDITransform(foldRange: 60...71).applying(to: [first, MidiNote(pitch: 90, startBeats: 1, lengthBeats: 1)], selected: [first.id])
check(pickedFold[1].pitch == 90, "folds touch only the selected notes")
if !failures.isEmpty { exit(1) }
print("R MIDI TRANSFORM: selection, four edits, velocity curves, scale and range folds, bounds, identity and persistence pass")
SWIFT
"${SWIFTC:-swiftc}" -O "$work/Notes.swift" "$root/DAWBREAKER.swiftpm/Model/MIDITransform.swift" "$work/main.swift" -o "$work/check"
"$work/check"
