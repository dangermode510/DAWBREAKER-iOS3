#!/bin/sh
# Every host control reaches the sound, on Linux (no Xcode): compiles Engine/StockStateWriter.swift
# (the write Session.setPluginControl makes for Quick Track cards, the generic list and Learn MIDI)
# with the real DSP of PRISM EQ, DOWNSHIFT, Q-Sampler and every kit plug-in (PITCHLINE too),
# and runs R PLUGIN DSP (Tests/PluginDSPSelfTest.swift): each control written, decoded and rendered
# must change the sound; automation of the same value must sound like it; a saved state must
# sound the same when read back. Prints the CPU of the whole sweep.
# Usage: tools/plugindsp/check.sh [path/to/swiftc]
# MAIN=other/main.swift builds the same program around another check (tools/soundlock) and OUT=dir
# leaves the program there instead of running it.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sh "$(dirname "$0")/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"   # what ParameterDisplay reads from the modules
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
cat >> "$work/stubs.swift" <<'SWIFT'
final class ClipBuffer {
    let frames: Int
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    init(frames: Int, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>) { self.frames = frames; self.left = left; self.right = right }
}
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>
    init(capacity: Int) { self.capacity = max(capacity, 1); pointer = .allocate(capacity: self.capacity); pointer.initialize(repeating: 0, count: self.capacity) }
    deinit { pointer.deallocate() }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
let t0 = Date()
PluginDSPSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("plugindsp: \(PluginDSPSelfTest.lastCounts.controls) controls (\(PluginDSPSelfTest.lastCounts.withContext) heard with another control set), \(passed) passed, \(failed.count) failed (\(String(format: "%.1f", Date().timeIntervalSince(t0))) s)")
for f in failed { print("  FAIL " + f) }
print(PluginDSPSelfTest.timings.map { "\($0.0) \(String(format: "%.1f", $0.1)) s" }.joined(separator: ", "))
exit(failed.isEmpty ? 0 : 1)
SWIFT
if [ -n "$MAIN" ]; then cp "$MAIN" "$work/main.swift"; fi
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name PluginDSPCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/VectorOps.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app"/Engine/Kit/*.swift \
    "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/PrismTools.swift" \
    "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" "$app/Engine/DownshiftDSP.swift" "$app/Engine/QuickSamplerDSP.swift" "$app/Engine/QSFreeze.swift" "$work/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" "$app/Engine/WavePeaks.swift" \
    "$app/Engine/StockStateWriter.swift" "$app/Tests/KitSelfTest.swift" "$app/Tests/PluginDSPSelfTest.swift"
if [ -n "$OUT" ]; then mv "$work/check" "$OUT/check"; rm -rf "$work"; exit 0; fi
"$work/check"
