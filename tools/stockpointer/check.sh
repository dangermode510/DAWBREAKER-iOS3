#!/bin/sh
# MS26's and BreaKing's own pointer shapes on Linux (no Xcode): every jack, switch and knob of
# MS26's real layout and every pad, knob and BPM window of each BreaKing face answers with its
# shape, the router shows a cord only under one, the expanded router no knobs; the cost of a
# hover step. Then the source rules: the faces' touch frames come from the same rules, the
# rules and hovers use nothing outside their app, and the host bridges them to the pointer.
# Usage: tools/stockpointer/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here/main.swift" "$work/main.swift"
"$swiftc" -O "$app/Stock/MS26/MSPointerRule.swift" "$app/Stock/BreakBoss/BBPointerRule.swift" "$work/main.swift" -o "$work/stockpointer"
"$work/stockpointer" "$app/Resources/MS26/MS26Layout.json" "$app/Resources/BreakBoss/KnockLayout.json"

fail=0
rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule Stock/MS26/MSPatchHardwarePanel.swift 'MS26PointerRule.knobGrip(radius: spec.radius)' "MS26 knobs must take their touch frame from the pointer rule"
rule Stock/MS26/MSPatchHardwarePanel.swift 'MS26PointerRule.switchGrip(id: spec.id)' "MS26 switches must take their touch frame from the pointer rule"
rule Stock/MS26/MSPatchHardwarePanel.swift 'MS26PointerRule.jackGrip' "MS26 jacks must take their touch circle from the pointer rule"
rule Stock/MS26/MSPatchHardwarePanel.swift '.ms26Pointer {' "the MS26 faceplate must report its pointer shapes"
rule Stock/MS26/MSPanelModel.swift 'MS26PointerRule.switchGrip(id: id)' "MIDI LEARN and HELP must use the switches' real touch frames"
rule Stock/BreakBoss/BBFaceplateView.swift 'BBPointerRule.knobGrip(knob.r)' "BreaKing knobs must take their touch circle from the pointer rule"
rule Stock/BreakBoss/BBFaceplateView.swift '.bbPointer {' "the BreaKing face must report its pointer shapes"
rule Stock/MS26Stock.swift '.stockPointer()' "the MS26 host must bridge its pointer shapes"
rule Stock/BreaKingStock.swift '.stockPointer()' "the BreaKing host must bridge its pointer shapes"
# No dependency outside the app: the pointer files know nothing of the DAW's cursor.
for f in Stock/MS26/MSPointerRule.swift Stock/MS26/MSPointer.swift Stock/BreakBoss/BBPointerRule.swift Stock/BreakBoss/BBPointer.swift; do
  if grep -qE 'CursorEngine|CursorKind|CursorClaim|PressDown|PressGate|AppSettings|Session' "$app/$f"; then
    echo "  FAIL $f reaches outside its app"; fail=1
  fi
done
[ $fail -eq 0 ] && echo "stockpointer sources: ok"
exit $fail
