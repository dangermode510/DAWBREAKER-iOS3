#!/bin/sh
# Which approved-face controls reach no real parameter (and which parameters no face control reaches):
# binds every face exactly as the app does (Model/PluginFaceBridge.swift, with its pins) against the
# plug-ins' real parameter lists and prints what is left. A report, not a pass / fail check: some face
# controls are the face's own (a band picker, a reset key). Not covered: PRISM EQ (it syncs its whole
# state), RED CLIP (its labels are renamed in UI/PluginFaceSources.swift) and CONSOLE E (its plate).
# Usage: tools/pluginfaces/audit.sh [path/to/swiftc]   (needs node; MAP=1 also prints the renamed pairs)
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root="$here/../.."
app="$root/DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
a="$here/audit"

# the stock Audio FX: the names and parameter lists in Stock/Kit/KitEffects.swift
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n '/cat > "\$work\/stubs.swift"/,/^SWIFT$/p' "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sed -n '/cat >> "\$work\/stubs.swift" <<.SWIFT./,/^SWIFT$/p' "$here/../plugindsp/check.sh" | sed '1d;$d' >> "$work/stubs.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
mkdir "$work/kit"
{ echo 'import Foundation'
  sed -n '/^func dump/p' "$a/studio_head.swift"
  awk '/KitDefinition\(typeID:/{match($0,/name: "[^"]*"/);n=substr($0,RSTART+7,RLENGTH-8)} n!=""&&/params: [A-Za-z]+\.params/{match($0,/params: [A-Za-z]+\.params/);print "dump(\""n"\", "substr($0,RSTART+8,RLENGTH-8)".map(\\.spec))"}' "$app/Stock/Kit/KitEffects.swift"
  cat "$a/kit_extra.swift"; } > "$work/kit/main.swift"
"$swiftc" -swift-version 5 -module-name FaceAudit -o "$work/kitdump" "$work/stubs.swift" "$work/kit/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/VectorOps.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app"/Engine/Kit/*.swift \
    "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/PrismTools.swift" \
    "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" "$app/Engine/DownshiftDSP.swift" "$app/Engine/QuickSamplerDSP.swift" "$app/Engine/WavePeaks.swift" 2>&1 | grep -E 'error' && exit 1
"$work/kitdump" > "$work/real.tsv"

# the MIDI FX and the effects wrapped from modules (Stock/Kit/StudioFXSuite.swift), on the mixer engine's build
mkdir "$work/studio"
{ cat "$a/studio_head.swift"
  awk '/\.init\(slug:/{match($0,/name: "[^"]*"/);n=substr($0,RSTART+6,RLENGTH-6)} /source: [A-Za-z]+\.descriptor/{match($0,/source: [A-Za-z]+\.descriptor/);print "dump("n", "substr($0,RSTART+8,RLENGTH-8)".parameters)"}' "$app/Stock/Kit/StudioFXSuite.swift"; } > "$work/studio/main.swift"
SWIFTC="$swiftc" MAIN="$work/studio/main.swift" sh "$here/../dspsession/check.sh" >> "$work/real.tsv" 2> "$work/studio.log" || { echo "FAIL: module parameter dump"; tail -5 "$work/studio.log"; exit 1; }

# the faces' controls, and the binding
NODE_PATH=${NODE_PATH:-$(npm root -g)} node "$a/faces.js" "$app/Resources/PluginFaces" > "$work/faces.tsv"
mkdir "$work/b" && cp "$a/bind_main.swift" "$work/b/main.swift"
"$swiftc" -swift-version 5 "$app/Catalog/ParameterMap.swift" "$here/bridge_stubs.swift" "$app/Model/PluginFaceBridge.swift" "$work/b/main.swift" -o "$work/bind" 2>&1 | grep -E 'error' && exit 1
if [ "${MAP:-0}" = 1 ]; then "$work/bind" "$work/real.tsv" "$work/faces.tsv" map; else "$work/bind" "$work/real.tsv" "$work/faces.tsv"; fi
