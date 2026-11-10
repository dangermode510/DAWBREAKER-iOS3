#!/bin/sh
# Every track's own windows on Linux (no Xcode): compiles Model/TrackWindows.swift (which windows
# show for the focused track, saving, pruning) and Tests/TrackWindowsSelfTest.swift, then checks
# the session's sources keep the rules (only the focused track's windows show; nothing follows).
# Usage: tools/trackwindows/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
TrackWindowsSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("track windows: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }

// CPU: 100 tracks with 9 windows each open (900 windows); which ones show is worked out on every
// redraw of the windows. Timed as if it ran every frame at 60 Hz (it only runs on a redraw).
let tracks = (0..<100).map { _ in UUID() }
var w = TrackWindows()
var owners: [UUID: UUID] = [:]
for t in tracks { for _ in 0..<9 { let id = UUID(); owners[id] = t; w.plugins.append(id) } }
let start = Date()
var shown = 0
for i in 0..<6000 { shown &+= w.shownPlugins(focus: tracks[i % 100]) { owners[$0] }.count }
let perCall = Date().timeIntervalSince(start) / 6000
let pct = perCall * 60 * 100
print(String(format: "track windows CPU: %.4f ms a redraw, %.3f %% of one core at 60 redraws a second (%d shown)", perCall * 1000, pct, shown / 6000))
if pct > 2 { print("  FAIL over 2 % of one core"); exit(1) }
SWIFT
"$swiftc" -O "$app/Model/TrackWindows.swift" "$app/Tests/TrackWindowsSelfTest.swift" "$work/main.swift" -o "$work/trackwindows"
"$work/trackwindows"

fail=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
none() { if grep -rq "$1" "$app/Model" "$app/UI"; then echo "  FAIL $2"; fail=1; fi; }
rule Model/Session.swift 'showTrackWindows(of: channelID)' "selecting a track must show its windows"
rule Model/Session+PluginWindows.swift 'shownPluginWindows.compactMap' "the grid must hold only the focused track's windows"
rule Model/Session+PluginWindows.swift 'focusOwner(ofPlugin: instanceID)' "opening another track's plug-in must focus that track"
rule UI/FloatingPluginWindows.swift 'let shown = session.shownPluginWindows' "the layer must draw only the focused track's windows"
rule UI/FloatingRackWindow.swift '.id(id)' "each track's rack must be its own window"
rule UI/BeatSequencerWindow.swift '.id(id)' "each sequencer must have its own window"
rule Model/Project.swift 'var windows: TrackWindows' "the windows must be saved with the song"
rule Model/Session.swift 'p.windows = project.windows' "undo must never open or close a window"
none 'followPluginWindow' "no window follows the selection any more"
none 'sequencerWindowMainID' "the one-sequencer window state must be gone"
[ $fail -eq 0 ] && echo "track windows sources: ok"
exit $fail
