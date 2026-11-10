#!/bin/sh
# DOWNSHIFT's DSP on Linux (no Xcode): compiles Engine/DownshiftDSP.swift + the parameter map +
# Tests/DownshiftSelfTest.swift with stand-ins for the engine's lock and host clock, and runs
# R DOWNSHIFT. Usage: tools/downshift/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
sh "$(dirname "$0")/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"   # what ParameterDisplay reads from the modules
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let l = NSLock()
    func lock() { l.lock() }
    func unlock() { l.unlock() }
    func tryLock() -> Bool { l.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { l.lock(); defer { l.unlock() }; return try body() }
}
final class HostClockBox {
    var tempo: Double = 120
    var beat: Double = 0
    var playing = false
    var beatsPerBar: Double = 4
    var sampleRate: Double = 48000
}
enum ModuleClock {
    nonisolated(unsafe) static weak var host: HostClockBox?
    static var tempo: Double { max(20, host?.tempo ?? 120) }
}
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
struct ModuleTelemetry {
    var peakLeft: Float = 0, peakRight: Float = 0, gainReductionDecibels: Float = 0, readout: Float = 0
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
DownshiftSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("downshift: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 -module-name DownshiftCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DownshiftDSP.swift" \
    "$app/Tests/DownshiftSelfTest.swift"
"$work/check"
