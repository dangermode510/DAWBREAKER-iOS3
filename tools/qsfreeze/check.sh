#!/bin/sh
# Q-Sampler's Freeze loop on Linux (no Xcode): compiles the real voice engine
# (Engine/QuickSamplerDSP.swift + Engine/QSFreeze.swift, with Accelerate's FFT in plain Swift) and
# runs R QS FREEZE (Tests/QSFreezeSelfTest.swift): an 808 tail held 8 s keeps its level, the level
# at LOOP END, its pitch and an octave up an octave up, with no dip across the melt; frozen noise
# never repeats while Forward does; reverse freezes at LOOP START; the release ends the voice;
# Freeze saves; picking it lands on the held body. Prints the CPU of a frozen voice.
# Then checks the face and the sampler's wiring.
# Usage: tools/qsfreeze/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed -n '/^cat >> "\$work\/stubs.swift" <<.SWIFT.$/,/^SWIFT$/p' "$here/../plugindsp/check.sh" | sed '1d;$d' >> "$work/stubs.swift"
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = QSFreezeSelfTest.failures()
for m in QSFreezeSelfTest.measured { print("  " + m) }
for m in f { print("  FAIL R QS FREEZE: " + m) }
print(String(format: "  CPU: %.3f %% of one core per frozen voice (plain-Swift FFT: an upper bound)", QSFreezeSelfTest.cpuPercent()))
print(f.isEmpty ? "R QS FREEZE: pass" : "R QS FREEZE: \(f.count) FAILED")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 -module-name FreezeCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/paramdisplay.swift" \
    "$here/../cpu/vdsp_shim.swift" "$work/FFTConvolver.swift" \
    "$app/Engine/QuickSamplerDSP.swift" "$app/Engine/QSFreeze.swift" "$app/Engine/NoteName.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$app/Tests/QSFreezeSelfTest.swift" > "$work/build.log" 2>&1 \
    || { grep -E "error" "$work/build.log" | head -20; exit 1; }
status=0
"$work/check" || status=1
cd "$app"
rule() { grep -qF "$2" "$1" || { echo "  FAIL $3 ($1)"; status=1; }; }
rule Stock/QuickSamplerStock.swift "freezeKey.flatMap { k in pitchSource.flatMap { k.voices(\$0) } }" "the runtime carries the analysed loop"
rule Stock/QuickSamplerStock.swift "runtime = QSRuntime(buffer: pitchSource, sliceFrames:" "Freeze reads the same immutable pitch source as playback"
rule Stock/QuickSamplerStock.swift "key.5 != runtimeKey.5" "moving a loop marker analyses the loop again"
rule Stock/QuickSamplerStock.swift "QSFreeze.autoLoop(buffer, start: p.start, end: p.end, rate: rate)" "picking Freeze lands on the held body"
rule UI/QuickSamplerFace.swift "Button { sampler.pickLoop(m) }" "the Loop menu offers Freeze"
rule UI/QuickSamplerFace.swift "if p.loop.repeats {" "Freeze has no crossfade knob (it melts across the loop)"
rule UI/QuickSamplerFace.swift 'case .freeze: return "FREEZE"' "the loop band reads FREEZE"
exit $status
