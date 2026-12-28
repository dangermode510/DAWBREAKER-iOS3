#!/bin/sh
# MIC CHECK (stock Audio FX: microphone modeller) measured on Linux, no Xcode: the model table
# (74 models, eight collections, unique names, a picture for each), the face's curve = the
# sound (every model's measured response against its drawn curve), proximity by pattern and
# distance, PATTERN only on multi-pattern models, AXIS, LOW CUT, SOURCE, DRIVE (clean at 0,
# level kept, tube even harmonics, aliasing), MIX 0 = the input, silence, every setting at its
# ends, model switches without clicks, and CPU.
# Usage: tools/miccheck/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
cp "$here/audit.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name MicCheckAudit -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    2>&1 | grep -E 'error|warning: (var|imm)' || true
[ -x "$work/check" ] || { echo "  FAIL  the audit did not compile"; exit 1; }
missing=0
for art in $("$work/check" --art); do
    [ -f "$app/Resources/MicCheck/mic_$art.jpg" ] || { echo "  FAIL  no picture Resources/MicCheck/mic_$art.jpg"; missing=1; }
done
[ $missing = 0 ] && echo "  ok    every model has its picture in Resources/MicCheck"
"$work/check"
[ $missing = 0 ]

