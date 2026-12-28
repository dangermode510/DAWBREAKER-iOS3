#!/bin/sh
# The production sampler-region render path: the actual Arrangement StretchEngine, the same
# Q-Sampler print builder and immutable buffers passed to the native voice loop by its host.
# Runs on Linux without AVFoundation or Xcode.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
# Lift the real ClipBuffer and use its actual memory/wave-cache implementation.
{ echo "import Foundation"; awk '/^final class ClipBuffer/,/^}/' "$app/Engine/AudioClips.swift"; } > "$work/clipbuffer.swift"
sed -n '/^cat >> "\$work\/stubs.swift" <<.SWIFT.$/,/^SWIFT$/p' "$here/../plugindsp/check.sh" | sed '1,7d;$d' >> "$work/stubs.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name QSRegionStretchCheck -o "$work/check" "$work/stubs.swift" "$here/main.swift" "$work/paramdisplay.swift" \
    "$app/Engine/QuickSamplerDSP.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Engine/QSRegionStretch.swift" "$app/Engine/StretchEngine.swift" "$app/Engine/TransientDetector.swift" \
    "$work/clipbuffer.swift" "$app/Engine/ClipMemory.swift" "$app/Engine/WavePeaks.swift" \
    "$app/Engine/QSFreeze.swift" "$work/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" \
    "$app/Engine/NoteName.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" > "$work/build.log" 2>&1 \
    || { cat "$work/build.log"; exit 1; }
"$work/check"
grep -qF 'QSRegionStretch.render(key, source: source' "$app/Stock/QuickSamplerStock.swift"
grep -qF 'prepared: regionReady' "$app/Stock/QuickSamplerStock.swift"
grep -qF 'self.regionWanted.contains(key)' "$app/Stock/QuickSamplerStock.swift"
grep -qF 'self.reapRuntimes()' "$app/Stock/QuickSamplerStock.swift"
