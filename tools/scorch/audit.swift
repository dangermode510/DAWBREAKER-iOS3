// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// SCORCH audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x5C0C
typealias P = Scorch
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

/// Level of `hz` in `x[from..<from+n]` (Goertzel, Blackman-Harris window; a full-scale sine reads 1).
func level(_ x: [Float], _ hz: Double, from: Int, n: Int = 16_384, rate: Double = 48_000) -> Double {
    let c = 2 * cos(2 * Double.pi * hz / rate)
    var s1 = 0.0, s2 = 0.0, wsum = 0.0
    let m = min(n, x.count - from)
    guard m > 16 else { return 0 }
    for i in 0..<m {
        let t = 2 * Double.pi * Double(i) / Double(m - 1)
        let w = 0.35875 - 0.48829 * cos(t) + 0.14128 * cos(2 * t) - 0.01168 * cos(3 * t)
        wsum += w
        let s0 = Double(x[from + i]) * w + c * s1 - s2
        s2 = s1; s1 = s0
    }
    return sqrt(max(0, s1 * s1 + s2 * s2 - c * s1 * s2)) / wsum * 2
}
func peak(_ x: [Float], from: Int) -> Double { Double(x[from...].map { abs($0) }.max() ?? 0) }
func run(_ set: [String: Double], seconds: Double = 1, rate: Double = 48_000, block: Int = 256, dsp given: ScorchDSP? = nil,
         input: (Int) -> (Float, Float)) -> ([Float], [Float]) {
    let dsp = given ?? ScorchDSP()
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
        for i in 0..<n { (l[i], r[i]) = input(at + i) }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { outL[at + i] = l[i]; outR[at + i] = r[i] }
        at += n
    }
    return (outL, outR)
}
func sine(_ hz: Double, _ amp: Float, rate: Double = 48_000) -> (Int) -> (Float, Float) {
    { i in let x = amp * Float(sin(2 * Double.pi * hz * Double(i) / rate)); return (x, x) }
}
func noise(_ amp: Float = 0.2) -> (Int) -> (Float, Float) {
    { i in
        let a = sin(Double(i) * 12.9898) * 43_758.5453, b = sin(Double(i) * 78.233) * 12_345.678
        return (amp * Float(a - a.rounded(.down) - 0.5) * 2, amp * Float(b - b.rounded(.down) - 0.5) * 2)
    }
}
/// Every band on one TYPE and DRIVE.
func all(_ type: Int, _ drive: Double) -> [String: Double] {
    var s: [String: Double] = [:]
    for b in 1...4 { s["scorch.type\(b)"] = Double(type); s["scorch.drive\(b)"] = drive }
    return s
}
let settle = 24_000

// MIX 0: the input, sample for sample.
do {
    var s = all(2, 24); s["scorch.mix"] = 0
    let x = noise(0.5)
    let (y, _) = run(s, seconds: 0.5, input: x)
    var worst: Float = 0
    for i in P.latency..<y.count { worst = max(worst, abs(y[i] - x(i - P.latency).0)) }
    line(worst == 0, "MIX 0 at DRIVE 24 dB on CLIP: the input sample for sample, \(P.latency) samples late as reported (largest difference \(worst))")
}

// Quiet sound: the bands sum flat (only the straight part plays).
do {
    var worst = 0.0, at = 0.0
    for hz in [30.0, 80, 120, 250, 700, 1000, 2500, 6000, 9000, 16_000] {
        let (y, _) = run(all(0, 0), input: sine(hz, 0.001))
        let d = db(level(y, hz, from: settle) / 0.001)
        if abs(d) > abs(worst) { worst = d; at = hz }
    }
    line(abs(worst) <= 0.3, String(format: "−60 dBFS sines 30 Hz–16 kHz through the four bands at DRIVE 0: within %.2f dB (at %.0f Hz; ±0.3)", worst, at))
}

