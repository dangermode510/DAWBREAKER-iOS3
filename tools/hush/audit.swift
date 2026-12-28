// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// HUSH audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x4054
typealias P = Hush
let rate = 48_000.0
func db(_ x: Double) -> Double { 10 * log10(max(x, 1e-30)) }      // of a power

func run(_ set: [String: Double], _ x: [(Float, Float)], dsp given: HushDSP? = nil, block: Int = 256,
         during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let dsp = given ?? HushDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    var outL = [Float](repeating: 0, count: x.count), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < x.count {
        let n = min(block, x.count - at)
        during?(at, &values)
        for i in 0..<n { (l[i], r[i]) = x[at + i] }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { outL[at + i] = l[i]; outR[at + i] = r[i] }
        at += n
    }
    return (outL, outR)
}
/// Mean power of `x[a..<b]` (sample indices, clipped to the signal).
func power(_ x: [Float], _ a: Int, _ b: Int) -> Double {
    let lo = max(0, a), hi = min(x.count, b)
    guard hi > lo else { return 0 }
    var s = 0.0
    for i in lo..<hi { s += Double(x[i]) * Double(x[i]) }
    return s / Double(hi - lo)
}
var seed: UInt64 = 0x4E01
func white() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: seed >> 11) % 2_000_000) / 1_000_000 - 1
}
/// A sung tone (200 Hz with eight harmonics falling 3 dB each) on for `on` s, off for `off` s.
func voice(_ seconds: Double, on: Double = 0.4, off: Double = 0.3, level: Float = 0.2) -> [Float] {
    let period = on + off
    return (0..<Int(seconds * rate)).map { i in
        let t = Double(i) / rate, inCycle = t.truncatingRemainder(dividingBy: period)
        guard inCycle < on else { return 0 }
        let env = min(1, inCycle / 0.01, (on - inCycle) / 0.01)
        var s = 0.0
        for h in 1...8 { s += pow(0.7, Double(h - 1)) * sin(2 * Double.pi * 200 * Double(h) * t) }
        return level * Float(env * s / 2.5)
    }
}
func gate(on: Double = 0.4, off: Double = 0.3) -> (Int) -> Bool {
    { i in (Double(i) / rate).truncatingRemainder(dividingBy: on + off) < on }
}
/// Power of `y` (latency taken off) where `inside` holds, from `from` s on, skipping 30 ms at each edge.
func region(_ y: [Float], latency: Int, from: Double, _ inside: Bool, on: Double = 0.4, off: Double = 0.3) -> Double {
    var s = 0.0, c = 0
    let period = on + off
    for i in Int(from * rate)..<(y.count - latency) {
        let t = (Double(i) / rate).truncatingRemainder(dividingBy: period)
        let inOn = t > 0.03 && t < on - 0.03, inOff = t > on + 0.03 && t < period - 0.03
        if inside ? inOn : inOff { s += Double(y[i + latency]) * Double(y[i + latency]); c += 1 }
    }
    return c > 0 ? s / Double(c) : 0
}
let probe = HushDSP(); probe.prepare(sampleRate: rate, maximumFrames: 256)
let latency = probe.latencySamples
let off: [String: Double] = ["hush.noise": 0, "hush.verb": 0]

// 1. Both cleaners at 0: the input, `latency` samples late.
do {
    let x = (0..<48_000).map { _ in (white() * 0.3, white() * 0.3) }
    let (y, z) = run(off, x)
    var worst: Float = 0
    for i in latency..<x.count { worst = max(worst, abs(y[i] - x[i - latency].0), abs(z[i] - x[i - latency].1)) }
    line(worst < 1e-4, String(format: "DENOISE 0 and DEREVERB 0: the input %d samples late (the reported latency), within %.1e", latency, worst))
}

