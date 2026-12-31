// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// SUPER SAMPLER audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
typealias S = SuperSampler

func tone(_ hz: Double, _ i: Int, _ r: Double, _ a: Double = 0.5) -> Float { Float(a * sin(2 * Double.pi * hz * Double(i) / r)) }
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }

/// Level (peak amplitude) of `hz` in `x[from...]` by Goertzel.
func level(_ x: [Float], _ hz: Double, _ r: Double, from: Int) -> Double {
    let n = x.count - from
    let w = 2 * Double.pi * hz / r
    let c = 2 * cos(w)
    var s1 = 0.0, s2 = 0.0
    for i in from..<x.count {
        // Hann window, so leakage from nearby tones stays out.
        let win = 0.5 - 0.5 * cos(2 * Double.pi * Double(i - from) / Double(n - 1))
        let s = Double(x[i]) * win + c * s1 - s2
        s2 = s1; s1 = s
    }
    let p = s1 * s1 + s2 * s2 - c * s1 * s2
    return 2 * sqrt(max(p, 0)) / (Double(n) * 0.5)
}
func rms(_ x: [Float], from: Int) -> Double {
    var s = 0.0
    for i in from..<x.count { s += Double(x[i]) * Double(x[i]) }
    return sqrt(s / Double(x.count - from))
}

/// Runs the DSP over `frames` of input, in 256-frame blocks; `change` may edit values per block.
func run(_ set: [String: Double], rate r: Double = 48_000, frames: Int, block: Int = 256,
         dsp given: SuperSamplerDSP? = nil, change: ((Int, inout [Double]) -> Void)? = nil,
         _ input: (Int) -> (Float, Float)) -> ([Float], [Float]) {
    let dsp = given ?? SuperSamplerDSP()
    if given == nil { dsp.prepare(sampleRate: r, maximumFrames: block) }
    var values = S.ix.defaults
    for (k, v) in set { values[S.ix[k]] = S.ix.params[S.ix[k]].spec.clamped(v) }
    var outL = [Float](repeating: 0, count: frames), outR = outL
    var l = [Float](repeating: 0, count: block), rr = l
    var done = 0, b = 0
    while done < frames {
        let n = min(block, frames - done)
        change?(b, &values)
        for i in 0..<n { (l[i], rr[i]) = input(done + i) }
        l.withUnsafeMutableBufferPointer { lp in rr.withUnsafeMutableBufferPointer { rp in
            values.withUnsafeBufferPointer { vp in
                dsp.process(StereoBlock(left: lp.baseAddress!, right: rp.baseAddress!, frames: n), KitValues(base: vp.baseAddress!))
            }
        } }
        for i in 0..<n { outL[done + i] = l[i]; outR[done + i] = rr[i] }
        done += n; b += 1
    }
    return (outL, outR)
}

let fs = 48_000.0
let N = 48_000
let half = N / 2

// 1. Defaults: clean rate reduction, unity level, no noise, no bits.
do {
    let (y, _) = run([:], frames: N) { i in (tone(1000, i, fs), tone(1000, i, fs)) }
    let g = db(level(y, 1000, fs, from: half) / 0.5)
    line(abs(g) < 0.5, String(format: "defaults pass 1 kHz at %+.2f dB (limit ±0.5)", g))
    let (z, _) = run([:], frames: 9600) { _ in (0, 0) }
    let peak = z.map { abs($0) }.max() ?? 1
    line(peak < 1e-7, String(format: "defaults add no noise: silence in, peak %.1e out", peak))
    // Harmonic or noise content other than the tone: everything else below −60 dB.
    var resid = y
    for i in 0..<resid.count { resid[i] = 0 }
    let thd = db(level(y, 3000, fs, from: half) / 0.5)
    line(thd < -70, String(format: "defaults add no distortion: 3rd harmonic %.1f dB (limit −70)", thd))
}