// The level kept: a −12 dBFS sine in the LOW MID band keeps its peak at every DRIVE and TYPE.
do {
    var worst = 0.0, label = ""
    for t in 0..<4 {
        for d in [0.0, 6, 12, 18, 24] {
            let (y, _) = run(all(t, d), input: sine(400, 0.25))
            let e = db(peak(y, from: settle) / 0.25)
            if abs(e) > abs(worst) { worst = e; label = "\(P.types[t]) \(Int(d)) dB" }
        }
    }
    // ±1.25: at full DRIVE CLIP makes a near-square wave, and the half-sample allpass (which
    // keeps the wet in step with the dry) spreads its sharp edges a little: measured +1.06 dB.
    line(abs(worst) <= 1.25, String(format: "a −12 dBFS 400 Hz sine keeps its peak at every TYPE and DRIVE: worst %.2f dB (%@; ±1.25)", worst, label))
    let (q, _) = run(all(0, 24), input: sine(400, 0.025))
    let lift = db(peak(q, from: settle) / 0.025)
    line(lift > 9, String(format: "a −32 dBFS sine at DRIVE 24 dB comes up %.1f dB (quiet parts rise: over 9)", lift))
}

// Each TYPE's harmonics on a 400 Hz sine at −12 dBFS, DRIVE 12 dB.
func harmonics(_ t: Int, _ drive: Double, hz: Double = 400) -> [Double] {
    let (y, _) = run(all(t, drive), seconds: 1, input: sine(hz, 0.25))
    let f = level(y, hz, from: settle)
    return (1...15).map { db(level(y, hz * Double($0), from: settle) / max(f, 1e-12)) }
}
do {
    let tape = harmonics(0, 12), tube = harmonics(1, 12), clip = harmonics(2, 18), fold = harmonics(3, 24)
    line(tape[2] > -40 && tape[1] < -70, String(format: "TAPE: odd harmonics only: 3rd %.1f dB, 2nd %.1f dB (3rd over −40, 2nd under −70)", tape[2], tape[1]))
    line(tube[1] > -30 && tube[2] > -50, String(format: "TUBE: the 2nd harmonic joins the odd ones: 2nd %.1f dB, 3rd %.1f dB (2nd over −30)", tube[1], tube[2]))
    let highClip = 10 * log10((6..<15).map { pow(10, clip[$0] / 10) }.reduce(0, +))
    // CLIP is clean up to its ceiling (DRIVE 12 dB just reaches it on −12 dBFS), so both at 18 dB.
    let highTape = 10 * log10((6..<15).map { pow(10, harmonics(0, 18)[$0] / 10) }.reduce(0, +))
    line(highClip > highTape + 6, String(format: "CLIP is brighter than TAPE at DRIVE 18 dB: 7th–15th harmonics %.1f dB against %.1f dB (over by 6)", highClip, highTape))
    let highFold = 10 * log10((6..<15).map { pow(10, fold[$0] / 10) }.reduce(0, +))
    let highTape24 = 10 * log10((6..<15).map { pow(10, harmonics(0, 24)[$0] / 10) }.reduce(0, +))
    line(highFold > highTape24 + 6, String(format: "FOLD at 24 dB folds into high overtones: 7th–15th %.1f dB against TAPE's %.1f dB (over by 6)", highFold, highTape24))
    var rising = true, prev = -200.0
    var steps: [String] = []
    for d in [0.0, 6, 12, 18, 24] {
        let h3 = harmonics(0, d)[2]
        steps.append(String(format: "%.0f", h3))
        if h3 <= prev { rising = false }
        prev = h3
    }
    line(rising, "TAPE's 3rd harmonic rises with DRIVE 0, 6, 12, 18, 24 dB: " + steps.joined(separator: ", ") + " dB")
}

