#!/bin/sh
# Actual Swift pitch renderer, stereo ClipBuffer/mapped file, Q-Sampler voice, bounded final MIDI
# note map, source classification and UI/save/export wiring (Linux, no AVFoundation).
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
{ echo "import Foundation"; awk '/^final class ClipBuffer/,/^}/' "$app/Engine/AudioClips.swift"; } > "$work/clipbuffer.swift"
{ echo "import Foundation"; awk '/^enum MIDIEventOrdering/,/^}/' "$app/Engine/MidiTrackPlayer.swift"; } > "$work/midiorder.swift"
sed -n '/^cat >> "\$work\/stubs.swift" <<.SWIFT.$/,/^SWIFT$/p' "$here/../plugindsp/check.sh" | sed '1,7d;$d' >> "$work/stubs.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name MasterPitchCheck -o "$work/check" "$work/stubs.swift" "$here/main.swift" "$work/paramdisplay.swift" \
 "$app/Engine/QuickSamplerDSP.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Engine/QSRegionStretch.swift" "$app/Engine/StretchEngine.swift" "$app/Engine/TransientDetector.swift" \
 "$work/clipbuffer.swift" "$app/Engine/ClipMemory.swift" "$app/Engine/WavePeaks.swift" "$app/Engine/MasterPitchCache.swift" \
 "$app/Engine/MasterPitchMIDI.swift" "$work/midiorder.swift" "$app/Model/MasterPitchRules.swift" "$app/Model/SoundFilters.swift" "$app/Model/SoundNameTags.swift" \
 "$app/Engine/QSFreeze.swift" "$work/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" \
 "$app/Engine/NoteName.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
 "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" > "$work/build.log" 2>&1 \
 || { cat "$work/build.log"; exit 1; }
"$work/check"
python3 "$here/wiring.py"
