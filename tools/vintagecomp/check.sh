#!/bin/sh
# OPTO, FET, VCA, BUS COMP and RED COMP (the vintage stock compressors) measured against the
# published hardware figures: attack and release times, static curves for every ratio, the
# all-buttons curve, threshold calibration, the meter movement's ballistics, the colour's
# distortion, every switch, and CPU (tools/vintagecomp/audit.swift prints each figure and its
# limit). Compiles the DSP sources on Linux, no Xcode.
# Usage: tools/vintagecomp/check.sh [path/to/swiftc] (Swift 6.0.3 works).
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
cp "$here/audit.swift" "$work/main.swift"
cp "$here/sweep.swift" "$work/sweep.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name VintageCompCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/sweep.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Kit/VintageCompParts.swift" "$app/Engine/Kit/VintageCompDials.swift" "$app/Engine/Kit/VintageCompDSP.swift"
"$work/check"

# The faces (SwiftUI, not compiled here): every parameter has a control on its face and every
# control drives a real parameter; knobs turn with Console E's weight measured on the screen;
# needles are drawn shapes; knob bodies stay still while their pointers turn; every image exists.
faces="$app/UI/VintageCompFaces.swift"
fail=0
rule() { grep -qF -- "$1" "$faces" || { echo "  FAIL UI/VintageCompFaces.swift: $2"; fail=1; }; }
rule 'travel: KnobTurn.heavyTravel, screenTravel: true' "knobs must turn 450 pt on screen per sweep (Console E's weight)"
rule '.fill(spec.needle.gradient)' "needles are drawn shapes (sharp at any size)"
rule 'CompImage(name: spec.sprite + "_pointer")' "a spun-metal knob's body stays still and only its pointer turns"
rule '.rotationEffect(.degrees(angle - spec.pictured), anchor: pivotAnchor)' "a knob that turns whole turns about its art's pivot"
face_ids=$(grep -oE '(id: |knob\("[a-z]+", )"[a-z]+\.[a-z0-9]+"' "$faces" | grep -oE '"[a-z]+\.[a-z0-9]+"' | sort -u)
param_ids=$(grep -oE '\.(knob|steps|toggle)\("[a-z]+\.[a-z0-9]+"' "$app/Engine/Kit/VintageCompDSP.swift" | grep -oE '"[a-z]+\.[a-z0-9]+"' | sort -u)
if [ "$face_ids" != "$param_ids" ]; then
  echo "$face_ids" > "$work/face"; echo "$param_ids" > "$work/param"
  echo "  FAIL faces vs parameters differ:"; diff "$work/face" "$work/param" || true; fail=1
fi
for n in $(grep -oE '"vcomp_[a-z0-9_]+"' "$faces" | tr -d '"' | sort -u); do
  case "$n" in *_vu|*_reduction|*_gain_reduction_vu|*_input_output_vu) for s in dial dim glass; do
      [ -f "$app/Resources/VintageComp/${n}_$s.jpg" ] || [ -f "$app/Resources/VintageComp/${n}_$s.png" ] || { echo "  FAIL missing ${n}_$s"; fail=1; }; done;;
    *) [ -f "$app/Resources/VintageComp/$n.png" ] || [ -f "$app/Resources/VintageComp/$n.jpg" ] || { echo "  FAIL missing $n"; fail=1; };;
  esac
done
[ "$fail" = 0 ] && echo "vintage compressor faces: ok"
exit $fail
