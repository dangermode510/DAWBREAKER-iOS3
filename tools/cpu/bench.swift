import Foundation
// CPU of every built-in effect: percent of one core at 48 kHz in 256-frame blocks on noise at
// −10 dB (best of three 4-second runs, `process` alone timed, after a half-second warm-up), and
// its PEAK: the slow end of single blocks (99th percentile, best of the three runs), as a share
// of one block's time. A click comes from one late block, so a plug-in that does its heavy work
// every few blocks (an FFT, a filter redesign) has to fit there too.
struct BlockCost {
    var average: Double     // % of one core
    var peak: Double        // % of one block's time, 99th-percentile block

    /// The 99th-percentile block of `nanos` (sorted in place) as % of a block of `frames` at `rate`.
    static func peak(_ nanos: inout [UInt64], frames: Int, rate: Double) -> Double {
        guard !nanos.isEmpty else { return 0 }
        nanos.sort()
        let p99 = nanos[min(nanos.count - 1, nanos.count * 99 / 100)]
        return Double(p99) / 1e9 / (Double(frames) / rate) * 100
    }
}

enum EffectBench {
    static let rate = 48_000.0, frames = 256

    /// Average and peak of one processor on noise.
    static func cost(_ make: () -> AudioProcessor, seconds: Double = 4, setup: (AudioProcessor) -> Void = { _ in }) -> BlockCost {
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
        defer { l.deallocate(); r.deallocate() }
        var rng: UInt32 = 1
        func fill() {
            for i in 0..<frames {
                rng = rng &* 1_664_525 &+ 1_013_904_223
                let x = Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.3
                rng = rng &* 1_664_525 &+ 1_013_904_223
                l[i] = x; r[i] = x * 0.7 + Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.09
            }
        }
        var best = Double.infinity, bestPeak = Double.infinity
        var nanos: [UInt64] = []
        for _ in 0..<3 {
            let p = make()
            p.prepare(sampleRate: rate, maximumFrames: frames)
            setup(p)
            for _ in 0..<Int(0.5 * rate) / frames { fill(); p.process(StereoBlock(left: l, right: r, frames: frames)) }
            var spent: UInt64 = 0
            let blocks = Int(seconds * rate) / frames
            nanos.removeAll(keepingCapacity: true)
            nanos.reserveCapacity(blocks)
            for _ in 0..<blocks {
                fill()
                let t0 = DispatchTime.now().uptimeNanoseconds
                p.process(StereoBlock(left: l, right: r, frames: frames))
                let t = DispatchTime.now().uptimeNanoseconds - t0
                spent += t
                nanos.append(t)
            }
            best = min(best, Double(spent) / 1e9 / (Double(blocks * frames) / rate) * 100)
            bestPeak = min(bestPeak, BlockCost.peak(&nanos, frames: frames, rate: rate))
        }
        return BlockCost(average: best, peak: bestPeak)
    }
}
