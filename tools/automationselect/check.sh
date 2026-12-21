#!/bin/sh
# Automation lane tools on Linux (no Xcode): lifts the lane's tool rules and drag-select box
# (Model/Automation.swift › AutomationLaneTool, AutomationBand) out of the app and runs
# R AUTOMATION SELECT (AutomationSelectSelfTest): the Pointer selects (a click picks one point,
# a drag on empty lane is a drag-select box, Shift-drag adds, a click never adds or deletes),
# only the Pencil adds a point per click, draws and removes a clicked point, and the box keeps
# growing while the view scrolls under it. Also checks the lane is wired to those rules and
# that its box scrolls the view at an edge.
# Usage: tools/automationselect/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{
  echo "import Foundation"
  awk '/^enum EditTool: /,/^}/' "$app/Model/Regions.swift"
  awk '/^enum AutomationCurve /,/^}/' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift"
  awk '/^struct AutomationPoint: /,/^}/; /^enum AutomationLaneTool: /,/^}/; /^struct AutomationBand: /,/^}/; /^enum AutomationSelectSelfTest /,/^}/' "$app/Model/Automation.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = AutomationSelectSelfTest.failures()
for m in f { print("  FAIL R AUTOMATION SELECT: " + m) }
print(f.isEmpty ? "R AUTOMATION SELECT: pass" : "R AUTOMATION SELECT: \(f.count) FAILED")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" "$work/lifted.swift" "$work/main.swift" -o "$work/select" > "$work/build.log" 2>&1 || { cat "$work/build.log"; rm -rf "$work"; exit 1; }
status=0
"$work/select" || status=1
cd "$app"
lane=UI/AutomationLaneView.swift
grep -q "AutomationLaneTool(session.activeTool(.tracks))" $lane || { echo "  FAIL the lane must take its tool from the Tracks area (⌘ = its alternate)"; status=1; }
grep -q "t.emptyClick(" $lane || { echo "  FAIL a click on empty lane must follow AutomationLaneTool"; status=1; }
grep -q "tool.pointClick == .delete" $lane || { echo "  FAIL a click on a point must follow AutomationLaneTool"; status=1; }
grep -q "t.emptyDrag == .draw" $lane || { echo "  FAIL a drag on empty lane must follow AutomationLaneTool"; status=1; }
grep -q "EdgeScroller.shared.follow" $lane || { echo "  FAIL the lane's drag-select must scroll at an edge"; status=1; }
grep -q "lastTap" $lane && { echo "  FAIL the Pointer must never delete a point on a double click"; status=1; }
grep -q "addQuadCurve" $lane || { echo "  FAIL the lane must still draw bezier curves"; status=1; }
grep -q "case .bend(from:" $lane || grep -q "case bend(from:" $lane || { echo "  FAIL curve handles must still bend"; status=1; }
[ "$(grep -c 'edge: session.tracksAutomationScroll' UI/TracksAreaView.swift)" = 2 ] || { echo "  FAIL every Tracks area automation lane must scroll the lanes"; status=1; }
grep -q "pointsPerBeat: view.pointsPerBeat, edge: edge" Editors/AudioEditorView.swift || { echo "  FAIL the editor's automation lane must scroll the editor"; status=1; }
grep -q "session.edgeScrollLanes(dx: dx)" UI/TracksLane.swift || { echo "  FAIL the lanes' box and the automation box must share the lane scroll"; status=1; }
rm -rf "$work"
exit $status
