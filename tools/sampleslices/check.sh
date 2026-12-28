#!/bin/sh
# Q-Sampler's per-slice reverse, slices to MIDI and Trim Silence on Linux (no Xcode): compiles
# the real voice engine (Engine/QuickSamplerDSP.swift) and runs R SAMPLER SLICES
# (Tests/QSSlicesSelfTest.swift): a reversed slice plays down from its end, the global REVERSE
# flips it, REVERSE SLICE saves and drops slices that have gone, slices become one note each at
# the song's (or with Follow Tempo the sample's) beats, the dragged MIDI file reads back, Trim
# Silence finds the sound's edges. Then checks the face and session wiring.
# Usage: tools/sampleslices/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed -n '/^cat >> "\$work\/stubs.swift" <<.SWIFT.$/,/^SWIFT$/p' "$here/../plugindsp/check.sh" | sed '1d;$d' >> "$work/stubs.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = QSSlicesSelfTest.failures()
for m in f { print("  FAIL R SAMPLER SLICES: " + m) }
print(f.isEmpty ? "R SAMPLER SLICES: pass" : "R SAMPLER SLICES: \(f.count) FAILED")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -swift-version 5 -module-name SliceCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/paramdisplay.swift" \
    "$app/Engine/QuickSamplerDSP.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Engine/QSFreeze.swift" "$work/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" "$app/Engine/NoteName.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$app/Tests/QSSlicesSelfTest.swift" > "$work/build.log" 2>&1 \
    || { grep -E "error" "$work/build.log" | head -20; exit 1; }
status=0
"$work/check" || status=1
cd "$app"
rule() { grep -qF "$2" "$1" || { echo "  FAIL $3 ($1)"; status=1; }; }
rule Stock/QuickSamplerStock.swift "sliceReversed: reversed, " "the runtime carries each slice's reverse to the voice"
rule Stock/QuickSamplerStock.swift "key.2 != runtimeKey.2" "a reverse change republishes the runtime"
rule Engine/QuickSamplerDSP.swift "d(.reversedSlices, &reversedSlices)" "REVERSE SLICE opens with the song"
rule UI/QuickSamplerFace.swift 'Menu("Reverse Slice")' "the face has Reverse Slice"
rule UI/QuickSamplerFace.swift 'Button("Slices to MIDI Region") { session.slicesToMIDIRegion(sampler) }' "Functions has Slices to MIDI Region"
rule UI/QuickSamplerFace.swift "DragPayload(kind: .midiFile, fileURL: url).itemProvider" "the MIDI key drags the slices out as a MIDI file"
rule UI/QuickSamplerFace.swift 'Button("Trim Silence") { sampler.trimSilence() }' "Optimize has Trim Silence"
rule Model/Session+SamplerSlices.swift 'edit("Slices to MIDI Region")' "Slices to MIDI Region is one undo step"
exit $status
