#!/bin/sh
# SUPER SAMPLER (stock Audio FX: resampler, bitcrusher, pre/post filters, drive, noise) measured
# on Linux, no Xcode: defaults clean, latency fixed and true, anti-aliasing and reconstruction,
# hold / linear / sinc, rates above the host, bit steps, truncation, dither, noise shaping, every
# filter slope against the drawn curve, stability, linked and independent clocks, jitter,
# click-free switching, aligned MIX, every drive curve and compensation, GAIN MATCH, noise,
# 44.1–192 kHz, and CPU. Usage: tools/supersampler/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Independent exact partition regression against the production renderer.
"${CXX:-clang++}" -O2 -std=c++17 -ffp-contract=off -I "$app/Native" "$here/control-clock.cpp" "$app/Native/SuperSampler.cpp" -o "$work/control-clock"
"$work/control-clock"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
cp "$here/audit.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name SuperSamplerCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    2>&1 | grep -E 'error|warning: (var|imm)' || true
"$work/check"