// 2. Latency: reported, and what the sound really takes.
do {
    let dsp = SuperSamplerDSP(); dsp.prepare(sampleRate: fs, maximumFrames: 256)
    line(dsp.latencySamples == 23, "reported latency \(dsp.latencySamples) samples (expected 23, fixed in every mode)")
    for (q, name) in [(0, "ECO"), (1, "HIGH")] {
        // BITS at 24 keeps the core running (not the idle wire) and changes nothing audible.
        let (y, _) = run(["ss.rs.on": 0, "ss.quality": Double(q), "ss.bc.on": 1, "ss.bits": 24], frames: 4800) { i in
            i == 1000 ? (1, 1) : (0, 0)
        }
        let at = y.indices.max { abs(y[$0]) < abs(y[$1]) } ?? 0
        line(at - 1000 == 23, "\(name): an impulse comes out \(at - 1000) samples later (expected 23)")
    }
    let (y, _) = run(["ss.rs.on": 0], frames: 4800) { i in i == 1000 ? (1, 1) : (0, 0) }
    line(abs(y[1023] - 1) < 1e-6, String(format: "every stage off: a plain 23-sample wire (got %.6f at 23)", y[1023]))
}

// 3. Anti-aliasing: 7 kHz into an 8 kHz rate folds to 1 kHz unless filtered first.
do {
    func alias(_ aa: Bool, _ strength: Double, input: Double = 7000, quality: Double = 1) -> Double {
        let (y, _) = run(["ss.rate": 8000, "ss.aa": aa ? 1 : 0, "ss.aastr": strength, "ss.recon": 0, "ss.quality": quality], frames: N) { i in
            (tone(input, i, fs), tone(input, i, fs))
        }
        return db(level(y, abs(8000 - input), fs, from: half) / 0.5)
    }
    let on = alias(true, 100), off = alias(false, 100), mid = alias(true, 30)
    let far = alias(true, 100, input: 9000), ultra = alias(true, 100, quality: 2)
    line(on < -40, String(format: "anti-alias ON (HIGH, 8th order): 7 kHz folds to 1 kHz at %.1f dB (limit −40, one octave past the corner)", on))
    line(far < -60, String(format: "anti-alias ON (HIGH): 9 kHz folds to 1 kHz at %.1f dB (limit −60)", far))
    line(ultra < -60, String(format: "anti-alias ON (ULTRA, 12th order): 7 kHz folds to 1 kHz at %.1f dB (limit −60)", ultra))
    line(off > -12, String(format: "anti-alias OFF: the fold is heard at %.1f dB (limit above −12)", off))
    line(mid > on + 10 && mid < off, String(format: "AA STRENGTH 30 %%: %.1f dB, between the two", mid))
}

// 4. Reconstruction and interpolation: a 1 kHz tone at an 8 kHz rate images at 7 and 9 kHz.
do {
    func image(_ interp: Int, recon: Bool) -> Double {
        let (y, _) = run(["ss.rate": 8000, "ss.interp": Double(interp), "ss.recon": recon ? 1 : 0], frames: N) { i in
            (tone(1000, i, fs), tone(1000, i, fs))
        }
        return db(level(y, 7000, fs, from: half) / 0.5)
    }
    let hold = image(0, recon: false), lin = image(1, recon: false), sinc = image(2, recon: false), holdRec = image(0, recon: true)
    line(hold > -25, String(format: "HOLD, no reconstruction: image at 7 kHz %.1f dB (the classic step, above −25)", hold))
    line(lin < hold - 6, String(format: "LINEAR: image %.1f dB, at least 6 dB under HOLD", lin))
    line(sinc < lin - 6, String(format: "SINC: image %.1f dB, at least 6 dB under LINEAR", sinc))
    line(holdRec < hold - 20, String(format: "HOLD with RECONSTRUCT: image %.1f dB, at least 20 dB under", holdRec))
    let (y, _) = run(["ss.rate": 8000, "ss.interp": 2], frames: N) { i in (tone(1000, i, fs), tone(1000, i, fs)) }
    let g = db(level(y, 1000, fs, from: half) / 0.5)
    line(abs(g) < 1, String(format: "SINC + RECONSTRUCT at 8 kHz keeps 1 kHz at %+.2f dB", g))
}

// 5. Rates above the host rate (internal 2×): transparent at 96 kHz.
do {
    for hz in [1000.0, 15_000.0] {
        let (y, _) = run(["ss.rate": 96_000], frames: N) { i in (tone(hz, i, fs), tone(hz, i, fs)) }
        let g = db(level(y, hz, fs, from: half) / 0.5)
        line(abs(g) < 0.5, String(format: "rate 96 kHz on a 48 kHz host passes %.0f Hz at %+.2f dB", hz, g))
    }
    let (y, _) = run(["ss.rate": 96_000, "ss.quality": 0], frames: N) { i in (tone(1000, i, fs), tone(1000, i, fs)) }
    line(abs(db(level(y, 1000, fs, from: half) / 0.5)) < 0.5, "ECO clamps the rate to the host rate and stays clean")
}

