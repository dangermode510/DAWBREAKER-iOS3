#!/bin/sh
# Splice sounds, the pure rules on Linux (no Xcode): compiles Model/SpliceSounds.swift (Splice's
# folder, tempo and key from Splice file names) with Tests/SpliceSoundsSelfTest.swift.
# Usage: tools/splice/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
SpliceSoundsSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("splice: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/SpliceSounds.swift" "$app/Tests/SpliceSoundsSelfTest.swift" "$work/main.swift" -o "$work/splice"
"$work/splice"
