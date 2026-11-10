#!/bin/sh
# Runs R LATENCY (Tests/LatencySelfTest.swift) on Linux against the real stock modules and
# convolvers, with a plain-DFT stand-in for vDSP. Needs a Swift toolchain (6.0.3 works).
set -e
cd "$(dirname "$0")"
APP=../../DAWBREAKER.swiftpm
OUT=${TMPDIR:-/tmp}/dawbreaker-latency
rm -rf "$OUT"; mkdir -p "$OUT"
SWIFTC=${SWIFTC:-swiftc}
for f in Engine/DSPKit.swift Engine/FFTConvolver.swift Engine/AudioProcessor.swift Engine/Telemetry.swift \
         Catalog/ParameterMap.swift Catalog/EffectCatalog.swift Catalog/Modules/ModuleBase.swift \
         Catalog/Modules/ApprovedModules.swift Catalog/Modules/DynamicsModules.swift Catalog/Modules/PitchModules.swift Engine/PitchCorrection.swift \
         Catalog/Modules/SpectralModules.swift Catalog/Modules/TimeModules.swift Catalog/Modules/ToneModules.swift \
         Catalog/Modules/VisualModules.swift; do
  sed 's/^import Accelerate$//' "$APP/$f" > "$OUT/$(basename "$f")"
done
# Scales without the MusicalKey extension (MusicalKey lives in the project model).
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$APP/Model/Scales.swift" > "$OUT/Scales.swift"
sed 's/^@MainActor extension SelfTest {/enum SelfTest {/' "$APP/Tests/LatencySelfTest.swift" > "$OUT/LatencySelfTest.swift"
"$SWIFTC" -O "$OUT"/*.swift vdsp_shim.swift stubs.swift main.swift -o "$OUT/latency"
"$OUT/latency"
