#!/bin/sh
# The Step Sequencer's pure rules on Linux (no Xcode): compiles Model/BeatGrid.swift +
# Model/StepSequencerRows.swift + Tests/BeatGridSelfTest.swift + Tests/StepSequencerRowsSelfTest.swift (R SEQ GRID, R SEQ PREVIEW, R SEQ ROWS) with stand-ins for Region and MidiNote;
# R SEQ PREVIEW also checks the piano roll's pencil / paint / stamp use the same rule
# (the same fields).
# Usage: tools/beatseq/check.sh [path/to/swiftc]   (or SWIFTC=...)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
enum RegionKind: String, Codable { case midi, audio }
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100
    var chance: Double? = nil
    var muted: Bool? = nil
    var isMuted: Bool { muted == true }
    var channel: UInt8? = nil
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
}
struct MidiControl: Codable, Equatable, Hashable {
    var beat: Double
    var controller: Int
    var value: Int
}
struct Region: Equatable, Identifiable {
    var id: UUID = UUID()
    var kind: RegionKind
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    var offsetBeats: Double = 0
    var looped = false
    var loopLengthBeats: Double = 0
    var notes: [MidiNote] = []
    var controls: [MidiControl] = []
    var swing: Double = 0
    var swingStep: Double = 0.25
    var muted = false
    var endBeats: Double { startBeats + lengthBeats }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
BeatGridSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
StepSequencerRowsSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("step sequencer grid: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
# R SEQ PREVIEW in the piano roll: pencil, paint and stamp preview through Session.auditionAdded
# (silent while playing, like a lit step), and the sequencer's lit step uses the same rule.
roll="$app/Editors/RollNoteGrid.swift"
n=$(grep -c 'session.auditionAdded(' "$roll" || true)
[ "$n" -eq 3 ] || { echo "FAIL R SEQ PREVIEW: pencil, paint and stamp must preview via auditionAdded (found $n)"; exit 1; }
grep -q 'guard previewsAddedNotes else' "$app/Model/Session+BeatSequencer.swift" ||
  { echo "FAIL R SEQ PREVIEW: a lit step must use previewsAddedNotes"; exit 1; }
echo "piano roll draw preview: silent while playing (pencil, paint, stamp)"
# R SEQ DELETE: picked clips go on the first Delete, a sequencer lane's clips included; the
# sequencer and its lanes themselves are never removed by it (Session.deleteInTracksArea,
# Session.deleteSelectedTracks: the Tracks area's and the mixer's Delete).
awk '/func deleteInTracksArea/,/^    }$/' "$app/Model/Session+Notes.swift" | grep -q 'sequencerSparedByDelete' &&
  { echo "FAIL R SEQ DELETE: picked clips (a lane's too) must go on the first Delete, never be filtered out"; exit 1; }
awk '/func deleteInTracksArea/,/^    }$/' "$app/Model/Session+Notes.swift" | grep -q 'if !selectedRegionIDs.isEmpty { deleteSelectedRegions(); return }' ||
  { echo "FAIL R SEQ DELETE: the Tracks area's Delete must take the picked clips"; exit 1; }
awk '/func deleteSelectedTracks/,/^    }$/' "$app/Model/Session+Notes.swift" | grep -q 'if sequencerSparedByDelete != nil' ||
  { echo "FAIL R SEQ DELETE: the mixer's Delete must spare a sequencer in hand"; exit 1; }
awk '/func deleteInTracksArea/,/^    }$/' "$app/Model/Session+Notes.swift" | grep -q 'if let mainID = sequencerHeaderToDelete' ||
  { echo "FAIL R SEQ DELETE: Delete with a sequencer's stack header focused must take the whole sequencer"; exit 1; }
grep -q 'sequencerMainID(for: id) == id, selectedRegionID != nil' "$app/Model/TrackSelection.swift" ||
  { echo "FAIL R SEQ DELETE: a tap on a sequencer's stack header must end the clip pick so Delete takes the stack"; exit 1; }
echo "Delete takes picked clips first (lane clips too), spares a sequencer whose lane is in hand; its stack header takes the whole sequencer"
# R SEQ NAMES: each lane's header reads, left to right: power, subrow chevron, track icon, full
# name (it shrinks to fit, never cut by the keys after it), then M / S and the compact controls
# (↻ a new random part, − + the row's note). One row height for every lane (no separate name bar).
view="$app/Editors/BeatSequencerView.swift"
header=$(awk '/private func laneHeader/,/^    }$/' "$view")
order=$(printf '%s\n' "$header" | grep -n -e 'BeatLaneLamp(' -e 'toggleRowExpanded' -e 'AltTrackIcon.name(row)' -e 'Text(row.name)' -e 'BeatLaneStrip(' | cut -d: -f1 | tr '\n' ' ')
first=$(printf '%s\n' "$header" | grep -n 'BeatLaneLamp(' | cut -d: -f1)
chev=$(printf '%s\n' "$header" | grep -n 'toggleRowExpanded' | cut -d: -f1)
icon=$(printf '%s\n' "$header" | grep -n 'AltTrackIcon.name(row)' | cut -d: -f1)
name=$(printf '%s\n' "$header" | grep -n 'Text(row.name)' | cut -d: -f1)
strip=$(printf '%s\n' "$header" | grep -n 'BeatLaneStrip(' | cut -d: -f1)
{ [ -n "$first" ] && [ -n "$chev" ] && [ -n "$icon" ] && [ -n "$name" ] && [ -n "$strip" ] &&
  [ "$first" -lt "$chev" ] && [ "$chev" -lt "$icon" ] && [ "$icon" -lt "$name" ] && [ "$name" -lt "$strip" ]; } ||
  { echo "FAIL R SEQ NAMES: lane header order must be lamp, chevron, icon, name, M/S (got lines: $order)"; exit 1; }
printf '%s\n' "$header" | grep -q 'minimumScaleFactor' ||
  { echo "FAIL R SEQ NAMES: the lane name must shrink to fit rather than be cut short"; exit 1; }
grep -q 'static let laneHeight: CGFloat = laneRowHeight' "$view" ||
  { echo "FAIL R SEQ NAMES: one lane height for every lane"; exit 1; }
grep -q 'nameBar(' "$view" &&
  { echo "FAIL R SEQ NAMES: the separate name bar is gone; the name lives in the header"; exit 1; }
regen=$(printf '%s\n' "$header" | grep -n 'regenerate(row, mode)' | cut -d: -f1)
note=$(printf '%s\n' "$header" | grep -n 'session.setRowNote(' | head -1 | cut -d: -f1)
{ [ -n "$regen" ] && [ -n "$note" ] && [ "$strip" -lt "$regen" ] && [ "$regen" -lt "$note" ]; } ||
  { echo "FAIL R SEQ NAMES: after M / S come the compact controls: ↻ then − + (got strip $strip, ↻ $regen, note $note)"; exit 1; }
echo "lane header: power, chevron, icon, full name, M / S, then ↻ and − +"
# R SEQ LANE M/S: every lane has M and S, the same track switches as its header and strip.
awk '/^struct BeatLaneStrip/,/^}$/' "$view" | grep -q 'switchKey("M", lit: live.mute, color: Analog.audioBlue, name: "Mute", flashing: live.implicitMute \&\& !live.mute) { session.setMute(rowID, !live.mute) }' ||
  { echo "FAIL R SEQ LANE M/S: each lane needs an M key on its track's mute"; exit 1; }
awk '/^struct BeatLaneStrip/,/^}$/' "$view" | grep -q 'switchKey("S", lit: live.solo, color: Analog.vocalAmber, name: "Solo", safe: live.soloSafe) { session.pressSolo(rowID) }' ||
  { echo "FAIL R SEQ LANE M/S: each lane needs an S key on its track's solo"; exit 1; }
echo "lane Mute and Solo: on every lane, the track's own switches"
# R SEQ LIVE VIEW: all editable leaf canvases (and the mini map) watch the live edit
# revision themselves and read the project's current values inside the observer.
for leaf in laneKeys valueKeys autoRow velocityKeys unlitVelocityKeys miniMap; do
  body=$(awk -v name="$leaf" '$0 ~ "private func " name "\\(" { seen=1 } seen { print } seen && /^    }$/ { exit }' "$view")
  printf '%s\n' "$body" | grep -q 'BeatEdited(gesture: session.gesture)' ||
    { echo "FAIL R SEQ LIVE VIEW: $leaf does not observe the live revision"; exit 1; }
  printf '%s\n' "$body" | grep -q 'let current = session.project.track(mainID)?.sequencer' ||
    { echo "FAIL R SEQ LIVE VIEW: $leaf does not read live project settings"; exit 1; }
done
grep -A9 '^struct BeatEdited' "$view" | grep -q '@ObservedObject var gesture: GestureBox' ||
  { echo "FAIL R SEQ LIVE VIEW: the editing leaf must directly observe the gesture"; exit 1; }
echo "live sequencer grid: all six leaves read current project values before release"
# R SEQ SHARED: one shared dropdown/renderer, Velocity by default, no extra permanent row.
grep -q '@Published var sharedEditMode: StepEditMode = .velocity' "$app/Model/Session+StepSequencer.swift" ||
  { echo "FAIL R SEQ SHARED: the shared bottom editor must default to Velocity"; exit 1; }
bottom=$(awk '/private func velocityLane/,/^    }$/' "$view")
for pattern in 'ForEach(StepEditMode.allCases)' 'st.sharedEditMode = choice' 'randomizeSharedEditor(mainID: mainID, rowID: row.id, mode: mode)' 'if mode == .velocity' 'valueKeys(row, mode: mode' ; do
  printf '%s\n' "$bottom" | grep -Fq "$pattern" ||
    { echo "FAIL R SEQ SHARED: missing single editor mode wiring: $pattern"; exit 1; }
done
echo "shared bottom lane: all modes, current track, live value keys, mode-specific randomizer"
# R SEQ JUMP: the frame uses the existing transport, a raised key and the Reduce Motion path.
hops=$(awk '/^struct BeatLaneHops/,/^}$/' "$view")
for pattern in 'BeatHop.scheduled(' 'if reduceMotion' 'rect.minY - rise' 'BeatLaneKeys.drawKey(layer, rect: lifted' ; do
  printf '%s\n' "$hops" | grep -Fq "$pattern" ||
    { echo "FAIL R SEQ JUMP: missing $pattern"; exit 1; }
done
echo "sequencer jumps: real onset schedule, raised repeat cell, reduced-motion flash"
"$swiftc" -O "$work/stubs.swift" "$app/Model/BeatGrid.swift" "$app/Model/StepSequencerRows.swift" \
  "$app/Tests/BeatGridSelfTest.swift" "$app/Tests/StepSequencerRowsSelfTest.swift" "$work/main.swift" -o "$work/seq"
"$work/seq"
