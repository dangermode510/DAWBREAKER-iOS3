#!/bin/sh
# Builds the Q-SAMPLER audit (qs_main.swift) into $1, with the files and stand-ins
# tools/plugindsp/check.sh builds Q-Sampler's DSP from.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$1
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/cat > \"\$work\/stubs.swift\" <<'SWIFT'/,/^SWIFT\$/p" "$here/../kit/check.sh" | sed '1d;$d' | grep -v '^enum PanReadout' > "$work/stubs.swift"
awk '/^enum PanReadout/,/^}/' "$app/UI/AnalogKit.swift" >> "$work/stubs.swift"   # the real pan readout
sed -n "/cat >> \"\$work\/stubs.swift\" <<'SWIFT'/,/^SWIFT\$/p" "$here/../plugindsp/check.sh" | sed '1d;$d' >> "$work/stubs.swift"   # ClipBuffer, SampleBuffer
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"   # QSFreeze's FFT (vDSP shim on Linux)
cp "${KT_MAIN:-$here/qs_main.swift}" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name KnobTaperQS -o "$work/qs" "$work/stubs.swift" "$work/main.swift" "$here/taper.swift" "$here/../knobdepth/measure.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift \
    "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" "$app/Engine/QuickSamplerDSP.swift" "$app/Engine/QSFreeze.swift" "$work/FFTConvolver.swift" "$here/../cpu/vdsp_shim.swift" "$app/Engine/WavePeaks.swift" 2>&1 | grep -v warning || true
