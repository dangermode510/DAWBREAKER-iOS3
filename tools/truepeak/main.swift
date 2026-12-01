// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// BRICK true-peak audit: every line prints what it measured and the limit; any miss fails.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
let rate = 48_000.0, block = 256

/// The reference: 16× oversampling with a Blackman-windowed sinc 64 samples each side, in
/// Double (much finer than any meter's 4×). The highest point of `x` between samples, in dB.
func referencePeak(_ x: [Float], from: Int = 0) -> Double {
    let over = 16, half = 64
    var h = [[Double]](repeating: [Double](repeating: 0, count: 2 * half), count: over)
    for p in 0..<over {
        let frac = Double(p) / Double(over)
        for k in 0..<(2 * half) {
            let t = Double(k - half + 1) - frac          // sample offset from the point
            let s = t == 0 ? 1 : sin(Double.pi * t) / (Double.pi * t)
            let u = (t + Double(half)) / Double(2 * half)
            let w = 0.42 - 0.5 * cos(2 * Double.pi * u) + 0.08 * cos(4 * Double.pi * u)
            h[p][k] = s * w
        }
    }
    var peak = 0.0
    for i in max(from, half)..<(x.count - half) {
        peak = max(peak, abs(Double(x[i])))
        for p in 1..<over {
            var a = 0.0
            for k in 0..<(2 * half) { a += h[p][k] * Double(x[i + k - half + 1]) }
            peak = max(peak, abs(a))
        }
    }
    return 20 * log10(max(peak, 1e-12))
}

func limiter(ceiling: Double, release: Double = 80) -> BrickModule {
    let m = BrickModule(descriptor: BrickModule.descriptor)
    m.prepare(sampleRate: rate, maximumFrames: block)
    m.setParameter("brick.ceiling", value: ceiling)
    m.setParameter("brick.gain", value: 0)
    m.setParameter("brick.release", value: release)
    m.reset()
    return m
}

/// Runs both sides through BRICK (the same signal on each) and returns the left output.
func run(_ m: BrickModule, _ x: [Float]) -> [Float] {
    var out = x
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var n = 0
    while n < x.count {
        let k = min(block, x.count - n)
        for i in 0..<k { l[i] = x[n + i]; r[i] = x[n + i] }
        m.process(StereoBlock(left: l, right: r, frames: k))
        for i in 0..<k { out[n + i] = l[i] }
        n += k
    }
    return out
}

let seconds = 1.5, count = Int(seconds * rate)
/// A 10 ms raised-cosine fade in (a sine switched on at full level overshoots between samples at
/// its first edge; the limiter is held to the sound, not to that edge).
func fade(_ i: Int) -> Double { i < 480 ? 0.5 - 0.5 * cos(Double.pi * Double(i) / 480) : 1 }
func sine(_ hz: Double, _ phaseDeg: Double, _ dBTP: Double) -> [Float] {
    let a = pow(10, dBTP / 20)
    return (0..<count).map { Float(fade($0) * a * sin(2 * Double.pi * hz * Double($0) / rate + phaseDeg * Double.pi / 180)) }
}
var seed: UInt64 = 0x7E57
func noise() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: seed >> 11) % 2_000_000) / 1_000_000 - 1
}
/// Low-passed at 20 kHz (a 255-tap Blackman-windowed sinc): what a 48 kHz recording of real
/// sound holds. Interpolators that fit in a limiter (the 4× of the loudness standard included)
/// read sound in the top 4 kHz up to Nyquist low, so full-band test noise is measured apart below.
func band(_ x: [Float]) -> [Float] {
    let half = 127, fc = 20_000.0 / rate
    let h: [Double] = (-half...half).map { k in
        let t = Double(k), s = k == 0 ? 2 * fc : sin(2 * Double.pi * fc * t) / (Double.pi * t)
        let u = Double(k + half) / Double(2 * half)
        return s * (0.42 - 0.5 * cos(2 * Double.pi * u) + 0.08 * cos(4 * Double.pi * u))
    }
    return (0..<x.count).map { i in
        var a = 0.0
        for k in -half...half where i - k >= 0 && i - k < x.count { a += h[k + half] * Double(x[i - k]) }
        return Float(a)
    }
}
let fullNoise = (0..<count).map { Float(fade($0)) * noise() * 4 }
let drums: [Float] = (0..<count).map { i in
    let t = Double(i % 12_000) / rate
    return Float(4 * (sin(2 * Double.pi * 60 * t) * exp(-t * 12) + (i % 12_000 < 24 ? (i % 2 == 0 ? 0.9 : -0.9) : 0)))
}
let ceiling = -1.0
let signals: [(String, [Float])] = [
    ("12 kHz sine at 45° (sample peaks 3 dB under its true peak), +11 dBTP", sine(12_000, 45, 11)),
    ("16 kHz sine at 30°, +11 dBTP", sine(16_000, 30, 11)),
    ("18 kHz sine at 20°, +11 dBTP", sine(18_000, 20, 11)),
    ("997 Hz sine, +11 dBTP", sine(997, 0, 11)),
    ("the fs/4 pattern +a +a −a −a (true peak 3 dB over its samples), samples at +8 dBFS",
     (0..<count).map { Float(fade($0) * pow(10, 8.0 / 20)) * ([1, 1, -1, -1] as [Float])[$0 % 4] }),
    ("1 kHz sine clipped hard to a square, +12 dBFS", sine(1000, 0, 21).map { max(-4, min(4, $0)) }),
    ("white noise up to 20 kHz, +12 dBFS samples", band(fullNoise)),
    ("drums up to 20 kHz: 60 Hz thumps and bright clicks 4 a second, +12 dB", band(drums))
]
for (name, x) in signals {
    let y = run(limiter(ceiling: ceiling), x)
    let tp = referencePeak(y, from: 0)
    line(tp <= ceiling + 0.1, String(format: "%@: out %.2f dBTP (CEILING %.1f, +0.1 allowed)", name, tp, ceiling))
}

