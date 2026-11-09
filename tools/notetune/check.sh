#!/bin/sh
# Compiles TUNE's note editor (the note model, detection, the PSOLA renderer and its render
# cache) with the stretch engine it builds on and the self-test lines, and runs them (needs a
# Swift toolchain; no Xcode, no Accelerate).
set -e
cd "$(dirname "$0")"
APP=../../DAWBREAKER.swiftpm
OUT=${TMPDIR:-/tmp}/dawbreaker-notetune
mkdir -p "$OUT"
SWIFTC=${SWIFTC:-swiftc}
# ClipBuffer, lifted out of AudioClips.swift (the rest of that file needs AVFoundation).
{ echo "import Foundation"; awk '/^final class ClipBuffer/,/^}/' $APP/Engine/AudioClips.swift; } > "$OUT/clipbuffer.swift"
"$SWIFTC" -O $APP/Engine/WavePeaks.swift $APP/Engine/ClipMemory.swift $APP/Engine/TransientDetector.swift $APP/Engine/StretchEngine.swift $APP/Model/NoteTune.swift $APP/Engine/NoteTuneDSP.swift \
  $APP/Engine/NoteTuneCache.swift "$OUT/clipbuffer.swift" $APP/Tests/NoteTuneSelfTest.swift main.swift -o "$OUT/notetune"
"$OUT/notetune"