// 2. DENOISE 12 dB on hiss 26 dB under a sung tone.
let seconds = 8.0
let sung = voice(seconds)
let hiss = (0..<sung.count).map { _ in white() * 0.02 }
let noisy = zip(sung, hiss).map { ($0 + $1, $0 + $1) }
do {
    let (y, _) = run(["hush.noise": 12], noisy)
    let gapIn = region(noisy.map { $0.0 }, latency: 0, from: 3, false), gapOut = region(y, latency: latency, from: 3, false)
    let toneIn = region(noisy.map { $0.0 }, latency: 0, from: 3, true), toneOut = region(y, latency: latency, from: 3, true)
    let cut = db(gapIn) - db(gapOut), toneChange = db(toneOut) - db(toneIn)
    line(cut >= 10 && cut <= 12.6, String(format: "DENOISE 12 dB: the hiss between notes falls %.1f dB (10 to 12.6: never past DENOISE)", cut))
    line(abs(toneChange) <= 1, String(format: "DENOISE 12 dB: the sung notes keep their level within %.2f dB (±1)", toneChange))
    let (y24, _) = run(["hush.noise": 24], noisy)
    let cut24 = db(gapIn) - db(region(y24, latency: latency, from: 3, false))
    line(cut24 >= 18, String(format: "DENOISE 24 dB: the hiss falls %.1f dB (18 or more)", cut24))
    // The notes' own harmonics stay: the 5th (1 kHz) within 1.5 dB.
    func level(_ x: [Float], _ hz: Double, from: Int, n: Int = 16_384) -> Double {
        let c = 2 * cos(2 * Double.pi * hz / rate)
        var s1 = 0.0, s2 = 0.0
        for i in 0..<n { let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1)); let s0 = Double(x[from + i]) * w + c * s1 - s2; s2 = s1; s1 = s0 }
        return sqrt(max(0, s1 * s1 + s2 * s2 - c * s1 * s2))
    }
    // One second of the hiss alone (a take starts on room tone), then a note held 2 s.
    let held = [Float](repeating: 0, count: 48_000) + voice(2, on: 2, off: 0.001)
    let steadyIn = held.enumerated().map { ($0.element + hiss[$0.offset], $0.element + hiss[$0.offset]) }
    let (ys, _) = run(["hush.noise": 24], steadyIn)
    let h5 = 20 * log10(level(ys, 1000, from: 120_000 + latency) / level(steadyIn.map { $0.0 }, 1000, from: 120_000))
    line(abs(h5) <= 1.5, String(format: "DENOISE 24 dB keeps a note held 2 s: its 5th harmonic (1 kHz, 22 dB under the 1st) within %.2f dB at the end (±1.5)", h5))
}

// 3. ADAPTIVE follows a noise that grows 10 dB halfway.
do {
    let grow = (0..<sung.count).map { i -> (Float, Float) in let x = sung[i] + hiss[i] * (i < sung.count / 2 ? 1 : 3.16); return (x, x) }
    let (y, _) = run(["hush.noise": 12, "hush.adapt": 10], grow)
    var gIn = 0.0, gOut = 0.0, c = 0
    for i in Int(7 * rate)..<(grow.count - latency) where !gate()(i) {
        let t = (Double(i) / rate).truncatingRemainder(dividingBy: 0.7)
        guard t > 0.43, t < 0.67 else { continue }
        gIn += Double(grow[i].0 * grow[i].0); gOut += Double(y[i + latency] * y[i + latency]); c += 1
    }
    let cut = db(gIn) - db(gOut)
    line(cut >= 9, String(format: "ADAPTIVE (ADAPT 10 %%): 3 s after the noise grows 10 dB, the gaps are down %.1f dB again (9 or more)", cut))
}

// 4. LEARN on the noise alone, then FIXED.
do {
    let learnPart = (0..<Int(2 * rate)).map { _ -> (Float, Float) in let w = white() * 0.02; return (w, w) }
    let x = learnPart + noisy
    let (y, _) = run(["hush.noise": 12], x) { at, v in v[P.mode] = at < learnPart.count ? 1 : 2 }
    let tail = Array(y[learnPart.count...])
    let cut = db(region(noisy.map { $0.0 }, latency: 0, from: 1, false)) - db(region(tail, latency: latency, from: 1, false))
    line(cut >= 10, String(format: "LEARN 2 s of the noise alone, then FIXED: the gaps fall %.1f dB from the first second (10 or more)", cut))
}

