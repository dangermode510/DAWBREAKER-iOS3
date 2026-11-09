#!/bin/sh
# Lifts the mixer's region playback and vector maths out of the app's sources and checks them.
set -e
cd "$(dirname "$0")"
APP=../../DAWBREAKER.swiftpm
OUT=${TMPDIR:-/tmp}/dawbreaker-perf
mkdir -p "$OUT"
SWIFTC=${SWIFTC:-swiftc}
# ClipBuffer and RegionPlay (no AVFoundation needed for these two types).
awk '/^final class ClipBuffer/,/^}/' $APP/Engine/AudioClips.swift > "$OUT/clips.swift"
awk '/^struct RegionPlay/,/^}/' $APP/Engine/AudioClips.swift >> "$OUT/clips.swift"
# ChannelNode.mixRegion, the function as the app has it.
{
  echo "import Foundation"
  echo "enum ChannelNode {"
  awk '/static func mixRegion/{p=1} p{print} p&&/^    }$/{exit}' $APP/Engine/AudioGraph.swift | sed 's/@inline(__always) static func/static func/; s/^    @inline/    @inline/'
  echo "}"
} > "$OUT/mix.swift"
sed -i.bak '1s/^/import Foundation\n/' "$OUT/clips.swift" && rm -f "$OUT/clips.swift.bak"
"$SWIFTC" -O "$APP/Engine/VectorOps.swift" "$APP/Engine/WavePeaks.swift" "$APP/Engine/ClipMemory.swift" "$APP/Engine/ClipPrefetch.swift" "$OUT/clips.swift" "$OUT/mix.swift" main.swift -o "$OUT/perf"
"$OUT/perf"
