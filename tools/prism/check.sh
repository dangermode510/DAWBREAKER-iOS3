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
# Compile the real face parameter map without importing the platform-only SwiftUI model.
{ echo 'import Foundation'; sed -n '/^enum PrismFaceSpecs {/,$p' "$app/Stock/PrismEQStock.swift"; } > "$work/face-specs.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
SelfTest.prismLinearRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
SelfTest.prismRangeRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
SelfTest.prismProRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
SelfTest.prismToolsRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
SelfTest.delayCompensationRegressions { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
func expect(_ ok: Bool, _ message: String) { if ok { passed += 1 } else { failed.append(message) } }
let ids = ["prismeq.2.free", "prismeq.2.low", "prismeq.2.high"]
let specs = PrismFaceSpecs.all.filter { ids.contains($0.id.rawValue) }
expect(specs.count == 3 && specs.first(where: { $0.id.rawValue == ids[0] })?.stepNames == ["Band", "Free"],
       "PRISM face: trigger mode is a real Band / Free choice")
var patch = PrismPatch()
PrismFaceSpecs.set(ids[0], 1, in: &patch)
PrismFaceSpecs.set(ids[1], 200, in: &patch)
PrismFaceSpecs.set(ids[2], 3000, in: &patch)
patch.sanitize()
expect(patch.bands[1].triggerFree && PrismFaceSpecs.value(ids[1], patch, solo: nil) == 200 &&
       PrismFaceSpecs.value(ids[2], patch, solo: nil) == 3000, "PRISM face: Free cutoffs reach its real detector patch")
let original = patch.bands[1]
PrismFaceSpecs.setFreeRange(1, low: 2000, high: 30_000, in: &patch)
expect(patch.bands[1].triggerLow == 2000 && patch.bands[1].triggerHigh == 30_000 &&
       patch.bands[1].triggerHigh / patch.bands[1].triggerLow == original.triggerHigh / original.triggerLow,
       "PRISM face: paired translation keeps the octave width")
expect(patch.bands[1].frequency == original.frequency && patch.bands[1].gain == original.gain &&
       patch.bands[0] == PrismBand(), "PRISM face: detector movement is isolated from static EQ and other bands")
PrismFaceSpecs.set(ids[1], 30_000, in: &patch)
expect(patch.bands[1].triggerLow <= patch.bands[1].triggerHigh / 1.1, "PRISM face: cutoff ends cannot cross")
do {
    let saved = try JSONDecoder().decode(PrismPatch.self, from: JSONEncoder().encode(patch))
    expect(saved.bands[1] == patch.bands[1], "PRISM face: Free mode and cutoffs survive project recall")
} catch { expect(false, "PRISM face: patch round-trip: \(error)") }
print("prism: \(passed) passed, \(failed.count) failed")
print("CPU and memory, one PRISM EQ (4 bands, 1 dynamic, Mid and Side, unless 24), Swift fallback FFT on Linux:")
let bench = PrismBench.run()
for line in bench { print(line) }
if PrismBench.worst(bench) > 2 { failed.append("CPU: a PRISM EQ mode is over 2 % of one core") }
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 -module-name PrismCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/face-specs.swift" "$here/bench.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/PrismEQDSP.swift" \
    "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/PrismTools.swift" "$app/Tests/PrismToolsSelfTest.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" "$app/Tests/PrismLinearSelfTest.swift" "$app/Tests/PrismRangeSelfTest.swift" "$app/Tests/PrismProSelfTest.swift" \
    "$app/Model/DelayCompensation.swift" "$app/Tests/DelayCompensationSelfTest.swift"
"$work/check"
