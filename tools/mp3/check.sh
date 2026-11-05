#!/bin/sh
# Checks DAWBREAKER's MP3 encoder (Engine/MP3Encoder.swift) on any machine with a Swift
# toolchain: every rate and bit rate, frames chained header to header, and (when ffmpeg is
# installed) a strict decode of each file with the level and signal-to-noise ratio measured.
set -e
cd "$(dirname "$0")"
APP=../../DAWBREAKER.swiftpm
OUT=${TMPDIR:-/tmp}/dawbreaker-mp3
mkdir -p "$OUT"
SWIFTC=${SWIFTC:-swiftc}
# MP3SelfTest, as the app's self-test has it.
{ echo "import Foundation"; awk '/^enum MP3SelfTest/,/^}/' $APP/Tests/ExportSelfTest.swift; } > "$OUT/selftest.swift"
"$SWIFTC" -O "$APP/Engine/MP3Encoder.swift" "$APP/Engine/MP3Tables.swift" "$OUT/selftest.swift" main.swift -o "$OUT/mp3check"
"$OUT/mp3check" "$OUT"
