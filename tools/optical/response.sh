#!/bin/sh
# Actual stock optical DSP plus rack processor and SlotNode with production C++ primitives.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' | awk '/^struct ModuleTelemetry \{/{skip=1} skip&&/^}/{skip=0;next} !skip{print}' > "$work/stubs.swift"
{ echo 'import Foundation'; echo 'final class ChannelNode {}'
  awk '/^final class RenderScratch /,/^}/; /^final class SlotNode /,/^}/' "$app/Engine/AudioGraph.swift"
  awk '/^struct ModuleTelemetry /,/^}/' "$app/Engine/Telemetry.swift"
  awk '/^final class SampleBuffer /,/^}/; /^final class SampleDelay /,/^}/' "$app/Engine/RealtimeLock.swift"
  awk '/^enum MIDIEventOrdering /,/^}/' "$app/Engine/MidiTrackPlayer.swift"
} > "$work/rack.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
cp "$here/response.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name OpticalResponse -o "$work/check" "$work/stubs.swift" "$work/rack.swift" "$work/main.swift" \
 "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
 "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" \
 "$app/Engine/Kit/VintageCompParts.swift" "$app/Engine/Kit/VintageCompDials.swift" "$app/Engine/Kit/VintageCompDSP.swift" \
 "$app/Engine/Kit/OpticalLink.swift" "$app/Engine/Kit/OpticalDSP.swift" "$app/Engine/Kit/PitchLineDSP.swift" "$app/Engine/Kit/PitchLineEngine.swift" "$app/Engine/NoteName.swift" "$app/Engine/MasterPitchMIDI.swift"
"$work/check"
