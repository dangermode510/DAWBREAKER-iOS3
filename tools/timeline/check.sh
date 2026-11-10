#!/bin/sh
# The Tracks area's timeline rules on Linux (no Xcode): compiles Model/Timeline.swift,
# Model/TwoFingerSession.swift and Tests/TimelineSelfTest.swift. Usage: tools/timeline/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
TimelineSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("timeline: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/Timeline.swift" "$app/Model/TwoFingerSession.swift" "$app/Tests/TimelineSelfTest.swift" "$work/main.swift" -o "$work/timeline"
"$work/timeline"
