#!/bin/sh
# PRISM EQ's LINEAR PHASE and SIDECHAIN on Linux (no Xcode): compiles Engine/PrismEQDSP.swift,
# Engine/PrismLinearPhase.swift (its Swift FFT), Engine/Sidechain.swift and the parameter map with
# stand-ins for the engine's lock and buffers, and runs R PRISM LINEAR / R PRISM SIDECHAIN
# (Tests/PrismLinearSelfTest.swift), R PRISM EQ RANGE (Tests/PrismRangeSelfTest.swift), and R DELAY COMPENSATION (Model/DelayCompensation.swift). Usage: tools/prism/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
sh "$(dirname "$0")/../paramdisplay/lift.sh" "$app" clock > "$work/paramdisplay.swift"   # what ParameterDisplay reads from the modules
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let l = NSLock()
    func lock() { l.lock() }
    func unlock() { l.unlock() }
    func tryLock() -> Bool { l.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { l.lock(); defer { l.unlock() }; return try body() }
}
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>
    init(capacity: Int) { self.capacity = max(capacity, 1); pointer = .allocate(capacity: self.capacity); pointer.initialize(repeating: 0, count: self.capacity) }
    deinit { pointer.deallocate() }
}
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
struct ModuleTelemetry {
    var peakLeft: Float = 0, peakRight: Float = 0, gainReductionDecibels: Float = 0, readout: Float = 0
}
enum SelfTest {}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
SelfTest.prismLinearRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
SelfTest.prismRangeRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
SelfTest.prismProRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
SelfTest.prismToolsRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
SelfTest.delayCompensationRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("prism: \(passed) passed, \(failed.count) failed")
print("CPU and memory, one PRISM EQ (4 bands, 1 dynamic, Mid and Side, unless 24), Swift fallback FFT on Linux:")
let bench = PrismBench.run()
for line in bench { print(line) }
if PrismBench.worst(bench) > 2 { failed.append("CPU: a PRISM EQ mode is over 2 % of one core") }
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 -module-name PrismCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$here/bench.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/PrismEQDSP.swift" \
    "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/PrismTools.swift" "$app/Tests/PrismToolsSelfTest.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" "$app/Tests/PrismLinearSelfTest.swift" "$app/Tests/PrismRangeSelfTest.swift" "$app/Tests/PrismProSelfTest.swift" \
    "$app/Model/DelayCompensation.swift" "$app/Tests/DelayCompensationSelfTest.swift"
"$work/check"
