#!/bin/sh
# Fixed Audio FX → rack routing on Linux. Existing DSP tests still exercise the internal
# transition ramp; source rules now enforce that the old reverse-order UI is removed and
# Rack OFF bypasses only the 500-series bays. iPad self-test covers save/undo.
# Usage: SWIFTC=path/to/swiftc tools/rackorder/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
MAIN="$here/main.swift" sh "$here/../dspsession/check.sh"

fail=0
rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
rule Model/Project.swift 'Array(quickRange(count: count)) + Array(efxRange)' "Audio FX must always run before the 500-series rack"
rule Model/Project.swift 'chainBypassed && Rack.efxRange.contains(index)' "rack bypass affects only the eight bays"
rule Engine/AudioEngine.swift 'track.rack.bypassesSlot(at: rackIndex)' "the engine must only bypass rack slots"
rule UI/RackDrawerView.swift 'SquareSwitch(title: "RACK ON"' "each rack must have its own ON/OFF switch"
rule Model/Session+Rack.swift 'r.chainBypassed = t.rack.chainBypassed' "recalling a chain must preserve rack power"
rule Engine/AudioGraph.swift 'n.renderRack(entry: t, frames: frames, scratch: scratch, strip: !t.stripInRender)' "tracks keep live fade and slot processing"
# Menus open on a tap (Menu) or a two-finger tap / right-click (.dawContextMenu), never a one-finger hold.
if grep -n '\.contextMenu' "$app/UI/QuickTrackView.swift"; then echo "  FAIL UI/QuickTrackView.swift: use Menu or .dawContextMenu, never .contextMenu"; fail=1; fi
[ "$fail" = 0 ] && echo "rack order sources: ok"
exit $fail