// 5. DEREVERB on a room tail: noise bursts of 60 ms every 800 ms through a 1 s exponential room.
do {
    let n = Int(6 * rate)
    var dry = [Float](repeating: 0, count: n)
    for i in 0..<n where Double(i).truncatingRemainder(dividingBy: 0.8 * rate) < 0.06 * rate { dry[i] = white() * 0.3 }
    // The room: decaying noise (60 dB in 1 s) from 5 ms on, about 6 dB under the dry in energy.
    let irLength = Int(1.2 * rate)
    var ir = [Float](repeating: 0, count: irLength)
    for i in Int(0.005 * rate)..<irLength { ir[i] = white() * Float(pow(10, -3 * Double(i) / rate)) * 0.012 }
    var wet = dry
    for i in 0..<n where dry[i] != 0 {
        let x = dry[i]
        for j in stride(from: Int(0.005 * rate), to: min(irLength, n - i), by: 1) { wet[i + j] += x * ir[j] }
    }
    let x = wet.map { ($0, $0) }
    let (y, _) = run(["hush.noise": 0, "hush.verb": 20, "hush.decay": 1, "hush.early": 40], x)
    func span(_ s: [Float], _ a: Double, _ b: Double, _ lat: Int) -> Double {
        var p = 0.0, c = 0
        for k in 2..<7 {
            let base = Double(k) * 0.8
            p += power(s, Int((base + a) * rate) + lat, Int((base + b) * rate) + lat); c += 1
        }
        return p / Double(c)
    }
    let tailCut = db(span(wet, 0.15, 0.5, 0)) - db(span(y, 0.15, 0.5, latency))
    let burst = db(span(y, 0.005, 0.055, latency)) - db(span(wet, 0.005, 0.055, 0))
    line(tailCut >= 6, String(format: "DEREVERB 20 dB, ROOM DECAY 1 s: the tail 150–500 ms after each burst falls %.1f dB (6 or more)", tailCut))
    line(abs(burst) <= 2, String(format: "DEREVERB 20 dB: the bursts themselves change %.2f dB (±2)", burst))
}

