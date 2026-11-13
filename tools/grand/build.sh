#!/bin/sh
# Compiles GRAND with the kit engine and the given main (no Xcode). Usage: build.sh <main.swift...> -o <exe>
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
work=$(mktemp -d)
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
# The engine stand-ins the kit check uses (lock, clock, MIDI bytes, instrument protocols).
awk "/^cat > \"\\\$work\\/stubs.swift\" <<'SWIFT'/{p=1;next} p&&/^SWIFT\$/{exit} p" "$here/../kit/check.sh" > "$work/stubs.swift"
if [ -n "$GRAND_MAIN" ]; then cp "$GRAND_MAIN" "$work/main.swift"; else echo 'GrandTool.main(CommandLine.arguments)' > "$work/main.swift"; fi
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name GrandCheck "$@" "$work/main.swift" "$work/stubs.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift"
rm -rf "$work"
