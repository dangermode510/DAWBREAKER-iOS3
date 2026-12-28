#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
export SWIFTC=${SWIFTC:-swiftc}
work=$(mktemp -d)
root="$work"
failed=0
trap 'rm -rf "$root"' EXIT
mkdir -p "$work/modules" "$work/kit"
cat "$here/../soundlock/lock.swift" "$here/../soundlock/lock_params.swift" "$here/modules.swift" > "$work/modules-main.swift"
KT_MAIN="$work/modules-main.swift" sh "$here/../knobtaper/build_modules.sh" "$work/modules"
if "$work/modules/modules" > "$work/modules.log"; then cat "$work/modules.log"; else cat "$work/modules.log"; failed=1; fi
grep "^LOCK" "$work/modules.log" | sort > "$work/modules.actual"
grep -E "danger\.(ambience|converoom|direct|gatedreverb|hallreverb|inverse|roomreverb|space|plate|spring|digireverb|springreverb|studio|irroom)\]" "$here/../soundlock/reference/modules.txt" | sort > "$work/modules.expected"
diff -u "$work/modules.expected" "$work/modules.actual" || failed=1
cd "$work/kit"
export DAW_SWIFTC="$SWIFTC"
swiftc="$here/../native/swiftc"
work="$work/kit"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' | awk '/^struct ModuleTelemetry \{/{skip=1} skip&&/^}/{skip=0;next} !skip{print}' > "$work/stubs.swift"
{ echo "import Foundation"; echo "final class ChannelNode {}"
  awk '/^final class RenderScratch /,/^}/; /^final class SlotNode /,/^}/' "$app/Engine/AudioGraph.swift"
  awk '/^enum MIDIEventOrdering /,/^}/' "$app/Engine/MidiTrackPlayer.swift"
  awk '/^struct ModuleTelemetry /,/^}/' "$app/Engine/Telemetry.swift"
  awk '/^final class SampleBuffer /,/^}/; /^final class SampleDelay /,/^}/' "$app/Engine/RealtimeLock.swift"
} > "$work/rack.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
cat "$here/../soundlock/lock.swift" "$here/../soundlock/lock_params.swift" "$here/kit.swift" > "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name ReverbCheck -o "$work/check" "$work/stubs.swift" "$work/rack.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Engine/MasterPitchMIDI.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift"
if "$work/check" > "$work/kit.log"; then cat "$work/kit.log"; else cat "$work/kit.log"; failed=1; fi
grep "^LOCK" "$work/kit.log" | sort > "$work/kit.actual"
grep -E "kit/(HALO|AFTERLIFE)[[:space:]]" "$here/../soundlock/reference/stock.txt" | sort > "$work/kit.expected"
diff -u "$work/kit.expected" "$work/kit.actual" || failed=1
exit "$failed"
