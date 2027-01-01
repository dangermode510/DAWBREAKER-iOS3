#!/bin/sh
# The approved plug-in faces (Resources/PluginFaces, Model/PluginFaceBridge.swift, UI/PluginWebFace.swift):
#   1. the original or reviewed revised approved sets are byte for byte (pinned SHA-256 manifests);
#   2. the app's list of faces is the approved page's list, less CONSOLE E (it keeps its hardware plate);
#   3. the bridge: the 32 kHz feed, the base64 samples, binding controls to parameters, the page;
#   4. the side by side (faces rebuilt since approval, dbface_rebuilt.js REBUILT, are new designs and named, not compared): every face drawn as the approved page draws it and by the app's host from
#      the same sound, compared pixel by pixel, and what the host page does beyond drawing (PRISM EQ's
#      state, stepped knobs, the MIDI FX clock, tempo, power) (needs node + playwright; PLUGINFACES_PIXELS=0 skips).
# Usage: tools/pluginfaces/check.sh [path/to/swiftc]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
faces="$app/Resources/PluginFaces"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

# 1
python3 "$here/check_manifest.py" "$faces" || fail=1
node "$here/prism_default_q.js" "$faces" || fail=1

# 2
node "$here/names.js" "$faces" | grep -vx "CONSOLE E" | sort > "$work/approved.txt"
sed -n '/static let names: Set<String> = \[/,/\]/p' "$app/Model/PluginFaceBridge.swift" | grep -o '"[^"]*"' | tr -d '"' | sort > "$work/app.txt"
if diff "$work/approved.txt" "$work/app.txt" > "$work/names.diff"; then echo "face list: $(wc -l < "$work/app.txt") faces, CONSOLE E on its plate"
else echo "FAIL: face list differs from the approved page (< approved, > app)"; cat "$work/names.diff"; fail=1; fi
grep -q 'PluginFaceDesigns.has(definition) { return AnyView(KitWebFace(instance: self)) }' "$app/Stock/Kit/KitPlugin.swift" \
    && grep -q 'PluginWebFace(instance.definition.name) {' "$app/UI/PluginWebFace.swift" \
    || { echo "FAIL: stock Audio FX don't open on the approved face"; fail=1; }
# PRISM EQ opens on its native face (tools/nativefaces/check.sh draws and drives it).
grep -q 'AnyView(NativePrismFace(instance: self))' "$app/Stock/PrismEQStock.swift" \
    || { echo "FAIL: PRISM EQ doesn't open on its native face"; fail=1; }
for f in "DownshiftStock:NativeDownshiftFace" "RedClipStock:NativeRedClipFace"; do
    grep -q "AnyView(${f#*:}(instance: self))" "$app/Stock/${f%:*}.swift" || { echo "FAIL: ${f%:*} doesn't open on its native face"; fail=1; }
done
grep -q 'n == "SUPER SAMPLER" { return nativeSuperSamplerDesign' "$app/UI/NativeFaceView.swift" \
    || { echo "FAIL: SUPER SAMPLER doesn't open on its native face"; fail=1; }
grep -q 'PluginWebFace(midiModule.displayName) { MidiFaceSource(' "$app/UI/PluginWindowView.swift" \
    || { echo "FAIL: the MIDI FX don't open on their approved faces"; fail=1; }
if grep -rqE 'SpatialFXMockup|title: "CLASSIC"|"NEW FACE"|showClassic' "$app" --include=*.swift; then echo "FAIL: the old mock-up face or its CLASSIC / NEW FACE keys are back"; fail=1; fi
grep -q 'd.face = { InstrumentFaces.consoleEChannel($0) }' "$app/Stock/ConsoleE/ConsoleEChannelStock.swift" \
    && ! grep -q 'ConsoleEFaces' "$app/UI/ConsoleEFace.swift" \
    || { echo "FAIL: CONSOLE E isn't on its hardware plate alone"; fail=1; }

