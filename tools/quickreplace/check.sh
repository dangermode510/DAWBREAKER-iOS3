#!/bin/sh
# Replace… on Quick Track cards (Model/PluginReplace.swift) on Linux (no Xcode):
#  1. compiles the Rack / MidiRack / instrument Replace rules against small stand-ins and checks
#     the new plug-in lands in the same slot with the old one's bypass (and the instrument's
#     level, the MIDI FX record point), never in an empty slot, and times a swap;
#  2. checks the sources: every Quick Track card (instrument, MIDI FX, Audio FX) offers
#     Replace… in its two-finger / right-click menu and swaps in place through the Session.
# The undo step, Commit Through and the real plug-ins are R QUICK TRACK REPLACE on the iPad.
# Usage: tools/quickreplace/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
{ echo "import Foundation"; cat "$here/standins.swift" "$app/Model/PluginReplace.swift" "$here/main.swift" | grep -v '^import Foundation'; } > "$work/all.swift"
"$swiftc" -O -module-name QuickReplace "$work/all.swift" -o "$work/quickreplace"
"$work/quickreplace"

fail=0
rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
rule UI/QuickTrackView.swift 'onReplace: { session.replaceInstrument(channelID: id, with: $0) }' "the instrument card must swap its instrument in place"
rule UI/QuickTrackView.swift 'session.replaceMidiFX(channelID: id, at: i, with: source)' "a MIDI FX card must swap in place"
rule UI/QuickTrackView.swift 'session.replaceAudioFX(channelID: id, at: i, with: source)' "an Audio FX card must swap in place"
rule UI/QuickTrackView.swift 'Label("Replace…", systemImage: "arrow.triangle.2.circlepath")' "the card menu must offer Replace…"
rule UI/QuickTrackView.swift 'if mode == .replace { onReplace?(source) }' "the Replace… pick must go to the card's own swap"
rule UI/MixerPluginSlots.swift 'session.replaceInstrument(channelID: channelID, with: source)' "the mixer's instrument Replace… must keep the power key and level too"
rule Model/Session+PluginSlots.swift 't.rack.replace(at: index, with: source)' "an Audio FX swap must keep the slot and bypass"
rule Model/Session+PluginSlots.swift 't.midiRack.replace(at: index, with: source)' "a MIDI FX swap must keep the slot and bypass"
rule Model/Session+PluginSlots.swift 'if let old, t.freezeThrough == old { t.freezeThrough = slot.instanceID }' "Commit Through must follow the swap"
# The card menu opens on a two-finger tap / right-click only (never the system one-finger hold).
if grep -n '\.contextMenu' "$app/UI/QuickTrackView.swift"; then echo "  FAIL UI/QuickTrackView.swift: use .dawContextMenu, never .contextMenu"; fail=1; fi
[ "$fail" = 0 ] && echo "quick replace sources: ok"
exit $fail
