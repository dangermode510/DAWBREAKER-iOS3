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
// UI observation is not needed to exercise the actual model's edits on Linux.
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> {
    var wrappedValue: Value
    init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    init() where Value: ExpressibleByNilLiteral { wrappedValue = nil }
}
enum StockEditPhase { case began, changed, ended, discrete }
SWIFT
# Compile the actual analyzer FFT and calibrated spectrum mapping without UIKit.
{
    echo 'import Foundation'
    sed -n '/^final class KitFFT {/,/^\/\/ MARK: FIR/p' "$app/Engine/KitDSP.swift" | sed '$d'
    echo 'enum AnalyzerTest {'
    sed -n '/^    nonisolated static func calibratedSpectrum(/,/^    \/\/ MARK: The options menu/p' "$app/UI/PrismFaceLive.swift" | sed '$d'
    echo '}'
} > "$work/analyzer.swift"
# Compile the real face parameter map without importing the platform-only SwiftUI model.
{ echo 'import Foundation'; sed -n '/^enum PrismFaceSpecs {/,$p' "$app/Stock/PrismEQStock.swift"; } > "$work/face-specs.swift"
# Lift the production add-band model too (only its SwiftUI observation wrapper is stubbed).
{ echo 'import Foundation'; sed -n '/^enum PrismTool:/,/^\/\/\/ Every PRISM EQ that is alive/p' "$app/Stock/PrismEQStock.swift" | sed '$d'; } > "$work/face-model.swift"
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
// Separate display options are persisted but never change the audio parameters.
let displayID = "prismeq.view", analyzerID = "prismeq.analyzerrange"
expect(PrismPatch().displayRange == 12 && PrismPatch().analyzerRange == 1 &&
       PrismPatch.analyzerBottoms == [-60, -90, -120], "PRISM analyzer defaults to a true 90 dB range")
let rangeSpec = PrismFaceSpecs.all.first { $0.id.rawValue == analyzerID }
expect(rangeSpec?.stepNames == ["60 dB", "90 dB", "120 dB"] &&
       rangeSpec?.defaultValue == 1, "PRISM analyzer range is exposed in the real face options")
let prevBands = patch.bands
PrismFaceSpecs.set(displayID, 0, in: &patch)
PrismFaceSpecs.set(analyzerID, 2, in: &patch)
expect(patch.displayRange == 3 && patch.analyzerRange == 2 && patch.bands == prevBands,
       "PRISM display zoom and analyzer range never change EQ bands")
PrismFaceSpecs.set(displayID, 5, in: &patch)
expect(patch.displayRange == 36 && patch.analyzerRange == 2,
       "PRISM preserves the ±36 dB EQ range without moving analyzer levels")