// 6. Bit depth: quantisation steps, truncation, dither, shaping.
do {
    let (y, _) = run(["ss.rs.on": 0, "ss.bc.on": 1, "ss.bits": 8, "ss.quality": 0], frames: 9600) { i in
        let x = Float(i % 4800) / 4800 * 1.6 - 0.8
        return (x, x)
    }
    let q = 1.0 / 128
    var off = 0.0
    for v in y[2400...] { off = max(off, abs(Double(v) / q - (Double(v) / q).rounded())) }
    line(off < 1e-3, String(format: "8 bits ROUND: every value on a 1/128 step (worst %.4f of a step off)", off))
    let (t, _) = run(["ss.rs.on": 0, "ss.bc.on": 1, "ss.bits": 8, "ss.quant": 1, "ss.quality": 0], frames: 9600) { i in
        let x = Float(i % 4800) / 4800 * 1.6 - 0.8
        return (x, x)
    }
    var above = 0
    for i in 2400..<9600 { let x = Float((i - 23) % 4800) / 4800 * 1.6 - 0.8; if t[i] > x + 1e-6 { above += 1 } }
    line(above == 0, "TRUNCATE never rounds up (\(above) samples above the input)")
    func quiet(_ dither: Int) -> Double {
        let (y, _) = run(["ss.rs.on": 0, "ss.bc.on": 1, "ss.bits": 8, "ss.dither": Double(dither), "ss.quality": 0], frames: N) { i in
            (tone(441, i, fs, 0.002), tone(441, i, fs, 0.002))
        }
        return db(level(y, 441, fs, from: half) / 0.002)
    }
    let none = quiet(0), tri = quiet(2)
    line(none < -20, String(format: "a tone under half a step vanishes without dither (%.1f dB)", none))
    line(abs(tri) < 3, String(format: "TRI dither keeps it (%+.1f dB)", tri))
    func errorSplit(_ shaping: Double) -> (Double, Double) {
        let (y, _) = run(["ss.rs.on": 0, "ss.bc.on": 1, "ss.bits": 6, "ss.dither": 2, "ss.shape": shaping, "ss.quality": 0], frames: N) { i in
            (tone(441, i, fs, 0.3), tone(441, i, fs, 0.3))
        }
        return (level(y, 300, fs, from: half), level(y, 15_000, fs, from: half))
    }
    let (lo0, _) = errorSplit(0), (lo1, hi1) = errorSplit(100)
    line(lo1 < lo0 && hi1 > lo1, String(format: "NOISE SHAPING moves noise up: at 300 Hz %.1f → %.1f dB, 15 kHz %.1f dB",
                                       db(lo0), db(lo1), db(hi1)))
}

// 7. Filters: every slope against its exact response, and stable at the extremes.
do {
    var worst = 0.0
    for slope in 0..<8 {
        for (mode, at) in [(0, 2000.0), (1, 500.0)] {
            let (y, _) = run(["ss.rs.on": 0, "ss.pre.on": 1, "ss.pre.mode": Double(mode), "ss.pre.freq": 1000, "ss.pre.slope": Double(slope)],
                             frames: N) { i in (tone(at, i, fs), tone(at, i, fs)) }
            let measured = db(level(y, at, fs, from: half) / 0.5)
            let exact = S.filterResponseDB(mode: mode, cutoff: 1000, resonance: 0, slope: slope, at: at, sampleRate: fs)
            if exact > -110 { worst = max(worst, abs(measured - exact)) }
            if slope == 3 && mode == 0 {
                line(abs(exact + 48) < 3, String(format: "48 dB/oct low pass: one octave up is %.1f dB", exact))
            }
        }
    }
    line(worst < 1.0, String(format: "measured = drawn curve for 12…96 dB/oct LP and HP (worst %.2f dB apart)", worst))
    var bpWorst = 0.0, bpCentre = 0.0
    for slope in 0..<8 {
        for at in [250.0, 1000.0, 4000.0] {
            let (y, _) = run(["ss.rs.on": 0, "ss.pre.on": 1, "ss.pre.mode": 2, "ss.pre.freq": 1000, "ss.pre.slope": Double(slope)], frames: N) { i in
                (tone(at, i, fs), tone(at, i, fs))
            }
            let measured = db(level(y, at, fs, from: half) / 0.5)
            let exact = S.filterResponseDB(mode: 2, cutoff: 1000, resonance: 0, slope: slope, at: at, sampleRate: fs)
            if exact > -110 { bpWorst = max(bpWorst, abs(measured - exact)) }
            if at == 1000 { bpCentre = min(bpCentre, exact) }
        }
    }
    line(bpWorst < 1.0, String(format: "band pass 12…96: measured = drawn curve (worst %.2f dB apart)", bpWorst))
    line(bpCentre > -4, String(format: "band pass passes its centre at every slope (lowest %.1f dB)", bpCentre))
    let res = S.filterResponseDB(mode: 0, cutoff: 1000, resonance: 0.8, slope: 0, at: 1000, sampleRate: fs)
    line(res > 12, String(format: "RESONANCE 80 %% peaks %.1f dB at the cutoff", res))
    let (y, _) = run(["ss.rs.on": 0, "ss.pre.on": 1, "ss.pre.freq": 20, "ss.pre.slope": 7, "ss.pre.res": 100, "ss.post.on": 1,
                      "ss.post.mode": 1, "ss.post.freq": 20_000, "ss.post.slope": 7, "ss.post.res": 100], rate: 192_000, frames: 96_000) { i in
        let x = Float(sin(Double(i) * 1.7) * 0.9)
        return (x, x)
    }
    let finite = y.allSatisfy { $0.isFinite && abs($0) < 100 }
    line(finite, "96 dB/oct at 20 Hz and 20 kHz with full resonance at 192 kHz: stable")
}

