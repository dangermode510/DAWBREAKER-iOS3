#!/bin/sh
# The Tracks area's timeline rules on Linux (no Xcode): compiles Model/Timeline.swift,
# Model/TwoFingerSession.swift, Model/EdgeScroll.swift and Tests/TimelineSelfTest.swift. Usage: tools/timeline/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
python3 "$here/selection_source_check.py" "$app"
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
TimelineSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("timeline: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/Timeline.swift" "$app/Model/TwoFingerSession.swift" "$app/Model/EdgeScroll.swift" "$app/Tests/TimelineSelfTest.swift" "$work/main.swift" -o "$work/timeline"
"$work/timeline"
# R EDGE SCROLL wiring: both drag-selects drive the shared edge scroller, and it only runs while
# something is pressed with one touch (a two-finger trackpad or touch scroll never drives it).
cd "$app"
bad=0
grep -q "EdgeScroller.shared.follow" UI/TracksLane.swift || { echo "  FAIL R EDGE SCROLL: the Tracks area drag-select must use EdgeScroller"; bad=1; }
grep -q "EdgeScroller.shared.follow" Editors/RollNoteGrid.swift || { echo "  FAIL R EDGE SCROLL: the piano roll drag-select must use EdgeScroller"; bad=1; }
grep -q "private func followMove" Editors/RollNoteGrid.swift && grep -q "scrolledUnderMove()" Editors/RollNoteGrid.swift || { echo "  FAIL R ROLL MOVE SCROLL: notes dragged to a piano roll edge must scroll it and follow"; bad=1; }
grep -q "PressDown.isDown && PressDown.count < 2 && !PressDown.multiTouched" UI/EdgeScroller.swift || { echo "  FAIL R EDGE SCROLL: the edge scroll must stop when nothing is pressed or a second touch lands"; bad=1; }
grep -q "handMoved" UI/EdgeScroller.swift && { echo "  FAIL R EDGE SCROLL: an edge scroll is not a hand scroll (it must not take back clip drags)"; bad=1; }
[ $(grep -c "CADisplayLink(" UI/EdgeScroller.swift UI/MixerSlotDrag.swift UI/TrackReorderGesture.swift | awk -F: '{s+=$2} END {print s}') -eq 1 ] || { echo "  FAIL R EDGE SCROLL: edge scrolls share one FrameLink"; bad=1; }
[ $bad -eq 0 ] && echo "edge scroll wiring: ok"
exit $bad
