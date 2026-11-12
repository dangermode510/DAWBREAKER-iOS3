// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: GLOW's sound (optical compressor), also run on Linux by tools/glow/check.sh
//
// A 1 kHz sine through the real module in 128-frame blocks at 48 kHz. COMP must be a gentle
// ratio (about 3:1), LIMIT a steep one (10:1 or more), the cell must take hold in ~10 ms and
// let go in two stages (half in ~60 ms, the rest over seconds, slower after a long hold), and
// the face's MODE lever must be a swinging toggle with one angle per position.

enum GlowAudioSelfTest {
    /// Runs GLOW on a sine (`amplitude` for `seconds`, then `tail` seconds of silence). Returns
    /// the output peak (dBFS) over the last 100 ms of the tone and the gain reduction (dB)
    /// at the end of each block.
    static func glowRun(mode: Int, amplitude: Float, peak: Double = 20, gain: Double = 10, seconds: Double, tail: Double = 0,
                        capture: ((UnsafeMutablePointer<Float>, Int) -> Void)? = nil) -> (outDB: Float, gr: [Float]) {
        let rate = 48_000.0, block = 128
        let m = GlowModule(descriptor: GlowModule.descriptor)
        m.prepare(sampleRate: rate, maximumFrames: block)
        m.setParameter("glow.peak", value: peak)
        m.setParameter("glow.mode", value: Double(mode))
        m.setParameter("glow.gain", value: gain)
        m.reset()
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        let tone = Int(seconds * rate), total = tone + Int(tail * rate)
        var n = 0, outPeak: Float = 0, gr: [Float] = []
        while n < total {
            for i in 0..<block {
                let k = n + i
                let x = k < tone ? amplitude * Float(sin(2 * Double.pi * 1000 * Double(k) / rate)) : 0
                l[i] = x; r[i] = x
            }
            m.process(StereoBlock(left: l, right: r, frames: block))
            if n + block <= tone && n >= tone - Int(0.1 * rate) { for i in 0..<block { outPeak = max(outPeak, abs(l[i])) } }
            gr.append(m.gainReductionDB)
            capture?(l, n)
            n += block
        }
        return (linToDb(outPeak), gr)
    }

    /// The audio checks (also run on Linux by tools/glow/check.sh).
    static func run(_ check: (Bool, String) -> Void) {
        let blockSeconds = 128.0 / 48_000
        // Static curves: 6 dB more input above threshold.
        let c1 = glowRun(mode: 0, amplitude: 0.5, seconds: 1).outDB, c2 = glowRun(mode: 0, amplitude: 1, seconds: 1).outDB
        let l1 = glowRun(mode: 1, amplitude: 0.5, seconds: 1).outDB, l2 = glowRun(mode: 1, amplitude: 1, seconds: 1).outDB
        let compRatio = 6.02 / max(0.01, c2 - c1), limitRatio = 6.02 / max(0.01, l2 - l1)
        check(compRatio > 2.2 && compRatio < 4.5, "R GLOW: COMP must be about 3:1 (measured \(compRatio):1)")
        check(limitRatio >= 10, "R GLOW: LIMIT must be 10:1 or more (measured \(limitRatio):1)")
        check(l1 < c1 - 2, "R GLOW: LIMIT must hold the level lower than COMP at the same PEAK REDUCTION")
        // Below threshold nothing happens.
        let quiet = glowRun(mode: 1, amplitude: 0.01, seconds: 0.5).gr.last ?? 99
        check(quiet < 0.05, "R GLOW: a signal 20 dB under the threshold must pass untouched (GR \(quiet) dB)")
        // Attack ~10 ms: under 60 % of the reduction in the first block (2.7 ms), most of it by 30 ms.
        let att = glowRun(mode: 0, amplitude: 0.5, seconds: 0.5).gr
        let settled = att.last ?? 0
        let at = { (s: Double) in att[min(att.count - 1, Int(s / blockSeconds))] }
        check(settled > 6, "R GLOW: 14 dB over threshold in COMP must reduce several dB (got \(settled))")
        check(att[0] < 0.6 * settled && at(0.03) > 0.8 * settled, "R GLOW: attack must be optical (~10 ms)")
        // Two-stage release, and program dependence.
        func release(hold: Double) -> (Float, Float) {
            let run = glowRun(mode: 0, amplitude: 0.5, seconds: hold, tail: 1.2).gr
            let end = Int(hold / blockSeconds) - 1
            let g0 = max(0.001, run[end])
            return (run[end + Int(0.06 / blockSeconds)] / g0, run[end + Int(1.0 / blockSeconds)] / g0)
        }
        let short = release(hold: 0.3), long = release(hold: 3)
        check(short.0 > 0.35 && short.0 < 0.7, "R GLOW: about half the reduction must let go in the first 60 ms (\(short.0) left)")
        check(short.1 > 0.05, "R GLOW: the rest must let go slowly, over seconds (\(short.1) left after 1 s)")
        check(long.1 > short.1 + 0.05, "R GLOW: a long hard hold must make the slow release slower (\(long.1) vs \(short.1))")
        // Tube make-up stage: a little second harmonic at unity, more as GAIN is pushed, no DC.
        // Same −20 dB tone into both (pushed comes out at −8 dB, below the peak rounding); the
        // analysis window is a whole number of 1 kHz cycles (48 samples) so the tone adds no DC.
        func harmonics(gain: Double) -> (h2: Double, dc: Double) {
            var re1 = 0.0, im1 = 0.0, re2 = 0.0, im2 = 0.0, sum = 0.0, count = 0
            let start = 192 * 128   // 512 cycles in; 488 whole cycles to the end of the tone
            _ = glowRun(mode: 0, amplitude: 0.1, peak: 0, gain: gain, seconds: 1.0) { buf, at in
                guard at >= start else { return }
                for i in 0..<128 {
                    let k = Double(at + i), w = 2 * Double.pi * 1000 * k / 48_000, x = Double(buf[i])
                    re1 += x * cos(w); im1 += x * sin(w); re2 += x * cos(2 * w); im2 += x * sin(2 * w)
                    sum += x; count += 1
                }
            }
            let a1 = (re1 * re1 + im1 * im1).squareRoot(), a2 = (re2 * re2 + im2 * im2).squareRoot()
            return (a2 / max(1e-12, a1), abs(sum / Double(max(1, count))))
        }
        let unity = harmonics(gain: 10), pushed = harmonics(gain: 22)
        check(unity.h2 > 0.0003 && unity.h2 < 0.01, "R GLOW: the tube stage must add a little second harmonic at unity (\(unity.h2 * 100) %)")
        check(pushed.h2 > unity.h2 * 2, "R GLOW: pushing GAIN must drive the tubes harder (\(pushed.h2 * 100) % vs \(unity.h2 * 100) %)")
        check(unity.dc < 1e-4 && pushed.dc < 1e-3, "R GLOW: the tube stage must not leave DC (\(unity.dc), \(pushed.dc))")
    }
}