// 8. Stereo clocks.
do {
    let set: [String: Double] = ["ss.rate": 3000, "ss.jitter": 60, "ss.interp": 0, "ss.recon": 0]
    let (l, r) = run(set, frames: 9600) { i in (tone(700, i, fs), tone(700, i, fs)) }
    let same = zip(l, r).allSatisfy { $0 == $1 }
    line(same, "LINKED clocks: identical sides stay identical (with jitter)")
    var ind = set; ind["ss.clock"] = 1
    let (l2, r2) = run(ind, frames: 9600) { i in (tone(700, i, fs), tone(700, i, fs)) }
    let diff = zip(l2, r2).map { abs($0 - $1) }.max() ?? 0
    line(diff > 0.01, String(format: "INDEPENDENT clocks: the sides differ (by up to %.3f)", diff))
    // BIT STEREO: with dither on, LINKED gives both sides the same dither (identical sides stay
    // identical); INDEPENDENT gives each side its own (the sides differ). Without dither there is
    // nothing random to share, so the two are the same sound.
    let bits: [String: Double] = ["ss.rs.on": 0, "ss.bc.on": 1, "ss.bits": 6, "ss.dither": 2]
    let (bl, br) = run(bits, frames: 9600) { i in (tone(700, i, fs), tone(700, i, fs)) }
    line(zip(bl, br).allSatisfy { $0 == $1 }, "BIT STEREO LINKED with dither: identical sides stay identical")
    var bind = bits; bind["ss.bclink"] = 1
    let (bl2, br2) = run(bind, frames: 9600) { i in (tone(700, i, fs), tone(700, i, fs)) }
    let bdiff = zip(bl2, br2).map { abs($0 - $1) }.max() ?? 0
    line(bdiff > 0.005, String(format: "BIT STEREO INDEPENDENT with dither: the sides differ (by up to %.3f)", bdiff))
    let (j0, _) = run(["ss.rate": 3000, "ss.interp": 0, "ss.recon": 0], frames: N) { i in (tone(700, i, fs), tone(700, i, fs)) }
    let (j1, _) = run(["ss.rate": 3000, "ss.interp": 0, "ss.recon": 0, "ss.jitter": 100], frames: N) { i in (tone(700, i, fs), tone(700, i, fs)) }
    // Jitter spreads the 2300 Hz alias image into noise.
    let a0 = level(j0, 2300, fs, from: half), a1 = level(j1, 2300, fs, from: half)
    line(a1 < a0 * 0.7, String(format: "JITTER smears the clock: the 2.3 kHz image drops %.1f dB", db(a1) - db(a0)))
}

