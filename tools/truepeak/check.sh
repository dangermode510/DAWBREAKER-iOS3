#!/bin/sh
# BRICK (the LIMITER) holds its CEILING as a true peak: the output measured between samples by a
# 16× reference interpolator (far finer than the meters' 4×) on sines up to 18 kHz at awkward
# phases, clipped squares, noise and drums pushed 12 dB over; a signal under the ceiling passes
# untouched; the reported latency is the real delay; CPU. Builds the real module on Linux with
# tools/latency's vDSP stand-in and stubs and tools/retiredmodules' model stand-ins.
# Needs a Swift toolchain (6.0.3 works).
set -e
cd "$(dirname "$0")"
APP=../../DAWBREAKER.swiftpm
OUT=${TMPDIR:-/tmp}/dawbreaker-truepeak
rm -rf "$OUT"; mkdir -p "$OUT"
SWIFTC=${SWIFTC:-swiftc}
case "$SWIFTC" in */native/swiftc) ;; *) export DAW_SWIFTC="$SWIFTC"; SWIFTC="$(pwd)/../native/swiftc" ;; esac   # links the native C++ core
for f in Engine/DSPKit.swift Engine/FFTConvolver.swift Engine/AudioProcessor.swift Engine/Telemetry.swift \
         Catalog/ParameterMap.swift Catalog/EffectCatalog.swift Catalog/RetiredModules.swift Catalog/Modules/ModuleBase.swift \
         Catalog/Modules/ApprovedModules.swift Catalog/Modules/DynamicsModules.swift Catalog/Modules/PitchModules.swift Engine/PitchCorrection.swift Engine/VectorOps.swift \
         Catalog/Modules/SpectralModules.swift Catalog/Modules/TimeModules.swift Catalog/Modules/ToneModules.swift \
         Catalog/Modules/VisualModules.swift Catalog/Modules/FXKit.swift Catalog/Modules/FXKit2.swift Catalog/Modules/FXAmps.swift Catalog/Modules/FXDelay.swift Catalog/Modules/FXDrive.swift Catalog/Modules/FXFilters.swift Catalog/Modules/FXModulation.swift Catalog/Modules/FXModulation2.swift Catalog/Modules/FXReverb.swift Catalog/Modules/FXStrips.swift Catalog/Modules/ModuleClock.swift Catalog/Modules/ParameterDisplay.swift; do
  sed 's/^import Accelerate$//' "$APP/$f" > "$OUT/$(basename "$f")"
done
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$APP/Model/Scales.swift" > "$OUT/Scales.swift"
"$SWIFTC" -O "$OUT"/*.swift ../latency/vdsp_shim.swift ../latency/stubs.swift ../retiredmodules/model_stubs.swift main.swift -o "$OUT/truepeak"
"$OUT/truepeak"
