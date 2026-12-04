#!/bin/sh
# Batch MIDI Transform regression using the production model, on Linux or macOS.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{ echo 'import Foundation'; awk '/^struct MidiNote: /,/^}/' "$root/DAWBREAKER.swiftpm/Model/Regions.swift"; } > "$work/Notes.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
func check(_ result: Bool, _ name: String) { precondition(result, name) }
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
print("R MIDI TRANSFORM: selection, four edits, bounds, identity and persistence pass")
SWIFT
"${SWIFTC:-swiftc}" -O "$work/Notes.swift" "$root/DAWBREAKER.swiftpm/Model/MIDITransform.swift" "$work/main.swift" -o "$work/check"
"$work/check"
