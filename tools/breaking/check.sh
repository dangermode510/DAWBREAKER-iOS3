#!/bin/sh
# BreaKing built in (Stock/BreakBoss/ + Stock/BreaKingStock.swift) on Linux (no Xcode): its engine's
# CPU with a factory kit driven the way DAWBREAKER drives it, FX off and every FX on (2 % of one
# core budget); the pads' notes (C3 up) and keys (Z X C V / A S D F / Q W E R), R BREAKING PADS.
# Builds the engine files as they are; Linux stand-ins only for os_unfair_lock, CoreGraphics and
# the audio-file helpers. Usage: tools/breaking/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
BB="$here/../../DAWBREAKER.swiftpm/Stock/BreakBoss"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
for f in DSPBasics DrumSynth KitBuffers KitLibrary KnockEngine KnockParams ModeProcessor PadSettings Realtime Sampler SamplerProcessor \
         SamplerVoice Voice FactoryKits GrooveGenerator LiveDrummer PatternBank PatternEdit Scales Persistence FaceplateLayout \
         StockSampleLibrary SoundLibrary SampleNames SampleEditor; do
  sed 's/^import os$/import Foundation/; s/^import CoreGraphics$//' "$BB/BB$f.swift" > "$OUT/BB$f.swift"
done
cp "$here/linux_stubs.swift" "$here/bench_main.swift" "$OUT/"
cp "$here/../../DAWBREAKER.swiftpm/Stock/BreaKingPadKeys.swift" "$OUT/"
mode=${2:-}
mv "$OUT/bench_main.swift" "$OUT/main.swift"
export BREAKING_STOCK="$here/../../DAWBREAKER.swiftpm/Resources/BreakBoss/StockSamples"
(cd "$OUT" && "$SWIFTC" -O -swift-version 5 *.swift -o breaking 2>&1 | grep -v warning: | grep -B1 -A3 error: || true; ./breaking $mode)
