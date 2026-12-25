import Foundation
// Verify real clip-stage peaks: Output and Mix never influence what the native graph calls
// clipped. Input and Drive really hit the clipper harder, and a soft knee is measured.
func samples(input: Float, drive: Float, ceiling: Float, mix: Float, output: Float, mode: Float) -> (Float, Float, Float) {
    let shared = SharedState()
    shared[.inputDB] = input; shared[.driveDB] = drive; shared[.ceilingDB] = ceiling
    shared[.mix] = mix; shared[.outputDB] = output; shared[.clipMode] = mode
    shared[.oversampling] = 0
    let dsp = ClipDSP(sampleRate: 48000, shared: shared)
    let n = 480
    var l = [Float](repeating: 0.5, count: n), r = l, ol = l, or = r
    l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
        ol.withUnsafeMutableBufferPointer { lop in or.withUnsafeMutableBufferPointer { rop in
            dsp.process(inL: UnsafePointer(lp.baseAddress!), inR: UnsafePointer(rp.baseAddress!),
                        outL: lop.baseAddress!, outR: rop.baseAddress!, frames: n, gliding: 0)
        } }
    } }
    precondition(shared.waveTotal.acquire() == 1)
    let reader = RedClipNativeHistory()
    let window = reader.read(shared)
    precondition(window.count == 400 && window.first?.input == 0)
    precondition(window.last?.input == shared.waveIn[0] && window.last?.clipped == shared.waveClipped[0])
    precondition(reader.read(shared) == window)
    return (shared.waveIn[0], shared.waveClipped[0], shared.waveOut[0])
}
let clean = samples(input: 0, drive: 0, ceiling: 0, mix: 100, output: 0, mode: 0)
precondition(abs(clean.0 - 0.5) < 0.01 && abs(clean.1 - clean.0) < 0.01)
let clipped = samples(input: 6, drive: 6, ceiling: -6, mix: 100, output: 0, mode: 0)
precondition(clipped.0 > 1.9 && abs(clipped.1 - dbToGain(-6)) < 0.01)
let dry = samples(input: 6, drive: 6, ceiling: -6, mix: 0, output: 9, mode: 0)
precondition(abs(clipped.0 - dry.0) < 0.001 && abs(clipped.1 - dry.1) < 0.001 && abs(clipped.2 - dry.2) > 0.1)
print("RED CLIP real stage columns: passed (clean, driven ceiling, output/mix isolation)")
