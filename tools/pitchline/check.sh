#!/bin/sh
# PITCHLINE (the stock pitch-correction Audio FX) measured on sung-style test voices, off-pitch
# sines, chords and low male lines: detection accuracy and octave errors, how cleanly and how fast
# it snaps to the key, what it leaves alone, sound quality, delay, and AMOUNT / MIX / HUMANIZE /
# KEEP VIBRATO across their whole range (tools/pitchline/audit.swift prints the table and the
# limits). Compiles the kit sources on Linux, no Xcode. Usage: tools/pitchline/check.sh [path/to/swiftc]
# (Swift 6.0.3 works). PL_WAV=<dir> also writes the renders there.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
# The engine stand-ins the kit sources expect (the same as tools/kit/check.sh).
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' | awk '/^struct ModuleTelemetry \{/{skip=1} skip&&/^}/{skip=0;next} !skip{print}' > "$work/stubs.swift"
# Real mixer slot and latency-delay code, plus the real telemetry; the channel back-reference
# is unused in this single-slot render. This catches dry blending outside the inner DSP.
{ echo "import Foundation"; echo "final class ChannelNode {}"
  awk '/^final class RenderScratch /,/^}/; /^final class SlotNode /,/^}/' "$app/Engine/AudioGraph.swift"
  awk '/^struct ModuleTelemetry /,/^}/' "$app/Engine/Telemetry.swift"
  awk '/^final class SampleBuffer /,/^}/; /^final class SampleDelay /,/^}/' "$app/Engine/RealtimeLock.swift"
  # RenderScratch sizes its MIDI buffer by the instrument-boundary transposer's capacity, which
  # orders its events like a track's MIDI player does.
  awk '/^enum MIDIEventOrdering /,/^}/' "$app/Engine/MidiTrackPlayer.swift"
} > "$work/rack.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
cp "$here/audit.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name PitchLineCheck -o "$work/check" "$work/stubs.swift" "$work/rack.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Engine/MasterPitchMIDI.swift"
"$work/check"
