#!/bin/sh
# Mixer MIDI clip previews use the shared transport Core Animation playhead,
# with no SwiftUI redraw of every strip on each display frame.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
parts="$app/UI/MixerStripParts.swift"
model="$app/Model/MixerModel.swift"
session="$app/Model/Session+Mixer.swift"
layer="$app/UI/LayerPlayhead.swift"

has() { grep -Fq "$2" "$1" || { echo "FAIL $3"; exit 1; }; }
absent() { if grep -Fq "$2" "$1"; then echo "FAIL $3"; exit 1; fi; }

has "$parts" 'LayerPlayhead(position: clock.position' "Mixer MIDI tile must use transport position"
has "$parts" 'if c.isMIDI {' "Playhead must belong to MIDI clip previews"
has "$parts" 'scrollBeats: c.startBeats' "Playhead left edge must align with region start"
has "$parts" 'clipLengthBeats: max(c.lengthBeats, 0.25)' "Playhead scale must use full region length"
has "$parts" '.allowsHitTesting(false)' "Playhead must not block tile tap or long-press drag"
has "$parts" '@EnvironmentObject private var clock: DisplayClock' "Tile needs non-publishing display clock"
has "$model" 'var startBeats: Double' "Clip preview must preserve its project beat offset"
has "$session" 'startBeats: r.startBeats' "Session must supply the region's actual start beat"
has "$layer" 'var clipLengthBeats: Double? = nil' "Reusable playhead needs optional normalized clip scale"
has "$layer" 'Double(bounds.width) / $0' "Playhead must follow dynamic tile width"
has "$layer" 'CATransaction.setDisableActions(true)' "The line should not apply implicit animations"
has "$layer" 'watch = box.$value.sink' "Transport position must move only the CALayer"
# Mixer parts must not subscribe a strip or its view to every transport frame.
absent "$parts" '@ObservedObject var position: TransportPositionBox' "No per-frame SwiftUI mixer updates"
if awk '/^struct ClipTile/,/^}/' "$parts" | grep -Fq 'GeometryReader'; then
  echo 'FAIL A clip tile must not use a new GeometryReader per mixer strip'; exit 1
fi
if command -v swiftc >/dev/null; then
  for f in "$parts" "$model" "$session" "$layer"; do swiftc -frontend -parse "$f"; done
fi
echo 'Mixer MIDI playhead: source and parse checks passed'
