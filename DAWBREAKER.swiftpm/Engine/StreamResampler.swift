// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Streaming sample-rate converter (immersive exports)
//
// Immersive exports have up to 128 channels, more than the stereo export path's converter takes,
// and an Atmos master must be 48 or 96 kHz whatever rate the iPad runs at. This converts any
// number of channels block by block: a windowed-sinc interpolator (48 taps, Kaiser β 8.6, 512
// kernel phases with linear interpolation between them), its cut-off at the lower Nyquist so
// a rate going down never aliases. No delay: output frame k is input time k × in / out.
// Pure Swift; tools/immersive checks it on Linux (a sine keeps its level and frequency).

final class StreamResampler {
    let channels: Int
    let inputRate: Double
    let outputRate: Double
    private let step: Double          // input frames per output frame
    private static let half = 24      // taps either side
    private static let phases = 512
    private let kernel: [Float]       // (phases + 1) × (2·half)
    private var history: [[Float]]    // per channel: input not yet fully used
    private var historyStart: Int64 = 0      // input frame number of history[c][0]
    private var nextOutput: Int64 = 0
    private var inputFrames: Int64 = 0
    var passthrough: Bool { inputRate == outputRate }

    init(channels: Int, inputRate: Double, outputRate: Double) {
        self.channels = channels
        self.inputRate = inputRate
        self.outputRate = outputRate
        step = inputRate / outputRate
        let half = StreamResampler.half, phases = StreamResampler.phases
        let cutoff = min(1, outputRate / inputRate) * 0.97
        var k = [Float](repeating: 0, count: (phases + 1) * 2 * half)
        func bessel0(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for i in 1..<30 { term *= (x / (2 * Double(i))) * (x / (2 * Double(i))); sum += term }
            return sum
        }
        let beta = 8.6, norm = bessel0(beta)
        for p in 0...phases {
            let frac = Double(p) / Double(phases)
            for t in 0..<(2 * half) {
                // Tap t sits at input offset (t − half + 1) from floor(position); distance from the point:
                let d = Double(t - half + 1) - frac
                let x = d * cutoff
                let sinc = abs(x) < 1e-9 ? 1 : sin(Double.pi * x) / (Double.pi * x)
                let r = d / Double(half)
                let w = abs(r) >= 1 ? 0 : bessel0(beta * (1 - r * r).squareRoot()) / norm
                k[p * 2 * half + t] = Float(sinc * w * cutoff)
            }
        }
        kernel = k
        history = Array(repeating: [], count: channels)
    }

    /// Output frames that `inputFrames` input frames make in all.
    static func outputLength(_ inputFrames: Int64, from: Double, to: Double) -> Int64 {
        Int64((Double(inputFrames) * to / from).rounded(.up))
    }

    /// Feeds `frames` frames (`channel(c)` = channel c) and returns the output that is ready,
    /// per channel. `final`: no more input (the tail is worked out against silence).
    func process(frames: Int, final: Bool = false, channel: (Int) -> UnsafePointer<Float>) -> [[Float]] {
        if passthrough {
            return (0..<channels).map { Array(UnsafeBufferPointer(start: channel($0), count: frames)) }
        }
        for c in 0..<channels { history[c].append(contentsOf: UnsafeBufferPointer(start: channel(c), count: frames)) }
        inputFrames += Int64(frames)
        let half = StreamResampler.half
        let total = final ? StreamResampler.outputLength(inputFrames, from: inputRate, to: outputRate) : Int64.max
        var out = [[Float]](repeating: [], count: channels)
        let phases = Double(StreamResampler.phases)
        while nextOutput < total {
            let pos = Double(nextOutput) * step
            let base = Int64(pos.rounded(.down))
            // Needs input up to base + half (unless this is the end).
            if !final && base + Int64(half) >= inputFrames { break }
            let frac = pos - Double(base)
            let fp = frac * phases
            let p0 = Int(fp), pf = Float(fp - Double(p0))
            let k0 = p0 * 2 * half, k1 = (p0 + 1) * 2 * half
            for c in 0..<channels {
                var acc: Float = 0
                history[c].withUnsafeBufferPointer { h in
                    kernel.withUnsafeBufferPointer { k in
                        for t in 0..<(2 * half) {
                            let idx = base + Int64(t - half + 1) - historyStart
                            guard idx >= 0 && idx < Int64(h.count) else { continue }
                            let w = k[k0 + t] + (k[k1 + t] - k[k0 + t]) * pf
                            acc += h[Int(idx)] * w
                        }
                    }
                }
                out[c].append(acc)
            }
            nextOutput += 1
        }
        // Drop input no later output needs.
        let keepFrom = Int64((Double(nextOutput) * step).rounded(.down)) - Int64(half) - 1
        let drop = Int(max(0, keepFrom - historyStart))
        if drop > 0 {
            for c in 0..<channels { history[c].removeFirst(min(drop, history[c].count)) }
            historyStart += Int64(drop)
        }
        return out
    }
}
