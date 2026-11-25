#!/bin/sh
# OPTO, FET, VCA, BUS COMP and RED COMP (the vintage stock compressors) measured against the
# published hardware figures: attack and release times, static curves for every ratio, the
# all-buttons curve, threshold calibration, the meter movement's ballistics, the colour's
# distortion, every switch, and CPU (tools/vintagecomp/audit.swift prints each figure and its
# limit). Compiles the DSP sources on Linux, no Xcode.
# Usage: tools/vintagecomp/check.sh [path/to/swiftc] (Swift 6.0.3 works).
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
cp "$here/audit.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name VintageCompCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Kit/VintageCompParts.swift" "$app/Engine/Kit/VintageCompDials.swift" "$app/Engine/Kit/VintageCompDSP.swift"
"$work/check"
