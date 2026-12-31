#!/bin/sh
# R QS VOICES on Linux (no Xcode): Q-Sampler's real voice engine (Engine/QuickSamplerDSP.swift with
# the native C++ core linked, as the Xcode build has it) on every path its voices take, at uneven
# block sizes. Output bits must match the recorded hashes; prints % of one core per case.
# Usage: SWIFTC=path/to/swiftc tools/qsvoices/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Native renderer entry directly: full-region and short high-pitch loops, repeat
# direction and arbitrary callback partitions, separately from the golden voices.
"${CXX:-clang++}" -std=c++20 -O2 -ffp-contract=off -Wall -Wextra -Werror \
    -I "$app/Native" "$here/loop-bounds.cpp" "$app/Native/QSVoice.cpp" -o "$work/loop-bounds"
"$work/loop-bounds"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed -n '/^cat >> "\$work\/stubs.swift" <<.SWIFT.$/,/^SWIFT$/p' "$here/../plugindsp/check.sh" | sed '1d;$d' >> "$work/stubs.swift"
cat >> "$work/stubs.swift" <<'SWIFT'
extension ClipBuffer {
    static func keeping(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) -> ClipBuffer {
        ClipBuffer(frames: frames, left: left, right: right)
    }
}
SWIFT
sed 's/^import Accelerate$//'  "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
"$swiftc" -O -swift-version 5 -module-name QSVoices -o "$work/check" "$work/stubs.swift" "$here/main.swift" "$work/paramdisplay.swift" \
    "$here/../cpu/vdsp_shim.swift" "$work/FFTConvolver.swift" \
    "$app/Engine/QuickSamplerDSP.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Engine/QSRegionStretch.swift" "$app/Engine/StretchEngine.swift" "$app/Engine/TransientDetector.swift" "$app/Engine/QSFreeze.swift" "$app/Engine/NoteName.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" > "$work/build.log" 2>&1 \
    || { grep -E "error" "$work/build.log" | head -20; exit 1; }
[ -z "$KEEP" ] || cp "$work/check" "$KEEP"   # KEEP=path keeps the binary (profiling)
"$work/check"
