#!/bin/sh
# Trimming a clip's edges on Linux (no Xcode): the grabbed edge moves, the other edge stays, the
# clip never slides and every note keeps its song beat, also when a MIDI clip's start is pulled
# earlier than its first content (the notes used to ride along with the edge), during a live drag
# out and back, on looped clips, and an audio clip stops at its file's start. Also the 24 pt edge
# grab zone. Compiles Region with the pure parts it uses, runs Tests/ClipTrimSelfTest.swift, times
# a long live trim drag (CPU), then checks every trim path goes through the shared helpers.
# Usage: tools/cliptrim/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let m = NSLock()
    func lock() { m.lock() }
    func unlock() { m.unlock() }
    func tryLock() -> Bool { m.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { m.lock(); defer { m.unlock() }; return try body() }
}
enum TrackColor: String, Codable { case red }
struct AudioTake: Codable, Equatable {}
struct MidiRegionTake: Codable, Equatable { var name: String; var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
struct ChordMark: Codable, Equatable {}
enum StretchMode: String, Codable { case auto }
struct WarpMarker: Codable, Equatable {}
SWIFT
{
  echo "import Foundation"
  awk '/^enum RegionKind/' "$app/Model/Regions.swift"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^struct Region: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum RegionEdge/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^extension Region \{/,/^}/' "$app/Model/Regions.swift"
  awk '/^enum GrooveSwing/,/^}/' "$app/Model/BeatGrid.swift"
  echo "enum AUv3Unit {"
  awk '/    struct MIDIEventBytes \{/,/^    \}/' "$app/Engine/AUv3Host.swift"
  echo "}"
} > "$work/lifted.swift"
# Exercise the actual selection and group mutation methods (not a separately reimplemented
# group algorithm) against the real Region model. The small host scaffold replaces only
# the platform-specific Session/engine; the same regression runs with the real app Session.
{
  echo "import Foundation"
  awk '/^enum DragEditMode: /,/^}/' "$app/Model/DragEditMode.swift"
  echo "extension Session {"
  for method in groupSelection regionOrigins midiTrimOrigins trimRegionGroup; do
    awk "/^    func $method\\(/,/^    }/" "$app/Model/RegionSelection.swift"
  done
  awk '/^    static func trimmed\(/,/^    }/' "$app/Model/RegionSelection.swift"
  echo "}"
} > "$work/group_session.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ClipTrimSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
MainActor.assumeIsolated {
    SelfTest.midiGroupTrimRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
}
print("cliptrim: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: a live trim runs on the main thread once per finger move (never on the audio thread).
// A 1,024-note clip dragged back and forth over 8 bars, 2,000 moves.
var r = Region(kind: .midi, name: "CPU", startBeats: 32, lengthBeats: 64)
for i in 0..<1024 { r.notes.append(MidiNote(pitch: 36 + i % 48, startBeats: Double(i) / 16, lengthBeats: 0.2)) }
let t0 = DispatchTime.now().uptimeNanoseconds
for i in 0..<2000 { r = r.trimmingStart(to: 32 + 32 * sin(Double(i) / 50)) }
let perMove = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e3 / 2000
print(String(format: "cliptrim CPU: one live trim step of a 1,024-note clip: %.1f µs (main thread, per finger move)", perMove))
if perMove > 500 { print("  FAIL a trim step takes over 0.5 ms"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lifted.swift" "$app/Model/MIDIInputRouting.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Model/MIDI2Note.swift" "$app/Model/MidiControls.swift" \
  "$app/Model/Scales.swift" "$app/Model/PunchRecording.swift" "$app/Engine/Flashback.swift" "$app/Engine/MidiTrackPlayer.swift" \
  "$app/Model/TrackPlayback.swift" "$app/Model/ChordFollow.swift" "$app/Model/RegionQuantize.swift" "$app/Model/ClipPlacement.swift" \
  "$app/Model/SongEnd.swift" "$here/group_harness.swift" "$work/group_session.swift" "$app/Tests/ClipTrimSelfTest.swift" \
  "$app/Tests/ClipTrimSessionSelfTest.swift" "$work/main.swift" -o "$work/cliptrim"
"$work/cliptrim"

fail=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Model/Session+Regions.swift 'r = r.trimmingStart(to: x)' "the Tracks area's start grabber must trim through Region.trimmingStart"
rule Model/Session+Regions.swift 'r = r.trimmingEnd(to: x)' "the Tracks area's end grabber must trim through Region.trimmingEnd"
rule Model/RegionSelection.swift 'r.trimmingStart(to: o.startBeats + d)' "group trims must trim through Region.trimmingStart"
rule Model/RegionSelection.swift 'r.trimmingEnd(to: o.endBeats + d)' "group trims must trim through Region.trimmingEnd"
rule Tests/SelfTest.swift 'ClipTrimSelfTest.run(check)' "the in-app self-test must run R CLIP TRIM"
rule Tests/SelfTest.swift 'midiGroupTrimRegressions(check)' "the in-app self-test must run the real Session group trim checks"
rule UI/TracksRegionView.swift 'group = session.midiTrimOrigins(containing: region.id)' "both selected MIDI edge drags must capture only the explicit MIDI group"
for edge in leftEdgeTo rightEdgeTo; do
    for commit in false true; do
        rule UI/TracksRegionView.swift "session.trimRegionGroup(group, anchor: region.id, $edge: beatAtFinger, commit: $commit)" "the $edge grabber must forward live/commit to the group trim editor"
        rule UI/TracksRegionView.swift "session.trimRegion(region.id, trackID: track.id, $edge: beatAtFinger, commit: $commit)" "the $edge grabber must preserve the single-clip fallback"
    done
done
if grep -q 'offsetBeats = max(0, r.offsetBeats + delta)' "$app/Model/Session+Regions.swift"; then
  echo "  FAIL trimRegion clamps the offset by itself again (notes ride along with the start edge)"; fail=1
fi
[ $fail -eq 0 ] && echo "cliptrim sources: ok"
exit $fail
