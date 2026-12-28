// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// RESONANCE audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x2E50
typealias P = Resonance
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
func run(_ set: [String: Double], seconds: Double, rate: Double = 48_000, block: Int = 256, dsp given: ResonanceDSP? = nil,
         input: (Int) -> (Float, Float), during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let dsp = given ?? ResonanceDSP()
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
func noise(_ amp: Float = 0.2) -> (Int) -> (Float, Float) {
    { i in
        let a = sin(Double(i) * 12.9898) * 43_758.5453, b = sin(Double(i) * 78.233) * 12_345.678
        return (amp * Float(a - a.rounded(.down) - 0.5) * 2, amp * Float(b - b.rounded(.down) - 0.5) * 2)
    }
}
let impulse: (Int) -> (Float, Float) = { i in i == 0 ? (0.8, 0.8) : (0, 0) }
let wet: [String: Double] = ["rs.mix": 100]
func pitchList(_ set: [String: Double]) -> [Double] {
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    return Resonance.pitches { values[$0] }
}
/// The strongest of `candidates` (Hz) in `x` from `from`.
func strongest(_ x: [Float], _ candidates: [Double], from: Int) -> Double {
    candidates.max { level(x, $0, from: from, n: 16_384) < level(x, $1, from: from, n: 16_384) } ?? 0
}

print("RESONANCE")
do {
    line(ResonanceDSP().latencySamples == 0, "no latency")
    let n = noise(0.4)
    let (l, r) = run(["rs.mix": 0, "rs.decay": 20, "rs.voices": 16, "rs.amount": 12], seconds: 1, input: n)
    var worst: Float = 0
    for i in 0..<l.count { let (a, b) = n(i); worst = max(worst, abs(l[i] - a), abs(r[i] - b)) }
    line(worst < 1e-6, String(format: "MIX 0 is the input exactly (worst %.1e)", worst))
}
// Tuning.
do {
    let major = pitchList(["rs.mode": 0, "rs.root": 0, "rs.octave": 2, "rs.scale": 0, "rs.voices": 8])
    line(major == [48, 50, 52, 53, 55, 57, 59, 60], "SCALE C major, OCTAVE 3, 8 voices: C3 D3 E3 F3 G3 A3 B3 C4 (\(major.map { Int($0) }))")
    let chord = pitchList(["rs.mode": 1, "rs.root": 9, "rs.octave": 1, "rs.chord": 1, "rs.voices": 6])
    line(chord == [45, 48, 52, 57, 60, 64], "CHORD A minor, OCTAVE 2, 6 voices: A2 C3 E3 A3 C4 E4 (\(chord.map { Int($0) }))")
    let harm = pitchList(["rs.mode": 2, "rs.root": 0, "rs.octave": 2, "rs.voices": 4])
    let expected = [48.0, 60, 48 + 12 * log2(3.0), 72]
    line(zip(harm, expected).allSatisfy { abs($0 - $1) < 1e-9 }, "HARMONIC: 1, 2, 3, 4 times the root (\(harm.map { String(format: "%.2f", $0) }))")
    let stretched = pitchList(["rs.mode": 3, "rs.octave": 2, "rs.voices": 8, "rs.stretch": 100])
    let plain = pitchList(["rs.mode": 2, "rs.octave": 2, "rs.voices": 8])
    let cents = (stretched[7] - plain[7]) * 100
    line(cents > 30 && stretched[0] - plain[0] < 0.1, String(format: "INHARMONIC, STRETCH 100 %%: the 8th overtone %.0f cents sharp of harmonic, the root nearly in place", cents))
    // The bank rings at its notes: an impulse in, the C major notes out, nothing between.
    var set = wet; set["rs.scale"] = 0; set["rs.decay"] = 3; set["rs.voices"] = 3; set["rs.damp"] = 0; set["rs.width"] = 0
    let (x, _) = run(set, seconds: 1, input: impulse)
    let notes = [48.0, 50, 52].map(Resonance.hz), between = [49.0, 51].map(Resonance.hz)
    let on = notes.map { db(level(x, $0, from: 2_400, n: 32_768)) }, off = between.map { db(level(x, $0, from: 2_400, n: 32_768)) }
    line(on.min()! > off.max()! + 12, String(format: "an impulse rings at C3 D3 E3 (%.0f %.0f %.0f dB), not between (%.0f %.0f)", on[0], on[1], on[2], off[0], off[1]))
    // Resonators tuned within a cent: the strongest of a fine sweep around each is the note.
    var tuneOK = true
    for f in notes {
        let fine = (-10...10).map { f * pow(2, Double($0) / 1200) }
        if abs(1200 * log2(strongest(x, fine, from: 2_400) / f)) > 1.01 { tuneOK = false }
    }
    line(tuneOK, "each resonator's ring is on its note within a cent")
}
// DECAY, DAMPING.
do {
    func t60(_ set: [String: Double], hz: Double) -> Double {
        let (x, _) = run(set, seconds: 6, input: impulse)
        let a = db(rms(x, from: 4_800, to: 9_600)), b = db(rms(x, from: 4_800 + 48_000, to: 9_600 + 48_000))
        return 60 / max(a - b, 1e-6)
    }
    var report = "", ok = true
    for d in [0.5, 2.0, 5.0] {
        var s = wet; s["rs.voices"] = 1; s["rs.decay"] = d; s["rs.damp"] = 0
        let t = t60(s, hz: 130.8)
        report += String(format: " %.1f s → %.2f s;", d, t)
        if abs(t / d - 1) > 0.15 { ok = false }
    }
    line(ok, "DECAY is the 60 dB time (within 15 %):" + report)
    var hi = wet; hi["rs.mode"] = 2; hi["rs.voices"] = 8; hi["rs.decay"] = 4; hi["rs.damp"] = 100
    var flat = hi; flat["rs.damp"] = 0
    let (dx, _) = run(hi, seconds: 2, input: impulse), (fx, _) = run(flat, seconds: 2, input: impulse)
    let top = Resonance.hz(48 + 36)
    let damped = db(level(dx, top, from: 48_000, n: 16_384)) - db(level(dx, top, from: 2_400, n: 16_384))
    let free = db(level(fx, top, from: 48_000, n: 16_384)) - db(level(fx, top, from: 2_400, n: 16_384))
    line(damped < free - 20, String(format: "DAMPING 100 %%: the 8th overtone falls %.0f dB in a second (%.0f undamped)", damped, free))
}
// EXCITE, level, WIDTH.
do {
    var worst = 0.0, report = ""
    for (d, v) in [(0.3, 4.0), (2.0, 8.0), (10.0, 16.0)] {
        var s = wet; s["rs.decay"] = d; s["rs.voices"] = v
        let (x, y) = run(s, seconds: 3, input: noise(0.3))
        let (i, _) = run(["rs.mix": 0], seconds: 3, input: noise(0.3))
        let diff = db(rms(x + y, from: 96_000, to: 144_000)) - db(rms(i, from: 96_000, to: 144_000))
        worst = max(worst, abs(diff)); report += String(format: " %.1f s/%.0f voices %+.1f dB;", d, v, diff)
    }
    line(worst < 4, "noise through the bank keeps about its level at any DECAY and VOICES (within 4 dB):" + report)
    var amt = wet; amt["rs.amount"] = -12
    let (a0, _) = run(wet, seconds: 1, input: noise()), (a1, _) = run(amt, seconds: 1, input: noise())
    let d = db(rms(a1, from: 24_000, to: 48_000)) - db(rms(a0, from: 24_000, to: 48_000))
    line(abs(d + 12) < 0.2, String(format: "AMOUNT −12 dB is %.2f dB", d))
    var dark = wet; dark["rs.mode"] = 2; dark["rs.voices"] = 16; dark["rs.tone"] = 0
    var bright = dark; bright["rs.tone"] = 100
    let (dk, _) = run(dark, seconds: 1, input: noise()), (br, _) = run(bright, seconds: 1, input: noise())
    let topHz = Resonance.hz(48 + 12 * log2(14)), lowHz = Resonance.hz(48)
    let tilt = (db(level(br, topHz, from: 9_600)) - db(level(br, lowHz, from: 9_600))) - (db(level(dk, topHz, from: 9_600)) - db(level(dk, lowHz, from: 9_600)))
    line(tilt > 12, String(format: "TONE: bright against dark lifts the 14th overtone over the root by %.0f dB", tilt))
    // TRANSIENTS 100 %: a steady tone barely excites the bank, a hit still does.
    var tr = wet; tr["rs.transient"] = 100
    let steady = sine(262, 0.3)
    let (s0, _) = run(wet, seconds: 2, input: steady), (s1, _) = run(tr, seconds: 2, input: steady)
    let quiet = db(rms(s1, from: 48_000, to: 96_000)) - db(rms(s0, from: 48_000, to: 96_000))
    let (h1, _) = run(tr, seconds: 0.5, input: { i in (0..<480).contains(i % 24_000) ? (0.6, 0.6) : (0, 0) })
    line(quiet < -15 && db(rms(h1, from: 480, to: 4_800)) > -40,
         String(format: "TRANSIENTS 100 %%: a steady tone excites the bank %.0f dB less; a hit still rings (%.0f dB)", quiet, db(rms(h1, from: 480, to: 4_800))))
    var mono = wet; mono["rs.width"] = 0
    var wide = wet; wide["rs.width"] = 100
    func corr(_ x: ([Float], [Float])) -> Double {
        var xy = 0.0, xx = 0.0, yy = 0.0
        for i in 9_600..<x.0.count { xy += Double(x.0[i] * x.1[i]); xx += Double(x.0[i] * x.0[i]); yy += Double(x.1[i] * x.1[i]) }
        return xy / max((xx * yy).squareRoot(), 1e-30)
    }
    let cm = corr(run(mono, seconds: 1, input: noise())), cw = corr(run(wide, seconds: 1, input: noise()))
    line(cm > 0.9999 && cw < 0.7, String(format: "WIDTH 0 %% is mono (%.4f), 100 %% spreads the notes apart (%.2f)", cm, cw))
}
// Extremes, CPU.
do {
    var ok = true
    for p in P.params.indices {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var set: [String: Double] = ["rs.voices": 16, "rs.decay": 20]
            set[P.params[p].spec.id.rawValue] = end
            let (x, y) = run(set, seconds: 0.5, input: noise(0.5))
            if !(x + y).allSatisfy({ $0.isFinite && abs($0) < 16 }) { ok = false; print("    \(P.params[p].spec.id.rawValue) = \(end)") }
        }
    }
    line(ok, "every setting at both ends, 16 voices, 20 s decay, stays finite and under 16")
    let dsp = ResonanceDSP(); dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    let set: [String: Double] = ["rs.voices": 16, "rs.decay": 6, "rs.transient": 50, "rs.mix": 60]
    _ = run(set, seconds: 1, dsp: dsp, input: noise())
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, seconds: 10, dsp: dsp, input: noise())
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU with 16 resonators and TRANSIENTS: %.2f %% of one core (< 2)", pct))
}
// Voice-count transitions: a disabled resonator must never freeze an old tail
// or a meter. Exercise both SIMD banks across callback sizes and sample rates.
do {
    for rate in [44_100.0, 48_000.0, 96_000.0] {
        for block in [16, 256] {
            for (before, after) in [(16, 8), (9, 8), (8, 4), (16, 12)] {
                let dsp = ResonanceDSP()
                dsp.prepare(sampleRate: rate, maximumFrames: block)
                var set = wet
                set["rs.mode"] = 2; set["rs.decay"] = 0.2
                set["rs.damp"] = 0; set["rs.width"] = 0
                set["rs.voices"] = Double(before)
                let hz = Resonance.hz(48 + 12 * log2(Double(before)))
                _ = run(set, seconds: 0.1, rate: rate, block: block, dsp: dsp, input: sine(hz, 0.1, rate: rate))
                func meter() -> [Float] {
                    var m = [Float](repeating: 0, count: 32)
                    m.withUnsafeMutableBufferPointer { dsp.meter($0.baseAddress!) }
                    return m
                }
                let active = meter()[before - 1]
                set["rs.voices"] = Double(after)
                let zero: (Int) -> (Float, Float) = { _ in (0, 0) }
                _ = run(set, seconds: Double(block) / rate, rate: rate, block: block, dsp: dsp, input: zero)
                let cleared = meter()
                let hidden = (after..<before).allSatisfy { cleared[$0] == 0 && cleared[16 + $0] == 0 }
                _ = run(set, seconds: 2, rate: rate, block: block, dsp: dsp, input: zero)
                set["rs.voices"] = Double(before)
                let (l, r) = run(set, seconds: 0.1, rate: rate, block: block, dsp: dsp, input: zero)
                let peak = max(l.map(abs).max() ?? 0, r.map(abs).max() ?? 0)
                line(active > 1e-6 && hidden && peak < 1e-6,
                     String(format: "%.0f Hz/%d fr: %d→%d→%d voices, removed meters clear, no stale tail (active %.3g, peak %.3g)",
                            rate, block, before, after, before, active, peak))
            }
        }
    }
}
print(failures == 0 ? "RESONANCE: all lines pass" : "RESONANCE: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
