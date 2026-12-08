#!/bin/sh
# Commit to Editable Audio flattening (Model/TrackFlatten.swift) on Linux (no Xcode): lifts the
# rule and FreezeCommit, checks which Audio FX and strip parts leave the track for each render
# kind, then that the commit paths use it.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
{
  echo "import Foundation"
  awk '/^enum FreezeCommit/,/^}/' "$app/Model/TrackFreeze.swift"
  awk '/^enum TrackFlatten/,/^}/' "$app/Model/TrackFlatten.swift"
} > "$work/lifted.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func expect(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }
let a = UUID(), b = UUID(), c = UUID()
let order: [UUID?] = [a, nil, b, c]
expect(TrackFlatten.committed(order, through: nil, sourceOnly: false) == [a, b, c], "Pre Fader: every Audio FX goes")
expect(TrackFlatten.committed(order, through: nil, sourceOnly: true).isEmpty, "Source Only: every Audio FX stays")
expect(TrackFlatten.committed(order, through: 2, sourceOnly: false) == [a, b], "Commit Through b: a and b go, c stays")
expect(TrackFlatten.committed(order, through: 0, sourceOnly: true) == [a], "a commit point wins over Source Only")
expect(TrackFlatten.holdsStrip(through: nil, sourceOnly: false), "Pre Fader render holds trim and console")
expect(!TrackFlatten.holdsStrip(through: nil, sourceOnly: true), "Source Only render is before trim and console")
expect(TrackFlatten.holdsStrip(through: 1, sourceOnly: false), "Commit Through render holds trim and console")
print("trackflatten: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/lifted.swift" "$work/main.swift" -o "$work/flatten"
"$work/flatten"
grep -q 'flattenToAudio(region)' "$app/Model/Session+Tracks.swift" || { echo "trackflatten: the render commit must flatten through TrackFlatten"; exit 1; }
grep -q 'commitFrozenTracks' "$app/Model/Session+Tracks.swift" || { echo "trackflatten: a frozen track must commit its freeze render"; exit 1; }
grep -q 'rack = Rack()' "$app/Model/Session+Tracks.swift" && { echo "trackflatten: the commit must not clear the whole rack outright"; exit 1; }
echo "trackflatten: commit paths ok"
