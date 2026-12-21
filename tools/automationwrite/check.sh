#!/bin/sh
# Writing automation while the song plays, on Linux (no Xcode): lifts the curve maths
# (Engine/AudioGraph.swift › AutomationCurve), the automation point, lane and modes
# (Model/Automation.swift) and the writing rules (Model/AutomationWriter.swift) out of the app,
# and runs R AUTOMATION WRITE (AutomationWriteSelfTest): which modes write and which hold after
# letting go, TOUCH writing a move and giving the lane back, a held value as a few points,
# LATCH holding to the stop, WRITE over the lane from playback's start, TRIM shifting the
# lane's own shape inside the range, and a cycle's second lap. Also checks the session's
# wiring: every control's latch reaches the passes, the display clock steps them, a lane being
# written stands aside in the engine, a gesture's end releases TOUCH and TRIM.
# Usage: tools/automationwrite/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{
  echo "import Foundation"
  echo "enum AutomationTarget: Codable, Hashable { case volume }"
  awk '/^enum AutomationCurve /,/^}/' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift"
  awk '/^struct AutomationPoint: /,/^}/; /^extension AutomationPoint /,/^}/; /^struct AutomationLane: /,/^}/; /^enum AutomationMode: /,/^}/' "$app/Model/Automation.swift"
  awk '/^struct AutomationPass: /,/^}/; /^enum AutomationWrite /,/^}/; /^enum AutomationWriteSelfTest /,/^}/' "$app/Model/AutomationWriter.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = AutomationWriteSelfTest.failures()
for m in f { print("  FAIL R AUTOMATION WRITE: " + m) }
print(f.isEmpty ? "R AUTOMATION WRITE: pass" : "R AUTOMATION WRITE: \(f.count) FAILED")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" "$work/lifted.swift" "$work/main.swift" -o "$work/write" > "$work/build.log" 2>&1 || { cat "$work/build.log"; rm -rf "$work"; exit 1; }
status=0
"$work/write" || status=1
rm -rf "$work"
cd "$app"
rule() { grep -q "$2" "$1" || { echo "  FAIL $3 ($1)"; status=1; }; }
rule Model/Session+Controls.swift "automationTouched(channelID, target, value, mode: t.automationMode" "every control's move must reach the writing passes"
rule Model/Session+Controls.swift "releaseAutomationTouches()" "a gesture's end must release TOUCH and TRIM"
rule Model/Session+Controls.swift "endAutomationPasses(on: trackID)" "changing a track's mode ends what its lanes were writing"
rule Model/Session.swift "engine.displayTick = { \[weak self\] t in self?.automationDisplayTick(t) }" "the display clock must step the passes"
rule UI/DisplayClock.swift "engine.displayTick?(newTransport)" "the display clock must call the engine's tick"
rule Engine/AudioEngine.swift "!suspendedAutomation.contains(AutomationPassKey(channel: track.id, target: lane.target))" "a lane being written must stand aside in the engine"
rule Model/Session+AutomationWrite.swift "engine.suspendedAutomation.remove(key)" "a pass's end must give the lane back to the engine"
rule Model/Session+AutomationWrite.swift 'history.push(before, label: "Write Automation")' "writing after the last gesture is one undo step"
exit $status