// 6. CLEAN + REMOVED = the input; silence stays silent; ends; CPU.
do {
    let set: [String: Double] = ["hush.noise": 18, "hush.verb": 12]
    let (c, _) = run(set, noisy)
    var r = set; r["hush.listen"] = 1
    let (rm, _) = run(r, noisy)
    var err = 0.0, ref = 0.0
    for i in Int(rate)..<(noisy.count - latency) {
        let d = Double(c[i + latency] + rm[i + latency] - noisy[i].0)
        err += d * d; ref += Double(noisy[i].0 * noisy[i].0)
    }
    let e = db(err) - db(ref)
    line(e < -60, String(format: "CLEAN + REMOVED gives back the input: the difference sits %.1f dB under it (under −60)", e))
    let (s, _) = run(set, [(Float, Float)](repeating: (0, 0), count: 24_000))
    line(s.allSatisfy { $0 == 0 }, "silence in, silence out (no noise made up, nothing undefined)")
    var ok = true
    for p in 0..<P.params.count {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var e = set; e[P.params[p].spec.id.rawValue] = end
            let (a, b) = run(e, Array(noisy[0..<24_000]))
            if !(a + b).allSatisfy({ $0.isFinite && abs($0) < 8 }) { ok = false; print("    \(P.params[p].spec.id.rawValue) = \(end)") }
        }
    }
    line(ok, "every setting at both ends stays finite and under 8")
    let dsp = HushDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
    let ten = (0..<Int(10 * rate)).map { noisy[$0 % noisy.count] }
    _ = run(set, Array(ten[0..<48_000]), dsp: dsp)
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, ten, dsp: dsp)
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU, both cleaners on, stereo: %.2f %% of one core (< 2)", pct))
}
// 7. Adaptive ML prior: cold-start, a held vowel longer than the old noise minimum window,
// and time-varying noise *under* the voice, not just a quiet gap. No external audio is used.
do {
    line(P.ix.defaults[P.noise] == 24, "new Adaptive inserts default to 24 dB; existing explicit DENOISE values still apply")
    let n = Int(6 * rate)
    let held = (0..<n).map { i -> Float in
        let t = Double(i) / rate
        var x = 0.0
        for h in 1...8 { x += pow(0.7, Double(h - 1)) * sin(2 * Double.pi * 200 * Double(h) * t) }
        return Float(0.15 * x / 2.5)
    }
    let (heldOut, _) = run(["hush.noise": 24], held.map { ($0, $0) }, block: 127)
    let coldChange = db(power(heldOut, latency, latency + 2400)) - db(power(held, 0, 2400))
    let sustainedChange = db(power(heldOut, 5 * Int(rate), n)) - db(power(held, 5 * Int(rate) - latency, n - latency))
    line(abs(coldChange) <= 1.5, String(format: "cold clean voiced onset: first 50 ms within %.2f dB (±1.5)", coldChange))
    line(abs(sustainedChange) <= 1.0, String(format: "cold clean vowel held for 6 s: last second within %.2f dB (±1)", sustainedChange))

    // Independent 2nd-order Butterworth sections make the rapidly changing electronics/fan
    // fixture predominantly 5–12 kHz. It overlaps the vocal in time but not its harmonics.
    func filtered(_ x: [Float], _ hz: Double, high: Bool) -> [Float] {
        let w = 2 * Double.pi * hz / rate, c = cos(w), a = sin(w) / sqrt(2.0)
        let b0 = (high ? 1 + c : 1 - c) / (2 * (1 + a)), b1 = (high ? -(1 + c) : 1 - c) / (1 + a)
        let a1 = -2 * c / (1 + a), a2 = (1 - a) / (1 + a)
        var z1 = 0.0, z2 = 0.0
        return x.map { sample in
            let v = Double(sample), y = b0 * v + z1
            z1 = b1 * v - a1 * y + z2; z2 = b0 * v - a2 * y
            return Float(y)
        }
    }
    let base = filtered(filtered((0..<n).map { _ in white() }, 5000, high: true), 12000, high: false)
    let changing = (0..<n).map { i -> Float in
        let t = Double(i) / rate
        return 0.05 * base[i] * Float(0.04 + 0.96 * max(0, sin(2 * Double.pi * 1.31 * t)))
    }
    let notes = voice(6)
    let mixed = zip(notes, changing).map { $0 + $1 }
    let (clean, right) = run(["hush.noise": 24], mixed.map { ($0, -$0) }, block: 173)
    let (noiseOnly, _) = run(["hush.noise": 24], changing.map { ($0, $0) })
    let cutCold = db(power(changing, 0, Int(rate))) - db(power(noiseOnly, latency, latency + Int(rate)))
    line(cutCold >= 10, String(format: "changing noise without an initial noise-only lesson: first second down %.1f dB (≥10)", cutCold))
    // Second difference emphasizes the fixture's high frequencies and attenuates low voice
    // harmonics. It measures removal during the same 40–370 ms voiced windows.
    func emphasized(_ x: [Float]) -> [Float] {
        var y = [Float](repeating: 0, count: x.count)
        for i in 2..<x.count { y[i] = x[i] - 2 * x[i - 1] + x[i - 2] }
        return y
    }
    let bandIn = region(emphasized(mixed), latency: 0, from: 1, true)
    let bandOut = region(emphasized(clean), latency: latency, from: 1, true)
    let simultaneousCut = db(bandIn) - db(bandOut)
    let voiceChange = db(region(clean, latency: latency, from: 1, true)) - db(region(mixed, latency: 0, from: 1, true))
    line(simultaneousCut >= 8, String(format: "changing 5–12 kHz noise is reduced during sung notes %.1f dB (≥8, not just gaps)", simultaneousCut))
    line(abs(voiceChange) <= 1, String(format: "the simultaneous sung foreground retains level within %.2f dB (±1)", voiceChange))
    var stereoResidual = 0.0, stereoReference = 0.0
    for i in latency..<n {
        let d = Double(clean[i] + right[i]); stereoResidual += d*d
        stereoReference += Double(clean[i])*Double(clean[i])
    }
    let stereoError = db(stereoResidual) - db(stereoReference)
    line(stereoError < -80 && stereoReference > 0.01, String(format: "Adaptive uses stereo energy, not phase-cancelling mono: antipolar residual %.1f dB (<−80)", stereoError))
    // Second independently trained prior: a different broadband/electronic static spectrum,
    // with no prior noise lesson, must not escape when the narrow-band classifier sees it as voice.
    var previous: Float = 0
    let staticBursts = (0..<n).map { i -> Float in
        let sample = white(), t = Double(i) / rate
        let x = (sample - previous) * 0.05 * Float(0.04 + 0.96 * max(0, sin(2 * Double.pi * 1.31 * t)))
        previous = sample
        return x
    }
    let (staticOut, _) = run(["hush.noise": 24], staticBursts.map { ($0, $0) })
    let staticCut = db(power(staticBursts, 0, Int(rate))) - db(power(staticOut, latency, latency + Int(rate)))
    line(staticCut >= 12, String(format: "moving broadband electronic static: first second down %.1f dB (≥12)", staticCut))
    let (aligned, _) = run(["hush.noise": 24], mixed.map { ($0, -$0) }, block: 256)
    var blockError: Float = 0
    for i in 0..<n { blockError = max(blockError, abs(aligned[i] - clean[i])) }
    line(blockError < 1e-5, String(format: "173/256-frame input blocks give same Adaptive output (max error %.1e)", blockError))
}

HushQualityAudit.run(line)

print(failures == 0 ? "HUSH: all lines pass" : "HUSH: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
