#!/bin/sh
# Recorded MIDI clips may overlap visually without becoming a selection group.
# This focused check protects individual click/drag, explicit box grouping, and
# the context-menu route to a completely covered take.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
model="$app/Model/RegionSelection.swift"
views="$app/UI/TracksRegionView.swift"
lane="$app/UI/TracksLane.swift"
menu="$app/UI/TracksMenus.swift"
takes="$app/Model/TakeSelection.swift"
tests="$app/Tests/SelfTest.swift"

has() { grep -Fq "$2" "$1" || { echo "FAIL $3"; exit 1; }; }
absent() { if grep -Fq "$2" "$1"; then echo "FAIL $3"; exit 1; fi; }

has "$model" 'func selectRegionForDirectHit(_ id: UUID)' "direct clip selection helper absent"
has "$model" 'if selectedRegionIDs.count > 1 && selectedRegionIDs.contains(id)' "explicit multiple selection must still drag as group"
has "$model" 'selectedRegionIDs = []' "direct click must clear other selected clips"
absent "$model" 'func selectRegionStack(' "overlap click must not auto-group"
has "$views" 'session.selectRegionForDirectHit(region.id)' "clip tap/drag must select only hit clip"
absent "$views" 'session.selectRegionStack(' "old auto-stack selection remains in clip gestures"
has "$lane" '.zIndex(session.selectedRegionID == region.id ? 1 : 0)' "a hidden take must rise for hit-testing when chosen"
has "$menu" 'Select Overlapping Take' "fully overlapping clip needs an explicit picker"
has "$menu" 'session.selectRegionForDirectHit(candidate.id)' "picker must select an individual take"
has "$takes" 'selectedRegionIDs = []' "record stop must not group separate cycle takes"
has "$takes" 'return (focus, [focus])' "post-record default must pick only one take"
has "$tests" 'moving one take never shifts its overlapping neighbor' "single-take move regression missing"
has "$tests" 'the two selected takes move together by the same beat delta' "marquee group regression missing"

if command -v swiftc >/dev/null; then
    for f in "$model" "$views" "$lane" "$menu" "$takes" "$tests"; do
        swiftc -frontend -parse "$f"
    done
    # Pure post-record selection rule: compile and run without app frameworks.
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    {
        echo 'import Foundation'
        awk '/^enum TakeSelection/,/^}/' "$takes"
        cat <<'SWIFT'
func test(_ yes: Bool, _ message: String) {
    if !yes { fputs("FAIL " + message + "\n", stderr); exit(1) }
}
let a = UUID(), b = UUID()
test(TakeSelection.pick([], focusTrack: []) == nil, "empty take keeps selection")
let pick = TakeSelection.pick([a, b], focusTrack: [a,b])
test(pick?.focus == b && pick?.selected == [b], "only most recent take selected")
let focused = TakeSelection.pick([a, b], focusTrack: [a])
test(focused?.focus == a && focused?.selected == [a], "focus track respected")
print("Individual recorded takes: pass")
SWIFT
    } > "$work/main.swift"
    swiftc "$work/main.swift" -o "$work/test"
    "$work/test"
fi
echo "Independent MIDI take selection checks: pass"
