#!/bin/sh
# Q-Sampler playheads and waveform zoom on Linux (no Xcode): builds the real voice engine
# (Engine/QuickSamplerDSP.swift, stand-ins for the app types around it) and the waveform's zoom
# window (QSWaveWindow, cut from UI/QuickSamplerFace.swift) and checks a playhead per voice,
# its speed, its end, the anchored pinch zoom and the per-frame cost of reading the heads.
# Usage: tools/qsplayhead/check.sh   (SWIFTC=/path/to/swiftc to pick a toolchain)
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${SWIFTC:-swiftc}
case "$SWIFTC" in */native/swiftc) ;; *) export DAW_SWIFTC="$SWIFTC"; SWIFTC="$here/../native/swiftc" ;; esac   # links the native C++ core
OUT=$(mktemp -d)
sh "$(dirname "$0")/../paramdisplay/lift.sh" "$APP" clock > "$OUT/paramdisplay.swift"   # what ParameterDisplay reads from the modules
{ echo "import Foundation"; awk '/^extension QSPatch \{/{on=1} on{print} on&&/^}$/{exit}' "$APP/Stock/QuickSamplerStock.swift"; } > "$OUT/takesample.swift"   # QSPatch.takeSample (a new sound = un-edited One Shot)
{ echo "import Foundation"; awk '/^struct QSWaveWindow/{on=1} on{print} on&&/^}$/{exit}' "$APP/UI/QuickSamplerFace.swift"; } > "$OUT/window.swift"
sed 's/^import Accelerate$//' "$APP/Engine/FFTConvolver.swift" > "$OUT/FFTConvolver.swift"
"$SWIFTC" -O "$APP/Engine/QuickSamplerDSP.swift" "$APP/Model/MIDI2Voice.swift" "$APP/Engine/MIDI2Event.swift" "$APP/Engine/QSFreeze.swift" "$OUT/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" "$APP/Catalog/ParameterMap.swift" "$APP/Catalog/Modules/ParameterDisplay.swift" "$OUT/paramdisplay.swift" "$APP/Engine/NoteName.swift" "$APP/Engine/WavePeaks.swift" "$here/stubs.swift" "$OUT/takesample.swift" "$OUT/window.swift" "$here/main.swift" -o "$OUT/qsplayhead"
"$OUT/qsplayhead"
