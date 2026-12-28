#!/bin/sh
# CONSOLE E, the stock channel-strip plug-in (Stock/ConsoleE/ConsoleEChannelDSP.swift, face
# UI/ConsoleEFaceArt.swift + UI/ConsoleEFace.swift). Every control on the face is pressed, turned,
# dragged or tapped through the face's own touch code (UI/VintageEQControls.swift) at its own
# place on the plate, and must move its parameter; every audio control is then heard through the
# DSP (its change must change the sound). Also: the core strip DSP is sample-identical to
# the strip before the new controls (the old file from git, renamed), POWER out is bit-exact,
# the controls (F. ATK, LINK, gate ATTACK, MIC, fader, OUTPUT) measured,
# every picture the face names exists, the GR columns read the gain the audio really loses (steady,
# frame by frame, a burst between frames), the processing DSP feeds both GR columns and overload
# into the visible face's display feed, every light is 1.75 × its first size and nothing on the face
# overlaps (CEFACE_DUMP=path writes the layout as JSON), and CPU stays under 2 % of one core with everything on.
# Usage: tools/consoleeface/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
cat >> "$work/stubs.swift" <<'SWIFT'
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>
    init(capacity: Int) { self.capacity = max(capacity, 1); pointer = .allocate(capacity: self.capacity); pointer.initialize(repeating: 0, count: self.capacity) }
    deinit { pointer.deallocate() }
}
SWIFT
# The strip as it was before CONSOLE E's new controls (main at f967e57, the commit before them),
# renamed so both build together.
baseline=f967e575e46f63b33c34766355ff33ef1505355a
if ! git -C "$here/../.." cat-file -e "$baseline^{commit}" 2>/dev/null; then
    echo "FAIL historical Console E reference missing: fetch $baseline before running this suite"; exit 1
fi
for f in CEChannelStripDSP CEConsoleParameters; do
    git -C "$here/../.." show "$baseline:DAWBREAKER.swiftpm/Stock/ConsoleE/$f.swift" > "$work/old_$f.swift"
done
sed -i 's/ChannelStripDSP/OldChannelStripDSP/g; s/StripParameter/OldStripParameter/g; s/CEParameterSpec/OldCEParameterSpec/g' "$work/old_CEChannelStripDSP.swift" "$work/old_CEConsoleParameters.swift"
cp "$here/main.swift" "$work/main.swift"
awk '/^final class Oversampler2x/,/^}/' "$app/Catalog/Modules/FXKit.swift" > "$work/oversampler.swift"
# Use the real scale definitions for Pitchline; the app-only MusicalKey extension is not needed.
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name ConsoleEFaceCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$work/old_CEChannelStripDSP.swift" "$work/old_CEConsoleParameters.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$app/Engine/Kit/PitchLineDSP.swift" "$app/Engine/Kit/PitchLineEngine.swift" "$work/Scales.swift" "$app/Engine/NoteName.swift" "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" \
    "$app/Engine/VectorOps.swift" "$app/Stock/ConsoleE/CEChannelStripDSP.swift" "$app/Stock/ConsoleE/CEConsoleParameters.swift" \
    "$app/Stock/ConsoleE/ConsoleEChannelDSP.swift" "$app/UI/VintageEQControls.swift" "$app/UI/KnobWeight.swift" "$app/UI/ConsoleEFaceArt.swift" \
    "$app/Engine/VintageEQDSP.swift" "$app/UI/VintageEQArt.swift" "$work/oversampler.swift"
"$work/check" "$app"
