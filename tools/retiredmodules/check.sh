#!/bin/sh
# Runs R RETIRED MODULES (Tests/RetiredModulesSelfTest.swift) on Linux against the real effect
# catalog: a removed module (MODERN TUBE LEAD) is gone, and saved inserts, automation and presets
# that used it open as its replacement (Catalog/RetiredModules.swift). Reuses tools/latency's
# vDSP stand-in and stubs. Needs a Swift toolchain (6.0.3 works).
set -e
cd "$(dirname "$0")"
APP=../../DAWBREAKER.swiftpm
OUT=${TMPDIR:-/tmp}/dawbreaker-retiredmodules
rm -rf "$OUT"; mkdir -p "$OUT"
SWIFTC=${SWIFTC:-swiftc}
case "$SWIFTC" in */native/swiftc) ;; *) export DAW_SWIFTC="$SWIFTC"; SWIFTC="$(pwd)/../native/swiftc" ;; esac   # links the native C++ core
for f in Engine/DSPKit.swift Engine/FFTConvolver.swift Engine/AudioProcessor.swift Engine/Telemetry.swift \
         Catalog/ParameterMap.swift Catalog/EffectCatalog.swift Catalog/RetiredModules.swift Catalog/Modules/ModuleBase.swift \
         Catalog/Modules/ApprovedModules.swift Catalog/Modules/DynamicsModules.swift Catalog/Modules/PitchModules.swift Engine/PitchCorrection.swift Engine/VectorOps.swift \
         Catalog/Modules/SpectralModules.swift Catalog/Modules/TimeModules.swift Catalog/Modules/ToneModules.swift \
         Catalog/Modules/VisualModules.swift Catalog/Modules/FXKit.swift Catalog/Modules/FXKit2.swift Catalog/Modules/FXAmps.swift Catalog/Modules/FXDelay.swift Catalog/Modules/FXDrive.swift Catalog/Modules/FXFilters.swift Catalog/Modules/FXModulation.swift Catalog/Modules/FXModulation2.swift Catalog/Modules/FXReverb.swift Catalog/Modules/FXStrips.swift Catalog/Modules/ModuleClock.swift Catalog/Modules/ParameterDisplay.swift \
         Tests/RetiredModulesSelfTest.swift; do
  sed 's/^import Accelerate$//' "$APP/$f" > "$OUT/$(basename "$f")"
done
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$APP/Model/Scales.swift" > "$OUT/Scales.swift"
"$SWIFTC" -O "$OUT"/*.swift ../latency/vdsp_shim.swift ../latency/stubs.swift model_stubs.swift main.swift -o "$OUT/retiredmodules"
"$OUT/retiredmodules"
# Nothing in the app may still name the removed module or its face art.
if grep -rnE 'ModernTubeLead|fxface_n_moderntube|knobcap_moderntube|"mtl\.' "$APP" --include=*.swift | grep -v -e 'Catalog/RetiredModules.swift' -e 'Tests/RetiredModulesSelfTest.swift'; then
  echo "FAIL MODERN TUBE LEAD still referenced"; exit 1
fi
if ls "$APP"/Resources/*/*moderntube* > /dev/null 2>&1; then echo "FAIL MODERN TUBE LEAD art still bundled"; exit 1; fi
echo "retiredmodules: source rules passed"
