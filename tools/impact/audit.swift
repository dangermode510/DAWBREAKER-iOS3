// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// IMPACT audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x1A9C
typealias P = Impact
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

/// Runs IMPACT over `input` for `seconds` with `set` on top of the defaults; `during` may change
/// settings at a frame.
func run(_ set: [String: Double], seconds: Double, rate: Double = 48_000, block: Int = 256, dsp given: ImpactDSP? = nil,
         input: (Int) -> (Float, Float), during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let dsp = given ?? ImpactDSP()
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


/// A drum-like hit every 0.5 s: `hz` with a 1 ms rise and an exponential fall of `fall` seconds.
func hits(_ hz: Double, amp: Float = 0.5, fall: Double = 0.12) -> (Int) -> (Float, Float) {
    { i in
        let t = Double(i % 24_000) / 48_000
        let env = min(1, t / 0.001) * exp(-t / fall)
        let x = amp * Float(env * sin(2 * Double.pi * hz * t)); return (x, x)
    }
}
/// Peak over the first 6 ms of the hit at `start` and RMS 60–200 ms after it.
func shape(_ x: [Float], start: Int) -> (head: Double, tail: Double) {
    var peak: Float = 0
    for i in start..<(start + 288) { peak = max(peak, abs(x[i])) }
    return (db(Double(peak)), db(rms(x, from: start + 2_880, to: start + 9_600)))
}
let still: [String: Double] = ["im.auto": 0]   // AUTO GAIN off where a control's own change is measured

print("IMPACT")
do {
    line(ImpactDSP().latencySamples == 0, "no latency")
    // The bands add back flat (the HIGH X all-pass on LOW): any tone comes out at its own level.
    var worst = 0.0, report = ""
    for (xl, xh) in [(150.0, 3_000.0), (60.0, 1_000.0), (1_000.0, 12_000.0)] {
        for hz in [30.0, 80.0, 150.0, 400.0, 1_000.0, 3_000.0, 7_000.0, 15_000.0] {
            // Against the input measured the same way (the window's own reading at 30 Hz).
            let (o, _) = run(["im.xlow": xl, "im.xhigh": xh, "im.auto": 0], seconds: 0.6, input: sine(hz))
            let (i, _) = run(["im.mix": 0], seconds: 0.6, input: sine(hz))
            let d = abs(db(level(o, hz, from: 9_600, n: 16_384)) - db(level(i, hz, from: 9_600, n: 16_384)))
            if d > worst { worst = d; if d > 0.1 { print(String(format: "    %.0f/%.0f Hz at %.0f Hz: %.3f dB", xl, xh, hz, d)) } }
        }
        report += String(format: " %.0f/%.0f Hz", xl, xh)
    }
    var settled = 0.0
    for hz in [30.0, 1_000] {
        let (o, _) = run(["im.xlow": 60, "im.xhigh": 1_000], seconds: 6, input: sine(hz))
        settled = max(settled, abs(db(level(o, hz, from: 5 * 48_000, n: 32_768)) - db(0.3)))
    }
    line(settled < 0.1, String(format: "AUTO GAIN (on) leaves a steady 30 Hz or 1 kHz tone where it was once settled (%.3f dB)", settled))
    line(worst < 0.1, String(format: "the three bands add back flat (worst %.3f dB, crossovers%@, 30 Hz–15 kHz)", worst, report))
    let set: [String: Double] = ["im.mix": 0, "im.lowAtk": 100, "im.midSus": -100, "im.highAtk": -60, "im.sat": 100, "im.drive": 24, "im.punch": 100]
    let n = noise(0.4)
    let out = run(set, seconds: 1, input: n)
    line(delayedError(out, n, lag: 0, from: 0) < 1e-6, String(format: "MIX 0 is the input exactly, every control turned (worst error %.1e)", delayedError(out, n, lag: 0, from: 0)))
}
// ATTACK and SUSTAIN on drum hits, per band.
do {
    let mid = hits(1_000)
    let (plain, _) = run(still, seconds: 2, input: mid)
    let p = shape(plain, start: 48_000)
    func turned(_ k: String, _ v: Double, _ input: (Int) -> (Float, Float) = hits(1_000)) -> (head: Double, tail: Double) {
        var s = still; s[k] = v
        let (o, _) = run(s, seconds: 2, input: input)
        return shape(o, start: 48_000)
    }
    let up = turned("im.midAtk", 100), down = turned("im.midAtk", -100)
    line(up.head > p.head + 4 && abs(up.tail - p.tail) < 2 && down.head < p.head - 4,
         String(format: "MID ATTACK lifts the hit (+100: %+.1f dB) or softens it (−100: %+.1f dB), tail kept (%+.1f)", up.head - p.head, down.head - p.head, up.tail - p.tail))
    let more = turned("im.midSus", 100), less = turned("im.midSus", -100)
    line(more.tail > p.tail + 4 && less.tail < p.tail - 4 && abs(more.head - p.head) < 2,
         String(format: "MID SUSTAIN lifts the ring (+100: %+.1f dB) or pulls it down (−100: %+.1f dB), hit kept (%+.1f)", more.tail - p.tail, less.tail - p.tail, more.head - p.head))
    // Each band only its own: LOW and HIGH controls leave a 1 kHz hit alone; LOW lifts a 60 Hz hit.
    let lowOnMid = turned("im.lowAtk", 100), highOnMid = turned("im.highSus", 100)
    line(abs(lowOnMid.head - p.head) < 0.5 && abs(highOnMid.tail - p.tail) < 0.5,
         String(format: "LOW and HIGH leave a 1 kHz hit alone (%+.2f, %+.2f dB)", lowOnMid.head - p.head, highOnMid.tail - p.tail))
    let (kick, _) = run(still, seconds: 2, input: hits(60, fall: 0.2))
    let k0 = shape(kick, start: 48_000), kUp = turned("im.lowAtk", 100, hits(60, fall: 0.2))
    // MID lifts the kick's click (its 1 ms rise reaches into the MID band), not its 60 Hz body:
    // 1.3 octaves under LOW X the MID band still holds −16 dB of it (the crossover's slope), so
    // +18 dB there may move the body by up to 1.5 dB, no more.
    var midSet = still; midSet["im.midAtk"] = 100
    let (kMidOut, _) = run(midSet, seconds: 2, input: hits(60, fall: 0.2))
    let body0 = db(level(kick, 60, from: 48_000, n: 1_440)), bodyMid = db(level(kMidOut, 60, from: 48_000, n: 1_440))
    line(kUp.head > k0.head + 3 && abs(bodyMid - body0) < 1.5,
         String(format: "LOW ATTACK lifts a 60 Hz kick (%+.1f dB); MID ATTACK leaves its 60 Hz body (%+.2f dB over 30 ms)", kUp.head - k0.head, bodyMid - body0))
    let hat = hits(9_000, fall: 0.05)
    let (h0o, _) = run(still, seconds: 2, input: hat)
    let h0 = shape(h0o, start: 48_000), hUp = turned("im.highAtk", 100, hat)
    line(hUp.head > h0.head + 4, String(format: "HIGH ATTACK lifts a 9 kHz hat (%+.1f dB)", hUp.head - h0.head))
    // PUNCH: weight on the LOW hit, less ring.
    let punched = turned("im.punch", 100, hits(60, fall: 0.2))
    line(punched.head > k0.head + 2 && punched.tail < k0.tail - 2,
         String(format: "PUNCH 100 %%: kick's hit %+.1f dB, its ring %+.1f dB", punched.head - k0.head, punched.tail - k0.tail))
    // A steady tone has no hit and no ring: every control at its ends leaves its level.
    var worst = 0.0
    for k in ["im.midAtk", "im.midSus", "im.lowAtk", "im.lowSus"] {
        for v in [-100.0, 100] {
            for hz in [80.0, 1_000] {
                var s = still; s[k] = v
                let (o, _) = run(s, seconds: 1, input: sine(hz))
                worst = max(worst, abs(db(level(o, hz, from: 24_000, n: 16_384)) - db(0.3)))
            }
        }
    }
    line(worst < 1, String(format: "steady 80 Hz and 1 kHz tones keep their level with ATTACK and SUSTAIN at ±100 (worst %.2f dB)", worst))
}
// SATURATE, AUTO GAIN, OUTPUT.
do {
    var s = still; s["im.xlow"] = 40; s["im.sat"] = 100; s["im.drive"] = 24
    let (dry, _) = run(still, seconds: 1, input: sine(200, 0.5)), (sat, _) = run(s, seconds: 1, input: sine(200, 0.5))
    let h3 = db(level(sat, 600, from: 24_000, n: 16_384)), h3d = db(level(dry, 600, from: 24_000, n: 16_384))
    let (quiet, _) = run(s, seconds: 1, input: sine(200, 0.003))
    let small = db(level(quiet, 200, from: 24_000, n: 16_384)) - db(0.003)
    line(h3 > h3d + 40 && abs(small) < 0.5,
         String(format: "SATURATE 100 %%, DRIVE 24 dB adds harmonics (3rd %.0f dB against %.0f) and keeps small signals' level (%+.2f dB)", h3, h3d, small))
    let mean = sat.reduce(0, +) / Float(sat.count)
    line(abs(mean) < 1e-3, String(format: "SATURATE adds no DC (%.1e)", mean))
    let loud: [String: Double] = ["im.lowAtk": 100, "im.midAtk": 100, "im.highAtk": 100, "im.lowSus": 100, "im.midSus": 100, "im.highSus": 100]
    var off = loud; off["im.auto"] = 0
    let drums: (Int) -> (Float, Float) = { i in let a = hits(60, fall: 0.2)(i), b = hits(1_500, amp: 0.3)(i + 12_000); return (a.0 + b.0, a.1 + b.1) }
    let (inL, _) = run(["im.mix": 0], seconds: 8, input: drums)
    let (on, _) = run(loud, seconds: 8, input: drums), (manual, _) = run(off, seconds: 8, input: drums)
    let ref = db(rms(inL, from: 6 * 48_000, to: 8 * 48_000))
    let dOn = db(rms(on, from: 6 * 48_000, to: 8 * 48_000)) - ref, dOff = db(rms(manual, from: 6 * 48_000, to: 8 * 48_000)) - ref
    line(abs(dOn) < 1 && abs(dOff) > 2, String(format: "AUTO GAIN brings every band lifted back to the input's level (%+.1f dB; off %+.1f dB)", dOn, dOff))
    var gain = still; gain["im.output"] = 6
    let (g, _) = run(gain, seconds: 0.5, input: sine(1_000))
    line(abs(db(level(g, 1_000, from: 9_600, n: 8_192)) - db(0.3) - 6) < 0.05, "OUTPUT +6 dB is +6 dB")
}
// Moves while playing, extremes, CPU.
do {
    let (o, _) = run(["im.lowAtk": 80, "im.midSus": 60], seconds: 4, input: noise(0.4)) { at, v in
        v[P.xLow] = 40 + Double(at % 48_000) / 48_000 * 900; v[P.xHigh] = 12_000 - Double(at % 48_000) / 48_000 * 10_000
    }
    let peak = o.map { abs($0) }.max() ?? 0
    line(o.allSatisfy { $0.isFinite } && peak < 4, String(format: "crossovers swept while playing stay bounded (peak %.2f)", peak))
    var ok = true
    for p in P.params.indices {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            let (x, y) = run([P.params[p].spec.id.rawValue: end], seconds: 0.3, input: noise(0.5))
            if !(x + y).allSatisfy({ $0.isFinite && abs($0) < 16 }) { ok = false; print("    \(P.params[p].spec.id.rawValue) = \(end)") }
        }
    }
    line(ok, "every setting at both ends stays finite and under 16 (OUTPUT +12 dB on loud noise)")
    let dsp = ImpactDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    let set: [String: Double] = ["im.lowAtk": 60, "im.midSus": -40, "im.highAtk": 30, "im.punch": 50, "im.sat": 40]
    _ = run(set, seconds: 1, dsp: dsp, input: noise())
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, seconds: 10, dsp: dsp, input: noise())
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU with every band shaping, PUNCH, SATURATE and AUTO GAIN: %.2f %% of one core (< 2)", pct))
}
print(failures == 0 ? "IMPACT: all lines pass" : "IMPACT: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
