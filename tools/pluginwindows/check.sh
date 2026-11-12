#!/bin/sh
# Plug-in windows' rules on Linux (no Xcode): compiles Model/PluginWindowLayout.swift (the grid,
# the order, the side tabs, face scaling, the windows tiled above the editor) and
# Tests/PluginWindowSelfTest.swift (R PLUG-IN WINDOWS, R EDITOR TILES).
# Usage: tools/pluginwindows/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
PluginWindowSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("plug-in windows: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/PluginWindowLayout.swift" "$app/Tests/PluginWindowSelfTest.swift" "$work/main.swift" -o "$work/pluginwindows"
"$work/pluginwindows"
