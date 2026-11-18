#!/bin/sh
# Route Effects Rack before Audio FX on Linux (no Xcode), with the real engine (built as
# tools/dspsession builds it): the rack order flips the sound (×2 then clip vs clip then ×2),
# the live swap dips (old order out, new order in, 5 ms each) with no sample jump, a quick
# re-toggle turns the dip round without a jump, and after the dip the new order plays exactly.
# Then the sources: the Quick Track ••• menu item (a Toggle, so the menu draws its checkmark
# from the song) and the Session setter (one undo step). The Session itself is R EFX RACK FIRST
# (Tests/EfxRackOrderSelfTest.swift) on the iPad.
# Usage: SWIFTC=path/to/swiftc tools/rackorder/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
MAIN="$here/main.swift" sh "$here/../dspsession/check.sh"

fail=0
rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
rule UI/QuickTrackView.swift 'Label("Route Effects Rack before Audio FX", systemImage: "arrow.left.arrow.right")' "the Quick Track ••• menu must offer Route Effects Rack before Audio FX"
rule UI/QuickTrackView.swift 'Toggle(isOn: Binding(get: { session.project.track(t.id)?.rack.efxRackFirst ?? false },' "the item must be a Toggle reading the song, so its checkmark is redrawn each time"
rule UI/QuickTrackView.swift 'set: { session.setEfxRackFirst(channelID: t.id, $0) })) {' "checking it must go through the Session (one undo step)"
rule Model/Session+QuickTrack.swift 'p.update(channelID) { $0.rack.efxRackFirst = on }' "the setter must change only that channel's rack"
rule Model/Project.swift 'efxRackFirst = try c.decodeIfPresent(Bool.self, forKey: .efxRackFirst) ?? false' "older songs must open with the switch off"
rule Model/Project.swift 'var processingOrder: [Int] { Rack.processingOrder(count: slots.count, efxRackFirst: efxRackFirst) }' "the engine's order must follow the switch"
rule Engine/AudioEngine.swift 'if let p = previous() { e.fadeFromSlots = p.slots; e.fadeFromKeys = p.keyFeeds }' "a swap must hand the old order to the audio thread to fade out"
rule Engine/AudioGraph.swift 'n.renderRack(entry: t, frames: frames, scratch: scratch, strip: !t.stripInRender)' "tracks must play the rack through the dip"
rule Engine/AudioGraph.swift 'b.node.renderRack(entry: b, frames: frames, scratch: scratch)' "auxes must play the rack through the dip"
rule Engine/AudioGraph.swift 'm.renderRack(entry: master, frames: frames, scratch: scratch)' "the master must play the rack through the dip"
# Menus open on a tap (Menu) or a two-finger tap / right-click (.dawContextMenu), never a one-finger hold.
if grep -n '\.contextMenu' "$app/UI/QuickTrackView.swift"; then echo "  FAIL UI/QuickTrackView.swift: use Menu or .dawContextMenu, never .contextMenu"; fail=1; fi
[ "$fail" = 0 ] && echo "rack order sources: ok"
exit $fail
