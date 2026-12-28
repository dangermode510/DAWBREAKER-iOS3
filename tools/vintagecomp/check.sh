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
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
cp "$here/audit.swift" "$work/main.swift"
cp "$here/sweep.swift" "$work/sweep.swift"
# Use the real scale definitions for Pitchline; the app-only MusicalKey extension is not needed.
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name VintageCompCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/sweep.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$app/Engine/Kit/PitchLineDSP.swift" "$app/Engine/Kit/PitchLineEngine.swift" "$work/Scales.swift" "$app/Engine/NoteName.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Kit/VintageCompParts.swift" "$app/Engine/Kit/VintageCompDials.swift" "$app/Engine/Kit/VintageCompDSP.swift"
"$work/check"

# The faces (SwiftUI, not compiled here): every parameter has a control on its face and every
# control drives a real parameter; knobs turn as a greased vintage pot measured on the screen;
# needles are drawn shapes; each knob is one picture of its whole assembly, turned about its pivot,
# over a shadow that stays put; every image exists, knob pictures on true transparency.
faces="$app/UI/VintageCompFaces.swift"
fail=0
rule() { grep -qF -- "$1" "$faces" || { echo "  FAIL UI/VintageCompFaces.swift: $2"; fail=1; }; }
rule 'feel: .vintage, screenTravel: true' "knobs must turn as a greased vintage pot, 700 pt on screen per sweep (UI/KnobWeight.swift)"
rule '.fill(spec.needle.gradient)' "needles are drawn shapes (sharp at any size)"
rule '.rotationEffect(.degrees(angle - spec.pictured))' "a knob turns whole (cap, skirt and pointer as one) about its pivot"
grep -qF 'spec.sprite + "_pointer"' "$faces" && { echo "  FAIL a knob draws a separate pointer over its body (two pictures can part)"; fail=1; }
face_ids=$(grep -oE '(id: |knob\("[a-z]+", )"[a-z]+\.[a-z0-9]+"' "$faces" | grep -oE '"[a-z]+\.[a-z0-9]+"' | sort -u)
param_ids=$(grep -oE '\.(knob|steps|toggle)\("[a-z]+\.[a-z0-9]+"' "$app/Engine/Kit/VintageCompDSP.swift" | grep -oE '"[a-z]+\.[a-z0-9]+"' | sort -u)
if [ "$face_ids" != "$param_ids" ]; then
  echo "$face_ids" > "$work/face"; echo "$param_ids" > "$work/param"
  echo "  FAIL faces vs parameters differ:"; diff "$work/face" "$work/param" || true; fail=1
fi
for n in $(grep -oE '"vcomp_[a-z0-9_]+"' "$faces" | tr -d '"' | sort -u); do
  # a meter's dial card lit and dim, and the glass over its needle
  case "$n" in *_vu|*_reduction|*_gain_reduction_vu|*_input_output_vu) for s in dial dim glass; do
      [ -f "$app/Resources/VintageComp/${n}_$s.jpg" ] || [ -f "$app/Resources/VintageComp/${n}_$s.png" ] || { echo "  FAIL missing ${n}_$s"; fail=1; }; done;;
    *) [ -f "$app/Resources/VintageComp/$n.png" ] || [ -f "$app/Resources/VintageComp/$n.jpg" ] || { echo "  FAIL missing $n"; fail=1; };;
  esac
done
art="$app/UI/VintagePartArt.swift"
# Every knob's own picture and its shadow (where it casts one): present, and clear at the edge of the picture (a lit
# or tinted border reads as a square round the knob).
for k in $(grep -oE 'knob\("[a-z]+", "[a-z]+\.[a-z]+", "[a-z_]+"' "$faces" | sed -E 's/knob\("([a-z]+)", "[^"]+", "([a-z_]+)"/vcomp_\1_\2/'); do
  names="$k"
  grep -qE "\"$k\": VintagePartBox\(.*shadow: CGRect" "$art" && names="$k ${k}_shadow"
  for n in $names; do
    f="$app/Resources/VintageComp/$n.png"
    [ -f "$f" ] || { echo "  FAIL missing $n.png"; fail=1; continue; }
    python3 -I "$here/../vintageeq/edge.py" "$f" || fail=1
  done
  grep -qF "\"$k\": VintagePartBox" "$art" || { echo "  FAIL $k has no place in UI/VintagePartArt.swift"; fail=1; }
done
# Every still part rendered from the model (buttons, levers, lamp lenses) and its shadow: present,
# clear at the edge of its picture.
for k in $(grep -oE '"vcomp_[a-z0-9_]+": VintagePartBox' "$art" | grep -oE 'vcomp_[a-z0-9_]+'); do
  names="$k"
  grep -qE "\"$k\": VintagePartBox\(.*shadow: CGRect" "$art" && names="$k ${k}_shadow"
  for n in $names; do
    f="$app/Resources/VintageComp/$n.png"
    [ -f "$f" ] || { echo "  FAIL missing $n.png"; fail=1; continue; }
    python3 -I "$here/../vintageeq/edge.py" "$f" || fail=1
  done
done
[ "$fail" = 0 ] && echo "vintage compressor faces: ok"
exit $fail
