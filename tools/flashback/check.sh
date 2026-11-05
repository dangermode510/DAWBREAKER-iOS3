#!/bin/sh
# Flashback Capture's rules and rolling histories on Linux (no Xcode): compiles
# Engine/Flashback.swift + Tests/FlashbackSelfTest.swift with a stand-in RealtimeLock.
# Usage: tools/flashback/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/lock.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let m = NSLock()
    func lock() { m.lock() }
    func unlock() { m.unlock() }
    func tryLock() -> Bool { m.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { m.lock(); defer { m.unlock() }; return try body() }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
FlashbackSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("flashback: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/lock.swift" "$app/Engine/Flashback.swift" "$app/Tests/FlashbackSelfTest.swift" "$work/main.swift" -o "$work/flashback"
"$work/flashback"
