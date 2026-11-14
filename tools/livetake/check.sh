#!/bin/sh
# The take being recorded, drawn while it comes in (Model/LiveTake.swift) on Linux (no Xcode):
# the live peaks against a brute-force scan of the samples (any chunk sizes, any range), the
# MIDI take's rules, the cost of taking the audio in and of a full redraw of a long take, and
# source rules (nothing on the audio thread, every view wired in).
# Usage: tools/livetake/check.sh   (SWIFTC=/path/to/swiftc to pick a toolchain)
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${SWIFTC:-swiftc}
OUT=$(mktemp -d)
"$SWIFTC" -O "$APP/Engine/WavePeaks.swift" "$APP/Model/AudioTrackInput.swift" "$APP/Model/LiveTake.swift" "$here/main.swift" -o "$OUT/livetake"
"$OUT/livetake" "$APP"
