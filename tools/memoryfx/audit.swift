// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MEMORY audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x3E30
typealias P = Memory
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

/// Runs MEMORY over `input` for `seconds` with `set` on top of the defaults; `during` may change
/// settings at a frame.
func run(_ set: [String: Double], seconds: Double, rate: Double = 48_000, block: Int = 256, dsp given: MemoryDSP? = nil,
         input: (Int) -> (Float, Float), during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let dsp = given ?? MemoryDSP()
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


/// Every module off.
let allOff: [String: Double] = ["mem.tapeOn": 0, "mem.wowOn": 0, "mem.flutterOn": 0]
/// The pitch of a sine over time (cents against `hz`), from zero crossings, one value per period.
func cents(_ x: [Float], _ hz: Double, from: Int, rate: Double = 48_000) -> [Double] {
    var crossings: [Double] = []
    for i in max(from, 1)..<x.count where x[i - 1] < 0 && x[i] >= 0 {
        crossings.append(Double(i - 1) + Double(-x[i - 1] / (x[i] - x[i - 1])))
    }
    var out: [Double] = []
    if crossings.count > 2 { for k in 1..<crossings.count { out.append(1200 * log2(rate / (crossings[k] - crossings[k - 1]) / hz)) } }
    return out
}

print("MEMORY")
do {
    var ok = true
    for rate in [44_100.0, 48_000, 96_000, 192_000] {
        let d = MemoryDSP(); d.prepare(sampleRate: rate, maximumFrames: 512)
        if d.latencySamples != Int((0.012 * rate).rounded()) { ok = false }
    }
    line(ok, "the delay is 12 ms at every rate and every setting (529 / 576 / 1152 / 2304 samples)")
    let input = noise()
    let out = run(allOff, seconds: 0.5, input: input)
    let err = delayedError(out, input, lag: 576, from: 600)
    line(err < 1e-6, String(format: "every module off: the input exactly, 12 ms late (worst error %.1e)", err))
    var every: [String: Double] = [:]
    for p in P.params where p.spec.unit == .toggle { every[p.spec.id.rawValue] = 1 }
    every["mem.mix"] = 0
    let dry = run(every, seconds: 0.5, input: input)
    let errDry = delayedError(dry, input, lag: 576, from: 600)
    line(errDry < 1e-6, String(format: "MIX 0 with every module on is the delayed input (worst error %.1e)", errDry))
}
// TAPE.
do {
    var set = allOff; set["mem.tapeOn"] = 1; set["mem.tone"] = 0; set["mem.drive"] = 24
    let (q, _) = run(set, seconds: 0.5, input: sine(500, 0.01))
    let small = db(level(q, 500, from: 8_000)) - db(0.01)
    line(abs(small) < 0.5, String(format: "TAPE matches small signals' level at DRIVE 24 dB (%.2f dB)", small))
    set["mem.drive"] = 18
    let (h, _) = run(set, seconds: 0.5, input: sine(500, 0.5))
    let third = db(level(h, 1500, from: 8_000)) - db(level(h, 500, from: 8_000))
    set["mem.drive"] = 0
    let (c, _) = run(set, seconds: 0.5, input: sine(500, 0.5))
    let clean = db(level(c, 1500, from: 8_000)) - db(level(c, 500, from: 8_000))
    line(third > -30 && third > clean + 15, String(format: "DRIVE 18 dB saturates a loud tone (3rd harmonic %.1f dB; at 0 dB %.1f)", third, clean))
    set["mem.drive"] = 6; set["mem.tone"] = 100
    let (t1, _) = run(set, seconds: 0.5, input: sine(8000, 0.05))
    set["mem.tone"] = 0
    let (t0, _) = run(set, seconds: 0.5, input: sine(8000, 0.05))
    let loss = db(level(t0, 8000, from: 8_000)) - db(level(t1, 8000, from: 8_000))
    line(loss > 8, String(format: "TONE 100 %% takes the highs away (8 kHz %.1f dB down)", loss))
}
// WOW, FLUTTER, DRIFT.
do {
    var set = allOff; set["mem.wowOn"] = 1; set["mem.wow"] = 100; set["mem.wowRate"] = 1
    let (w, _) = run(set, seconds: 6, input: sine(1000))
    let cw = cents(w, 1000, from: 4_000)
    let peak = cw.map { abs($0) }.max() ?? 0
    var swings = 0
    for k in 1..<cw.count where (cw[k - 1] < 0) != (cw[k] < 0) { swings += 1 }
    line(peak > 35 && peak < 75 && swings >= 8 && swings <= 16,
         String(format: "WOW 100 %% at 1 Hz sways the pitch ±%.0f cents (35–75), %d swings in 6 s (8–16)", peak, swings))
    set = allOff; set["mem.flutterOn"] = 1; set["mem.flutter"] = 100; set["mem.flutterRate"] = 11
    let (f, _) = run(set, seconds: 2, input: sine(1000))
    let fp = cents(f, 1000, from: 4_000).map { abs($0) }.max() ?? 0
    line(fp > 12 && fp < 24, String(format: "FLUTTER 100 %% at 11 Hz shimmers ±%.0f cents (12–24)", fp))
    set["mem.flutter"] = 1
    let (f1, _) = run(set, seconds: 2, input: sine(1000))
    let fp1 = cents(f1, 1000, from: 4_000).map { abs($0) }.max() ?? 0
    let (f0, _) = run(allOff, seconds: 2, input: sine(1000))
    let fp0 = cents(f0, 1000, from: 4_000).map { abs($0) }.max() ?? 0
    line(fp1 > fp0 + 0.05, String(format: "FLUTTER acts from 1 %% (±%.2f cents against %.2f off)", fp1, fp0))
    set = allOff; set["mem.driftOn"] = 1; set["mem.drift"] = 100
    let (d, _) = run(set, seconds: 8, input: sine(1000))
    let dp = cents(d, 1000, from: 4_000).map { abs($0) }.max() ?? 0
    line(dp > 8 && dp < 40, String(format: "DRIFT 100 %% lets the pitch wander (up to ±%.1f cents, 8–40)", dp))
}
// STEREO.
do {
    var set = allOff; set["mem.stereoOn"] = 1; set["mem.stereo"] = 100
    let (l, r) = run(set, seconds: 2, input: noise())
    let (l0, r0) = run(allOff, seconds: 2, input: noise())
    func sideOverMid(_ a: [Float], _ b: [Float]) -> Double {
        var m = 0.0, s = 0.0
        for i in 4_000..<a.count { m += Double((a[i] + b[i]) * (a[i] + b[i])); s += Double((a[i] - b[i]) * (a[i] - b[i])) }
        return 10 * log10(s / max(m, 1e-20))
    }
    let before = sideOverMid(l0, r0), after = sideOverMid(l, r)
    line(after < before - 9, String(format: "STEREO WEAR 100 %% folds the sides toward mono (side against mid %.1f → %.1f dB)", before, after))
    let (sl, sr) = run(set, seconds: 6, input: sine(800))
    var worst = 0.0
    for k in 0..<10 { let a = 24_000 + k * 24_000; worst = max(worst, abs(db(rms(sl, from: a, to: a + 12_000)) - db(rms(sr, from: a, to: a + 12_000)))) }
    line(worst > 0.3 && worst < 3.2, String(format: "and the balance wanders (up to %.1f dB between the sides, ≤ 3)", worst))
}
// DROPOUTS.
do {
    var set = allOff; set["mem.dropOn"] = 1; set["mem.dropRate"] = 100; set["mem.dropDepth"] = 100
    let (x, _) = run(set, seconds: 10, input: sine(300))
    var events = 0, inDrop = false
    let steady: Double = db(0.3 / 2.0.squareRoot())
    for k in 0..<(x.count / 480) {
        let level = db(rms(x, from: k * 480, to: k * 480 + 480))
        if level < steady - 20 { if !inDrop { events += 1; inDrop = true } } else if level > steady - 3 { inDrop = false }
    }
    line(events >= 8 && events <= 36, "DROPOUTS at RATE 100 % drop the level \(events) times in 10 s (about 20 expected, 8–36)")
    set["mem.dropRate"] = 0
    let (y, _) = run(set, seconds: 4, input: sine(300))
    var lowest = 0.0
    for k in 0..<(y.count / 4800 - 1) { let a = 2_400 + k * 4800; lowest = min(lowest, db(rms(y, from: a, to: a + 4800))) }
    line(lowest > steady - 0.2, String(format: "DROP RATE 0 %%: none (lowest 0.1 s %.1f dB)", lowest))
    var jump: Float = 0
    for i in 1..<x.count { jump = max(jump, abs(x[i] - x[i - 1])) }
    let own = Float(2 * Double.pi * 300 / 48_000 * 0.3)
    line(jump < own * 1.5, String(format: "a dropout fades in and out without a click (largest step %.4f, the tone's own %.4f)", jump, own))
    // DROP DEPTH 50 %: each dropout falls to half the level (−6 dB), no further.
    set["mem.dropRate"] = 100; set["mem.dropDepth"] = 50
    let (h, _) = run(set, seconds: 10, input: sine(300))
    var deepest = 0.0
    for k in 10..<(h.count / 480) { deepest = min(deepest, db(rms(h, from: k * 480, to: k * 480 + 480))) }   // (past the 12 ms delay)
    line(abs(deepest - (steady - 6.02)) < 1, String(format: "DROP DEPTH 50 %%: the dropouts fall to %.1f dB under the tone (6.0)", steady - deepest))
}
// DUST.
do {
    var set = allOff; set["mem.dustOn"] = 1; set["mem.crackle"] = 0; set["mem.hiss"] = 100
    let (h, _) = run(set, seconds: 2, input: { _ in (0, 0) })
    let hissLevel = db(rms(h, from: 4_000, to: h.count))
    line(abs(hissLevel + 30) < 3, String(format: "HISS 100 %% is a −30 dB floor (%.1f dB)", hissLevel))
    set["mem.hiss"] = 1
    let (h1, _) = run(set, seconds: 2, input: { _ in (0, 0) })
    let hiss1 = db(rms(h1, from: 4_000, to: h1.count))
    line(abs(hiss1 + 77.5) < 3, String(format: "HISS 1 %% is a −78 dB floor (%.1f dB)", hiss1))
    set["mem.hiss"] = 0; set["mem.crackle"] = 100
    let (c, _) = run(set, seconds: 4, input: { _ in (0, 0) })
    var clicks = 0, quiet = true
    for x in c { if abs(x) > 0.03 { if quiet { clicks += 1 }; quiet = false } else if abs(x) < 0.003 { quiet = true } }
    line(clicks >= 60 && clicks <= 240, "CRACKLE 100 % clicks \(clicks) times in 4 s (about 160 expected, 60–240)")
}
// RADIO.
do {
    var set = allOff; set["mem.radioOn"] = 1; set["mem.tune"] = 1200; set["mem.band"] = 50
    func at(_ hz: Double) -> Double { let (x, _) = run(set, seconds: 0.6, input: sine(hz, 0.05)); return db(level(x, hz, from: 12_000)) - db(0.05) }
    let mid = at(1200), low = at(100), high = at(9000)
    line(abs(mid) < 1.5 && low < mid - 20 && high < mid - 20,
         String(format: "RADIO keeps the band at TUNE at its level (1.2 kHz %.1f dB, ±1.5) and loses the ends (100 Hz %.0f, 9 kHz %.0f dB)", mid, low, high))
}
// Module switches fade.
do {
    var jump: Float = 0
    let (x, _) = run(["mem.tone": 70, "mem.drive": 12], seconds: 2, input: sine(200)) { at, v in
        let on: Double = (at / 12_000) % 2 == 0 ? 1 : 0
        for id in [P.tapeOn, P.radioOn, P.stereoOn, P.wowOn] { v[id] = on }
    }
    for i in 1..<x.count { jump = max(jump, abs(x[i] - x[i - 1])) }
    line(jump < 0.06, String(format: "a module switched on or off fades (largest step %.4f with four switching together)", jump))
}
// Extremes and CPU.
do {
    var ok = true
    var every: [String: Double] = [:]
    for p in P.params where p.spec.unit == .toggle { every[p.spec.id.rawValue] = 1 }
    for p in P.params.indices {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var set = every
            set[P.params[p].spec.id.rawValue] = end
            let (x, y) = run(set, seconds: 0.5, input: sine(220, 0.9))
            let bound: Float = P.params[p].spec.id.rawValue == "mem.output" && end > 0 ? 16 : 4
            if !(x + y).allSatisfy({ $0.isFinite && abs($0) < bound }) {
                ok = false
                print("        out of bounds: \(P.params[p].spec.id.rawValue) = \(end), peak \((x + y).map { abs($0) }.max() ?? 0)")
            }
        }
    }
    line(ok, "every setting at both ends, every module on, stays finite and under 4 (16 at OUTPUT +12 dB)")
    let dsp = MemoryDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    _ = run(every, seconds: 1, dsp: dsp, input: noise())
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(every, seconds: 10, dsp: dsp, input: noise())
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU with every module on: %.2f %% of one core (< 2)", pct))
}
print(failures == 0 ? "MEMORY: all lines pass" : "MEMORY: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
