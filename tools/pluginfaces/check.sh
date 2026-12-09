#!/bin/sh
# The approved plug-in faces (Resources/PluginFaces, Model/PluginFaceBridge.swift, UI/PluginWebFace.swift):
#   1. the approved files are byte for byte the approved set (approved.sha256);
#   2. the app's list of faces is the approved page's list, less CONSOLE E (it keeps its hardware plate);
#   3. the bridge: the 32 kHz feed, the base64 samples, binding controls to parameters, the page;
#   4. the side by side: every face drawn as the approved page draws it and by the app's host from
#      the same sound, compared pixel by pixel (needs node + playwright; PLUGINFACES_PIXELS=0 skips).
# Usage: tools/pluginfaces/check.sh [path/to/swiftc]
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
faces="$app/Resources/PluginFaces"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

# 1
if (cd "$faces" && sha256sum -c --quiet "$here/approved.sha256"); then echo "approved files: unchanged"; else echo "FAIL: an approved face file was changed"; fail=1; fi

# 2
node "$here/names.js" "$faces" | grep -vx "CONSOLE E" | sort > "$work/approved.txt"
sed -n '/static let names: Set<String> = \[/,/\]/p' "$app/Model/PluginFaceBridge.swift" | grep -o '"[^"]*"' | tr -d '"' | sort > "$work/app.txt"
if diff "$work/approved.txt" "$work/app.txt" > "$work/names.diff"; then echo "face list: $(wc -l < "$work/app.txt") faces, CONSOLE E on its plate"
else echo "FAIL: face list differs from the approved page (< approved, > app)"; cat "$work/names.diff"; fail=1; fi
grep -q 'PluginFaceDesigns.has(definition) { return AnyView(PluginWebFace(instance: self)) }' "$app/Stock/Kit/KitPlugin.swift" \
    || { echo "FAIL: stock Audio FX don't open on the approved face"; fail=1; }
if grep -rqE 'SpatialFXMockup|title: "CLASSIC"|"NEW FACE"|showClassic' "$app" --include=*.swift; then echo "FAIL: the old mock-up face or its CLASSIC / NEW FACE keys are back"; fail=1; fi
grep -q 'd.face = { InstrumentFaces.consoleEChannel($0) }' "$app/Stock/ConsoleE/ConsoleEChannelStock.swift" \
    && ! grep -q 'ConsoleEFaces' "$app/UI/ConsoleEFace.swift" \
    || { echo "FAIL: CONSOLE E isn't on its hardware plate alone"; fail=1; }

# 3
cp "$here/bridge_main.swift" "$work/main.swift"
"$swiftc" -swift-version 5 "$app/Catalog/ParameterMap.swift" "$here/bridge_stubs.swift" "$app/Model/PluginFaceBridge.swift" \
    "$work/main.swift" -o "$work/bridge" 2>&1 | grep -E 'error' && fail=1
"$work/bridge" || fail=1

# 4
if [ "${PLUGINFACES_PIXELS:-1}" != 0 ]; then
    NODE_PATH=${NODE_PATH:-$(npm root -g)} node "$here/compare.js" "$faces" "$faces" "$work/pixels" > "$work/compare.log" 2>&1 \
        || { echo "FAIL: side-by-side render"; tail -5 "$work/compare.log"; fail=1; }
    python3 -I "$here/diff.py" "$work/pixels" > "$work/diff.txt" || fail=1
    # BPM COUNTER: the approved page printed its demo tempo as text; the app prints the live one.
    awk '/pixels differ/ { name=$0; sub(/ +[0-9.]+ % pixels differ.*/, "", name); v=$(NF-3)+0; lim=(name=="BPM COUNTER")?1.0:0.001
         if (v > lim || /ERROR/) { print "FAIL: " $0; bad=1 } }
         END { exit bad }' "$work/diff.txt" || fail=1
    tail -1 "$work/diff.txt"
fi

[ "$fail" = 0 ] && echo "pluginfaces: passed" || { echo "pluginfaces: FAILED"; exit 1; }
