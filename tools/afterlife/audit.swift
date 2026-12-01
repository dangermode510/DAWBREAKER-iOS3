// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// AFTERLIFE audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0xAF7E
typealias P = Afterlife
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

/// Level of `hz` in `x[from..<from+n]` (Goertzel, Hann window; a full-scale sine reads 1).
func level(_ x: [Float], _ hz: Double, from: Int, n: Int = 8192, rate: Double = 48_000) -> Double {
    let c = 2 * cos(2 * Double.pi * hz / rate)
    var s1 = 0.0, s2 = 0.0
    let m = min(n, x.count - from)
    guard m > 16 else { return 0 }
    for i in 0..<m {
        let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(m - 1))
        let s0 = Double(x[from + i]) * w + c * s1 - s2
        s2 = s1; s1 = s0
    }
    return sqrt(max(0, s1 * s1 + s2 * s2 - c * s1 * s2)) / Double(m) * 4
}
func rms(_ x: [Float], from: Int, to: Int) -> Double {
    let a = max(0, from), b = min(x.count, to)
    guard b > a else { return 0 }
    var s = 0.0
    for i in a..<b { s += Double(x[i]) * Double(x[i]) }
    return sqrt(s / Double(b - a))
}

/// Runs AFTERLIFE over `input` for `seconds` with `set` on top of the defaults; `during` may change
/// settings at a frame.
func run(_ set: [String: Double], seconds: Double, rate: Double = 48_000, block: Int = 256, dsp given: AfterlifeDSP? = nil,
         input: (Int) -> (Float, Float), during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let dsp = given ?? AfterlifeDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    let total = Int(seconds * rate)
    var outL = [Float](repeating: 0, count: total), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < total {
        let n = min(block, total - at)
        during?(at, &values)
        for i in 0..<n { (l[i], r[i]) = input(at + i) }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { outL[at + i] = l[i]; outR[at + i] = r[i] }
        at += n
    }
    return (outL, outR)
}
func sine(_ hz: Double, _ amp: Float = 0.3, rate: Double = 48_000) -> (Int) -> (Float, Float) {
    { i in let x = amp * Float(sin(2 * Double.pi * hz * Double(i) / rate)); return (x, x) }
}
/// Deterministic noise, different on the two sides.
func noise(_ amp: Float = 0.2) -> (Int) -> (Float, Float) {
    { i in
        let a = sin(Double(i) * 12.9898) * 43_758.5453, b = sin(Double(i) * 78.233) * 12_345.678
        return (amp * Float(a - a.rounded(.down) - 0.5) * 2, amp * Float(b - b.rounded(.down) - 0.5) * 2)
    }
}
/// The largest difference between the output and the input delayed by `lag`, from `from` on.
func delayedError(_ out: ([Float], [Float]), _ input: (Int) -> (Float, Float), lag: Int, from: Int) -> Float {
    var worst: Float = 0
    for i in from..<out.0.count {
        let (a, b) = input(i - lag)
        worst = max(worst, abs(out.0[i] - a), abs(out.1[i] - b))
    }
    return worst
}



let impulse: (Int) -> (Float, Float) = { i in i == 0 ? (0.5, 0.5) : (0, 0) }
/// RT60 from the Schroeder backward integral of `x` from `from` on: the slope between −5 and −25 dB, ×3.
func rt60(_ x: [Float], from: Int, rate: Double = 48_000) -> Double {
    var total = 0.0
    var curve = [Double](repeating: 0, count: x.count - from)
    for i in stride(from: x.count - 1, through: from, by: -1) { total += Double(x[i]) * Double(x[i]); curve[i - from] = total }
    let top = curve[0]
    var t5 = -1, t25 = -1
    for i in 0..<curve.count {
        let d = 10 * log10(max(curve[i] / top, 1e-30))
        if t5 < 0 && d <= -5 { t5 = i }
        if t25 < 0 && d <= -25 { t25 = i; break }
    }
    guard t5 >= 0, t25 > t5 else { return 0 }
    return Double(t25 - t5) / rate * 3
}
func correlation(_ a: [Float], _ b: [Float], from: Int, to: Int) -> Double {
    var ab = 0.0, aa = 0.0, bb = 0.0
    for i in from..<min(to, a.count) { ab += Double(a[i] * b[i]); aa += Double(a[i] * a[i]); bb += Double(b[i] * b[i]) }
    return ab / sqrt(aa * bb + 1e-30)
}
let wet: [String: Double] = ["al.mix": 100, "al.predelay": 0]

