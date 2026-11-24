#!/bin/sh
# Toolbar sections moved by holding their header (UI/EditorToolbarSection.swift) on Linux (no Xcode):
#  1. compiles Model/ToolbarSectionOrder.swift with the pure part of Model/TrackReorder.swift and
#     Tests/ToolbarOrderSelfTest.swift and runs R TOOLBAR ORDER: kept orders read back, where a drag
#     lands, the sections passed making room, the glide in from where it was let go;
#  2. every touched Swift file parses;
#  3. the sources: both rows (Tracks area, piano roll) lay out their sections in the kept order, a
#     tap still folds, the hold lifts, the scrolling rows let go of a held header.
# Usage: tools/toolbarorder/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
awk '/^extension Project \{/ { exit } { print }' "$app/Model/TrackReorder.swift" > "$work/TrackReorderPure.swift"
"$swiftc" -O -module-name ToolbarOrder "$work/TrackReorderPure.swift" "$app/Model/ToolbarSectionOrder.swift" \
  "$app/Tests/ToolbarOrderSelfTest.swift" "$here/main.swift" -o "$work/toolbarorder"
"$work/toolbarorder"

fail=0
for f in Model/ToolbarSectionOrder.swift UI/EditorToolbarSection.swift UI/TracksAreaView.swift Editors/PianoRollView.swift Tests/ToolbarOrderSelfTest.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done

rule() {   # file, fixed text, what it means
  if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $1: $3"; fail=1; fi
}
rule UI/TracksAreaView.swift 'ToolbarSectionStrip(.tracks,' "the Tracks row lays out its sections in the kept order"
rule Editors/PianoRollView.swift 'ToolbarSectionStrip(.pianoRoll,' "the piano roll row lays out its sections in the kept order"
rule UI/TracksAreaView.swift 'altToolbarRow(compact: true).stillWhileKnobsTurn()' "the scrolling Tracks row lets go of a held header"
rule Editors/PianoRollView.swift 'altHeaderRow(track: track, region: region, compact: true).stillWhileKnobsTurn()' "the scrolling piano roll row lets go of a held header"
rule UI/EditorToolbarSection.swift 'LongPressGesture(minimumDuration: 0.3, maximumDistance: 10)' "the header lifts after a still hold, so a swipe still scrolls"
rule UI/EditorToolbarSection.swift 'if liftedThisPress { liftedThisPress = false; return }' "a tap on the header still folds and unfolds; a press that lifted the section never folds it"
rule UI/EditorToolbarSection.swift '.simultaneousGesture(' "the hold runs alongside the header's fold button, never instead of it"
rule UI/EditorToolbarSection.swift 'store.toggleOpen(drag.row, title)' "a section's fold is kept per row (all of the row's layouts agree)"
rule UI/EditorToolbarSection.swift 'TrackReorderHold.begin()' "a held header takes the finger from the scroll"
rule UI/EditorToolbarSection.swift 'ToolbarSectionOrderStore.shared.set(drop.order, for: row)' "the new order is kept"
rule UI/EditorToolbarSection.swift 'UserDefaults.standard.set(clean, forKey: row.storageKey)' "the order outlives the app"
for id in View Tools Snap Navigate Scale; do rule UI/TracksAreaView.swift "case \"$id\":" "Tracks row builds section $id"; done
for id in Tools Velocity Grid Scale View Playback; do rule Editors/PianoRollView.swift "case \"$id\":" "piano roll row builds section $id"; done
[ "$fail" = 0 ] && echo "toolbar order sources: ok"
exit $fail
