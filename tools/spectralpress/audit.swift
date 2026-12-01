// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// SPECTRAL PRESS audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
typealias P = SpectralPress
let rate = 48_000.0

func run(_ set: [String: Double], _ x: [(Float, Float)], dsp given: SpectralPressDSP? = nil, block: Int = 256) -> ([Float], [Float]) {
    let dsp = given ?? SpectralPressDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    var outL = [Float](repeating: 0, count: x.count), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < x.count {
        let n = min(block, x.count - at)
        for i in 0..<n { (l[i], r[i]) = x[at + i] }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { outL[at + i] = l[i]; outR[at + i] = r[i] }
        at += n
    }
    return (outL, outR)
}
func tone(_ hz: Double, _ db: Double, _ seconds: Double = 2) -> [Float] {
    let a = pow(10, db / 20)
    return (0..<Int(seconds * rate)).map { Float(a * sin(2 * Double.pi * hz * Double($0) / rate)) }
}
func stereo(_ x: [Float]) -> [(Float, Float)] { x.map { ($0, $0) } }
/// The level (dB, as a sine's peak) of `hz` in `y` from `from` s on, by correlation.
func level(_ y: [Float], _ hz: Double, from: Double = 1) -> Double {
    var c = 0.0, s = 0.0
    let a = Int(from * rate)
    for i in a..<y.count {
        let w = 2 * Double.pi * hz * Double(i) / rate
        c += Double(y[i]) * cos(w); s += Double(y[i]) * sin(w)
    }
    let n = Double(y.count - a)
    return 20 * log10(max(2 * (c * c + s * s).squareRoot() / n, 1e-12))
}
var seed: UInt64 = 0x5BEC
func white() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: seed >> 11) % 2_000_000) / 1_000_000 - 1
}
let lat = P.frameSize(sampleRate: rate)
let flat: [String: Double] = ["sp.tilt": 0, "sp.smooth": 0]

