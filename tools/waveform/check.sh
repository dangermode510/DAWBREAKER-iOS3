#!/bin/sh
# Waveform peak cache on Linux (no Xcode): builds Engine/WavePeaks.swift with a stand-in
# ClipBuffer and checks every column's min / max / RMS against a brute-force scan of the
# samples, the loop / trim layout, the zoom modes, memory and the cost of a full redraw.
# Usage: tools/waveform/check.sh   (SWIFTC=/path/to/swiftc to pick a toolchain)
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${SWIFTC:-swiftc}
OUT=$(mktemp -d)
"$SWIFTC" -O "$APP/Engine/WavePeaks.swift" "$here/main.swift" -o "$OUT/waveform"
"$OUT/waveform"
