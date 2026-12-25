// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// FLANGER, PHASER and ENSEMBLE audit: every line prints what it measured and the limit; any miss
// fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
let rate = 48_000.0
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }
func f1(_ x: Double) -> String { String(format: "%.1f", x) }

/// Level of `hz` in `x[from..<from+n]` (Goertzel, Hann window; a full-scale sine reads 1).
func level(_ x: [Float], _ hz: Double, from: Int, n: Int = 16384) -> Double {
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
func rms(_ x: [Float], from: Int) -> Double {
    var s = 0.0
    for i in from..<x.count { s += Double(x[i]) * Double(x[i]) }
    return sqrt(s / Double(max(1, x.count - from)))
}
func peak(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }

/// Renders `dsp` over `input` for `seconds` with `set` over the defaults of `ix`.
func run(_ dsp: KitEffectDSP, _ ix: KitIndex, _ set: [String: Double], seconds: Double, block: Int = 256,
         input: (Int) -> (Float, Float)) -> ([Float], [Float]) {
    dsp.prepare(sampleRate: rate, maximumFrames: block)
    var values = ix.defaults
    for (k, v) in set { values[ix[k]] = v }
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
func sine(_ hz: Double, _ amp: Float = 0.3) -> (Int) -> (Float, Float) {
    { i in let x = amp * Float(sin(2 * Double.pi * hz * Double(i) / rate)); return (x, x) }
}
/// Deterministic noise, the same on both sides (mono) or different (stereo).
func noise(_ amp: Float = 0.2, stereo: Bool = false) -> (Int) -> (Float, Float) {
    { i in
        let a = sin(Double(i) * 12.9898) * 43_758.5453, b = sin(Double(i) * 78.233) * 12_345.678
        let x = amp * Float(a - a.rounded(.down) - 0.5) * 2
        return (x, stereo ? amp * Float(b - b.rounded(.down) - 0.5) * 2 : x)
    }
}
func exactDry(_ out: ([Float], [Float]), _ input: (Int) -> (Float, Float)) -> Float {
    var worst: Float = 0
    for i in 0..<out.0.count { let (a, b) = input(i); worst = max(worst, abs(out.0[i] - a), abs(out.1[i] - b)) }
    return worst
}
/// Percent of one core for `seconds` of audio (best of three).
func cpu(_ make: () -> KitEffectDSP, _ ix: KitIndex, _ set: [String: Double]) -> Double {
    var best = Double.infinity
    for _ in 0..<3 {
        let t0 = Date()
        _ = run(make(), ix, set, seconds: 4, input: noise(0.2, stereo: true))
        best = min(best, Date().timeIntervalSince(t0) / 4 * 100)
    }
    return best
}

// MARK: FLANGER
print("FLANGER")
do {
    let F = StockFlanger.ix
    let still: [String: Double] = ["flanger.depth": 0, "flanger.rate": 0.02, "flanger.feedback": 0, "flanger.delay": 1, "flanger.highcut": 20000, "flanger.mix": 100]
    let x = noise()
    line(exactDry(run(StockFlangerDSP(), F, ["flanger.mix": 0], seconds: 0.5, input: x), x) < 1e-6, "MIX 0 passes the input exactly")
    // A 1 ms comb: equal parts cancel 500 Hz (half a period) and double 1 kHz.
    let notch = level(run(StockFlangerDSP(), F, still, seconds: 1, input: sine(500)).0, 500, from: 12_000) / 0.3
    let pass = level(run(StockFlangerDSP(), F, still, seconds: 1, input: sine(1000)).0, 1000, from: 12_000) / 0.3
    line(db(notch) < -30, "1 ms at MIX 100: 500 Hz cut \(f1(db(notch))) dB (below −30)")
    line(abs(db(pass)) < 1, "1 ms at MIX 100: 1 kHz \(f1(db(pass))) dB (within 1 dB of the input)")
    var inv = still; inv["flanger.invert"] = 1
    let invNotch = level(run(StockFlangerDSP(), F, inv, seconds: 1, input: sine(1000)).0, 1000, from: 12_000) / 0.3
    let invPass = level(run(StockFlangerDSP(), F, inv, seconds: 1, input: sine(500)).0, 500, from: 12_000) / 0.3
    line(db(invNotch) < -30 && abs(db(invPass)) < 1, "INVERT moves the comb: 1 kHz \(f1(db(invNotch))) dB, 500 Hz \(f1(db(invPass))) dB")
    // Feedback sharpens the comb: the 1 kHz peak rises over the 750 Hz trough between teeth.
    var fb = still; fb["flanger.feedback"] = 80
    let peakFB = level(run(StockFlangerDSP(), F, fb, seconds: 1, input: sine(1000, 0.05)).0, 1000, from: 24_000)
    let troughFB = level(run(StockFlangerDSP(), F, fb, seconds: 1, input: sine(750, 0.05)).0, 750, from: 24_000)
    line(db(peakFB / troughFB) > 12, "FEEDBACK 80 %: the comb's peak stands \(f1(db(peakFB / troughFB))) dB over the trough (over 12)")
    for v in [-95.0, 95.0] {
        let out = run(StockFlangerDSP(), F, ["flanger.feedback": v, "flanger.depth": 100, "flanger.rate": 3], seconds: 4, input: noise(0.5))
        let p = max(peak(out.0), peak(out.1))
        line(p.isFinite && p < 6, "FEEDBACK \(Int(v)) %, full sweep, loud noise: peak \(f1(Double(p))) (bounded under 6)")
    }
    line(abs(StockFlanger.delayMs(centre: 1.5, depth: 1, lfo: 1) - 12) < 1e-9 && abs(StockFlanger.delayMs(centre: 1.5, depth: 1, lfo: -1) - 0.1875) < 1e-9,
         "DEPTH 100 % sweeps the delay three octaves either way (1.5 ms: 0.19 … 12 ms)")
    let syncInc = ModLFO.increment(rateHz: 5, sync: true, division: TempoSync.index("1 BAR"), sampleRate: rate)
    line(abs(syncInc * rate - 0.5) < 1e-9, "SYNC at 120 BPM: 1 BAR = \(f1(syncInc * rate)) Hz (0.5 Hz), RATE ignored")
    let mono = run(StockFlangerDSP(), F, ["flanger.stereo": 0], seconds: 1, input: noise())
    let wide = run(StockFlangerDSP(), F, ["flanger.stereo": 180], seconds: 1, input: noise())
    let monoDiff = zip(mono.0, mono.1).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
    let wideDiff = rms(zip(wide.0, wide.1).map { $0 - $1 }, from: 4800)
    line(monoDiff < 1e-6 && wideDiff > 0.02, "STEREO PHASE 0° keeps a mono input mono (\(monoDiff)); 180° opens it (side \(f1(db(wideDiff))) dB)")
    let quiet = run(StockFlangerDSP(), F, ["flanger.output": -12], seconds: 0.5, input: sine(440))
    let loud = run(StockFlangerDSP(), F, ["flanger.output": 0], seconds: 0.5, input: sine(440))
    line(abs(db(rms(quiet.0, from: 4800) / rms(loud.0, from: 4800)) + 12) < 0.3, "OUTPUT −12 dB lowers the output 12 dB")
    let c = cpu({ StockFlangerDSP() }, F, ["flanger.depth": 100, "flanger.rate": 2])
    line(c < 2, "CPU \(String(format: "%.2f", c)) % of one core (under 2 %)")
}

/// Where a phaser stage set to `corner` turns by `theta` (pre-warped first-order all-pass).
func notchHz(_ corner: Double, _ theta: Double) -> Double { rate / Double.pi * atan(tan(Double.pi * corner / rate) * tan(theta)) }

// MARK: PHASER
print("PHASER")
do {
    let P = StockPhaser.ix
    let still: [String: Double] = ["phaser.depth": 0, "phaser.rate": 0.02, "phaser.feedback": 0, "phaser.centre": 1000, "phaser.mix": 100]
    let x = noise()
    line(exactDry(run(StockPhaserDSP(), P, ["phaser.mix": 0], seconds: 0.5, input: x), x) < 1e-6, "MIX 0 passes the input exactly")
    // Two stages: −180° at the corner, a notch there.
    var two = still; two["phaser.stages"] = 0
    let n2 = level(run(StockPhaserDSP(), P, two, seconds: 1, input: sine(1000)).0, 1000, from: 12_000) / 0.3
    line(db(n2) < -30, "2 stages at 1 kHz: notch \(f1(db(n2))) dB (below −30)")
    // Four stages: notches where each stage turns 45° and 135° (0.414 × and 2.414 × the corner), in phase at the corner.
    let four = still
    let fLo = notchHz(1000, Double.pi / 8), fHi = notchHz(1000, 3 * Double.pi / 8)
    let lo = level(run(StockPhaserDSP(), P, four, seconds: 1, input: sine(fLo)).0, fLo, from: 12_000) / 0.3
    let hi = level(run(StockPhaserDSP(), P, four, seconds: 1, input: sine(fHi)).0, fHi, from: 12_000) / 0.3
    let mid = level(run(StockPhaserDSP(), P, four, seconds: 1, input: sine(1000)).0, 1000, from: 12_000) / 0.3
    line(db(lo) < -30 && db(hi) < -30 && abs(db(mid)) < 1, "4 stages: notches at \(Int(fLo)) Hz \(f1(db(lo))) dB and \(Int(fHi)) Hz \(f1(db(hi))) dB, 1 kHz \(f1(db(mid))) dB")
    for s in 0..<StockPhaser.stageNames.count {
        // k stages turn −(2m + 1)·180° (a notch) where each turns (2m + 1)·180° / k: where
        // tan(π f / rate) = tan(π corner / rate) × tan((2m + 1)·90° / k) (the digital all-pass
        // is pre-warped). Every one of the k ÷ 2 notches measured on the DSP.
        let k = StockPhaser.stageCount(s)
        var set = still; set["phaser.stages"] = Double(s)
        var worst = -200.0
        for m in 0..<(k / 2) {
            let f = notchHz(1000, Double(2 * m + 1) * Double.pi / Double(2 * k))
            guard f < 18_000 else { continue }
            let g = level(run(StockPhaserDSP(), P, set, seconds: 0.6, input: sine(f)).0, f, from: 9600) / 0.3
            worst = max(worst, db(g))
        }
        line(worst < -25, "STAGES \(k): all \(k / 2) notches cut, the shallowest \(f1(worst)) dB (below −25)")
    }
    var fb = still; fb["phaser.feedback"] = 80
    let res = level(run(StockPhaserDSP(), P, fb, seconds: 1, input: sine(1000, 0.05)).0, 1000, from: 24_000) / 0.05
    let flat = level(run(StockPhaserDSP(), P, four, seconds: 1, input: sine(1000, 0.05)).0, 1000, from: 24_000) / 0.05
    line(db(res / flat) > 3, "FEEDBACK 80 %: the peak between notches rises \(f1(db(res / flat))) dB (over 3)")
    for v in [-90.0, 90.0] {
        let out = run(StockPhaserDSP(), P, ["phaser.feedback": v, "phaser.depth": 100, "phaser.stages": 5, "phaser.rate": 4], seconds: 4, input: noise(0.5))
        let p = max(peak(out.0), peak(out.1))
        line(p.isFinite && p < 6, "FEEDBACK \(Int(v)) %, 12 stages, full sweep: peak \(f1(Double(p))) (bounded under 6)")
    }
    // The sweep reaches both ends: the corner meter over two seconds at 1 Hz.
    let dsp = StockPhaserDSP()
    dsp.prepare(sampleRate: rate, maximumFrames: 256)
    var values = P.defaults
    for (k, v) in ["phaser.depth": 100.0, "phaser.rate": 1, "phaser.centre": 700] { values[P[k]] = v }
    let buf = UnsafeMutablePointer<Float>.allocate(capacity: 256), buf2 = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    let meters = UnsafeMutablePointer<Float>.allocate(capacity: 64)
    var lowest = Float.infinity, highest: Float = 0
    for _ in 0..<(Int(2 * rate) / 256) {
        for i in 0..<256 { buf[i] = 0.1; buf2[i] = 0.1 }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: buf, right: buf2, frames: 256), KitValues(base: $0.baseAddress!)) }
        dsp.meter(meters)
        lowest = min(lowest, meters[StockPhaser.Meter.left]); highest = max(highest, meters[StockPhaser.Meter.left])
    }
    buf.deallocate(); buf2.deallocate(); meters.deallocate()
    line(lowest < 100 && highest > 5000, "DEPTH 100 % sweeps 700 Hz three octaves either way: \(Int(lowest)) … \(Int(highest)) Hz")
    let c = cpu({ StockPhaserDSP() }, P, ["phaser.stages": 5, "phaser.depth": 100, "phaser.rate": 2])
    line(c < 2, "CPU at 12 stages \(String(format: "%.2f", c)) % of one core (under 2 %)")
}

