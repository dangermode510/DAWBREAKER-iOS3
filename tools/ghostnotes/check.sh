#!/bin/sh
# Piano roll ghost notes per track on Linux (no Xcode): Model/GhostNotes.swift with the R GHOST
# TRACKS lines of Tests/GhostNotesSelfTest.swift (which tracks are listed and shown, Show All /
# None, colours, the edited region, on-screen window, save / load), over a Project / Track /
# Region cut down to the fields the rules read. Then the CPU test: the ghost list the roll draws
# each redraw, for a 100-track song (1,000 notes a track), at 60 redraws a second, as a percent
# of one core, against the 2 % per-feature limit.
# Usage: tools/ghostnotes/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{
  cat <<'SWIFT'
import Foundation
enum TrackColor: String, Codable, CaseIterable { case amber, blue, green, red, violet, teal, orange, grey }
enum TrackKind: String, Codable { case audio, midi, bus, master }
enum RegionKind: String, Codable { case midi, audio }
struct MidiNote: Codable, Equatable {
    var id = UUID(); var pitch: Int; var startBeats: Double; var lengthBeats: Double; var velocity = 100
    init(pitch: Int, startBeats: Double, lengthBeats: Double) { self.pitch = pitch; self.startBeats = startBeats; self.lengthBeats = lengthBeats }
}
struct Region: Codable, Equatable {
    var id = UUID(); var kind: RegionKind; var name: String; var startBeats: Double; var lengthBeats: Double
    var offsetBeats: Double = 0; var notes: [MidiNote] = []
    init(kind: RegionKind, name: String, startBeats: Double, lengthBeats: Double) { self.kind = kind; self.name = name; self.startBeats = startBeats; self.lengthBeats = lengthBeats }
    // Neutral region rows (Model/RegionQuantize.swift, checked by tools/regionquantize): notes as stored.
    var playbackNotes: [MidiNote] { notes }
}
struct Track: Codable, Equatable, Identifiable {
    var id = UUID(); var name: String; var kind: TrackKind; var color: TrackColor = .amber; var regions: [Region] = []
    init(name: String, kind: TrackKind) { self.name = name; self.kind = kind }
}
struct Project: Codable, Equatable {
    var name = "Untitled"; var tracks: [Track] = []
    var ghostHiddenTrackIDs: Set<UUID> = []
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled"
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
SWIFT
  # The app's own decode line for the pick.
  grep 'ghostHiddenTrackIDs = (try? c.decodeIfPresent' "$app/Model/Project.swift"
  echo "    }"
  echo "}"
  sed '1,2d' "$app/Model/GhostNotes.swift"
  sed '1,2d' "$app/Tests/GhostNotesSelfTest.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
GhostNotesSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }

// CPU: 100 MIDI tracks of 8 regions × 125 notes (100,000 notes), 40 hidden; the roll shows 16
// beats. One redraw = GhostNotes.notes for the window; 600 redraws = 10 s at 60 Hz.
var p = Project()
for i in 0..<100 {
    var t = Track(name: "T\(i)", kind: .midi); t.color = TrackColor.allCases[i % 8]
    for k in 0..<8 {
        var r = Region(kind: .midi, name: "R", startBeats: Double(k * 32), lengthBeats: 32)
        r.notes = (0..<125).map { MidiNote(pitch: 36 + ($0 * 7) % 48, startBeats: Double($0) * 0.25, lengthBeats: 0.25) }
        t.regions.append(r)
    }
    p.tracks.append(t)
}
for t in p.tracks.prefix(40) { p.setGhost(t.id, shown: false) }
let editing = p.tracks[50].regions[0].id
var sink = 0
_ = GhostNotes.notes(in: p, editing: editing, window: 64...80)
let t0 = DispatchTime.now().uptimeNanoseconds
for f in 0..<600 {
    let from = Double(f % 200)
    sink &+= GhostNotes.notes(in: p, editing: editing, window: from...(from + 16)).count
}
let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
let pct = secs / 10 * 100
if sink == 0 { print("?") }
print(String(format: "ghostnotes CPU: 100 tracks, 100,000 notes, 60 redraws/s: %.3f %% of a core (%.3f ms a redraw)", pct, secs / 600 * 1000))
if pct >= 2 { failed.append("ghost notes must cost under 2 % of a core at 60 redraws a second") } else { passed += 1 }
print("ghostnotes: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
# Source rules: a pick redraws the roll and the Ghost menu at once (project is not published).
src_fail=0
grep -A6 'private func changeGhosts' "$app/Model/Session+GhostNotes.swift" | grep -q 'gesture.touched()' \
  || { echo "  FAIL R GHOST TRACKS: a pick must touch session.gesture so the menu and roll redraw at once"; src_fail=1; }
grep -q 'Watching(session.gesture)' "$app/Editors/GhostTracksMenu.swift" \
  || { echo "  FAIL R GHOST TRACKS: the Ghost menu must watch session.gesture so its boxes redraw on a tick"; src_fail=1; }
[ $src_fail = 0 ] && echo "ghostnotes source rules: pick redraws menu + roll at once: pass"
"$swiftc" -O "$work/model.swift" "$work/main.swift" -o "$work/ghostnotes" 2>&1 | grep -v warning || true
"$work/ghostnotes"
exit $src_fail