// Aliasing: a 7 kHz sine in the HIGH band driven 18 dB, against the same curve without the
// anti-aliasing (worked out here on the tone alone).
for t in 0..<4 {
    var s = all(t, 0); s["scorch.drive4"] = 18; s["scorch.x3"] = 3000
    let (y, _) = run(s, input: sine(7000, 0.25))
    let g = pow(10, 18.0 / 20), m = P.makeUp(t, drive: g)
    let plain = (0..<48_000).map { Float(m * P.curve(t, g * 0.25 * sin(2 * Double.pi * 7000 * Double($0) / 48_000))) }
    // Every harmonic of 7 kHz up to the 20th that folds back under Nyquist off a harmonic's place.
    var aliases: [Double] = []
    for k in 2...20 {
        var f = Double(k) * 7000
        while f > 24_000 { f = abs(f - 48_000) }
        if Int(f) % 7000 != 0, f > 200, !aliases.contains(f) { aliases.append(f) }
    }
    func sum(_ x: [Float]) -> Double { 10 * log10(aliases.map { pow(level(x, $0, from: settle), 2) }.reduce(0, +) / pow(level(x, 7000, from: settle), 2)) }
    let ours = sum(y), them = sum(plain)
    line(ours < them - 6, String(format: "%@ aliasing of a 7 kHz sine driven 18 dB: %.1f dB under the tone against %.1f dB without anti-aliasing (6 dB less at least)",
                                 P.types[t], -ours, -them))
}

// SOLO, DC, meters.
do {
    var s = all(0, 6); s["scorch.solo2"] = 1
    // 30 Hz is two octaves under the 120 Hz split: 24 dB/oct leaves it about 48 dB down.
    let (lo, _) = run(s, input: sine(30, 0.25)), (mid, _) = run(s, input: sine(400, 0.25))
    let off = db(level(lo, 30, from: settle) / 0.25), on = db(level(mid, 400, from: settle) / 0.25)
    line(off < -40 && abs(on) < 1, String(format: "SOLO LOW MID: 30 Hz at %.1f dB (under −40), 400 Hz at %.1f dB (±1)", off, on))
    let (t, _) = run(all(1, 24), seconds: 3, input: sine(100, 0.5))
    let dc = t[96_000...].reduce(0.0) { $0 + Double($1) } / Double(t.count - 96_000)
    line(abs(db(abs(dc))) > 60 || dc == 0, String(format: "TUBE at 24 dB on a −6 dBFS 100 Hz sine: DC %.1f dB after 2 s (under −60)", db(abs(dc))))
    let dsp = ScorchDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    let meter = UnsafeMutablePointer<Float>.allocate(capacity: 8); defer { meter.deallocate() }
    _ = run(all(0, 0), dsp: dsp, input: sine(400, 0.25)); dsp.meter(meter); let low = meter[1]
    _ = run(all(0, 24), dsp: dsp, input: sine(400, 0.25)); dsp.meter(meter); let high = meter[1]
    line(high > low * 4 && high > 5, String(format: "the LOW MID meter shows the added harmonics: %.1f %% at 0 dB, %.1f %% at 24 dB", low, high))
}

// Every setting at both ends stays finite; CPU.
do {
    var ok = true
    for p in 0..<P.params.count {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var set = all(3, 24); set[P.params[p].spec.id.rawValue] = end
            let (x, y) = run(set, seconds: 0.3, input: noise(1))
            if !(x + y).allSatisfy({ $0.isFinite && abs($0) < 16 }) { ok = false; print("    \(P.params[p].spec.id.rawValue) = \(end)") }
        }
    }
    line(ok, "every setting at both ends, full-scale noise, stays finite and under 16")
    let dsp = ScorchDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    var set = all(1, 18); set["scorch.type3"] = 3; set["scorch.mix"] = 70
    // The input is made first, so only SCORCH's own work is timed.
    let src = noise(0.5), made = (0..<480_000).map { src($0) }
    _ = run(set, seconds: 1, dsp: dsp, input: { made[$0] })
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, seconds: 10, dsp: dsp, input: { made[$0] })
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU, four bands driven, stereo: %.2f %% of one core (< 2)", pct))
}
print(failures == 0 ? "SCORCH: all lines pass" : "SCORCH: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