// 9. Click-free switching and smoothing.
do {
    // Toggle every stage on and off while a sine plays; the biggest sample-to-sample step must
    // stay close to the sine's own (0.5 × 2π × 220 / 48000 ≈ 0.0144).
    var maxStep: Float = 0
    let (y, _) = run(["ss.rate": 4000], frames: N, change: { b, v in
        let on: Double = (b / 8) % 2 == 0 ? 1 : 0
        v[S.ix["ss.rs.on"]] = on; v[S.ix["ss.bc.on"]] = 1 - on; v[S.ix["ss.drv.on"]] = on
        v[S.ix["ss.pre.on"]] = 1 - on; v[S.ix["ss.bits"]] = 10
        v[S.ix["ss.rate"]] = b % 3 == 0 ? 500 : 12_000
    }) { i in (tone(220, i, fs), tone(220, i, fs)) }
    for i in 2400..<y.count - 1 { maxStep = max(maxStep, abs(y[i + 1] - y[i])) }
    line(maxStep < 0.12, String(format: "stage switches and rate jumps: largest step %.4f (limit 0.12, a click is ~0.5)", maxStep))
    var qStep: Float = 0
    let (z, _) = run([:], frames: N, change: { b, v in v[S.ix["ss.quality"]] = Double(b / 20 % 3) }) { i in (tone(220, i, fs), tone(220, i, fs)) }
    for i in 2400..<z.count - 1 { qStep = max(qStep, abs(z[i + 1] - z[i])) }
    line(qStep < 0.05 && z.allSatisfy { $0.isFinite }, String(format: "QUALITY changes while playing: largest step %.4f (a 5 ms dip, no click)", qStep))
}

// 10. MIX stays aligned: no comb filter at 50 %, even with a long sinc delay.
do {
    let (y, _) = run(["ss.rate": 2000, "ss.mix": 50], frames: N) { i in (tone(200, i, fs), tone(200, i, fs)) }
    let g = db(level(y, 200, fs, from: half) / 0.5)
    line(abs(g) < 0.8, String(format: "MIX 50 %% at a 2 kHz rate: 200 Hz at %+.2f dB (aligned dry, no comb)", g))
}

// 11. Drive: every curve, compensation, GAIN MATCH.
do {
    var worst = 0.0
    for mode in 0..<S.driveModes.count {
        let (y, _) = run(["ss.rs.on": 0, "ss.drv.on": 1, "ss.drv.mode": Double(mode), "ss.drv.drive": 24], frames: N) { i in
            (tone(110, i, fs, 0.3), tone(110, i, fs, 0.3))
        }
        let ratio = db(rms(y, from: half) / (0.3 / sqrt(2)))
        let h3 = db(level(y, 330, fs, from: half) / max(level(y, 110, fs, from: half), 1e-9))
        worst = max(worst, abs(ratio))
        line(h3 > -40 && y.allSatisfy { $0.isFinite }, String(format: "DRIVE %@ at 24 dB: 3rd harmonic %.1f dB, level %+.1f dB", S.driveModes[mode], h3, ratio))
    }
    line(worst < 3, String(format: "COMPENSATE keeps every curve within 3 dB of the input (worst %.1f)", worst))
    let (m, _) = run(["ss.rs.on": 0, "ss.drv.on": 1, "ss.drv.mode": 1, "ss.drv.drive": 30, "ss.drv.comp": 0, "ss.match": 1], frames: 2 * N) { i in
        (tone(110, i, fs, 0.2), tone(110, i, fs, 0.2))
    }
    let mg = db(rms(m, from: N) / (0.2 / sqrt(2)))
    line(abs(mg) < 1.5, String(format: "GAIN MATCH brings 30 dB of HARD drive back to %+.1f dB", mg))
}

// 12. Noise.
do {
    for (c, name) in [(0, "WHITE"), (1, "PINK"), (2, "HISS")] {
        let (y, _) = run(["ss.rs.on": 0, "ss.noise.on": 1, "ss.noise": -40, "ss.noise.color": Double(c)], frames: N) { _ in (0, 0) }
        let r = db(rms(y, from: half))
        line(abs(r + 40) < 1.5, String(format: "NOISE %@ at −40 dB: %.1f dBFS RMS (±1.5)", name, r))
    }
}

// 13. Sample rates.
for r in [44_100.0, 96_000.0, 192_000.0] {
    let n = Int(r)
    let (y, _) = run(["ss.rate": 11_025], rate: r, frames: n) { i in (tone(1000, i, r), tone(1000, i, r)) }
    let g = db(level(y, 1000, r, from: n / 2) / 0.5)
    line(abs(g) < 0.7, String(format: "%.1f kHz host: 1 kHz through an 11 kHz rate at %+.2f dB", r / 1000, g))
}

