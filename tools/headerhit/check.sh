#!/bin/sh
# Track header keys and selecting the track never overlap, on Linux (no Xcode): compiles
# Model/HeaderHitZones.swift (with LaneHeights lifted from Model/Timeline.swift) and
# Tests/HeaderHitSelfTest.swift, and checks by source that the header keys use the rule.
# Usage: tools/headerhit/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
awk '/^enum LaneHeights \{/,/^\}/' "$app/Model/Timeline.swift" > "$work/laneheights.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
HeaderHitSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("header hit: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/HeaderHitZones.swift" "$work/laneheights.swift" "$app/Tests/HeaderHitSelfTest.swift" "$work/main.swift" -o "$work/headerhit"
"$work/headerhit"

bad=0
fail() { echo "  FAIL $1"; bad=1; }
row="$app/UI/TracksHeaderRow.swift"
grep -q "HeaderHit.keySize(" "$row" || fail "UI/TracksHeaderRow.swift: header keys no longer shrink on short rows"
grep -q "HeaderHit.touchHeight(" "$row" || fail "UI/TracksHeaderRow.swift: header keys' touch no longer stays inside the row"
grep -q "if PressDown.headerKeyMayAct { action() }" "$row" || fail "UI/TracksHeaderRow.swift: header keys act on a pinch again"
grep -q "mayAct: { PressDown.headerKeyMayAct }" "$row" || fail "UI/TracksHeaderRow.swift: the I key acts on a pinch again"
grep -q "(44 - size)" "$row" && fail "UI/TracksHeaderRow.swift: a fixed 44 pt key reach is back (it spills into the next row)"
grep -q "started || PressDown.headerKeyMayAct" "$app/UI/SwitchSwipeGesture.swift" || fail "UI/SwitchSwipeGesture.swift: a pinch can start an M / S swipe again"
grep -q "guard !down || PressDown.headerKeyMayAct" "$app/UI/SwitchSwipeGesture.swift" || fail "UI/SwitchSwipeGesture.swift: a pinch finger can hold M / S momentarily again"
grep -q "HeaderHitSelfTest.run(check)" "$app/Tests/SelfTest.swift" || fail "Tests/SelfTest.swift: R HEADER HIT is not run"
if [ $bad -ne 0 ]; then exit 1; fi
echo "header hit source rules: ok"