// Full-band test noise and clicks at Nyquist: past the interpolator's band, so measured as a
// known limit (the bound is what was measured on 2026-12-01 plus 0.3 dB, a guard against it
// getting worse, not a promise).
for (name, x, bound) in [("white noise to 24 kHz", fullNoise, 1.7), ("clicks alternating at 24 kHz", drums, 2.9)] {
    let tp = referencePeak(run(limiter(ceiling: ceiling), x))
    line(tp <= ceiling + bound, String(format: "known limit, %@: out %.2f dBTP (%.1f over CEILING; guard %.1f)", name, tp, tp - ceiling, bound))
}

// Under the ceiling nothing changes but the delay.
do {
    let m = limiter(ceiling: -0.3)
    let x = sine(440, 0, -6)
    let y = run(m, x)
    let d = m.latencySamples
    var worst: Float = 0
    for i in d..<count { worst = max(worst, abs(y[i] - x[i - d])) }
    line(worst == 0, "a 440 Hz sine 6 dB under the CEILING comes out sample for sample, \(d) samples late (largest difference \(worst))")
    let m2 = limiter(ceiling: -0.3)
    var imp = [Float](repeating: 0, count: 2048); imp[100] = 0.5
    let z = run(m2, imp)
    let at = z.firstIndex { $0 != 0 } ?? -1
    line(at == 100 + m2.latencySamples, "the reported latency (\(m2.latencySamples) samples) is the real delay (impulse at \(at - 100))")
}

// Loud material still comes out loud: the ceiling isn't bought by pulling everything down.
do {
    let y = run(limiter(ceiling: ceiling), sine(997, 0, 11))
    var p: Float = 0
    for i in (count / 2)..<count { p = max(p, abs(y[i])) }
    let db = 20 * log10(Double(p))
    line(db > ceiling - 0.3, String(format: "a 997 Hz sine 12 dB over sits at the ceiling: %.2f dBFS (over %.1f)", db, ceiling - 0.3))
}

// CPU
do {
    let m = limiter(ceiling: -1)
    let x = (0..<Int(rate) * 10).map { _ in noise() * 2 }
    _ = run(m, Array(x[0..<48_000]))
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(m, x)
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU limiting stereo noise 6 dB over with true-peak detection: %.2f %% of one core (< 2)", pct))
}

print(failures == 0 ? "BRICK TRUE PEAK: all lines pass" : "BRICK TRUE PEAK: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
