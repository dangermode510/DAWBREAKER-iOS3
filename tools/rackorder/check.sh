#!/bin/sh
# Route Effects Rack before Audio FX on Linux: the engine test proves the order is the sound and
# the live swap dips instead of clicking; the source rules tie the per-channel switch to the
# order the engine plays, and Rack OFF bypasses only the 500-series bays. iPad self-test covers
# save / undo.
# Usage: SWIFTC=path/to/swiftc tools/rackorder/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
MAIN="$here/main.swift" sh "$here/../dspsession/check.sh"

fail=0
rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
rule Model/Project.swift 'efxRackFirst ? Array(efxRange) + Array(quickRange(count: count))' "the switch puts the eight bays before the Audio FX"
rule Model/Project.swift ': Array(quickRange(count: count)) + Array(efxRange)' "switch off: Audio FX, then the Efx Rack"
rule Model/Project.swift 'Rack.processingOrder(count: slots.count, efxRackFirst: efxRackFirst)' "the channel's own switch picks its order"
rule Model/Project.swift 'decodeIfPresent(Bool.self, forKey: .efxRackFirst)' "a saved song keeps its order"
rule Engine/AudioEngine.swift 'first = track.rack.efxRackFirst' "a live swap dips (old order out, new order in)"
rule Model/Session+Rack.swift 'r.efxRackFirst = t.rack.efxRackFirst' "recalling a chain keeps the channel's order"
rule UI/QuickTrackView.swift 'Route Effects Rack before Audio FX' "the switch is in Quick Track's menu"
rule Model/Project.swift 'chainBypassed && Rack.efxRange.contains(index)' "rack bypass affects only the eight bays"
rule Engine/AudioEngine.swift 'track.rack.bypassesSlot(at: rackIndex)' "the engine must only bypass rack slots"
rule UI/RackDrawerView.swift 'SquareSwitch(title: "RACK ON"' "each rack must have its own ON/OFF switch"
rule Model/Session+Rack.swift 'r.chainBypassed = t.rack.chainBypassed' "recalling a chain must preserve rack power"
rule Engine/AudioGraph.swift 'n.renderRack(entry: t, frames: frames, scratch: scratch, strip: !t.stripInRender)' "tracks keep live fade and slot processing"
# Menus open on a tap (Menu) or a two-finger tap / right-click (.dawContextMenu), never a one-finger hold.
if grep -n '\.contextMenu' "$app/UI/QuickTrackView.swift"; then echo "  FAIL UI/QuickTrackView.swift: use Menu or .dawContextMenu, never .contextMenu"; fail=1; fi
[ "$fail" = 0 ] && echo "rack order sources: ok"
exit $fail