print("AFTERLIFE")
do {
    line(AfterlifeDSP().latencySamples == 0, "no latency (PRE-DELAY is part of the sound)")
    let input = noise()
    let out = run(["al.mix": 0, "al.shimmer": 100, "al.freeze": 1, "al.reverse": 100], seconds: 0.5, input: input)
    let err = delayedError(out, input, lag: 0, from: 0)
    line(err < 1e-6, String(format: "MIX 0 is the input exactly, every control turned (worst error %.1e)", err))
}
// DECAY, PRE-DELAY, SIZE, DIFFUSION.
do {
    var report = "", ok = true
    for d in [1.0, 4.0, 12.0] {
        var set = wet; set["al.decay"] = d; set["al.lowcut"] = 20; set["al.highcut"] = 20_000; set["al.mod"] = 0
        let (l, _) = run(set, seconds: d * 1.5 + 0.5, input: impulse)
        let t = rt60(l, from: 2_400)
        report += String(format: " %.0f s → %.2f s;", d, t)
        if abs(t / d - 1) > 0.25 { ok = false }
    }
    line(ok, "DECAY is the time to fall 60 dB (within 25 %):" + report)
    // PRE-DELAY moves the whole reverb later by exactly its time.
    func onset(_ pre: Double) -> Int {
        var set = wet; set["al.predelay"] = pre; set["al.mod"] = 0   // (MODULATION would move the arrival)
        let (p, _) = run(set, seconds: 0.5, input: impulse)
        return p.firstIndex { abs($0) > 1e-5 } ?? 0
    }
    let o0 = onset(0), o100 = onset(100), o250 = onset(250)
    line(abs(o100 - o0 - 4_800) <= 2 && abs(o250 - o0 - 12_000) <= 2,
         "PRE-DELAY moves the reverb by its time: 100 ms → \(o100 - o0) samples (4800), 250 ms → \(o250 - o0) (12000)")
    var small = wet; small["al.size"] = 0
    var big = wet; big["al.size"] = 100
    let (s0, _) = run(small, seconds: 0.4, input: impulse), (s1, _) = run(big, seconds: 0.4, input: impulse)
    func mean(_ x: [Float]) -> Double { var e = 0.0, t = 0.0; for i in 0..<x.count { let w = Double(x[i] * x[i]); e += w; t += w * Double(i) }; return t / max(e, 1e-30) / 48 }
    line(mean(s1) > mean(s0) * 1.5, String(format: "SIZE 100 %% spreads the sound later (energy centre %.0f ms against %.0f at 0 %%)", mean(s1), mean(s0)))
    func crest(_ x: [Float]) -> Double {
        var peak: Float = 0, e = 0.0
        for i in 2_400..<9_600 { peak = max(peak, abs(x[i])); e += Double(x[i] * x[i]) }
        return Double(peak) / sqrt(e / 7_200)
    }
    var d0 = wet; d0["al.diffusion"] = 0
    var d1 = wet; d1["al.diffusion"] = 100
    let (x0, _) = run(d0, seconds: 0.3, input: impulse), (x1, _) = run(d1, seconds: 0.3, input: impulse)
    line(crest(x1) < crest(x0) * 0.8, String(format: "DIFFUSION 100 %% smooths the early sound (crest factor %.1f against %.1f at 0 %%)", crest(x1), crest(x0)))
}
// SHIMMER, FREEZE, REVERSE.
do {
    let tone: (Int) -> (Float, Float) = { i in i < 24_000 ? sine(440, 0.2)(i) : (0, 0) }
    var plain = wet; plain["al.decay"] = 6
    // SHIMMER at half: each pass climbs while the rest rings on (at 100 % every pass climbs and the
    // sound leaves through HIGH CUT within a few passes, as it should). Measured just after the tone.
    var up = plain; up["al.shimmer"] = 50; up["al.shimmerPitch"] = 4
    let (a, _) = run(plain, seconds: 3, input: tone), (b, _) = run(up, seconds: 3, input: tone)
    let without = db(level(a, 880, from: 28_800, n: 16_384)), with = db(level(b, 880, from: 28_800, n: 16_384))
    let two = db(level(b, 1760, from: 28_800, n: 16_384)), twoWithout = db(level(a, 1760, from: 28_800, n: 16_384))
    line(with > without + 15 && two > twoWithout + 10,
         String(format: "SHIMMER +12 climbs: the octave %.0f dB over plain (%.0f), two octaves %.0f (%.0f)", with, without, two, twoWithout))
    var down = plain; down["al.shimmer"] = 50; down["al.shimmerPitch"] = 0
    let (c, _) = run(down, seconds: 3, input: tone)
    let low = db(level(c, 220, from: 28_800, n: 16_384)), lowWithout = db(level(a, 220, from: 28_800, n: 16_384))
    line(low > lowWithout + 15, String(format: "SHIMMER −12 falls: an octave down %.0f dB over plain (%.0f)", low, lowWithout))
    var frz = plain; frz["al.decay"] = 1
    let (f, _) = run(frz, seconds: 8, input: tone) { at, v in v[P.freeze] = at >= 20_000 && at < 6 * 48_000 ? 1 : 0 }
    let early = db(rms(f, from: 48_000, to: 96_000)), late = db(rms(f, from: 5 * 48_000, to: 6 * 48_000)), after = db(rms(f, from: 7 * 48_000, to: 8 * 48_000))
    line(abs(late - early) < 3 && after < late - 30,
         String(format: "FREEZE holds the reverb (1–2 s %.1f dB, 5–6 s %.1f dB) and lets it go on release (then %.0f dB)", early, late, after))
    var rev = wet; rev["al.reverse"] = 100; rev["al.reverseLen"] = 500; rev["al.decay"] = 1.5
    let (r, _) = run(rev, seconds: 1.5, input: impulse)
    // A piece played backwards: its energy grows toward the piece's end.
    var rising = 0, total = 0
    for k in 0..<8 {
        let a = 24_000 + k * 3_000
        let e1 = rms(r, from: a, to: a + 1_500), e2 = rms(r, from: a + 1_500, to: a + 3_000)
        total += 1; if e2 > e1 { rising += 1 }
    }
    let (n, _) = run(wet.merging(["al.decay": 1.5]) { $1 }, seconds: 1.5, input: impulse)
    var fallingPlain = 0
    for k in 0..<8 { let a = 2_400 + k * 3_000; if rms(n, from: a + 1_500, to: a + 3_000) < rms(n, from: a, to: a + 1_500) { fallingPlain += 1 } }
    line(rising >= 3 && fallingPlain >= 7, "REVERSE 100 %: the tail swells in pieces (\(rising) of \(total) windows rising; plain: \(fallingPlain) of 8 falling)")
}
// Tone, shape, width.
do {
    var bright = wet; bright["al.highcut"] = 20_000; bright["al.decay"] = 3
    var dark = bright; dark["al.highcut"] = 1_000
    let (b, _) = run(bright, seconds: 2, input: impulse), (d, _) = run(dark, seconds: 2, input: impulse)
    let hiB = db(level(b, 6_000, from: 24_000, n: 16_384)), hiD = db(level(d, 6_000, from: 24_000, n: 16_384))
    line(hiD < hiB - 12, String(format: "HIGH CUT 1 kHz darkens the tail (6 kHz %.0f against %.0f dB)", hiD, hiB))
    let burst: (Int) -> (Float, Float) = { i in i < 24_000 ? noise(0.2)(i) : (0, 0) }
    var nat = wet; nat["al.decay"] = 4
    var gated = nat; gated["al.shape"] = 1; gated["al.shapeTime"] = 200
    let (g0, _) = run(nat, seconds: 2, input: burst), (g1, _) = run(gated, seconds: 2, input: burst)
    let tailNat = db(rms(g0, from: 48_000, to: 60_000)), tailGate = db(rms(g1, from: 48_000, to: 60_000))
    line(tailGate < tailNat - 30, String(format: "GATED closes after the input stops (0.5 s later %.0f dB against NATURAL %.0f)", tailGate, tailNat))
    var duck = nat; duck["al.shape"] = 3
    let (k1, _) = run(duck, seconds: 2, input: burst)
    let during0 = db(rms(g0, from: 12_000, to: 24_000)), during1 = db(rms(k1, from: 12_000, to: 24_000))
    let after0 = db(rms(g0, from: 60_000, to: 72_000)), after1 = db(rms(k1, from: 60_000, to: 72_000))
    line(during1 < during0 - 6 && abs(after1 - after0) < 3,
         String(format: "DUCKED steps back while the input plays (%.0f against %.0f dB) and returns after (%.0f against %.0f)", during1, during0, after1, after0))
    var swell = nat; swell["al.shape"] = 2; swell["al.shapeTime"] = 800
    let (w1, _) = run(swell, seconds: 2, input: burst)
    let start0 = db(rms(g0, from: 1_000, to: 6_000)), start1 = db(rms(w1, from: 1_000, to: 6_000))
    line(start1 < start0 - 10, String(format: "SWELL brings the wet up slowly (first 0.1 s %.0f against %.0f dB)", start1, start0))
    var mono = wet; mono["al.width"] = 0
    let (m0, m1) = run(mono, seconds: 1, input: impulse)
    let (s0, s1) = run(wet, seconds: 1, input: impulse)
    let cm = correlation(m0, m1, from: 2_400, to: 30_000), cs = correlation(s0, s1, from: 2_400, to: 30_000)
    line(cm > 0.999 && cs < 0.5, String(format: "WIDTH 0 %% is mono (correlation %.3f); 100 %% is wide (%.2f)", cm, cs))
}
// Stability, extremes, CPU.
do {
    var wild = wet; wild["al.decay"] = 60; wild["al.shimmer"] = 100; wild["al.mod"] = 100; wild["al.diffusion"] = 100; wild["al.size"] = 100
    let (x, y) = run(wild, seconds: 20, input: noise(0.5))
    let peak = (x + y).map { abs($0) }.max() ?? 0
    line((x + y).allSatisfy { $0.isFinite } && peak < 4, String(format: "DECAY 60 s, SHIMMER 100 %%, loud noise for 20 s stays bounded (peak %.2f)", peak))
    var frozen = wet; frozen["al.freeze"] = 1
    let (fz, _) = run(frozen, seconds: 30, input: { i in i < 4_800 ? noise(0.5)(i) : (0, 0) }) { at, v in v[P.freeze] = at >= 2_400 ? 1 : 0 }
    let fa = db(rms(fz, from: 48_000, to: 96_000)), fb = db(rms(fz, from: 28 * 48_000, to: 29 * 48_000))
    line(abs(fa - fb) < 3 && fz.allSatisfy { $0.isFinite }, String(format: "FREEZE holds for 30 s without growing or fading (%.1f → %.1f dB)", fa, fb))
    var ok = true
    for p in P.params.indices {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var set = ["al.shimmer": 50.0, "al.reverse": 50]
            set[P.params[p].spec.id.rawValue] = end
            let (a, b) = run(set, seconds: 1, input: sine(220, 0.9))
            let bound: Float = P.params[p].spec.id.rawValue == "al.output" && end > 0 ? 16 : 4
            if !(a + b).allSatisfy({ $0.isFinite && abs($0) < bound }) {
                ok = false
                print("        out of bounds: \(P.params[p].spec.id.rawValue) = \(end), peak \((a + b).map { abs($0) }.max() ?? 0)")
            }
        }
    }
    line(ok, "every setting at both ends stays finite and under 4 (16 at OUTPUT +12 dB)")
    let set: [String: Double] = ["al.shimmer": 60, "al.reverse": 50, "al.shape": 3, "al.mod": 60, "al.size": 100]
    let dsp = AfterlifeDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    _ = run(set, seconds: 1, dsp: dsp, input: noise())
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, seconds: 10, dsp: dsp, input: noise())
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU with SHIMMER, REVERSE, DUCKED and MODULATION working: %.2f %% of one core (< 2)", pct))
}
print(failures == 0 ? "AFTERLIFE: all lines pass" : "AFTERLIFE: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