// MARK: ENSEMBLE
print("ENSEMBLE")
do {
    let E = StockEnsemble.ix
    let x = noise()
    line(exactDry(run(StockEnsembleDSP(), E, ["ensemble.mix": 0], seconds: 0.5, input: x), x) < 1e-6, "MIX 0 passes the input exactly")
    func wetLevel(_ voices: Int) -> Double {
        let out = run(StockEnsembleDSP(), E, ["ensemble.voices": Double(voices), "ensemble.mix": 100], seconds: 1.5, input: x)
        let dry = run(StockEnsembleDSP(), E, ["ensemble.mix": 0], seconds: 1.5, input: x)
        return rms(zip(out.0, dry.0).map { $0 - $1 * Float(1 - 0.5 * MixLaw.wet(1.0)) }, from: 9600)
    }
    let two = wetLevel(2), six = wetLevel(6)
    line(abs(db(six / two)) < 3, "six voices as loud as two: \(f1(db(six / two))) dB apart (within 3)")
    let narrow = run(StockEnsembleDSP(), E, ["ensemble.spread": 0], seconds: 1, input: x)
    let wide = run(StockEnsembleDSP(), E, ["ensemble.spread": 100], seconds: 1, input: x)
    let nDiff = zip(narrow.0, narrow.1).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }
    let wDiff = rms(zip(wide.0, wide.1).map { $0 - $1 }, from: 4800)
    line(nDiff < 1e-5 && wDiff > 0.01, "SPREAD 0 keeps a mono input mono (\(nDiff)); 100 % opens it (side \(f1(db(wDiff))) dB)")
    // The voices move: the wet differs from a still copy of itself.
    let still = run(StockEnsembleDSP(), E, ["ensemble.depth": 0, "ensemble.shimmer": 0, "ensemble.mix": 100], seconds: 1, input: sine(1000))
    let moving = run(StockEnsembleDSP(), E, ["ensemble.depth": 100, "ensemble.shimmer": 100, "ensemble.mix": 100], seconds: 1, input: sine(1000))
    let moved = rms(zip(still.0, moving.0).map { $0 - $1 }, from: 9600)
    line(db(moved) > -40, "DEPTH and SHIMMER move the voices (difference \(f1(db(moved))) dB)")
    // TONE band-limits the wet: 12 kHz is far quieter at 2 kHz TONE than at 16 kHz.
    let dark = level(run(StockEnsembleDSP(), E, ["ensemble.tone": 2000, "ensemble.mix": 100, "ensemble.depth": 0, "ensemble.shimmer": 0, "ensemble.character": 0], seconds: 1, input: sine(12000)).0, 12000, from: 12_000)
    let bright = level(run(StockEnsembleDSP(), E, ["ensemble.tone": 16000, "ensemble.mix": 100, "ensemble.depth": 0, "ensemble.shimmer": 0, "ensemble.character": 0], seconds: 1, input: sine(12000)).0, 12000, from: 12_000)
    line(db(bright / dark) > 4, "TONE 2 kHz takes \(f1(db(bright / dark))) dB more off 12 kHz than 16 kHz")
    let loud = run(StockEnsembleDSP(), E, ["ensemble.voices": 6, "ensemble.character": 1, "ensemble.depth": 100, "ensemble.shimmer": 100], seconds: 2, input: noise(0.9))
    let p = max(peak(loud.0), peak(loud.1))
    line(p.isFinite && p < 4, "BBD, six voices, everything up, loud noise: peak \(f1(Double(p))) (bounded under 4)")
    let c = cpu({ StockEnsembleDSP() }, E, ["ensemble.voices": 6, "ensemble.depth": 100, "ensemble.shimmer": 100])
    line(c < 2, "CPU at six voices \(String(format: "%.2f", c)) % of one core (under 2 %)")
}

