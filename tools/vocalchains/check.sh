#!/bin/sh
# The artist vocal styles (Catalog/FactoryChains.swift: the eight artist leads and the eighteen
# signature styles) on the classic recording chain: class-A pre (VINTAGE CONSOLE EQ) → OPTICAL →
# FET / OPTO → CONSOLE E in that order, every value a real control in range, and the chain near
# the dry level on a synthetic vocal at −18 dBFS RMS (−6 … +3 dB; the chains were levelled to
# about 0.3 dB on a real sung lead). Compiles the real DSP on Linux, no Xcode. VC_VERBOSE=1 prints
# each chain's level. Usage: tools/vocalchains/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed -n "/^cat >> \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../consoleeface/check.sh" | sed '1d;$d' >> "$work/stubs.swift"
awk '/^final class Oversampler2x/,/^}/' "$app/Catalog/Modules/FXKit.swift" > "$work/oversampler.swift"
# The chain data, without the 500-series settings builder at the end of the file.
awk '/A chain module.s parameters and Dry\/Wet/ { exit } { print }' "$app/Catalog/FactoryChains.swift" > "$work/chains.swift"
echo "}" >> "$work/chains.swift"
cp "$here/main.swift" "$work/main.swift"
# KitCore's host hands PITCHLINE its own output (KitCore.swift), so PITCHLINE and what it uses
# build with it; Scales without the project model's MusicalKey extension (as tools/kit does).
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name VocalChains -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/chains.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" \
    "$app/Engine/PrismSpectral.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" "$app/Engine/VectorOps.swift" \
    "$app/Stock/ConsoleE/CEChannelStripDSP.swift" "$app/Stock/ConsoleE/CEConsoleParameters.swift" "$app/Stock/ConsoleE/ConsoleEChannelDSP.swift" \
    "$app/UI/VintageEQControls.swift" "$app/UI/KnobWeight.swift" "$app/UI/ConsoleEFaceArt.swift" "$app/Engine/VintageEQDSP.swift" "$app/UI/VintageEQArt.swift" \
    "$work/oversampler.swift" "$app/Engine/Kit/VintageCompParts.swift" "$app/Engine/Kit/VintageCompDials.swift" "$app/Engine/Kit/VintageCompDSP.swift" \
    "$app/Engine/Kit/OpticalLink.swift" "$app/Engine/Kit/OpticalDSP.swift" \
    "$app/Engine/Kit/PitchLineDSP.swift" "$app/Engine/Kit/PitchLineEngine.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/NoteName.swift" 2>&1 | grep -v warning || true
"$work/check"
