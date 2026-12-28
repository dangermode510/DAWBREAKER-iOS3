#!/bin/sh
# Factory MIDI patterns (Resources/MIDIPatterns, Library › MIDI Files › Factory Patterns):
#   1. tools/midipatterns/check.py: the folder holds exactly the indexed files (nothing left from
#      an older pack), 8,000 chord loops across 80 genres, every file read back (tempo, 4/4, track
#      name, no hung or overlapping notes, whole bars), no two files with the same notes.
#   2. R MIDI PATTERNS (Tests/MIDIPatternSelfTest.swift): the app's own reader (Model/MIDIFile.swift)
#      opens every file, the index decodes (Model/MIDIPatternLibrary.swift), parts and lengths match,
#      and at least 95 % of patterns get a key tag from Model/MidiKeyDetect.swift.
#   3. Source rules: the Library page, search and drag use the factory patterns.
# Usage: tools/midipatterns/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
python3 "$here/check.py"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Region and MidiNote lifted from Model/Regions.swift (the rest of it needs the app), as
# tools/midifile/check.sh does.
{
    echo "import Foundation"
    grep '^enum RegionKind' "$app/Model/Regions.swift"
    awk '/^struct Region: /,/^}/' "$app/Model/Regions.swift"
    awk '/^struct MidiNote: /,/^}/' "$app/Model/Regions.swift"
    cat <<'SWIFT'
struct AudioTake: Codable, Equatable {}
struct ChordMark: Codable, Equatable {}
struct MidiRegionTake: Codable, Equatable { var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
enum GrooveSwing { static func warp(_ b: Double, amount: Double, step: Double = 0.25) -> Double { b } }
SWIFT
    awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
    awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
    cat "$app/Model/RegionQuantize.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
MIDIPatternSelfTest.folder = URL(fileURLWithPath: CommandLine.arguments[1])
MIDIPatternSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("midi patterns (app reader): \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 -module-name MIDIPatternCheck -o "$work/check" "$work/lifted.swift" "$work/main.swift" \
    "$app/Model/MIDIFile.swift" "$app/Model/MIDI2Voice.swift" "$app/Model/ImportLimits.swift" "$app/Model/MidiControls.swift" "$app/Model/FlexTime.swift" "$app/Model/Scales.swift" \
    "$app/Engine/StretchEngine.swift" "$app/Engine/TransientDetector.swift" "$app/Engine/ScaleDetect.swift" \
    "$app/Model/MidiKeyDetect.swift" "$app/Model/MIDIPatternLibrary.swift" "$app/Tests/MIDIPatternSelfTest.swift"
"$work/check" "$app/Resources/MIDIPatterns"

bad=0
fail() { echo "  FAIL $1"; bad=1; }
grep -q "MIDIPatternFolders(" "$app/UI/LibraryPages.swift" || fail "Library › MIDI Files doesn't show the factory patterns"
grep -q "MIDIPatternLibrary.all" "$app/Model/LibrarySearch.swift" || fail "Library search doesn't find the factory patterns"
grep -q "DragPayload(kind: .midiFile, fileURL: url)" "$app/UI/MIDIPatternFolders.swift" || fail "factory patterns don't drag onto the tracks like MIDI files"
grep -q "MIDIPatternSelfTest.run(check)" "$app/Tests/SelfTest.swift" || fail "R MIDI PATTERNS is not in the self-test"
[ $bad -eq 0 ] && echo "midi pattern sources: ok"
exit $bad
