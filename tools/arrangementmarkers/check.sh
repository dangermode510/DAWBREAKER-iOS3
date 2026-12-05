#!/bin/sh
# Named arrangement marker value, persistence and wiring checks without Apple SDKs.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed = 0
ArrangementMarkerSelfTest.run { good, message in
    if good { passed += 1 } else { failed += 1; print("FAIL: \(message)") }
}
print("arrangementmarkers model: \(passed) passed, \(failed) failed")
if failed > 0 { exit(1) }
SWIFT
"$swiftc" -swift-version 5 "$app/Model/ArrangementMarker.swift" "$app/Tests/ArrangementMarkerSelfTest.swift" "$work/main.swift" -o "$work/check"
"$work/check"
awk '/^extension Session \{/{exit} {print}' "$app/Model/ArrangementSectionSwap.swift" > "$work/section.swift"
cp "$here/section_main.swift" "$work/main.swift"
"$swiftc" -swift-version 5 "$app/Model/ArrangementMarker.swift" "$work/section.swift" \
    "$here/section_stubs.swift" "$work/main.swift" -o "$work/sections"
"$work/sections"
for file in Model/Project.swift Model/Session+ArrangementMarkers.swift Model/ArrangementSectionSwap.swift UI/TracksRuler.swift Tests/SelfTest.swift Tests/ArrangementSectionSelfTest.swift; do
    "$swiftc" -frontend -parse "$app/$file"
done
rg -q 'arrangementMarkers = ArrangementMarker.recalled' "$app/Model/Project.swift"
rg -q 'edit\("Add Marker"\)' "$app/Model/Session+ArrangementMarkers.swift"
rg -q 'edit\("Rename Marker"\)' "$app/Model/Session+ArrangementMarkers.swift"
rg -q 'edit\("Remove Marker"\)' "$app/Model/Session+ArrangementMarkers.swift"
rg -q 'onDAWContextMenuOpen' "$app/UI/TracksRuler.swift"
rg -Fq 'map.x(marker.beat)' "$app/UI/TracksRuler.swift"
rg -q 'ArrangementMarkerSelfTest.run' "$app/Tests/SelfTest.swift"
rg -Fq 'arrangementSectionRegressions(check)' "$app/Tests/SelfTest.swift"
rg -q 'session.swapArrangementSections' "$app/UI/TracksRuler.swift"
echo 'arrangementmarkers wiring: passed'
