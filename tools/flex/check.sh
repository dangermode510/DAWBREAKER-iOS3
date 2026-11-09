#!/bin/sh
# Compiles the app's transient detector, stretch engine, Follow Tempo map and render cache with
# the self-test lines and runs them (needs a Swift toolchain; no Xcode, no Accelerate).
set -e
cd "$(dirname "$0")"
APP=../../DAWBREAKER.swiftpm
OUT=${TMPDIR:-/tmp}/dawbreaker-flex
mkdir -p "$OUT"
SWIFTC=${SWIFTC:-swiftc}
# ClipBuffer, lifted out of AudioClips.swift (the rest of that file needs AVFoundation).
{ echo "import Foundation"; awk '/^final class ClipBuffer/,/^}/' $APP/Engine/AudioClips.swift; } > "$OUT/clipbuffer.swift"
"$SWIFTC" -O $APP/Engine/WavePeaks.swift $APP/Engine/ClipMemory.swift $APP/Engine/TransientDetector.swift $APP/Engine/StretchEngine.swift $APP/Model/FlexTime.swift $APP/Model/NoteTune.swift \
  $APP/Engine/FlexCache.swift "$OUT/clipbuffer.swift" $APP/Tests/FlexSelfTest.swift main.swift -o "$OUT/flex"
"$OUT/flex"
