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
    print("\(condition ? "PASS" : "FAIL") R BYPASS ALIGN: \(name)")
    if !condition { failed = true }
}

slot.setBypassed(true)
slot.inCircuit.snap()
impulse()
check(left[0] == 0 && abs(left[128] - 0.8) < 1e-6,
      "bypass keeps the delayed dry path")

check(slot.latencySamples == 128, "a bypassed insert still reports its latency (nothing is ever taken out for delay)")

slot.setBypassed(false)
check(!slot.inCircuit.isSettled && slot.inCircuit.current == 0,
      "returning to the insert starts a crossfade from the aligned dry path")
left = [Float](repeating: 0.25, count: 256)
right = [Float](repeating: -0.25, count: 256)
left.withUnsafeMutableBufferPointer { l in
    right.withUnsafeMutableBufferPointer { r in
        slot.process(StereoBlock(left: l.baseAddress!, right: r.baseAddress!, frames: 256))
    }
}
check(left.allSatisfy { $0.isFinite && abs($0) <= 0.25 } && right.allSatisfy { $0.isFinite && abs($0) <= 0.25 }
      && slot.inCircuit.current > 0,
      "the return transition stays bounded and advances the fade")

exit(failed ? 1 : 0)
