#!/bin/sh
# Track header Volume and Pan knobs (Alternate layout) on Linux (no Xcode): the fit rules in
# Model/HeaderMixKnobFit.swift (the column fits every track height 32 … 200 pt, value line and
# name only where they fit, knob never under 14 pt), the volume / pan value lines, and the
# header wiring in UI/TracksHeaderRow.swift (two knobs, no volume slider, value in a fixed line).
# Usage: tools/headerknobs/check.sh   (SWIFTC=/path/to/swiftc to pick a toolchain)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
work=$(mktemp -d)
fail=0
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ c: Bool, _ m: String) { if c { passed += 1 } else { failed.append(m) } }
var lane = 32.0
var fits = true, grows = true, prev = 0.0
while lane <= 200 {
    let h = HeaderMixKnobFit.height(lane: lane), d = HeaderMixKnobFit.diameter(lane: lane)
    if h > lane - 4 { fits = false; print("  lane \(lane): column \(h)") }
    if d < 14 || d > HeaderMixKnobFit.standard { fits = false }
    if d + 1e-9 < prev && HeaderMixKnobFit.showsLine(lane: lane) == HeaderMixKnobFit.showsLine(lane: lane - 1) && HeaderMixKnobFit.showsTitle(lane: lane) == HeaderMixKnobFit.showsTitle(lane: lane - 1) { grows = false }
    prev = d
    lane += 1
}
check(fits, "the knob column fits inside every track height 32 … 200 pt, knob 14 pt … the standard size")
check(grows, "a taller track never gets a smaller knob (except where the line or name appear)")
check(!HeaderMixKnobFit.showsLine(lane: 32) && HeaderMixKnobFit.showsLine(lane: 50), "value line from 50 pt tracks")
check(HeaderMixKnobFit.showsTitle(lane: 104) && !HeaderMixKnobFit.showsTitle(lane: 60), "name over the knob from 76 pt tracks")
check(HeaderMixKnobFit.diameter(lane: 104) == HeaderMixKnobFit.standard && HeaderMixKnobFit.standard == 40, "standard 104 pt tracks get the full 40 pt knob")
print("header knobs: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" "$app/Model/HeaderMixKnobFit.swift" "$work/main.swift" -o "$work/hk" 2> "$work/build.log" || { cat "$work/build.log"; exit 1; }
"$work/hk" || fail=1
f="$app/UI/TracksHeaderRow.swift"
awk '/private func altBody/,/MARK: - |\/\/\/ Alternate: the track icon/' "$f" > "$work/alt.swift"
n=$(grep -c "HeaderMixKnob(title:" "$work/alt.swift" || true)
[ "$n" -eq 2 ] || { echo "  FAIL wide headers carry exactly two knobs, Volume and Pan (found $n)"; fail=1; }
grep -q "AltHSlider(" "$work/alt.swift" && { echo "  FAIL the header's volume is a knob now, not a slider"; fail=1; }
grep -q 'title: "VOL"' "$work/alt.swift" && grep -q 'title: "PAN"' "$work/alt.swift" || { echo "  FAIL VOL then PAN"; fail=1; }
grep -q "LongFader.decibels(forPosition:" "$work/alt.swift" || { echo "  FAIL Volume turns on the fader law"; fail=1; }
grep -q "PanReadout.text(live.pan)" "$work/alt.swift" || { echo "  FAIL Pan's line reads like every pan readout (C, L64 … R63)"; fail=1; }
grep -q "turningTag: !line" "$f" || { echo "  FAIL with the value line showing, no tag floats over the knob"; fail=1; }
grep -q "DragGesture" "$f" && { echo "  FAIL header knobs turn through the shared knob gesture only"; fail=1; }
"$swiftc" -parse "$f" > /dev/null 2>&1 || { echo "  FAIL UI/TracksHeaderRow.swift does not parse"; fail=1; }
rm -rf "$work"
[ "$fail" -eq 0 ] && echo "headerknobs: all passed"
[ "$fail" -eq 0 ]
