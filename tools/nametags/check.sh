#!/bin/sh
# Tempo and key from sound file names, the pure rules on Linux (no Xcode): compiles
# Model/SoundNameTags.swift with Tests/SoundNameTagsSelfTest.swift.
# Usage: tools/nametags/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
SoundNameTagsSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("nametags: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/SoundNameTags.swift" "$app/Tests/SoundNameTagsSelfTest.swift" "$work/main.swift" -o "$work/nametags"
"$work/nametags"
