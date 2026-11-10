#!/bin/sh
# Quick Track cards dragged by their header (UI/QuickTrackView.swift) on Linux (no Xcode): the
# cards' widths along the row, the plan that slides the others over, where a drag lands and the
# chain position that becomes (Model/PluginSlotRules.swift, Model/TrackReorder.swift's pure
# TrackReorderPlan + RackUnitReorder). Usage: tools/quickreorder/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-${SWIFTC:-swiftc}}
OUT=$(mktemp -d)
# The pure part of TrackReorder.swift: everything before its Project / Session extensions.
awk '/^extension Project \{/ { exit } { print }' "$APP/Model/TrackReorder.swift" > "$OUT/TrackReorderPure.swift"
"$SWIFTC" -O "$APP/Model/PluginSlotRules.swift" "$OUT/TrackReorderPure.swift" "$here/main.swift" -o "$OUT/quickreorder"
"$OUT/quickreorder"
