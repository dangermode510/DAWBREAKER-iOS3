#!/bin/sh
# Label Punch's rules on Linux (no Xcode): compiles Model/PunchRecording.swift, the record
# ring (InputRing, lifted out of Engine/AudioInput.swift) with a stand-in RealtimeLock, and
# Tests/PunchSelfTest.swift. Usage: tools/punch/check.sh [path/to/swiftc]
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
{ echo "import Foundation"; awk '/^final class InputRing/,/^}/' "$app/Engine/AudioInput.swift"; } > "$work/ring.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
PunchSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("punch: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/lock.swift" "$work/ring.swift" "$app/Model/PunchRecording.swift" "$app/Tests/PunchSelfTest.swift" "$work/main.swift" -o "$work/punch"
"$work/punch"
