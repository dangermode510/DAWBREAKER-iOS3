#!/bin/sh
# Windows keep their own touches and Shift-V hides / shows the pop-up windows, on Linux (no Xcode):
# compiles Model/GestureShieldRule.swift, Model/PopUpWindows.swift, Model/WindowStack.swift and
# Tests/WindowIsolationSelfTest.swift.
# Usage: tools/windowisolation/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
WindowIsolationSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("window isolation: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/GestureShieldRule.swift" "$app/Model/PopUpWindows.swift" "$app/Model/WindowStack.swift" "$app/Tests/WindowIsolationSelfTest.swift" "$work/main.swift" -o "$work/windowisolation"
"$work/windowisolation"
