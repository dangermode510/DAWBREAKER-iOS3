#!/bin/sh
# Q-Sampler's slice Reorder, the face's graphs and the Recorder's live peaks on Linux (no Xcode):
# compiles the real voice engine (Engine/QuickSamplerDSP.swift) and runs R QS REORDER
# (Tests/QSReorderSelfTest.swift): the keys play the slices in the saved order, markers stay,
# new slices join the end, the order saves, the voice plays the reordered slice, Slices to MIDI
# follows the order; the drawers' graphs follow the voice's laws; live peaks are the input's.
# Then checks the face, the runtime and the window wiring.
# Usage: tools/qsreorder/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed -n '/^cat >> "\$work\/stubs.swift" <<.SWIFT.$/,/^SWIFT$/p' "$here/../plugindsp/check.sh" | sed '1d;$d' >> "$work/stubs.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = QSReorderSelfTest.failures()
for m in f { print("  FAIL R QS REORDER: " + m) }
print(f.isEmpty ? "R QS REORDER: pass" : "R QS REORDER: \(f.count) FAILED")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -swift-version 5 -module-name ReorderCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/paramdisplay.swift" \
    "$app/Engine/QuickSamplerDSP.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Engine/QSFreeze.swift" "$work/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" "$app/Engine/NoteName.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$app/Tests/QSReorderSelfTest.swift" > "$work/build.log" 2>&1 \
    || { grep -E "error" "$work/build.log" | head -20; exit 1; }
status=0
"$work/check" || status=1
cd "$app"
rule() { grep -qF "$2" "$1" || { echo "  FAIL $3 ($1)"; status=1; }; }
rule Stock/QuickSamplerStock.swift "sliceOrder: order" "the runtime carries the key order to the voices"
rule Stock/QuickSamplerStock.swift "key.6 != runtimeKey.6" "a new order republishes the runtime"
rule Stock/QuickSamplerStock.swift '$0.sliceOrder = stage' "Apply saves the order as one undo step"
rule Stock/QuickSamplerStock.swift "recordPeaks.take(left: recordedL, right: recordedR, rate: rate)" "the live take draws the real input"
rule UI/QuickSamplerFace.swift "QSReorderPanel(sampler: sampler)" "Slice shows the Reorder workspace"
rule UI/QuickSamplerFace.swift "QSRecordWave(peaks: sampler.recordPeaks" "the Recorder draws its take as it comes in"
rule UI/QuickSamplerFace.swift "QSDrawerPanel(sampler: sampler, drawer: d)" "the footer's keys open the drawers"
rule UI/FloatingPluginWindows.swift "QuickSamplerFace.ownsHeader(title)" "the face draws its window's header"
rule UI/QuickSamplerReorder.swift "sampler.applyReorder()" "Apply keeps the new order"
exit $status
