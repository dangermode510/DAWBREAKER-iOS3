#!/bin/sh
# Rack order on Linux. The 500 RACK is now an ordinary Audio FX insert (Stock/Series500Insert.swift):
# where it plays is where its card sits among the Audio FX, moved like any other card, so the old
# per-channel "Route Effects Rack before Audio FX" switch is gone. A song saved with the old
# fixed bays opens with one 500 RACK insert placed where the switch had it (first when the bays
# played before the Audio FX, last otherwise) and with the old rack power. The engine test proves
# the two-block order is the sound and that a live swap dips instead of clicking; the source
# rules tie the order, the legacy conversion and rack power together. iPad self-test covers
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
rule Stock/Series500Insert.swift 'inserts.insert(state.insertSlot(bypassed: chainBypassed), at: efxRackFirst ? 0 : inserts.count)' "an old song's bays become one 500 RACK insert in the old order, with the old rack power"
rule Model/ProjectStore.swift 't.rack.promoteLegacy500()' "every opened song converts the old bays"
rule Model/Session+Rack.swift '_ = addNative500(state, channelID: channelID)' "recalling a chain adds it as a 500 RACK insert; the channel's other Audio FX stay"
rule Model/Session+PluginSlots.swift 'func moveAudioFX(channelID: UUID, from: Int, to: Int)' "the 500 RACK's place in the chain is moved like any Audio FX card"
rule UI/Series500InsertFace.swift 'SquareSwitch(title: "RACK ON", isOn: !parent.slot.bypassed' "the 500 RACK insert has its own ON/OFF switch"
rule Model/Project.swift 'chainBypassed && Rack.efxRange.contains(index)' "rack bypass affects only the eight bays"
rule Engine/AudioEngine.swift 'track.rack.bypassesSlot(at: rackIndex)' "the engine must only bypass rack slots"
rule UI/RackDrawerView.swift 'SquareSwitch(title: "RACK ON"' "each rack must have its own ON/OFF switch"
rule Engine/AudioGraph.swift 'n.renderRack(entry: t, frames: frames, scratch: scratch, strip: !t.stripInRender)' "tracks keep live fade and slot processing"
# Menus open on a tap (Menu) or a two-finger tap / right-click (.dawContextMenu), never a one-finger hold.
if grep -n '\.contextMenu' "$app/UI/QuickTrackView.swift"; then echo "  FAIL UI/QuickTrackView.swift: use Menu or .dawContextMenu, never .contextMenu"; fail=1; fi
[ "$fail" = 0 ] && echo "rack order sources: ok"
exit $fail