print("SPECTRAL PRESS audit (48 kHz)")
do {
    // 1. Nothing over the threshold: the input, `latency` samples late.
    let x = (0..<48_000).map { _ in 0.05 * white() }
    let (y, _) = run(["sp.threshold": 0, "sp.tilt": 0], stereo(x))
    var err: Float = 0
    for i in lat..<x.count { err = max(err, abs(y[i] - x[i - lat])) }
    line(err < 1e-4, String(format: "nothing over the threshold: the input %d samples late (the reported latency), within %.1e", lat, err))
}
do {
    // 2. Every frequency on its own: a loud low tone is pressed, a quiet high one is left alone.
    let lowT = tone(200, -6), highT = tone(3000, -30)
    let x = zip(lowT, highT).map { $0 + $1 }
    var s = flat; s["sp.threshold"] = -20; s["sp.ratio"] = 4; s["sp.range"] = 30
    let (y, _) = run(s, stereo(x))
    let lo = level(y, 200) + 6, hi = level(y, 3000) + 30
    line(abs(lo + 10.5) < 1.5 && abs(hi) < 0.3,
         String(format: "−6 dB at 200 Hz and −30 dB at 3 kHz, THRESHOLD −20, RATIO 4: the low tone moves %.2f dB (−10.5 ± 1.5), the high one %.2f dB (±0.3)", lo, hi))
}
do {
    // 3. The static curve: above the threshold, each dB over comes out 1/RATIO dB over.
    var s = flat; s["sp.threshold"] = -30; s["sp.ratio"] = 3; s["sp.range"] = 30
    var outs: [Double] = []
    for db in [-20.0, -12, -4] { outs.append(level(run(s, stereo(tone(1000, db))).0, 1000)) }
    let slope = (outs[2] - outs[0]) / 16
    line(abs(slope - 1.0 / 3) < 0.04, String(format: "RATIO 3 above the knee: %.3f dB out per dB in (0.333 ± 0.04)", slope))
    var r = s; r["sp.range"] = 6
    let capped = level(run(r, stereo(tone(1000, -4))).0, 1000) + 4
    line(abs(capped + 6) < 0.5, String(format: "RANGE 6: a tone 26 dB over moves %.2f dB (−6 ± 0.5)", capped))
}
do {
    // 4. TILT: −3 dB per octave lowers the threshold 3 dB an octave up.
    let s: [String: Double] = ["sp.smooth": 0, "sp.threshold": -20, "sp.tilt": -3, "sp.ratio": 20, "sp.range": 30]
    let at1k = level(run(s, stereo(tone(1000, -10))).0, 1000) + 10
    let at4k = level(run(s, stereo(tone(4000, -10))).0, 4000) + 10
    // Over by 10 at 1 kHz, 16 at 4 kHz: at ratio 20, moves of 9.5 and 15.2.
    line(abs(at1k + 9.5) < 1 && abs(at4k + 15.2) < 1, String(format: "TILT −3: at −10 dB a 1 kHz tone moves %.1f dB (−9.5), a 4 kHz one %.1f dB (−15.2), ±1", at1k, at4k))
}
do {
    // 5. UP lifts what is under the threshold, never what sits 40 dB under it.
    var s = flat; s["sp.mode"] = 1; s["sp.threshold"] = -20; s["sp.ratio"] = 2; s["sp.range"] = 30
    let lifted = level(run(s, stereo(tone(1000, -40))).0, 1000) + 40
    let floorT = level(run(s, stereo(tone(1000, -75))).0, 1000) + 75
    line(abs(lifted - 10) < 1 && abs(floorT) < 0.3, String(format: "UP, RATIO 2: a tone 20 dB under rises %.2f dB (10 ± 1); one 55 dB under moves %.2f dB (±0.3)", lifted, floorT))
}
do {
    // 6. FOCUS: only LOW … HIGH is pressed.
    var s = flat; s["sp.threshold"] = -30; s["sp.ratio"] = 4; s["sp.range"] = 30; s["sp.low"] = 500; s["sp.high"] = 5000
    let x = zip(tone(150, -6), tone(2000, -6)).map { $0 + $1 }
    let (y, _) = run(s, stereo(x))
    let out = level(y, 150) + 6, inside = level(y, 2000) + 6
    line(abs(out) < 0.3 && inside < -10, String(format: "FOCUS 500 Hz – 5 kHz: 150 Hz moves %.2f dB (±0.3), 2 kHz %.1f dB (pressed)", out, inside))
}
do {
    // 7. ATTACK and RELEASE: a 1 kHz tone steps up 20 dB; the press reaches 63 % of its depth in about ATTACK.
    var s = flat; s["sp.threshold"] = -30; s["sp.ratio"] = 10; s["sp.range"] = 30; s["sp.attack"] = 50; s["sp.release"] = 300
    let x = tone(1000, -40, 1) + tone(1000, -20, 1)
    let (y, _) = run(s, stereo(x))
    // Envelope per 2 ms after the step (latency taken off).
    func rms(_ a: Int, _ b: Int) -> Double { var e = 0.0; for i in a..<b { e += Double(y[i] * y[i]) }; return 10 * log10(max(e / Double(b - a), 1e-30)) }
    let step = 48_000 + lat
    let settled = rms(step + 24_000, step + 40_000)
    let start = rms(step + 96, step + 192)
    var reached = -1.0
    var i = step + 96
    while i + 96 < step + 24_000 {
        if rms(i, i + 96) <= start + 0.63 * (settled - start) { reached = Double(i + 48 - step) / rate * 1000; break }
        i += 48
    }
    line(reached > 20 && reached < 90, String(format: "ATTACK 50 ms: the press is 63 %% in after %.0f ms (20 to 90: the hop and the frame blur the start)", reached))
}
do {
    // 8. DELTA and the result sum to the input; MIX 0 is the input.
    var s = flat; s["sp.threshold"] = -40; s["sp.ratio"] = 6; s["sp.range"] = 24
    let x = stereo((0..<48_000).map { i in 0.3 * white() + Float(0.2 * sin(2 * Double.pi * 300 * Double(i) / rate)) })
    let (a, _) = run(s, x)
    var d = s; d["sp.delta"] = 1
    let (b, _) = run(d, x)
    var err = 0.0, e = 0.0
    for i in lat..<x.count { let v = Double(a[i] + b[i] - x[i - lat].0); err += v * v; e += Double(x[i - lat].0 * x[i - lat].0) }
    line(10 * log10(err / e) < -60, String(format: "the result plus DELTA give back the input: the difference sits %.1f dB under it (under −60)", 10 * log10(err / e)))
    var m = s; m["sp.mix"] = 0
    let (c, _) = run(m, x)
    var worst: Float = 0
    for i in lat..<x.count { worst = max(worst, abs(c[i] - x[i - lat].0)) }
    line(worst < 1e-4, String(format: "MIX 0: the input, within %.1e", worst))
}
do {
    // 9. L·R: a loud left doesn't press the quiet right; STEREO presses both.
    var s = flat; s["sp.threshold"] = -30; s["sp.ratio"] = 4; s["sp.range"] = 30; s["sp.stereo"] = 1
    let l = tone(1000, -6), r = tone(1000, -40)
    let x = zip(l, r).map { ($0, $1) }
    let (_, ry) = run(s, x)
    s["sp.stereo"] = 0
    let (_, rl) = run(s, x)
    let own = level(ry, 1000) + 40, linked = level(rl, 1000) + 40
    line(abs(own) < 0.3 && linked < -10, String(format: "L·R: the quiet right moves %.2f dB (±0.3); STEREO presses it with the left, %.1f dB", own, linked))
}
do {
    // 10. Silence, ends, CPU.
    let (s, _) = run([:], stereo([Float](repeating: 0, count: 24_000)))
    line(s.allSatisfy { $0 == 0 }, "silence in, silence out")
    var ok = true
    let x = stereo((0..<24_000).map { _ in 0.5 * white() })
    for p in 0..<P.params.count {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var e: [String: Double] = ["sp.mode": 1, "sp.range": 30]
            e[P.params[p].spec.id.rawValue] = end
            let (a, b) = run(e, x)
            if !(a + b).allSatisfy({ $0.isFinite && abs($0) < 40 }) { ok = false; print("    \(P.params[p].spec.id.rawValue) = \(end)") }
        }
    }
    line(ok, "every setting at both ends (UP, RANGE 30 too) stays finite and bounded")
    let dsp = SpectralPressDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
    let ten = stereo((0..<Int(10 * rate)).map { _ in 0.3 * white() })
    let set: [String: Double] = ["sp.stereo": 1, "sp.smooth": 60]
    _ = run(set, Array(ten[0..<48_000]), dsp: dsp)
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, ten, dsp: dsp)
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU, L·R (two detectors), SMOOTHING on: %.2f %% of one core (< 2)", pct))
}
print(failures == 0 ? "SPECTRAL PRESS: all lines pass" : "SPECTRAL PRESS: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
