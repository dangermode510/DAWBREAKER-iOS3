#!/bin/sh
# Clips onto other tracks, the pure rules, on Linux (no Xcode): compiles Model/ClipPaste.swift
# and Tests/ClipPasteSelfTest.swift.
# Usage: tools/clippaste/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ClipPasteSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("clippaste: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/ClipPaste.swift" "$app/Tests/ClipPasteSelfTest.swift" "$work/main.swift" -o "$work/clippaste"
"$work/clippaste"
