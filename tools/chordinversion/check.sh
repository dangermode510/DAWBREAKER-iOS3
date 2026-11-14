#!/bin/sh
# Chord inversion (the piano roll's Control-↓ / Control-↑) on Linux (no Xcode):
#   1. the pure rules (Model/ChordInversion.swift, on Chord Assist's chord reading in
#      Model/ChordAssistTheory.swift) with every R CHORD INVERSION line of
#      Tests/ChordInversionSelfTest.swift: walking down and up, note names kept (in key), lengths
#      and velocities kept, wide voicings, doubled notes, any selected notes (two notes, melody lines),
#      single notes left alone, several chords, the note range;
#   2. the CPU test: one press over a selection of 4,000 notes (1,000 chords), against a frame;
#   3. source rules: the keys go through the key focus, the edit is one undo step, the shortcut
#      list and the Get Started text name the keys.
# Usage: tools/chordinversion/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{ echo "import Foundation"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^struct MidiNote/,/^}/' "$app/Model/Regions.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ChordInversionSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("chord inversion: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: a key press is rare, so this is per press, not per frame: 1,000 four-note chords selected.
var notes: [MidiNote] = []
for c in 0..<1000 { for p in [48, 52, 55, 59] { notes.append(MidiNote(pitch: p + c % 12, startBeats: Double(c), lengthBeats: 1)) } }
let t0 = Date()
var moved = 0
for i in 0..<20 { moved += ChordInversion.pitches(notes, down: i % 2 == 0).count }
let ms = Date().timeIntervalSince(t0) / 20 * 1000
print(String(format: "chord inversion CPU: one press over 4,000 selected notes %.3f ms (%d moved)", ms, moved))
if ms > 16 { print("  FAIL a press takes longer than a frame") ; exit(1) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/Scales.swift" "$app/Engine/ScaleDetect.swift" "$app/Model/ChordAssistTheory.swift" "$app/Model/ChordInversion.swift" \
  "$app/Tests/ChordInversionSelfTest.swift" "$work/model.swift" "$work/main.swift" -o "$work/chordinversion" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
"$work/chordinversion"

fail=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/Shortcuts.swift '"Invert chord down (piano roll)", .downArrow, .control' "Control-↓ must be in the shortcut list"
rule UI/Shortcuts.swift '"Invert chord up (piano roll)", .upArrow, .control' "Control-↑ must be in the shortcut list"
rule UI/Shortcuts.swift 'arrow(.down, control: true)' "Control-↓ must go through the key focus"
rule Model/Session+KeyFocus.swift 'invertSelectedChords(down: key == .down' "the piano roll's Control-arrows must invert the chord"
rule Model/Session+Notes.swift 'edit(down ? "Invert Chord Down" : "Invert Chord Up")' "an inversion must be one undo step"
rule Model/GetStartedText.swift '⌃↓ / ⌃↑' "the piano roll tip must name Control-↓ / Control-↑"
rule Model/ChordInversion.swift 'ChordGrouping.strum' "notes played together must group by Chord Assist's strum (one rule)"
[ $fail -eq 0 ] && echo "chord inversion sources: ok"
exit $fail
