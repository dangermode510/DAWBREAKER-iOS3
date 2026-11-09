#!/bin/sh
# The mixer on Linux (no Xcode): the strip-as-values rules in Model/MixerModel.swift via
# Tests/MixerSelfTest.swift (a strip redraws only when its own state changed, the layout, the
# strips on screen), then times what the mixer does on every session change for a 200-track
# project (build the layout, count the strips to redraw) as percent of one core at 60 Hz, and
# checks the source rules that keep the mixer fast: strips never watch the session, no shadows
# or per-strip geometry readers, the clip tile draws peaks not samples.
# Usage: tools/mixer/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
fail=0

# Source rules.
for f in ConsoleStrip AltConsoleE MixerPluginSlots MixerStripParts MixerFolderRail ConsolePowerKey MonitorKey MixerClipDrag; do
  if grep -n "@EnvironmentObject.*Session$\|@EnvironmentObject.*: Session\b" "$app/UI/$f.swift"; then
    echo "  FAIL UI/$f.swift: a mixer strip part watches the whole session (use @SessionRef)"; fail=1
  fi
done
n=$(grep -c "@EnvironmentObject var session: Session" "$app/UI/AltMixer.swift" || true)
if [ "$n" != "1" ]; then echo "  FAIL UI/AltMixer.swift: only AltMixerView may watch the session (found $n)"; fail=1; fi
for f in ConsoleStrip AltMixer AltConsoleE MixerPluginSlots MixerStripParts MixerFolderRail ConsolePowerKey MonitorKey MixerView; do
  if grep -n "\.shadow(" "$app/UI/$f.swift"; then echo "  FAIL UI/$f.swift: view shadows redraw off-screen every frame"; fail=1; fi
done
if awk '/^struct ClipTile/,/^}/' "$app/UI/MixerStripParts.swift" | grep -n "\.samples\|channelData\|\.left\[\|\.right\["; then
  echo "  FAIL ClipTile reads raw samples (draw the clip's WavePeaks span)"; fail=1
fi
if ! grep -q "\.equatable()" "$app/UI/MixerView.swift" || ! grep -q "\.equatable()" "$app/UI/AltMixer.swift"; then
  echo "  FAIL the mixers must draw their strips with .equatable()"; fail=1
fi

{
  echo "import Foundation"
  awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
  awk '/^enum TrackKind/,/^}/' "$app/Model/Project.swift"
  awk '/^enum MonitorMode/,/^}/' "$app/Model/Project.swift"
  awk '/^enum TrackStackKind/,/^}/' "$app/Model/TrackStacks.swift"
  awk '/^enum AutomationMode/,/^}/' "$app/Model/Automation.swift"
  awk '/^enum SendMode:/,/^}/' "$app/Model/SendModes.swift"
  awk '/^enum InputMonitoring/,/^}/' "$app/Model/InputMonitoring.swift"
  # Only its cases matter here (its route rules need the audio session).
  echo "enum MonitorHold: Equatable { case speaker, feedback }"
  awk '/^struct MixerFolderRow/,/^}/' "$app/Model/MixerFolders.swift"
  awk '/^struct MixerFolderBand/,/^}/' "$app/Model/MixerFolders.swift"
  awk '/^enum MixerFolders/,/^}/' "$app/Model/MixerFolders.swift"
} > "$work/types.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
MixerSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("mixer: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: 200 tracks with plug-ins, 8 returns, 20 folders: on every session change the mixer builds
// its layout and SwiftUI compares each strip with the last (the count to redraw), 600 times
// (10 s of changes at 60 Hz, far more than a real session makes).
var strips: [MixerStripState] = []
var rows: [MixerFolderRow] = []
for f in 0..<20 {
    let main = MixerSelfTest.strip("SUB \(f)", kind: .bus, stack: f % 2 == 0 ? .folder : .summing)
    strips.append(main)
    rows.append(MixerFolderRow(id: main.id, parent: nil, isMain: true, collapsed: false))
    for i in 0..<9 {
        let s = MixerSelfTest.strip("T\(f)-\(i)", kind: i % 2 == 0 ? .audio : .midi, audioFX: i % 4, midiFX: i % 3, busCount: 8)
        strips.append(s)
        rows.append(MixerFolderRow(id: s.id, parent: main.id, isMain: false, collapsed: false))
    }
}
for _ in 0..<20 {
    let s = MixerSelfTest.strip("A", audioFX: 2, busCount: 8)
    strips.append(s)
    rows.append(MixerFolderRow(id: s.id, parent: nil, isMain: false, collapsed: false))
}
for _ in 0..<8 { strips.append(MixerSelfTest.strip("BUS", kind: .bus, audioFX: 1, busCount: 8)) }
var last = MixerModel.layout(strips: strips, folderRows: rows).strips
var sink = 0
let start = DispatchTime.now().uptimeNanoseconds
for frame in 0..<600 {
    var next = strips
    next[frame % next.count].selected = true
    let l = MixerModel.layout(strips: next, folderRows: rows)
    sink &+= MixerModel.redrawn(from: last, to: l.strips) + l.depth + l.trackCount
    last = l.strips
}
let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
let pct = seconds / 10 * 100
print(String(format: "mixer CPU: %d strips, layout + redraw count on every change at 60 Hz: %.3f %% of one core (sink %d)", strips.count, pct, sink))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/types.swift" "$app/Model/PluginSlotRules.swift" "$app/Model/MixerModel.swift" \
  "$app/Tests/MixerSelfTest.swift" "$work/main.swift" -o "$work/mixer"
"$work/mixer"
[ "$fail" = 0 ] || { echo "mixer: source rules failed"; exit 1; }
echo "mixer: source rules passed"