# 3
cp "$here/bridge_main.swift" "$work/main.swift"
"$swiftc" -swift-version 5 "$app/Catalog/ParameterMap.swift" "$here/bridge_stubs.swift" "$app/Model/PluginFaceBridge.swift" \
    "$work/main.swift" -o "$work/bridge" > "$work/bridge.log" 2>&1 || { cat "$work/bridge.log"; exit 1; }
"$work/bridge" || fail=1
# What FRACTURE, PULSE and TIMEBOMB's faces draw, saved in the plug-ins' extras and read back
# (Model/PluginFaceExtras.swift with the kit sources, as tools/timebomb/check.sh compiles them).
mkdir "$work/extras"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/extras/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/extras/stubs.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/extras/Scales.swift"
cp "$here/extras_main.swift" "$work/extras/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name FaceExtras -o "$work/extras/check" "$work/extras/stubs.swift" "$work/extras/main.swift" \
    "$app/Model/PluginFaceExtras.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/extras/paramdisplay.swift" \
    "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" \
    "$work/extras/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Tests/KitSelfTest.swift" > "$work/extras.log" 2>&1 || { cat "$work/extras.log"; exit 1; }
"$work/extras/check" || fail=1

# 4
if [ "${PLUGINFACES_PIXELS:-1}" != 0 ]; then
    NODE_PATH=${NODE_PATH:-$(npm root -g)} node "$here/compare.js" "$faces" "$faces" "$work/pixels" > "$work/compare.log" 2>&1 \
        || { echo "FAIL: side-by-side render"; tail -5 "$work/compare.log"; fail=1; }
    grep 'rebuilt since approval' "$work/compare.log" || true
    python3 -I "$here/diff.py" "$work/pixels" > "$work/diff.txt" || fail=1
    # BPM COUNTER: the approved page printed its demo tempo as text; the app prints the live one.
    awk '/pixels differ/ { name=$0; sub(/ +[0-9.]+ % pixels differ.*/, "", name); v=$(NF-3)+0; lim=(name=="BPM COUNTER")?1.0:0.001
         if (v > lim || /ERROR/) { print "FAIL: " $0; bad=1 } }
         END { exit bad }' "$work/diff.txt" || fail=1
    tail -1 "$work/diff.txt"
    # The retired legacy PRISM canvas remains a strict opt-in diagnostic; production
    # PRISM opens the dedicated native face. Verify that route before selecting coverage.
    if [ "${PLUGINFACES_LEGACY_PRISM:-0}" = 1 ]; then
        NODE_PATH=${NODE_PATH:-$(npm root -g)} node "$here/behave.js" "$faces" || fail=1
    else
        grep -qF 'PrismEQStock.descriptor,' "$app/Stock/StockPlugins.swift" &&
            grep -qF 'make: { PrismEQInstance() }' "$app/Stock/PrismEQStock.swift" &&
            grep -qF 'AnyView(NativePrismFace(instance: self))' "$app/Stock/PrismEQStock.swift" &&
            ! grep -rqE 'danger[.]prismeq|"PRISM EQ"' "$app/Stock/Kit" --include='*.swift' || {
                echo 'FAIL: Native-only PRISM routing changed; legacy web test could not be excluded'; fail=1;
            }
        if PLUGINFACES_SHIPPED_NAMES=$(python3 "$here/routes.py" "$app"); then
            export PLUGINFACES_SHIPPED_NAMES
            NODE_PATH=${NODE_PATH:-$(npm root -g)} node "$here/behave.js" "$faces" --shipped-web || fail=1
        else
            echo "FAIL: couldn't verify the current native and web face routes"; fail=1
        fi
        sh "$here/../nativefaces/check.sh" "${DAW_SWIFTC:-$swiftc}" || fail=1
        sh "$here/../native-midi-faces/check.sh" || fail=1
        sh "$here/../prism/check.sh" "${DAW_SWIFTC:-$swiftc}" || fail=1
        python3 "$here/../prismcontrols/check.py" || fail=1
    fi
fi

[ "$fail" = 0 ] && echo "pluginfaces: passed" || { echo "pluginfaces: FAILED"; exit 1; }