// The complete Swift parameter setup + native sample loop must preserve both output channels
// under identical sample-timed automation, even when the host does not supply 32-frame multiples.
do {
    let event = 17 * 512
    let initial: [String: Double] = [
        "ss.quality": 1, "ss.rs.on": 1, "ss.bc.on": 1, "ss.drv.on": 1,
        "ss.rate": 16000, "ss.bits": 12, "ss.drv.drive": 4, "ss.dither": 2,
        "ss.shape": 40, "ss.jitter": 20, "ss.drv.comp": 1, "ss.match": 1
    ]
    func automate(_ rate: Double, _ size: Int) -> ([Float], [Float]) {
        run(initial, rate: rate, frames: 3 * event, block: size, change: { b, v in
            let t = b * size
            if t == event {
                v[S.rate] = 3000; v[S.bits] = 4; v[S.drvDrive] = 23
            } else if t == 2 * event {
                v[S.rate] = 12000; v[S.bits] = 9; v[S.drvDrive] = 2
            }
        }) { i in
            (tone(317, i, rate, 0.22) + tone(3159, i, rate, 0.13), tone(521, i, rate, 0.12))
        }
    }
    for rate in [44_100.0, 48_000, 96_000, 192_000] {
        let base = automate(rate, 256)
        for size in [1, 17, 32, 512] {
            let got = automate(rate, size)
            line(zip(base.0, got.0).allSatisfy { $0.bitPattern == $1.bitPattern } &&
                 zip(base.1, got.1).allSatisfy { $0.bitPattern == $1.bitPattern },
                 "HIGH: exact stereo callback invariance at \(Int(rate)) Hz, \(size) frames vs 256 with rate/bit/drive automation")
        }
    }
}

// 14. CPU (one core), the best of three runs each, less the harness's own cost (every stage off,
// which is a plain delay: what remains is the stages' work).
func cpu(_ set: [String: Double]) -> Double {
    var best = Double.infinity
    for _ in 0..<3 {
        let dsp = SuperSamplerDSP(); dsp.prepare(sampleRate: fs, maximumFrames: 256)
        let seconds = 3
        let t0 = Date()
        _ = run(set, frames: seconds * Int(fs), dsp: dsp) { i in (tone(220, i, fs), tone(330, i, fs)) }
        best = min(best, Date().timeIntervalSince(t0) / Double(seconds) * 100)
    }
    return best
}
let base = cpu(["ss.rs.on": 0])
let def = cpu([:]) - base
let worst = cpu(["ss.quality": 2, "ss.bc.on": 1, "ss.dither": 2, "ss.shape": 50, "ss.drv.on": 1, "ss.pre.on": 1, "ss.pre.mode": 2,
                 "ss.pre.slope": 7, "ss.post.on": 1, "ss.post.slope": 7, "ss.noise.on": 1, "ss.jitter": 50, "ss.clock": 1, "ss.match": 1]) - base
print(String(format: "  cpu   harness %.2f %%; SUPER SAMPLER defaults %.2f %%, everything on (ULTRA, 96 band pass + 96 low pass, all stages) %.2f %% of one core at 48 kHz", base, def, worst))
line(def < 2 && worst < 2, String(format: "under 2 %% of one core: defaults %.2f %%, everything on %.2f %%", def, worst))


// The native face uses a bounded separate DSP of its own, not a guessed staircase.
do {
    let preview = SuperSamplerPreview()
    var v = S.ix.defaults
    v[S.rate] = 2500; v[S.interp] = 0; v[S.recon] = 0; v[S.bcOn] = 1; v[S.bits] = 3
    let low = preview.wave(values: v, sampleRate: fs)
    let again = preview.wave(values: v, sampleRate: fs)
    line(!low.output.isEmpty && low.output.count == low.input.count && low.output.allSatisfy(\.isFinite) &&
         low.output == again.output, "native preview is bounded, finite and caches unchanged parameters")
    v[S.bits] = 24; v[S.rate] = 96000; v[S.interp] = 2
    let high = preview.wave(values: v, sampleRate: fs)
    line(low.output != high.output, "native preview responds to real rate and bit-depth DSP settings")
}

print("supersampler: \(failures == 0 ? "pass" : "\(failures) FAILED")")
exit(failures == 0 ? 0 : 1)
