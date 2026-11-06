#!/bin/sh
# Loading sounds off the main thread, the pure rules on Linux (no Xcode): compiles
# Model/FileLoading.swift (cloud state, the cancellable wait, the messages) with
# Tests/FileLoadingSelfTest.swift. The iOS half (Model/FileLoading+Cloud.swift, the Library
# preview) is checked by R FILE LOADING in the app's self-test.
# Usage: tools/fileloading/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
FileLoadingSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("fileloading: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/FileLoading.swift" "$app/Tests/FileLoadingSelfTest.swift" "$work/main.swift" -o "$work/fileloading"
"$work/fileloading"
