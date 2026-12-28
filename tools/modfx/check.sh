#!/bin/sh
# FLANGER, PHASER and ENSEMBLE (stock modulation Audio FX, Engine/Kit/ModFXDSP.swift) measured on
# Linux, no Xcode: exact at MIX 0, the flanger's comb (and INVERT) and the phaser's notches where
# the sums put them, every stage count, the sweeps reaching their ends, SYNC locked to the tempo,
# STEREO PHASE / SPREAD opening the image, feedback at its ends staying bounded, the ensemble as
# loud with six voices as with two, OUTPUT, and the CPU of each (2 % of one core at most).
# Usage: tools/modfx/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
cp "$here/audit.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name ModFXCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" "$app/Model/NativeModulationResponse.swift" \
    2>&1 | grep -E 'error|warning: (var|imm)' || true
"$work/check"
