import Foundation
// CPU of every built-in effect: percent of one core at 48 kHz in 256-frame blocks on noise at
// −10 dB (best of three 4-second runs, `process` alone timed, after a half-second warm-up).
enum EffectBench {
    static let rate = 48_000.0, frames = 256

    /// Percent of one core one processor takes on noise.
    static func percent(_ make: () -> AudioProcessor, seconds: Double = 4, setup: (AudioProcessor) -> Void = { _ in }) -> Double {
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
        var best = Double.infinity
        for _ in 0..<3 {
            let p = make()
            p.prepare(sampleRate: rate, maximumFrames: frames)
            setup(p)
            for _ in 0..<Int(0.5 * rate) / frames { fill(); p.process(StereoBlock(left: l, right: r, frames: frames)) }
            var spent: UInt64 = 0
            let blocks = Int(seconds * rate) / frames
            for _ in 0..<blocks {
                fill()
                let t0 = DispatchTime.now().uptimeNanoseconds
                p.process(StereoBlock(left: l, right: r, frames: frames))
                spent += DispatchTime.now().uptimeNanoseconds - t0
            }
            best = min(best, Double(spent) / 1e9 / (Double(blocks * frames) / rate) * 100)
        }
        return best
    }
}
