#!/bin/sh
# Runs R GLOW's audio checks (Tests/GlowAudioSelfTest.swift) on Linux against the real GLOW module
# (the optical leveller behind the WHITE 2A face): COMP / LIMIT ratios, optical attack and two-stage
# release, program-dependent release, and the tube make-up stage (second harmonic, no DC).
# Reuses tools/latency's vDSP stand-in and stubs and tools/retiredmodules' model stand-ins.
# Needs a Swift toolchain (6.0.3 works).
set -e
cd "$(dirname "$0")"
APP=../../DAWBREAKER.swiftpm
OUT=${TMPDIR:-/tmp}/dawbreaker-glow
rm -rf "$OUT"; mkdir -p "$OUT"
SWIFTC=${SWIFTC:-swiftc}
case "$SWIFTC" in */native/swiftc) ;; *) export DAW_SWIFTC="$SWIFTC"; SWIFTC="$(pwd)/../native/swiftc" ;; esac   # links the native C++ core
for f in Engine/DSPKit.swift Engine/FFTConvolver.swift Engine/AudioProcessor.swift Engine/Telemetry.swift \
         Catalog/ParameterMap.swift Catalog/EffectCatalog.swift Catalog/RetiredModules.swift Catalog/Modules/ModuleBase.swift \
         Catalog/Modules/ApprovedModules.swift Catalog/Modules/DynamicsModules.swift Catalog/Modules/PitchModules.swift Engine/PitchCorrection.swift Engine/VectorOps.swift \
         Catalog/Modules/SpectralModules.swift Catalog/Modules/TimeModules.swift Catalog/Modules/ToneModules.swift \
         Catalog/Modules/VisualModules.swift Catalog/Modules/FXKit.swift Catalog/Modules/FXKit2.swift Catalog/Modules/FXAmps.swift Catalog/Modules/FXDelay.swift Catalog/Modules/FXDrive.swift Catalog/Modules/FXFilters.swift Catalog/Modules/FXModulation.swift Catalog/Modules/FXModulation2.swift Catalog/Modules/FXReverb.swift Catalog/Modules/FXStrips.swift Catalog/Modules/ModuleClock.swift Catalog/Modules/ParameterDisplay.swift \
         Tests/GlowAudioSelfTest.swift; do
  sed 's/^import Accelerate$//' "$APP/$f" > "$OUT/$(basename "$f")"
done
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$APP/Model/Scales.swift" > "$OUT/Scales.swift"
"$SWIFTC" -O "$OUT"/*.swift ../latency/vdsp_shim.swift ../latency/stubs.swift ../retiredmodules/model_stubs.swift main.swift -o "$OUT/glow"
"$OUT/glow"
