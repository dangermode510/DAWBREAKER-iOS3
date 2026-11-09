#!/bin/sh
# Track stacks as folders in the mixer on Linux (no Xcode): which strips show (closed folders
# hide what they hold), the folders each strip is drawn in, where each band starts and ends, the
# rail depth and height (the pure part of Model/MixerFolders.swift), via
# Tests/MixerFolderSelfTest.swift; then times the rules for a 200-track project with nested
# folders (CPU, percent of one core at 60 redraws a second). Usage: tools/mixerfolders/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
{
  echo "import Foundation"
  awk '/^struct MixerFolderRow/,/^}/' "$app/Model/MixerFolders.swift"
  awk '/^struct MixerFolderBand/,/^}/' "$app/Model/MixerFolders.swift"
  awk '/^enum MixerFolders/,/^}/' "$app/Model/MixerFolders.swift"
} > "$work/folders.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
MixerFolderSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("mixerfolders: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: 200 tracks, 20 folders of 9 (each holding a nested folder of 4), half closed: shown +
// bands + depth worked out as the mixer does on a redraw, 600 times (10 s of redraws at 60 Hz).
var rows: [MixerFolderRow] = []
for f in 0..<20 {
    let main = UUID(), inner = UUID()
    rows.append(MixerFolderRow(id: main, parent: nil, isMain: true, collapsed: f % 2 == 0))
    for _ in 0..<4 { rows.append(MixerFolderRow(id: UUID(), parent: main, isMain: false, collapsed: false)) }
    rows.append(MixerFolderRow(id: inner, parent: main, isMain: true, collapsed: false))
    for _ in 0..<3 { rows.append(MixerFolderRow(id: UUID(), parent: inner, isMain: false, collapsed: false)) }
}
for _ in 0..<20 { rows.append(MixerFolderRow(id: UUID(), parent: nil, isMain: false, collapsed: false)) }
var sink = 0
let start = DispatchTime.now().uptimeNanoseconds
for _ in 0..<600 {
    let l = MixerFolders.layout(rows)
    sink &+= l.bands.count + l.depth
}
let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
let pct = seconds / 10 * 100
print(String(format: "mixerfolders CPU: %d tracks, rules on every redraw at 60 Hz: %.3f %% of one core (sink %d)", rows.count, pct, sink))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/folders.swift" "$app/Tests/MixerFolderSelfTest.swift" "$work/main.swift" -o "$work/mixerfolders"
"$work/mixerfolders"
