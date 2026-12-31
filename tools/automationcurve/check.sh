#!/bin/sh
# Bendable automation curves on Linux (no Xcode): lifts the curve maths the lanes draw and the
# engine plays (Engine/AudioGraph.swift › AutomationCurve), the automation point and lane, the
# point edits and Copy Curve To out of the app, and runs R AUTOMATION CURVE
# (Model/Automation.swift › AutomationCurveSelfTest): straight at 0, ends on the points, one
# direction only, strong mirrored full bends, the handle on the curve, handle drags, the lane
# playing its bend, old songs opening straight, curves saved and kept by moves and copies, S
# segments (ends, middle, easing, one way, saved, copied) and the lane menu's shapes.
# Also checks that playback reads each point's curve.
# Usage: tools/automationcurve/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{
  echo "import Foundation"
  echo "enum AutomationTarget: Codable, Equatable { case volume }"
  awk '/^enum AutomationCurve /,/^}/' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift"
  awk '/^struct AutomationPoint: /,/^}/; /^extension AutomationPoint /,/^}/; /^struct AutomationLane: /,/^}/; /^enum AutomationEdit /,/^}/; /^enum AutomationShape: /,/^}/; /^enum AutomationCurveSelfTest /,/^}/; /^enum SequencerAutomationSplice /,/^}/; /^enum SequencerAutomationSpliceSelfTest /,/^}/' "$app/Model/Automation.swift"
  awk '/^enum AutomationCopy /,/^}/' "$app/Model/CopyDrag.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = AutomationCurveSelfTest.failures() + SequencerAutomationSpliceSelfTest.failures()
for m in f { print("  FAIL R AUTOMATION CURVE: " + m) }
print(f.isEmpty ? "R AUTOMATION CURVE: pass" : "R AUTOMATION CURVE: \(f.count) FAILED")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" "$work/lifted.swift" "$work/main.swift" -o "$work/curve" > "$work/build.log" 2>&1 || { cat "$work/build.log"; rm -rf "$work"; exit 1; }
status=0
"$work/curve" || status=1
cd "$app"
grep -q "curves: pts.map(\\\\.playCurve)" Engine/AudioEngine.swift || { echo "  FAIL playback must get each point's curve, S segments included (Engine/AudioEngine.swift)"; status=1; }
grep -q "AutomationCurve.value(from: values\[lo\], to: values\[hi\]" Engine/AudioGraph.swift || { echo "  FAIL AutomationPlan must play the curve"; status=1; }
grep -q "AutomationCurve.value(from: a.value, to: c.value, at: t, curve: a.playCurve)" Model/Automation.swift || { echo "  FAIL the lane's value must follow the curve"; status=1; }
grep -q "addQuadCurve" UI/AutomationLaneView.swift || { echo "  FAIL the lane must draw the bezier"; status=1; }
grep -q "AutomationCurve.handle(a.playCurve)" UI/AutomationLaneView.swift || { echo "  FAIL the lane's handle must sit on the curve that plays (S segments too)"; status=1; }
grep -q "a.sCurve" UI/AutomationLaneView.swift || { echo "  FAIL the lane must draw S segments"; status=1; }
rm -rf "$work"
exit $status