do {
    let saved = try JSONDecoder().decode(PrismPatch.self, from: JSONEncoder().encode(patch))
    expect(saved.displayRange == 36 && saved.analyzerRange == 2 &&
           PrismFaceSpecs.value(analyzerID, saved, solo: nil) == 2,
           "PRISM independent display ranges survive save and restore")
} catch { expect(false, "PRISM display ranges round-trip: \(error)") }
do {
    var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(patch)) as! [String: Any]
    legacy.removeValue(forKey: "analyzerRange")
    let restored = try JSONDecoder().decode(PrismPatch.self, from: JSONSerialization.data(withJSONObject: legacy))
    expect(restored.analyzerRange == 1 && restored.displayRange == 36,
           "PRISM old project without analyzer range uses -90 dBFS without discarding its existing EQ zoom")
} catch { expect(false, "PRISM legacy display range migration: \(error)") }
// Actual new-band model shared by the native graph and Instances Add button.
do {
    let model = PrismEQModel()
    var published: PrismPatch?
    var edits: [String] = []
    model.publish = { p, _ in published = p }
    model.onEdit = { _, _, label, _ in edits.append(label) }
    let cases: [(Double, PrismShape)] = [(20, .lowCut), (60, .lowShelf), (1000, .bell), (12_000, .highShelf), (20_000, .highCut)]
    for (i, item) in cases.enumerated() {
        let slot = model.addBand(frequency: item.0, gain: 4)
        expect(slot == i && model.selected == i && model.patch.bands[i].shape == item.1 && model.patch.bands[i].q == 0.75 &&
               published?.bands[i].q == 0.75 && edits.last == "Add EQ band",
               "PRISM actual Add: Q 0.75 reaches DSP/project edit for every shape")
    }
    model.setBand(0, "Q") { $0.q = 2.5 }
    _ = model.addBand(frequency: 2000, gain: -3)
    expect(model.patch.bands[0].q == 2.5, "PRISM actual Add: does not reset existing band")
    model.setBand(1) { $0 = PrismBand() }
    expect(model.addBand(frequency: 300, gain: 2) == 1 && model.patch.bands[1].q == 0.75,
           "PRISM actual Add: deleted band slot is reused with Q 0.75")
    if let restored = try? JSONDecoder().decode(PrismPatch.self, from: JSONEncoder().encode(model.patch)) {
        expect(restored == model.patch, "PRISM actual Add: all new and customized Q values survive project patch decoding")
    } else { expect(false, "PRISM actual Add: patch round trip failed") }
    let legacy = try? JSONDecoder().decode(PrismBand.self, from: Data("{\"used\":true}".utf8))
    expect(legacy?.q == 0.707, "PRISM actual Add: historical missing-Q fallback unchanged")
}
// Activating an unused band through the face-only IN USE field is another creation path.
do {
    var p = PrismPatch()
    expect(p.bands[0].q == 0.707, "PRISM: inactive slot and legacy default are unchanged")
    PrismFaceSpecs.set("prismeq.1.used", 1, in: &p)
    expect(p.bands[0].used && p.bands[0].q == 0.75, "PRISM: activating a band defaults Q to 0.75")
    PrismFaceSpecs.set("prismeq.1.q", 2.5, in: &p)
    PrismFaceSpecs.set("prismeq.1.used", 1, in: &p)
    expect(p.bands[0].q == 2.5, "PRISM: reactivating an active band never resets its custom Q")
    PrismFaceSpecs.set("prismeq.1.used", 0, in: &p)
    PrismFaceSpecs.set("prismeq.1.used", 1, in: &p)
    expect(p.bands[0].q == 0.75, "PRISM: deleting then adding again gets the new Q")
    PrismFaceSpecs.set("prismeq.2.q", 3, in: &p)
    PrismFaceSpecs.set("prismeq.2.used", 1, in: &p)
    expect(p.bands[1].q == 3, "PRISM: explicitly configured inactive Q is preserved on activation")
}
// The contextual toggle is the existing real per-band resonance mode; no unrelated filter changes.
let specID = "prismeq.2.spec", resonID = "prismeq.2.reson"
PrismFaceSpecs.set("prismeq.2.used", 1, in: &patch)
PrismFaceSpecs.set(specID, 1, in: &patch)
PrismFaceSpecs.set(resonID, 1, in: &patch)
patch.sanitize()
expect(patch.bands[1].spectral && patch.bands[1].dynamic && patch.bands[1].resonance &&
       PrismFaceSpecs.value(resonID, patch, solo: nil) == 1 && patch.usesSpectral == patch.bands[1].used,
       "PRISM Spectral Resonance switch updates the existing band DSP flag")
PrismFaceSpecs.set(specID, 0, in: &patch)
expect(!patch.bands[1].spectral && patch.bands[1].resonance,
       "PRISM Resonance selection stays saved even when the spectral feature is hidden")
