#!/bin/sh
# MIDI take folders (Model/MIDITakeFolders.swift) on Linux (no Xcode): lifts Region, MidiNote,
# MidiControl and the audio take folder rules, then runs Tests/MIDITakeSelfTest.swift.
# Usage: tools/miditakes/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
enum TrackColor: String, Codable { case red }
struct ChordMark: Codable, Equatable {}
enum StretchMode: String, Codable { case auto }
struct WarpMarker: Codable, Equatable {}
extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }
SWIFT
{
  echo "import Foundation"
  awk '/^enum RegionKind/' "$app/Model/Regions.swift"
  awk '/^struct Region: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^extension Region \{/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  awk '/^struct MidiControl: Codable/,/^}/' "$app/Model/MidiControls.swift"
  awk '/^enum MidiControls /,/^}/' "$app/Model/MidiControls.swift"
  awk '/^struct AudioTake: Codable/,/^}/' "$app/Model/AudioTakesChords.swift"
  awk '/^extension Region \{/,/^}/' "$app/Model/AudioTakesChords.swift"
  # A MIDI region's Quantize and playback rows (Region.params, Region.playbackNotes).
  cat "$app/Model/RegionQuantize.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
MIDITakeSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("miditakes: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDI2Voice.swift" "$app/Model/MIDITakeFolders.swift" "$app/Tests/MIDITakeSelfTest.swift" "$work/main.swift" -o "$work/miditakes"
"$work/miditakes"
