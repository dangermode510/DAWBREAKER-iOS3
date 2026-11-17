#!/bin/sh
# LOCKSMITH (the Shift-G pop-up window) on Linux (no Xcode):
#   1. R CHORD GENERATOR (Tests/ChordGeneratorSelfTest.swift) on the pure music
#      (Model/ChordGenerator.swift) over the factory progressions: every chord symbol reads,
#      every type has progressions in every common scale, every clip is in the project's key with
#      each note in its chord, whole bars, voice-led, repeatable, and quick to make (CPU);
#   2. source rules: the window is a pop-up window (Shift-V, Quick Track clearance), opens from
#      Shift-G and the Tracks area, the sphere drags a .chords payload that lands where it is
#      dropped (lanes, empty space, headers), R CHORD PLACE is in the self-test.
# Usage: tools/chordgen/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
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
MIDIPatternLibrary.folderOverride = URL(fileURLWithPath: CommandLine.arguments[1])
var passed = 0, failed: [String] = []
ChordGeneratorSelfTest.run { ok, msg in if ok { passed += 1; print("  ok   " + msg) } else { failed.append(msg) } }
print("chord generator: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
// Show one clip per type.
for g in MIDIPatternLibrary.genres {
    var s = ChordGeneratorSettings(); s.genre = g
    let pool = ChordGenerator.pool(MIDIPatternLibrary.all, genre: g, scaleID: "minor", minor: true, bars: 4)
    if let p = ChordGenerator.pick(pool, seed: 7, avoiding: nil) {
        let c = ChordGenerator.make(from: p, settings: s, root: 2, scaleID: "minor", minor: true)
        print("  D minor \(g) (\(pool.count)): \(c.chordLine) · \(c.notes.count) notes")
    }
}
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 "$app/Model/Scales.swift" "$app/Engine/ScaleDetect.swift" "$app/Model/ChordAssistTheory.swift" "$app/Model/ChordAssistSuggest.swift" \
  "$app/Model/MIDIPatternLibrary.swift" "$app/Model/ChordGenerator.swift" "$app/Tests/ChordGeneratorSelfTest.swift" \
  "$work/model.swift" "$work/main.swift" -o "$work/chordgen" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
"$work/chordgen" "$app/Resources/MIDIPatterns"

bad=0
fail() { echo "  FAIL $1"; bad=1; }
grep -q "chordGeneratorOpen" "$app/Model/Session+PopUpWindows.swift" || fail "Shift-V doesn't hide LOCKSMITH with the pop-ups"
grep -q "chordGeneratorOpen" "$app/UI/QuickTrackClearance.swift" || fail "LOCKSMITH doesn't move out of Quick Track's way"
grep -q "FloatingWindowsLayer()" "$app/UI/RootView.swift" && grep -q "ChordGeneratorLayer()" "$app/UI/FloatingWindowStack.swift" || fail "the LOCKSMITH window isn't in the workspace"
grep -q '"LOCKSMITH (chord generator)", "g", .shift' "$app/UI/Shortcuts.swift" || fail "Shift-G doesn't open LOCKSMITH"
[ "$(grep -c 'toggleChordGenerator()' "$app/UI/TracksAreaView.swift")" -ge 2 ] || fail "both Tracks area toolbars need the LOCKSMITH key"
grep -q "DragPayload(kind: .chords, chordClip: clip)" "$app/UI/ChordGeneratorWindow.swift" || fail "the sphere doesn't drag the chords"
grep -q "case .chords:" "$app/UI/DragPayload.swift" || fail "a chords drop on the tracks isn't placed"
grep -q "case .chords:" "$app/Model/HeaderDrop.swift" || fail "a chords drop on a header isn't placed"
grep -q "case .plugin, .midiFile, .chords: return \[\]" "$app/Model/Session+BeatSequencer.swift" || fail "DragPayload.soundFiles() must list .chords (iPad compile: switch must be exhaustive)"
grep -q "FloatingWindowFrame(" "$app/UI/ChordGeneratorWindow.swift" || fail "the window must move and resize like the other floating windows"
grep -q "chordGeneratorRegressions(check)" "$app/Tests/SelfTest.swift" || fail "R CHORD PLACE is not in the self-test"
# The preview never stays on: closing the window or hiding it stops it.
grep -q "onDisappear { generator.stopPreview() }" "$app/UI/ChordGeneratorWindow.swift" || fail "the preview must stop when the window goes"
[ $bad -eq 0 ] && echo "chord generator sources: ok"
exit $bad