// The graph uses the same small-signal transfer function as the real render path. Compare
// measured settled sine levels at frequencies between and near notches, with stationary LFO.
for hz in [100.0, 250, 500, 1100, 2300, 6500, 11000] {
    let amp: Float = 0.002
    let fs = ["flanger.depth":0.0,"flanger.delay":1.5,"flanger.feedback":40,"flanger.highcut":12000,"flanger.mix":100,"flanger.output":0]
    let f = run(StockFlangerDSP(), StockFlanger.ix, fs, seconds:1,input:sine(hz,amp))
    let fd = db(level(f.0,hz,from:24000,n:16384)/Double(amp))
    let wanted = NativeModulationResponse.flanger(hz:hz,rate:rate,delayMs:1.5,feedback:0.4,cutoff:12000,dry:0.5,wet:0.5,output:0)
    line(abs(fd-wanted) < 0.5,"native FLANGER response at \(hz) Hz: predicted \(f1(wanted)), measured \(f1(fd)) dB")
    let ps = ["phaser.depth":0.0,"phaser.centre":700,"phaser.feedback":30,"phaser.stages":1,"phaser.mix":100,"phaser.output":0]
    let a = run(StockPhaserDSP(), StockPhaser.ix, ps, seconds:1,input:sine(hz,amp))
    let ad = db(level(a.0,hz,from:24000,n:16384)/Double(amp))
    let expected = NativeModulationResponse.phaser(hz:hz,rate:rate,coefficient:Double(StockPhaser.coefficient(700,sampleRate:rate)),stages:4,feedback:0.3,dry:0.5,wet:0.5,output:0)
    line(abs(ad-expected) < 0.5,"native PHASER response at \(hz) Hz: predicted \(f1(expected)), measured \(f1(ad)) dB")
}

print(failures == 0 ? "modfx: all passed" : "modfx: \(failures) failed")
exit(failures == 0 ? 0 : 1)
