#!/bin/sh
# The Step Sequencer's pure rules on Linux (no Xcode): compiles Model/BeatGrid.swift +
# Tests/BeatGridSelfTest.swift (R SEQ GRID, R SEQ PREVIEW) with stand-ins for Region and MidiNote;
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
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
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
# R SEQ NAMES: every lane's full name shows in its own bar across the lane, above the keys; the
# pad's plate (ROLL, VOL / PAN, lamp) never carries the name, so knobs can't cut it short.
view="$app/Editors/BeatSequencerView.swift"
grep -q 'nameBar(row, selected: selected, color: color, source: source)' "$view" ||
  { echo "FAIL R SEQ NAMES: each lane must show its name bar above its keys"; exit 1; }
grep -q 'static let laneHeight: CGFloat = nameBarHeight + laneRowHeight' "$view" ||
  { echo "FAIL R SEQ NAMES: one lane height for every lane (name bar + row)"; exit 1; }
awk '/private func laneHeader/,/^    }$/' "$view" | grep -q 'Text(row.name)' &&
  { echo "FAIL R SEQ NAMES: the lane pad must not carry the name (it is cut short there)"; exit 1; }
echo "lane names: full, in a bar across each lane"
# R SEQ LANE M/S: every lane has M and S, the same track switches as its header and strip.
awk '/^struct BeatLaneStrip/,/^}$/' "$view" | grep -q 'switchKey("M", lit: live.mute, color: Analog.audioBlue, name: "Mute", flashing: live.implicitMute \&\& !live.mute) { session.setMute(rowID, !live.mute) }' ||
  { echo "FAIL R SEQ LANE M/S: each lane needs an M key on its track's mute"; exit 1; }
awk '/^struct BeatLaneStrip/,/^}$/' "$view" | grep -q 'switchKey("S", lit: live.solo, color: Analog.vocalAmber, name: "Solo", safe: live.soloSafe) { session.pressSolo(rowID) }' ||
  { echo "FAIL R SEQ LANE M/S: each lane needs an S key on its track's solo"; exit 1; }
echo "lane Mute and Solo: on every lane, the track's own switches"
"$swiftc" -O "$work/stubs.swift" "$app/Model/BeatGrid.swift" "$app/Tests/BeatGridSelfTest.swift" "$work/main.swift" -o "$work/seq"
"$work/seq"
