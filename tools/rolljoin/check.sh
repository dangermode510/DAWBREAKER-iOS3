#!/bin/sh
# Several picked clips in the piano roll at once on Linux (no Xcode):
#   1. the pure rules (Model/RollJoin.swift) with every R ROLL JOIN line of
#      Tests/RollJoinSelfTest.swift: who is picked, what shows where, which clip each note goes
#      back to (kept, moved, new, deleted, gaps, trimmed clips, clips cut from one clip);
#   2. the CPU test: one drag step (split + join) over eight picked clips of 250 notes each,
#      at 60 steps a second, against the 2 % per-feature limit;
#   3. source rules: every roll edit reads and writes through the join, the roll asks for the
#      clip id each frame without building the join, the Pencil never draws in a gap, ghosts
#      leave out every picked clip.
# Usage: tools/rolljoin/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  cat <<'SWIFT'
import Foundation
enum TrackColor: String, Codable { case amber, blue }
enum TrackKind: String, Codable { case audio, midi }
enum RegionKind: String, Codable { case midi, audio }
struct Region: Equatable {
    var id = UUID(); var kind: RegionKind; var name: String; var startBeats: Double; var lengthBeats: Double
    var offsetBeats: Double = 0; var notes: [MidiNote] = []; var color: TrackColor? = nil
    var fadeInBeats: Double = 0; var fadeOutBeats: Double = 0
    var looped = false; var loopLengthBeats: Double = 0; var audioLoopAnchorBeats: Double? = nil
    var endBeats: Double { startBeats + lengthBeats }
    init(kind: RegionKind, name: String, startBeats: Double, lengthBeats: Double) { self.kind = kind; self.name = name; self.startBeats = startBeats; self.lengthBeats = lengthBeats }
SWIFT
  grep 'static let minimumPieceBeats' "$app/Model/Regions.swift"
  awk '/^    var audioLoopPeriod:/{copy=1} copy && /^    mutating func setLooping/{exit} copy{print}' "$app/Model/Regions.swift"
  cat <<'SWIFT'
}
struct Track: Equatable {
    var id = UUID(); var name: String; var kind: TrackKind; var regions: [Region] = []
    init(name: String, kind: TrackKind) { self.name = name; self.kind = kind }
}
SWIFT
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  # The app's own region look-up and split (clips cut from one clip share note ids).
  awk '/^extension Track \{/,/^}/' "$app/Model/Regions.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
RollJoinSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
// The extracted real Track.split also serves an audio region; its right piece
// must keep the original repeat window and the phase heard at the cut.
var repeated = Region(kind: .audio, name: "Repeated", startBeats: 0, lengthBeats: 8)
repeated.offsetBeats = 1; repeated.looped = true; repeated.loopLengthBeats = 2
var audioTrack = Track(name: "Audio", kind: .audio); audioTrack.regions = [repeated]
audioTrack.split(at: 2.5)
let pair = audioTrack.sortedRegions
if pair.count == 2 && pair[0].audioLoopAnchor == 1 && pair[1].audioLoopAnchor == 1 && pair[1].audioLoopPeriod == 2 && pair[1].offsetBeats == 1.5 { passed += 1 }
else { failed.append("split repeat keeps original audible anchor, period and phase") }

// CPU: eight picked clips of 250 notes (2,000 notes in the roll, a dense take); a drag step
// moves 16 selected notes, then the roll redraws. As in the app (Session+RollJoin.swift): the
// edit takes the join the last redraw kept, splits, and the redraw joins once.
// 600 steps = 10 s at 60 Hz.
var t = Track(name: "Keys", kind: .midi)
for k in 0..<8 {
    var r = Region(kind: .midi, name: "C\(k)", startBeats: Double(k * 16), lengthBeats: 16)
    r.notes = (0..<250).map { MidiNote(pitch: 36 + ($0 * 5) % 48, startBeats: Double($0) * 0.064, lengthBeats: 0.25) }
    t.regions.append(r)
}
var members = RollJoin.members(of: t, picked: Set(t.regions.map(\.id)))!
let cache = RollJoin.Cache()
var sink = 0
_ = cache.joined(members)
let t0 = DispatchTime.now().uptimeNanoseconds
for step in 0..<600 {
    let joined = cache.joined(members)                  // the edit: the redraw's join
    var notes = joined.region.notes
    for i in 0..<16 { notes[i * 120].startBeats += step % 2 == 0 ? 0.25 : -0.25 }
    RollJoin.split(notes, into: &members, joined: joined)
    sink &+= cache.joined(members).region.notes.count   // the redraw
}
let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
let pct = secs / 10 * 100
if sink == 0 { print("?") }
print(String(format: "rolljoin CPU: 8 clips × 250 notes, a drag step 60 times a second: %.3f %% of a core (%.3f ms a step)", pct, secs / 600 * 1000))
if pct >= 2 { failed.append("a joined drag must cost under 2 % of a core at 60 steps a second") } else { passed += 1 }
print("rolljoin: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O "$work/model.swift" "$app/Model/RollJoin.swift" "$app/Tests/RollJoinSelfTest.swift" "$work/main.swift" -o "$work/rolljoin" 2> "$work/build.log" \
  || { cat "$work/build.log"; exit 1; }
"$work/rolljoin" || exit 1

fail=0
rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
never() { if grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Model/Session+Notes.swift 'if let members = rollJoinMembers(trackID) { return rollJoinCache.joined(members).region }' "the roll must edit every picked clip on the track"
rule Model/Session+Notes.swift 'updateRollRegion(&copy, regionID: regionID, trackID: trackID) { Self.changeNotesTrimmingOverlaps(&$0.notes, change) }' "drags must write through the join"
never Model/Session+Notes.swift 'update(region: regionID)' "every roll edit in Session+Notes must write through updateRollRegion"
never Model/Session+Notes.swift 'project.track(trackID)?.region(regionID)' "every roll edit in Session+Notes must read through rollRegion"
never Model/Session+KeyFocus.swift 'project.track(trackID)?.region(regionID)' "roll keys must read through rollRegion"
never Model/Session+ChordAssist.swift 'update(region: regionID)' "Next Chord must write through updateRollRegion"
rule Editors/PianoRollView.swift 'session.editingRegionID(for: trackID, atBeat: beat) != session.editingRegionID(for: trackID, atBeat: regionBeat)' "the per-frame clip check must not build the join"
rule Editors/RollNoteGrid.swift 'guard p >= 0 && p <= 127 && inClip(b)' "the Pencil must never draw in a gap between picked clips"
rule Editors/RollNoteGrid.swift 'GhostNotes.notes(in: session.project, editing: Set(clips.map(\.id))' "no picked clip may ghost behind its own notes"
rule Editors/PianoRollView.swift 'if region.id != RollJoin.id { session.selectedRegionID = region.id }' "header keys must never drop the picked clips"
rule Tests/SelfTest.swift 'RollJoinSelfTest.run(check)' "the in-app self-test must run R ROLL JOIN"
[ $fail -eq 0 ] && echo "rolljoin sources: ok"
exit $fail