do {
    let saved = try JSONDecoder().decode(PrismPatch.self, from: JSONEncoder().encode(patch))
    expect(saved.bands[1].resonance, "PRISM Resonance toggle survives project recall")
} catch { expect(false, "PRISM Resonance round-trip: \(error)") }
// An actual bin-centred signal through the face's Hann FFT and log-frequency grid.
for n in [2048, 4096, 8192] {
    let rate = 48_000.0, fft = KitFFT(size: n)
    let toneBin = Int((1000 * Double(n) / rate).rounded())
    let hann: [Float] = (0..<n).map { i in Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))) }
    let grid = (0..<240).map { 20 * pow(1000, Double($0) / 239) }
    for db in [0.0, -6, -45, -90, -105] {
        let amplitude = pow(10, db / 20)
        let tone = (0..<n).map { i in Float(amplitude * sin(2 * Double.pi * Double(toneBin * i) / Double(n))) }
        let result = AnalyzerTest.calibratedSpectrum(tone, hann: hann, fft: fft, rate: rate, tilt: 0, frequencies: grid)
        expect(result.count == 240 && abs(Double(result.max() ?? -200) - db) <= 0.3,
               "PRISM actual analyzer: \(n) samples at \(db) dBFS are calibrated")
    }
    let tone = (0..<n).map { i in Float(sin(2 * Double.pi * Double(toneBin * i) / Double(n))) }
    let left = AnalyzerTest.calibratedSpectrum(tone, hann: hann, fft: fft, rate: rate, tilt: 0, frequencies: grid)
    let right = AnalyzerTest.calibratedSpectrum(tone.map { -$0 }, hann: hann, fft: fft, rate: rate, tilt: 0, frequencies: grid)
    let silenceRaw = AnalyzerTest.calibratedSpectrum([Float](repeating: 0, count: n), hann: hann, fft: fft, rate: rate, tilt: 0, frequencies: grid)
    let anti = AnalyzerTest.channelPowerAverage(left, right)
    let mono = AnalyzerTest.channelPowerAverage(left, left)
    let pan = AnalyzerTest.channelPowerAverage(left, silenceRaw)
    expect(abs(Double(anti.max() ?? -200)) < 0.3 && abs(Double(mono.max() ?? -200)) < 0.3,
           "PRISM stereo \(n): anti-phase and dual mono both retain calibrated energy")
    expect(abs(Double(pan.max() ?? -200) + 3.0103) < 0.3,
           "PRISM stereo \(n): one-sided tone uses the same mean-channel-power calibration as EQ Match")
    let silence = AnalyzerTest.calibratedSpectrum([Float](repeating: 0, count: n), hann: hann, fft: fft,
                                                 rate: rate, tilt: 6, frequencies: grid)
    expect(silence.count == grid.count && silence.allSatisfy { $0 == -120 },
           "PRISM analyzer: tilt never lifts numerical silence over the -120 dB floor")
}
// Real spectral STFT gain readback, consumed by the face at its own octave grid.
do {
    let rate = 48_000.0, frames = 128
    let grid = (0..<240).map { 20 * pow(1000, Double($0) / 239) }
    let wasOffline = RenderContext.offline
    RenderContext.offline = true
    defer { RenderContext.offline = wasOffline }
    let processor = PrismEQProcessor()
    processor.prepare(sampleRate: rate, maximumFrames: frames)
    var p = PrismPatch()
    p.bands[0].used = true; p.bands[0].dynamic = true; p.bands[0].spectral = true
    p.bands[0].frequency = 3000; p.bands[0].q = 3; p.bands[0].gain = 0
    p.bands[0].threshold = -40; p.bands[0].dynamicRange = -12
    p.bands[0].spectralTilt = false
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    let r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    defer { l.deallocate(); r.deallocate() }
    var cursor = 0
    func play(_ blocks: Int, silent: Bool = false) {
        for _ in 0..<blocks {
            for i in 0..<frames {
                let phase = 2 * Double.pi * Double(cursor + i) / rate
                let x = silent ? 0 : Float(0.35 * sin(3000 * phase) + 0.35 * sin(12000 * phase))
                l[i] = x; r[i] = x
            }
            processor.process(StereoBlock(left: l, right: r, frames: frames))
            cursor += frames
        }
    }
    processor.publish(p, solo: nil)
    play(400)
    let normal = processor.mailbox.readFaceMovement()
    p.bands[0].resonance = true
    processor.publish(p, solo: nil)
    play(400)
    let reson = processor.mailbox.readFaceMovement()
    let mapped = AnalyzerTest.spectralOnGrid(reson.spectral, sampleRate: rate, frequencies: grid)
    let targetIndex = grid.indices.min { abs(grid[$0] - 3000) < abs(grid[$1] - 3000) }!
    let outsideIndex = grid.indices.min { abs(grid[$0] - 12000) < abs(grid[$1] - 12000) }!
    expect(reson.revision != normal.revision && normal.spectral != reson.spectral &&
           mapped.count == grid.count && mapped[targetIndex] < -3 && abs(mapped[outsideIndex]) < 0.5,
           "PRISM actual spectral mailbox: resonance updates distinct localized DSP gain for the yellow graph")
    play(1000, silent: true)
    let silent = processor.mailbox.readFaceMovement()
    expect(silent.revision != reson.revision && !silent.spectral.isEmpty &&
           silent.spectral.allSatisfy { abs($0) < 0.2 },
           "PRISM actual spectral mailbox: signal silence releases the live resonance cut")
    p.bands[0].spectral = false
    processor.publish(p, solo: nil)
    play(100)
    expect(processor.mailbox.readFaceMovement().spectral.isEmpty,
           "PRISM actual spectral mailbox: disabling Spectral clears the curve")
}
print("prism: \(passed) passed, \(failed.count) failed")
print("CPU and memory, one PRISM EQ (4 bands, 1 dynamic, Mid and Side, unless 24), Swift fallback FFT on Linux:")
let bench = PrismBench.run()
for line in bench { print(line) }
if PrismBench.worst(bench) > 2 { failed.append("CPU: a PRISM EQ mode is over 2 % of one core") }
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 -module-name PrismCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/analyzer.swift" "$work/face-specs.swift" "$work/face-model.swift" "$here/bench.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/PrismEQDSP.swift" \
    "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/PrismTools.swift" "$app/Tests/PrismToolsSelfTest.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" "$app/Tests/PrismLinearSelfTest.swift" "$app/Tests/PrismRangeSelfTest.swift" "$app/Tests/PrismProSelfTest.swift" \
    "$app/Model/DelayCompensation.swift" "$app/Tests/DelayCompensationSelfTest.swift"
"$work/check"
