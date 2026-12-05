import Foundation

private final class LatencyProbe: AudioProcessor {
    let typeID = "test.livebypass"
    func prepare(sampleRate: Double, maximumFrames: Int) {}
    func reset() {}
    func setParameter(_ id: ParameterID, value: Double) {}
    var latencySamples: Int { 128 }
    func process(_ block: StereoBlock) {}
    func publishTelemetry(into slot: inout ModuleTelemetry) {}
}

let slot = SlotNode(instanceID: UUID(), processor: LatencyProbe(), correlated: true, maximumFrames: 256)
slot.configureSmoothing(sampleRate: 48_000)
var left = [Float](repeating: 0, count: 256)
var right = [Float](repeating: 0, count: 256)
func impulse() {
    left = [Float](repeating: 0, count: 256)
    right = [Float](repeating: 0, count: 256)
    left[0] = 0.8
    right[0] = -0.4
    left.withUnsafeMutableBufferPointer { l in
        right.withUnsafeMutableBufferPointer { r in
            slot.process(StereoBlock(left: l.baseAddress!, right: r.baseAddress!, frames: 256))
        }
    }
}
var failed = false
func check(_ condition: Bool, _ name: String) {
    print("\(condition ? "PASS" : "FAIL") R LIVE BYPASS: \(name)")
    if !condition { failed = true }
}

slot.setBypassed(true)
slot.inCircuit.snap()
impulse()
check(left[0] == 0 && abs(left[128] - 0.8) < 1e-6 && slot.effectiveLatencySamples == 128,
      "normal bypass keeps the delayed dry path and reported insert latency")

slot.resetNested()
slot.setBypassed(true, lowLatency: true)
slot.inCircuit.snap()
slot.directMix.snap()
slot.appliedLowLatencyBypass = true
impulse()
check(abs(left[0] - 0.8) < 1e-6 && abs(right[0] + 0.4) < 1e-6 && abs(left[128]) < 1e-6
      && slot.effectiveLatencySamples == 0,
      "live bypass sends the first sample directly and reports zero latency")

slot.setBypassed(false)
check(!slot.directMix.isSettled && slot.directMix.current == 1,
      "returning to the insert starts a crossfade from direct audio")
left = [Float](repeating: 0.25, count: 256)
right = [Float](repeating: -0.25, count: 256)
left.withUnsafeMutableBufferPointer { l in
    right.withUnsafeMutableBufferPointer { r in
        slot.process(StereoBlock(left: l.baseAddress!, right: r.baseAddress!, frames: 256))
    }
}
check(left.allSatisfy { $0.isFinite && abs($0) <= 0.25 } && right.allSatisfy { $0.isFinite && abs($0) <= 0.25 }
      && slot.directMix.current < 1,
      "the return transition stays bounded and advances the fade")

exit(failed ? 1 : 0)
