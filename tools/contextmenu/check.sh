#!/bin/sh
# Context menus open on a two-finger tap / right-click only, and header controls never lift the
# track, on Linux (no Xcode): compiles Model/ContextMenuTouch.swift and
# Tests/ContextMenuTouchSelfTest.swift, and checks the app's menu recognisers by source.
# Usage: tools/contextmenu/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ContextMenuTouchSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("context menu touch: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/ContextMenuTouch.swift" "$app/Tests/ContextMenuTouchSelfTest.swift" "$work/main.swift" -o "$work/contextmenu"
"$work/contextmenu"

# Source rules: no one-finger hold opens a context menu or a menu with a tap action anywhere.
bad=0
fail() { echo "  FAIL $1"; bad=1; }
grep -q "UILongPressGestureRecognizer" "$app/UI/DAWMenu.swift" && fail "UI/DAWMenu.swift: a long-press recogniser opens context menus again"
grep -q "TwoFingerTapRecognizer(target" "$app/UI/DAWMenu.swift" || fail "UI/DAWMenu.swift: the two-finger tap recogniser is missing"
grep -q "Trackpad.secondaryClick(target: self" "$app/UI/DAWMenu.swift" || fail "UI/DAWMenu.swift: right-click / trackpad two-finger click is missing"
grep -q "LongPressGesture" "$app/UI/DAWMenu.swift" && fail "UI/DAWMenu.swift: a Menu opens on a one-finger hold again"
grep -q "HoldDragRule.mayLift(controlHeld: KnobTurnActivity.isTurning)" "$app/UI/TrackReorderGesture.swift" || fail "UI/TrackReorderGesture.swift: a header control can lift the track again"
grep -q "KnobTurnActivity.begin()" "$app/UI/KnobTurn.swift" || fail "UI/KnobTurn.swift: sliders no longer hold the finger"
grep -q "sliderDrag(" "$app/UI/AltShell.swift" || fail "UI/AltShell.swift: its slider does not use the shared SliderDrag"
grep -q "VirtualKnob(normalized:" "$app/UI/TracksHeaderRow.swift" || fail "UI/TracksHeaderRow.swift: the header's Volume / Pan must be the shared knob (it holds the finger)"
grep -q "DragGesture(minimumDistance: 1)" "$app/UI/TracksHeaderRow.swift" && fail "UI/TracksHeaderRow.swift: a header slider has its own drag again (use sliderDrag)"
awk '/^struct AltHSlider/,/^}/' "$app/UI/AltShell.swift" | grep -q "DragGesture(" && fail "UI/AltShell.swift: AltHSlider has its own drag again (use sliderDrag)"
# A right-click recogniser takes the pointer only (a finger tap passes a .secondary mask check),
# so every one is made by Trackpad.secondaryClick.
grep -q "allowedTouchTypes = pointerOnly" "$app/UI/Trackpad.swift" || fail "UI/Trackpad.swift: secondaryClick no longer limits itself to the pointer"
others=$(grep -rln "buttonMaskRequired = .secondary" --include=*.swift "$app" | grep -v "/UI/Trackpad.swift" || true)
[ -n "$others" ] && fail "a right-click recogniser made outside Trackpad.secondaryClick (fingers would open menus): $others"
# No system context menus (they open on a one-finger hold).
sys=$(grep -rln "\.contextMenu {\|\.contextMenu(" --include=*.swift "$app" | grep -v "/UI/DAWMenu.swift" || true)
[ -n "$sys" ] && fail "a system context menu opens on a one-finger hold: $sys"
if [ $bad -ne 0 ]; then exit 1; fi
echo "context menu source rules: ok"
