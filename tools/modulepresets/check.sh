#!/bin/sh
# The 500-series modules' factory presets and the factory chains on Linux (no Xcode), with the
# real parameter maps and DSP: every value names a real control of its module and sits in its
# range, every listed module has presets, loading keeps the set-up controls (BYPASS, meters,
# TUNE's key), and every preset and chain is rendered through the modules: no NaN, sound comes
# out, and the level stays within −9 … +6 dB of the dry signal (meters and utilities excepted).
# MP_VERBOSE=1 prints every preset's level. Usage: tools/modulepresets/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
kd="$here/../knobdepth"
sed -n "/cat > \"\$work\/stubs.swift\" <<'SWIFT'/,/^SWIFT\$/p" "$here/../cpu/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sed 's/^import Accelerate$//' "$app/Catalog/Modules/SpectralModules.swift" > "$work/SpectralModules.swift"
{ echo "import Foundation"; awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$app/Engine/RealtimeLock.swift"; } > "$work/slot.swift"
{ echo "import Foundation"; awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"; } > "$work/key.swift"
# The preset type, without the stock plug-ins' state builders.
{ echo "import Foundation"; awk '/^struct StockFactoryPreset/,/^}/' "$app/Model/StockFactoryPresets.swift"; } > "$work/preset.swift"
cp "$here/main.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name ModulePresets -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$kd/measure.swift" \
    "$here/../cpu/vdsp_shim.swift" "$work/FFTConvolver.swift" "$work/SpectralModules.swift" "$work/key.swift" "$work/slot.swift" "$work/preset.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Telemetry.swift" "$app/Model/Scales.swift" "$app/Catalog/Modules/ModuleBase.swift" \
    "$app/Catalog/Modules/ApprovedModules.swift" "$app/Catalog/Modules/DynamicsModules.swift" "$app/Catalog/Modules/PitchModules.swift" "$app/Engine/PitchCorrection.swift" \
    "$app/Catalog/Modules/TimeModules.swift" "$app/Catalog/Modules/ToneModules.swift" "$app/Catalog/Modules/VisualModules.swift" "$app"/Catalog/Modules/FX*.swift \
    "$app/Catalog/Modules/ModuleClock.swift" "$app/Catalog/Modules/ParameterDisplay.swift" \
    "$app/Catalog/EffectCatalog.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" \
    "$app/Catalog/ModuleFactoryPresets.swift" "$app"/Catalog/ModulePresets*.swift "$app/Catalog/FactoryChains.swift" 2>&1 | grep -v warning || true
"$work/check"
