#!/bin/sh
# PHANTOM (stock Audio FX: spectral manipulation) measured on Linux, no Xcode: one frame of delay
# at every RESOLUTION and rate, exact at rest and at MIX 0, FREEZE holding a tone and noise and
# fading without a click, PITCH ±2 octaves, DECAY, SMEAR, HARMONICS both ways, ATMOSPHERE wide and
# back, OUTPUT, a RESOLUTION change, every setting at its ends, and CPU at every RESOLUTION.
# Usage: tools/phantom/check.sh [path/to/swiftc]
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
# Lift the actual Foundation-only input analyzer, without pulling in unrelated UI scene types.
sed '/^\/\/\/ What a face that draws a live display/,$d' "$app/Model/NativeFaceLive.swift" > "$work/FaceSpectrum.swift"
cp "$here/audit.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name PhantomCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/FaceSpectrum.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    2>&1 | grep -E 'error|warning: (var|imm)' || true
"$work/check"
