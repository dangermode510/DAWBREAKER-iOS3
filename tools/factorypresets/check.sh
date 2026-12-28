#!/bin/sh
# The stock plug-ins' factory presets (Model/StockFactoryPresets.swift) on Linux, no Xcode:
# compiles them with the real parameter maps (PRISM EQ, DOWNSHIFT, Q-Sampler, every kit
# plug-in) against the kit check's stand-ins, and runs R FACTORY PRESETS
# (Tests/StockFactoryPresetsSelfTest.swift): every value names a real parameter of its plug-in
# and sits in its range, names are unique, and each state builder lands the values.
# Usage: tools/factorypresets/check.sh [path/to/swiftc]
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
enum SelfTest {}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
SelfTest.stockFactoryPresetRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("factorypresets: \(passed) passed, \(failed.count) failed (\(StockFactoryPresets.all.count) presets)")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
# Scales without the MusicalKey extension (PITCHLINE's keys; MusicalKey lives in the project model).
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -swift-version 5 -module-name FactoryPresetsCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/VectorOps.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app"/Engine/Kit/*.swift \
    "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/PrismTools.swift" \
    "$app/Engine/DownshiftDSP.swift" "$app/Engine/QuickSamplerDSP.swift" "$app/Engine/QSFreeze.swift" "$work/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" "$app/Engine/WavePeaks.swift" \
    "$app/Engine/StockStateWriter.swift" "$app/Model/SpacesRoom.swift" "$app/Model/StockFactoryPresets.swift" "$app/Tests/StockFactoryPresetsSelfTest.swift"
"$work/check"
