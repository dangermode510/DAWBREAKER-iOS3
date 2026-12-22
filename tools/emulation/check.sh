#!/bin/sh
# R EMULATION on Linux (no Xcode): every 500-series module that models an analog circuit class is
# rendered offline with test signals (sine sweeps, level steps, tone bursts, noise, silence) and
# measured against that class's published behaviour: frequency response and Q, static curve and
# knee, attack and release times, program-dependent release, harmonic profile (2nd vs 3rd) against
# level, noise floor, DC and headroom. Prints one table per module (parameter, expected, measured,
# verdict) and the ranked list of the furthest-off modules. The written report is
# docs/EMULATION_AUDIT.md. Fails when a measurement marked `gate` falls outside its range.
# EM_ONLY=<typeID> measures one module. Usage: tools/emulation/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
sed -n "/cat > \"\$work\/stubs.swift\" <<'SWIFT'/,/^SWIFT\$/p" "$here/../cpu/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sed 's/^import Accelerate$//' "$app/Catalog/Modules/SpectralModules.swift" > "$work/SpectralModules.swift"
{ echo "import Foundation"; awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$app/Engine/RealtimeLock.swift"; } > "$work/slot.swift"
{ echo "import Foundation"; awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"; } > "$work/key.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name Emulation -o "$work/check" "$work/stubs.swift" "$here/measure.swift" "$here/targets.swift" "$here/main.swift" \
    "$here/../cpu/vdsp_shim.swift" "$work/FFTConvolver.swift" "$work/SpectralModules.swift" "$work/key.swift" "$work/slot.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Telemetry.swift" "$app/Model/Scales.swift" "$app/Catalog/Modules/ModuleBase.swift" \
    "$app/Catalog/Modules/ApprovedModules.swift" "$app/Catalog/Modules/DynamicsModules.swift" "$app/Catalog/Modules/PitchModules.swift" "$app/Engine/PitchCorrection.swift" \
    "$app/Catalog/Modules/TimeModules.swift" "$app/Catalog/Modules/ToneModules.swift" "$app/Catalog/Modules/VisualModules.swift" "$app"/Catalog/Modules/FX*.swift \
    "$app/Catalog/Modules/ModuleClock.swift" "$app/Catalog/Modules/ParameterDisplay.swift" \
    "$app/Catalog/EffectCatalog.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" 2>&1 | grep -v warning || true
"$work/check"
