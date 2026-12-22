#!/bin/sh
# Shift-drag to copy, the pure rules, on Linux (no Xcode): compiles Model/CopyDrag.swift with
# MidiNote and AutomationPoint lifted out of the model, and Tests/CopyDragSelfTest.swift.
# Usage: tools/copydrag/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
{ echo "import Foundation"; awk '/^struct MidiNote: /,/^}/' "$app/Model/Regions.swift"; awk '/^struct AutomationPoint: /,/^}/' "$app/Model/Automation.swift"; awk '/^enum AutomationCurve /,/^}/' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift"; awk '/^enum ZoomGrid/,/^}/; /^enum SnapValue/,/^}/' "$app/Model/Snap.swift"; } > "$work/types.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
CopyDragSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("copydrag: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/types.swift" "$app/Model/CopyDrag.swift" "$app/Tests/CopyDragSelfTest.swift" "$work/main.swift" -o "$work/copydrag"
"$work/copydrag"
