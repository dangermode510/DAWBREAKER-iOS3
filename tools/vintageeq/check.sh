#!/bin/sh
# VINTAGE TUBE EQ, VINTAGE GRAPHIC EQ and VINTAGE CONSOLE EQ (Engine/VintageEQDSP.swift) measured
# with sine tones through the real DSP: every stepped frequency and range against the published
# hardware figures, the interactions (low boost + atten, proportional Q, reciprocal cut), the
# amplifier and transformer distortion at the published levels, the VU needle's ballistics, the
# switches, and CPU (each under 2 % of one core). Then the faces: every control pressed, turned and
# dragged through the face's own touch code (UI/VintageEQControls.swift), and every value of every
# control swept through the audio (no dead values, nothing switching itself). tools/vintageeq/audit.swift prints the table and
# the limits. Compiles the sources on Linux, no Xcode. Usage: tools/vintageeq/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
cat >> "$work/stubs.swift" <<'SWIFT'
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>
    init(capacity: Int) { self.capacity = max(capacity, 1); pointer = .allocate(capacity: self.capacity); pointer.initialize(repeating: 0, count: self.capacity) }
    deinit { pointer.deallocate() }
}
SWIFT
cp "$here/audit.swift" "$work/main.swift"
# KitCore's host hands PITCHLINE its own output (KitCore.swift), so PITCHLINE and what it uses
# build with it; Scales without the project model's MusicalKey extension (as tools/kit does).
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
# The 2x oversampler the graphic runs its network in (its file needs the rack's module base).
awk '/^final class Oversampler2x/,/^}/' "$app/Catalog/Modules/FXKit.swift" > "$work/oversampler.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name VintageEQCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/oversampler.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" \
    "$app/Engine/VectorOps.swift" "$app/Engine/VintageEQDSP.swift" "$app/UI/VintageEQArt.swift" "$app/UI/VintageEQControls.swift" "$app/UI/KnobWeight.swift" \
    "$app/Engine/Kit/PitchLineDSP.swift" "$app/Engine/Kit/PitchLineEngine.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/NoteName.swift"
"$work/check"

# Every turned or sliding part (knobs, selectors, collars, fader caps) and every shadow: clear at the
# edge of its picture (a lit or tinted border reads as a square round the part).
fail=0
for n in $(grep -oE 'image: "veq_[a-z0-9_]+", rect: [^)]*\), pivot: [^)]*\), pictured: -?[0-9]+, states: \[:\]' "$app/UI/VintageEQArt.swift" | grep -oE '"veq_[a-z0-9_]+"' | tr -d '"') \
         $(grep -oE 'VintageSprite\(image: "veq_[a-z0-9_]+_shadow"' "$app/UI/VintageEQArt.swift" | grep -oE 'veq_[a-z0-9_]+') \
         veq_console_hmf_collar veq_console_lmf_collar; do
  python3 -I "$here/edge.py" "$app/Resources/VintageEQ/$n.png" || fail=1
done
# Every part rendered from the model (UI/VintagePartArt.swift: buttons, levers, lamp lenses too) and
# its shadow: present, clear at the edge of its picture.
art="$app/UI/VintagePartArt.swift"
for k in $(grep -oE '"veq_[a-z0-9_]+": VintagePartBox' "$art" | grep -oE 'veq_[a-z0-9_]+'); do
  names="$k"
  grep -qE "\"$k\": VintagePartBox\(.*shadow: CGRect" "$art" && names="$k ${k}_shadow"
  for n in $names; do
    [ -f "$app/Resources/VintageEQ/$n.png" ] || { echo "  FAIL missing $n.png"; fail=1; continue; }
    python3 -I "$here/edge.py" "$app/Resources/VintageEQ/$n.png" || fail=1
  done
done
[ "$fail" = 0 ] && echo "vintage EQ part pictures: clear edges"
exit $fail
