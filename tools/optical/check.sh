#!/bin/sh
# OPTICAL, the tube optical compressor: threshold, ratio and gain laws, the three timing circuits
# (FIX/MAN on short and sustained peaks), the optical element's memory, transformer and amplifier
# harmonics and response, meter calibration, the SIDECHAIN BUS link (isolation, tracking, order,
# stereo), sample-rate / block-size independence, abuse (automation, overload, NaN, denormals),
# click-free IN/OUT, every control heard, CPU (tools/optical/audit.swift prints each figure and its
# limit); then the face's pictures (tools/optical/faces.sh). Compiles the DSP on Linux, no Xcode.
# Usage: tools/optical/check.sh [path/to/swiftc] (Swift 6.0.3 works).
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
cp "$here/audit.swift" "$work/main.swift"
# KitCore's host hands PITCHLINE its own output (KitCore.swift), so PITCHLINE and what it uses
# build with it; Scales without the project model's MusicalKey extension (as tools/kit does).
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name OpticalCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Kit/VintageCompParts.swift" "$app/Engine/Kit/VintageCompDials.swift" "$app/Engine/Kit/OpticalLink.swift" "$app/Engine/Kit/OpticalDSP.swift" "$app/Engine/Kit/OpticalPresets.swift" \
    "$app/Engine/Kit/PitchLineDSP.swift" "$app/Engine/Kit/PitchLineEngine.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/NoteName.swift"
"$work/check"
[ -f "$here/faces.sh" ] && sh "$here/faces.sh"
