#!/bin/sh
# The approved plug-in faces (Resources/PluginFaces, Model/PluginFaceBridge.swift, UI/PluginWebFace.swift):
#   1. the approved files are byte for byte the approved set (approved.sha256);
#   2. the app's list of faces is the approved page's list, less CONSOLE E (it keeps its hardware plate);
#   3. the bridge: the 32 kHz feed, the base64 samples, binding controls to parameters, the page;
#      PRISM EQ's face state ↔ its patch (Model/PluginFacePrism.swift);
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
if (cd "$faces" && sha256sum -c --quiet "$here/approved.sha256"); then echo "approved files: unchanged"; else echo "FAIL: an approved face file was changed"; fail=1; fi

# 2
node "$here/names.js" "$faces" | grep -vx "CONSOLE E" | sort > "$work/approved.txt"
sed -n '/static let names: Set<String> = \[/,/\]/p' "$app/Model/PluginFaceBridge.swift" | grep -o '"[^"]*"' | tr -d '"' | sort > "$work/app.txt"
if diff "$work/approved.txt" "$work/app.txt" > "$work/names.diff"; then echo "face list: $(wc -l < "$work/app.txt") faces, CONSOLE E on its plate"
else echo "FAIL: face list differs from the approved page (< approved, > app)"; cat "$work/names.diff"; fail=1; fi
grep -q 'PluginFaceDesigns.has(definition) { return AnyView(KitWebFace(instance: self)) }' "$app/Stock/Kit/KitPlugin.swift" \
    && grep -q 'PluginWebFace(instance.definition.name) {' "$app/UI/PluginWebFace.swift" \
    || { echo "FAIL: stock Audio FX don't open on the approved face"; fail=1; }
grep -q 'AnyView(PrismWebFace(instance: self))' "$app/Stock/PrismEQStock.swift" && grep -q 'PluginWebFace(PrismEQStock.descriptor.displayName) {' "$app/UI/PrismWebFace.swift" \
    || { echo "FAIL: PRISM EQ doesn't open on its approved face"; fail=1; }
for f in "DownshiftStock:DownshiftFaceSource" "RedClipStock:RedClipFaceSource"; do
    grep -q "AnyView(PluginWebFace(.*{ ${f#*:}(self) })" "$app/Stock/${f%:*}.swift" || { echo "FAIL: ${f%:*} doesn't open on its approved face"; fail=1; }
done
grep -q 'PluginWebFace(midiModule.displayName) { MidiFaceSource(' "$app/UI/PluginWindowView.swift" \
    || { echo "FAIL: the MIDI FX don't open on their approved faces"; fail=1; }
if grep -rqE 'SpatialFXMockup|title: "CLASSIC"|"NEW FACE"|showClassic' "$app" --include=*.swift; then echo "FAIL: the old mock-up face or its CLASSIC / NEW FACE keys are back"; fail=1; fi
grep -q 'd.face = { InstrumentFaces.consoleEChannel($0) }' "$app/Stock/ConsoleE/ConsoleEChannelStock.swift" \
    && ! grep -q 'ConsoleEFaces' "$app/UI/ConsoleEFace.swift" \
    || { echo "FAIL: CONSOLE E isn't on its hardware plate alone"; fail=1; }

# 3
cp "$here/bridge_main.swift" "$work/main.swift"
"$swiftc" -swift-version 5 "$app/Catalog/ParameterMap.swift" "$here/bridge_stubs.swift" "$app/Model/PluginFaceBridge.swift" \
    "$work/main.swift" -o "$work/bridge" 2>&1 | grep -E 'error' && fail=1
"$work/bridge" || fail=1
# What FRACTURE, PULSE and TIMEBOMB's faces draw, saved in the plug-ins' extras and read back
# (Model/PluginFaceExtras.swift with the kit sources, as tools/timebomb/check.sh compiles them).
mkdir "$work/extras"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/extras/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/extras/stubs.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/extras/Scales.swift"
cp "$here/extras_main.swift" "$work/extras/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name FaceExtras -o "$work/extras/check" "$work/extras/stubs.swift" "$work/extras/main.swift" \
    "$app/Model/PluginFaceExtras.swift" "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/extras/paramdisplay.swift" \
    "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" \
    "$work/extras/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Tests/KitSelfTest.swift" 2>&1 | grep -E 'error' && fail=1
"$work/extras/check" || fail=1
mkdir "$work/prism"
cp "$here/prism_main.swift" "$work/prism/main.swift"
cat > "$work/prism/stubs.swift" <<'STUB'
import Foundation
final class RealtimeLock {
    private let l = NSLock()
    func lock() { l.lock() }
    func unlock() { l.unlock() }
    func tryLock() -> Bool { l.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { l.lock(); defer { l.unlock() }; return try body() }
}
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>
    init(capacity: Int) { self.capacity = max(capacity, 1); pointer = .allocate(capacity: self.capacity); pointer.initialize(repeating: 0, count: self.capacity) }
    deinit { pointer.deallocate() }
}
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
struct ModuleTelemetry { var peakLeft: Float = 0, peakRight: Float = 0, gainReductionDecibels: Float = 0, readout: Float = 0 }
STUB
sh "$here/../paramdisplay/lift.sh" "$app" clock > "$work/prism/paramdisplay.swift"
"$swiftc" -swift-version 5 -module-name PrismFace -o "$work/prism/check" "$work/prism/stubs.swift" "$work/prism/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/prism/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/Sidechain.swift" \
    "$app/Model/AudioTrackInput.swift" "$app/Model/PluginFacePrism.swift" 2>&1 | grep -E 'error' && fail=1
"$work/prism/check" || fail=1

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
    NODE_PATH=${NODE_PATH:-$(npm root -g)} node "$here/behave.js" "$faces" || fail=1
fi

[ "$fail" = 0 ] && echo "pluginfaces: passed" || { echo "pluginfaces: FAILED"; exit 1; }
