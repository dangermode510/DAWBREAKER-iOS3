#!/bin/sh
# R MIX KNOBS, on Linux (no Xcode): every Mix / Dry-Wet control swept 0, 1, 2, 5, 10 … 95, 100 %
# on real DSP (tools/knobdepth/mix.swift): each 500-series module's own MIX and the rack slot's
# Dry/Wet (the engine's SlotNode) for every module, listed and retired; the stock plug-ins' MIX
# knobs (TAPGRID, HALO, QUADPRESS, MANGLE, PITCHLINE, DOWNSHIFT) through the plug-in DSP check's rigs. Fails when a knob is flat over any 10 % span,
# does nothing at 1 %, falls back, or leaves the work to the second half of its travel (the
# curve every one of them uses: MixLaw in Engine/AudioProcessor.swift). About 4 minutes.
# The whole-knob depth report (every control, about an hour) is report.sh next to this.
# Usage: SWIFTC=path/to/swiftc tools/knobdepth/check.sh   (KD_PART=modules|stock, KD_ONLY=NAME)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-${1:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
status=0
if [ -z "$KD_PART" ] || [ "$KD_PART" = modules ]; then
# The cpu check's stubs and lifted engine pieces, with the rack slot (SlotNode) as the engine has it.
sed -n "/cat > \"\$work\/stubs.swift\" <<'SWIFT'/,/^SWIFT\$/p" "$here/../cpu/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sed 's/^import Accelerate$//' "$app/Catalog/Modules/SpectralModules.swift" > "$work/SpectralModules.swift"
{ echo "import Foundation"; awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$app/Engine/RealtimeLock.swift"
  awk '/^final class RenderScratch/,/^}/; /^final class SlotNode/,/^}/' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift"
  echo "final class AUv3Unit { var latencySamples: Int { 0 }; struct MIDIEventBytes { var length: Int = 0; var umpWord0: UInt32 = 0; var umpWord1: UInt32 = 0; var sampleOffset: Int32 = 0; var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0; var port: UInt8 = 0 } }"
  awk '/^final class MIDIActiveTable /,/^}/' "$app/Engine/MIDI2Event.swift"
  echo "enum MasterPitchMIDI {"
  awk '/    static let keys = /; /    static let transitionCapacity = /' "$app/Engine/MasterPitchMIDI.swift"
  echo "}"
  echo "final class ChannelNode {}   // SlotNode.channel: only the graph sets it"; } > "$work/slot.swift"
{ echo "import Foundation"; awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"; } > "$work/key.swift"
cp "$here/mix_modules_main.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name MixKnobs -o "$work/modules" "$work/stubs.swift" "$work/main.swift" "$here/measure.swift" "$here/mix.swift" \
    "$here/../cpu/vdsp_shim.swift" "$work/FFTConvolver.swift" "$work/SpectralModules.swift" "$work/key.swift" "$work/slot.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Telemetry.swift" "$app/Model/Scales.swift" "$app/Catalog/Modules/ModuleBase.swift" \
    "$app/Catalog/Modules/ApprovedModules.swift" "$app/Catalog/Modules/DynamicsModules.swift" "$app/Catalog/Modules/PitchModules.swift" "$app/Engine/PitchCorrection.swift" \
    "$app/Catalog/Modules/TimeModules.swift" "$app/Catalog/Modules/ToneModules.swift" "$app/Catalog/Modules/VisualModules.swift" "$app"/Catalog/Modules/FX*.swift \
    "$app/Catalog/Modules/ModuleClock.swift" "$app/Catalog/Modules/ParameterDisplay.swift" \
    "$app/Catalog/EffectCatalog.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" 2>&1 | grep -v warning || true
"$work/modules" || status=1
fi

# Stock plug-ins: the plug-in DSP check's build, with the mix sweep as its main.
if [ -z "$KD_PART" ] || [ "$KD_PART" = stock ]; then
sed -e "/^cat > \"\$work\/main.swift\" <<'SWIFT'\$/,/^SWIFT\$/d" -e 's#^"\$work/check"$##' \
    -e 's#"\$app/Tests/PluginDSPSelfTest.swift"#"$app/Tests/PluginDSPSelfTest.swift" "$work/measure.swift" "$work/mix.swift"#' \
    "$here/../plugindsp/check.sh" > "$work/plugindsp.sh"
mkdir -p "$work/stock"
cp "$here/mix_stock_main.swift" "$work/stock/main.swift"; cp "$here/measure.swift" "$here/mix.swift" "$work/stock/"
sed -i 's#^work=\$(mktemp -d)$#work='"$work/stock"'#' "$work/plugindsp.sh"
sed -i -e "s#^here=.*#here=$here/../plugindsp#" -e 's#\$(dirname "\$0")#$here#g' "$work/plugindsp.sh"
SWIFTC="$swiftc" sh "$work/plugindsp.sh" 2>&1 | grep -v warning || true
"$work/stock/check" || status=1
fi
# Red Clip's linked Mix has no rig here: it must take its wet share from the same curve.
grep -q 'let mix = MixLaw.wet(p\[Param.mix.rawValue\] / 100)' "$app/Stock/RedClip/RCClipDSP.swift" \
    && echo "R MIX KNOBS: Red Clip Mix uses MixLaw: pass" || { echo "R MIX KNOBS: Red Clip Mix must use MixLaw: FAIL"; status=1; }
rm -rf "$work"
exit $status
