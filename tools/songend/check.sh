#!/bin/sh
# The Song End marker on Linux (no Xcode): compiles Model/SongEnd.swift and
# Tests/SongEndSelfTest.swift, runs R SONG END, then checks the wiring (engine stop, export
# length, the flag over the playhead). Usage: tools/songend/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
SongEndSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("song end: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/SongEnd.swift" "$app/Tests/SongEndSelfTest.swift" "$work/main.swift" -o "$work/songend"
"$work/songend"
cd "$app"
bad=0
grep -q "SongEnd.reached(" Engine/AudioEngine.swift || { echo "  FAIL R SONG END: the engine must stop the transport on the end"; bad=1; }
grep -q "framesToSongEnd(framesToCycleEnd(" Engine/AudioEngine.swift || { echo "  FAIL R SONG END: the engine must cut its blocks on the end"; bad=1; }
[ "$(grep -c 'framesToSongEnd(framesToCycleEnd(' Engine/AudioEngine.swift)" -eq 2 ] || { echo "  FAIL R SONG END: the live and the offline render must both stop on the end"; bad=1; }
grep -q "post(.songEnd(beats: project.songEndBeats))" Engine/AudioEngine.swift || { echo "  FAIL R SONG END: every applied project must hand the engine its end"; bad=1; }
grep -q "enqueue(.songEndStops(trackID == nil))" Engine/AudioEngine.swift || { echo "  FAIL R SONG END: a track render must play past the end, a mix render stop on it"; bad=1; }
grep -q "SongEnd.exportSeconds(end: project.songEndBeats" Model/Session+Export.swift || { echo "  FAIL R SONG END: an export must run to the end marker"; bad=1; }
grep -q "SongEnd.playStart(" Model/Session+Transport.swift || { echo "  FAIL R SONG END: Play past the end must start from bar 1"; bad=1; }
grep -q "SongEnd.grown(" Model/Session+Arrangement.swift || { echo "  FAIL R SONG END: clips past the end must move it out"; bad=1; }
grep -q "var lengthBars: Int = SongEnd.defaultBars" Model/Project.swift || { echo "  FAIL R SONG END: a new song must end on bar 129"; bad=1; }
awk '/PlayheadView\(map: live/{p=NR} /SongEndFlag\(/{f=NR} END{exit !(p && f && f > p)}' UI/TracksAreaView.swift || { echo "  FAIL R SONG END: the flag must sit over the playhead (always grabbable)"; bad=1; }
grep -q "EdgeScroller.shared.follow" UI/SongEndMarker.swift || { echo "  FAIL R SONG END: dragging the flag past the edge must scroll the lanes"; bad=1; }
[ $bad -eq 0 ] && echo "song end wiring: ok"
exit $bad
