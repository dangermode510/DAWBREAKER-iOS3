#!/bin/sh
# The clips a recording made come up selected (Model/TakeSelection.swift, R TAKE SELECT): every
# clip the take wrote is selected when it ends, in place of the old selection; the focused clip is
# the newest on the focused track; a take that wrote nothing leaves the selection alone; each clip
# is listed once. Source rules: every take start clears the list, the MIDI take's region and each
# armed audio track's region are noted, and Stop / disarm / a closing audio take select them.
# Usage: tools/takeselect/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0
{ echo "import Foundation"
  awk '/^enum TakeSelection/,/^}/' "$app/Model/TakeSelection.swift"
  cat <<'SWIFT'
var bad = 0, passed = 0
func expect(_ ok: Bool, _ m: String) { if ok { passed += 1 } else { bad += 1; print("  FAIL R TAKE SELECT: " + m) } }
let a = UUID(), b = UUID(), c = UUID()
// Nothing recorded: the selection stays.
expect(TakeSelection.pick([], focusTrack: []) == nil, "a take that wrote nothing selects nothing")
// One MIDI clip: it alone is picked.
if let p = TakeSelection.pick([a], focusTrack: [a]) { expect(p.focus == a && p.all == [a], "one clip: that clip") } else { expect(false, "one clip picked") }
// Three audio tracks at once: all three, the focused track's clip is the focus.
if let p = TakeSelection.pick([a, b, c], focusTrack: [b]) { expect(p.focus == b && p.all == [a, b, c], "several tracks: all new clips, focus on the focused track's") } else { expect(false, "several picked") }
// None on the focused track: the newest is the focus.
if let p = TakeSelection.pick([a, b], focusTrack: []) { expect(p.focus == b, "no clip on the focused track: the newest is the focus") } else { expect(false, "picked") }
// New Region per cycle pass on the focused track: the newest pass is the focus.
if let p = TakeSelection.pick([a, b, c], focusTrack: [a, c]) { expect(p.focus == c, "the newest clip on the focused track is the focus") } else { expect(false, "picked") }
// Noting the same clip again (each note of a take writes into it) lists it once.
var made: [UUID] = []
for id in [a, a, b, a, b, c] { TakeSelection.noting(id, in: &made) }
expect(made == [a, b, c], "each clip is listed once, in the order first written (\(made.count))")
print("R TAKE SELECT: \(passed) passed, \(bad) failed")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/main.swift"
"$swiftc" -O "$work/main.swift" -o "$work/t" 2>&1 | grep -v warning || true
"$work/t" || fail=1
# Source rules.
rec="$app/Model/Session+Record.swift"
rule() { if grep -q "$1" "$2"; then :; else echo "  FAIL R TAKE SELECT source: $3"; fail=1; fi }
[ "$(grep -c 'takeRegionIDs.removeAll()' "$rec")" -ge 2 ] || { echo "  FAIL R TAKE SELECT source: a take start (Record key, R arm) clears the list"; fail=1; }
[ "$(grep -c 'selectTakeRegions()' "$rec")" -ge 3 ] || { echo "  FAIL R TAKE SELECT source: Stop, disarm and a closing audio take select the take's clips"; fail=1; }
rule 'recordRegionID = rid; TakeSelection.noting(rid' "$rec" "the MIDI take's region is noted"
rule 'if let id = made\[t.id\] { TakeSelection.noting' "$rec" "each armed audio track's new region is noted, in track order"
rule 'if !takeInProgress { selectTakeRegions() }' "$rec" "an audio take closing after Stop selects its clips"
rule 'var takeRegionIDs: \[UUID\]' "$app/Model/Session.swift" "Session keeps the take's clips"
[ $fail -eq 0 ] && echo "R TAKE SELECT: OK" || echo "R TAKE SELECT: FAILED"
exit $fail
