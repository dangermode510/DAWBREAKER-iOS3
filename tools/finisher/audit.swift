// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// FINISHER mastering modules audit: every line prints what it measured and the limit; any miss
// fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
let rate = 48_000.0
typealias S = FinisherSuite

var seed: UInt64 = 0xF1A2
func white() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int64(bitPattern: seed >> 11) % 2_000_000) / 1_000_000 - 1
}
func sine(_ hz: Double, _ amp: Float, seconds: Double, phase: Double = 0) -> [Float] {
    (0..<Int(seconds * rate)).map { amp * Float(sin(2 * Double.pi * hz * Double($0) / rate + phase)) }
}
/// A song: hits every quarter second, a bass line, a pad; 8 s loud, 8 s 8 dB quieter.
func song(seconds: Double, level: Float) -> ([Float], [Float]) {
    seed = 0x5EED
    let n = Int(seconds * rate)
    var l = [Float](repeating: 0, count: n), r = l
    var lp: Float = 0
    for i in 0..<n {
        let t = Double(i) / rate
        let section: Float = Int(t / 8) % 2 == 0 ? 1 : 0.4
        let beat = t.truncatingRemainder(dividingBy: 0.25), beatN = Int(t / 0.25)
        let hitEnv = Float(exp(-beat / 0.04))
        lp += 0.3 * (white() - lp)
        var x = 0.5 * hitEnv * (beatN % 2 == 0 ? Float(sin(2 * Double.pi * 55 * beat * (1 + 2 * exp(-beat / 0.02)))) : lp + 0.4 * white())
        x += 0.25 * Float(sin(2 * Double.pi * [55.0, 65.4, 73.4, 49.0][Int(t / 2) % 4] * t))
        let pad = 0.08 * Float(sin(2 * Double.pi * 220 * t) + sin(2 * Double.pi * 277.2 * t) + sin(2 * Double.pi * 329.6 * t))
        let air = 0.05 * white()
        l[i] = level * section * (x + pad + air); r[i] = level * section * (x + 0.7 * pad - air * 0.5)
    }
    return (l, r)
}

func run(_ set: [String: Double], _ x: ([Float], [Float]), dsp given: FinisherDSP? = nil, block: Int = 256) -> ([Float], [Float]) {
    let dsp = given ?? FinisherDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    var values = Finisher.ix.defaults
    for (k, v) in set { values[Finisher.ix[k]] = v }
    var outL = [Float](repeating: 0, count: x.0.count), outR = outL
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate() }
    var at = 0
    while at < x.0.count {
        let n = min(block, x.0.count - at)
        for i in 0..<n { l[i] = x.0[at + i]; r[i] = x.1[at + i] }
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { outL[at + i] = l[i]; outR[at + i] = r[i] }
        at += n
    }
    return (outL, outR)
}

/// The amplitude of `hz` in the last `seconds` of `x` (a Hann-windowed single-bin DFT).
func amplitude(_ x: [Float], _ hz: Double, seconds: Double = 0.5) -> Double {
    let n = Int(seconds * rate), start = x.count - n
    var re = 0.0, im = 0.0, wsum = 0.0
    for i in 0..<n {
        let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))
        let ph = 2 * Double.pi * hz * Double(i) / rate
        re += Double(x[start + i]) * w * cos(ph); im += Double(x[start + i]) * w * sin(ph)
        wsum += w
    }
    return 2 * (re * re + im * im).squareRoot() / wsum
}
func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-12)) }
func rms(_ x: [Float], from: Int = 0) -> Double {
    var s = 0.0
    for i in from..<x.count { s += Double(x[i] * x[i]) }
    return (s / Double(max(x.count - from, 1))).squareRoot()
}
/// True peak by 16× windowed-sinc interpolation (64 taps a side): the reference.
func truePeak(_ x: [Float]) -> Double {
    var best = 0.0
    let taps = 64
    for i in taps..<(x.count - taps) {
        best = max(best, Double(abs(x[i])))
        for p in 1..<16 {
            let frac = Double(p) / 16
            var acc = 0.0
            for k in -taps + 1...taps {
                let t = Double(k) - frac
                let w = 0.5 + 0.5 * cos(Double.pi * t / Double(taps))
                acc += Double(x[i + k]) * sin(Double.pi * t) / (Double.pi * t) * w
            }
            best = max(best, abs(acc))
        }
    }
    return best
}
/// Low-passed at 20 kHz (a 255-tap Blackman-windowed sinc).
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
/// Short-term-ish loudness (K-weighted power over the last `seconds`).
func loudness(_ x: ([Float], [Float]), lastSeconds: Double) -> Double {
    var kl = KitKWeight(), kr = KitKWeight()
    kl.set(sampleRate: rate); kr.set(sampleRate: rate)
    let start = x.0.count - Int(lastSeconds * rate)
    var sum = 0.0
    for i in 0..<x.0.count {
        let a = Double(kl.process(x.0[i])), b = Double(kr.process(x.1[i]))
        if i >= start { sum += a * a + b * b }
    }
    return -0.691 + 10 * log10(max(sum / Double(x.0.count - start), 1e-12))
}

print("FINISHER mastering modules audit (48 kHz)")
let neutral: [String: Double] = ["finisher.assist.on": 0, "finisher.max.on": 0]
let latency: Int = { let d = FinisherDSP(); d.prepare(sampleRate: rate, maximumFrames: 256); return d.latencySamples }()

do {
    // The bands sum back flat: every module on at its neutral settings.
    var set = neutral
    set["finisher.dyn.on"] = 1; set["finisher.exc.on"] = 1; set["finisher.img.on"] = 1
    for b in 1...4 { set["finisher.exc.amount\(b)"] = 0 }
    var worst = 0.0
    for hz in [40.0, 120, 300, 650, 1000, 2500, 4000, 6000, 10000, 16000] {
        let x = sine(hz, 0.25, seconds: 1)
        let y = run(set, (x, x))
        worst = max(worst, abs(db(amplitude(y.0, hz) / amplitude(x, hz))), abs(db(amplitude(y.1, hz) / amplitude(x, hz))))
    }
    line(worst < 0.05, String(format: "DYNAMICS, EXCITER and IMAGER on at rest: flat within %.3f dB, 40 Hz to 16 kHz (< 0.05)", worst))
}

do {
    // DYNAMICS: a HIGH MID compressor at −30 dB, 4:1 (PEAK, hard knee) on a −10 dBFS 1.5 kHz sine.
    // The band's own change is read from the meters (the crossovers' skirts let a little of the
    // tone through the LOW MID and HIGH bands, which are left as they are).
    var set = neutral
    set["finisher.dyn.on"] = 1; set["finisher.dyn.detect"] = 0
    set["finisher.dyn.cthr3"] = -30; set["finisher.dyn.cratio3"] = 4; set["finisher.dyn.cknee3"] = 0
    let x = sine(1500, 0.316, seconds: 1.5)
    let meters = UnsafeMutablePointer<Float>.allocate(capacity: KitMailbox.meterCount)
    defer { meters.deallocate() }
    func dynamicsRun(_ set: [String: Double], _ x: ([Float], [Float])) -> (y: ([Float], [Float]), comp: Float, limit: Float, level: Float) {
        let d = FinisherDSP(); d.prepare(sampleRate: rate, maximumFrames: 256)
        let y = run(set, x, dsp: d)
        d.meter(meters)
        return (y, meters[S.Meter.compGR + 2], meters[S.Meter.limitGR + 2], meters[S.Meter.bandLevel + 2])
    }
    let c = dynamicsRun(set, (x, x))
    let want = (c.level + 30) * -0.75
    line(abs(c.comp - want) < 0.5, String(format: "DYNAMICS compressor: the band at %.1f dB through −30 dB 4:1 comes down %.1f dB (%.1f ± 0.5)", c.level, -c.comp, -want))
    let cut = db(amplitude(c.y.0, 1500) / amplitude(x, 1500))
    line(cut < -10, String(format: "…the tone comes out %.1f dB down, skirts of the other bands included (more than 10)", -cut))
    let low = sine(60, 0.316, seconds: 1.5)
    let yl = run(set, (low, low))
    let keep = db(amplitude(yl.0, 60) / amplitude(low, 60))
    line(abs(keep) < 0.1, String(format: "…and leaves the LOW band alone: 60 Hz moves %.2f dB (< 0.1)", keep))
    // The limiter after it: LIMIT at −20 dB, 20:1.
    var lim = set
    lim["finisher.dyn.cthr3"] = 0; lim["finisher.dyn.lthr3"] = -20; lim["finisher.dyn.lratio3"] = 20; lim["finisher.dyn.lknee3"] = 0
    let li = dynamicsRun(lim, (x, x))
    let wantL = (li.level + 20) * -0.95
    line(abs(li.limit - wantL) < 0.5, String(format: "DYNAMICS limiter: the band at %.1f dB through −20 dB 20:1 comes down %.1f dB (%.1f ± 0.5)", li.level, -li.limit, -wantL))
    // PARALLEL 50 %: half the squeeze comes back.
    var par = set; par["finisher.dyn.par3"] = 50
    let yp = run(par, (x, x))
    let parCut = db(amplitude(yp.0, 1500) / amplitude(x, 1500))
    line(parCut > cut + 4 && parCut < -3, String(format: "PARALLEL 50 %%: %.1f dB instead of %.1f", parCut, cut))
    // MID / SIDE: a sound only in the sides is compressed by its own level, the middle untouched.
    var ms = set; ms["finisher.dyn.mode"] = 1
    let side = sine(1500, 0.316, seconds: 1.5), mid = sine(1700, 0.01, seconds: 1.5)
    let msL = zip(mid, side).map { $0 + $1 }, msR = zip(mid, side).map { $0 - $1 }
    let yms = run(ms, (msL, msR))
    let sideOut = zip(yms.0, yms.1).map { ($0 - $1) * 0.5 }, midOut = zip(yms.0, yms.1).map { ($0 + $1) * 0.5 }
    let sideCut = db(amplitude(sideOut, 1500) / 0.316), midMove = db(amplitude(midOut, 1700) / 0.01)
    line(sideCut < -12 && abs(midMove) < 0.5, String(format: "MID / SIDE: the loud sides come down %.1f dB, the quiet middle moves %.2f dB", -sideCut, midMove))
    // SOLO: only the lit band plays.
    var solo = neutral; solo["finisher.dyn.on"] = 1; solo["finisher.dyn.solo1"] = 1
    let ys = run(solo, (x, x))
    let gone = db(amplitude(ys.0, 1500) / amplitude(x, 1500))
    line(gone < -40, String(format: "SOLO LOW: a 1.5 kHz sine falls %.0f dB (under −40)", gone))
}

do {
    // EXCITER: a 2 kHz sine in HIGH MID, AMOUNT 2.5 (12 dB of drive), MIX 100 %, TUBE: a second harmonic appears.
    var set = neutral
    set["finisher.exc.on"] = 1; set["finisher.exc.amount3"] = 2.5; set["finisher.exc.mix3"] = 100; set["finisher.exc.type3"] = 1
    for b in [1, 2, 4] { set["finisher.exc.amount\(b)"] = 0 }
    let x = sine(2000, 0.25, seconds: 1)
    let y = run(set, (x, x))
    let h2 = db(amplitude(y.0, 4000) / amplitude(y.0, 2000)), h3 = db(amplitude(y.0, 6000) / amplitude(y.0, 2000))
    line(h2 > -30 && h3 > -40, String(format: "EXCITER TUBE adds harmonics: 2nd %.1f dBc, 3rd %.1f dBc", h2, h3))
    let keep = db(amplitude(y.0, 2000) / 0.25)
    line(abs(keep) < 1.5, String(format: "…and keeps the band's level: %.2f dB (± 1.5)", keep))
    // HARD on a 9 kHz sine (HIGH): the 3rd (27 kHz) and 5th harmonics fold to 21 kHz and 3 kHz.
    var hard = neutral
    hard["finisher.exc.on"] = 1; hard["finisher.exc.amount4"] = 8; hard["finisher.exc.mix4"] = 100; hard["finisher.exc.type4"] = 3
    for b in 1...3 { hard["finisher.exc.amount\(b)"] = 0 }
    let x9 = sine(9000, 0.25, seconds: 1)
    let y9 = run(hard, (x9, x9))
    let fold = db(amplitude(y9.0, 3000) / amplitude(y9.0, 9000))
    line(fold < -40, String(format: "EXCITER HARD, AMOUNT 8 at 9 kHz: the folded 5th harmonic (3 kHz) sits %.1f dB under the tone (under −40)", fold))
    // MID ONLY leaves the sides untouched.
    var mo = set; mo["finisher.exc.mode"] = 1
    let sideIn = sine(2000, 0.2, seconds: 1)
    let ym = run(mo, (sideIn, sideIn.map { -$0 }))
    let sideOut = zip(ym.0, ym.1).map { ($0 - $1) * 0.5 }
    let extra = db(amplitude(sideOut, 4000) / amplitude(sideOut, 2000))
    line(extra < -60, String(format: "EXCITER MID ONLY: a sound only in the sides gains no harmonics (2nd %.0f dBc)", extra))
}

do {
    // IMAGER: WIDTH 0 % everywhere makes mono; 200 % doubles the sides.
    var set = neutral
    set["finisher.img.on"] = 1
    for b in 1...4 { set["finisher.img.width\(b)"] = 0 }
    seed = 9
    let n = Int(rate)
    let a = (0..<n).map { _ in 0.2 * white() }, b = (0..<n).map { _ in 0.2 * white() }
    let y = run(set, (a, b))
    let side = zip(y.0, y.1).map { ($0 - $1) * 0.5 }
    let left = db(rms(side, from: n / 2) / rms(y.0, from: n / 2))
    line(left < -50, String(format: "IMAGER WIDTH 0 %%: what is left in the sides %.0f dB (under −50)", left))
    var wide = neutral; wide["finisher.img.on"] = 1
    for b in 1...4 { wide["finisher.img.width\(b)"] = 200 }
    let s = sine(1000, 0.1, seconds: 1)
    let yw = run(wide, (s, s.map { -$0 }))
    let grow = db(amplitude(yw.0, 1000) / 0.1)
    line(abs(grow - 6.02) < 0.1, String(format: "IMAGER WIDTH 200 %%: the sides +%.2f dB (6.02)", grow))
    var lowMono = neutral; lowMono["finisher.img.on"] = 1; lowMono["finisher.img.width1"] = 0
    let bass = sine(50, 0.1, seconds: 1), top = sine(3000, 0.1, seconds: 1)
    let yb = run(lowMono, (bass, bass.map { -$0 }))
    let yt = run(lowMono, (top, top.map { -$0 }))
    line(db(amplitude(yb.0, 50) / 0.1) < -30 && abs(db(amplitude(yt.0, 3000) / 0.1)) < 0.1,
         String(format: "IMAGER LOW 0 %%: wide bass falls %.0f dB, the 3 kHz sides stay (%.2f dB)", db(amplitude(yb.0, 50) / 0.1), db(amplitude(yt.0, 3000) / 0.1)))

    // STEREOIZE: a mono sound gains sides, the mono sum keeps exactly the mid, the bass stays
    // centred, DELAY 0 ms adds nothing and a longer DELAY lags the copy further.
    let mono = (0..<n).map { _ in 0.2 * white() }
    let plain = run(["finisher.img.on": 1].merging(neutral) { a, _ in a }, (mono, mono))
    for (mode, name) in [(0.0, "I"), (1.0, "II")] {
        var st = neutral; st["finisher.img.on"] = 1; st["finisher.img.st.on"] = 1; st["finisher.img.st.delay"] = 8; st["finisher.img.st.mode"] = mode
        let ys = run(st, (mono, mono))
        let sides = zip(ys.0, ys.1).map { ($0 - $1) * 0.5 }, mids = zip(ys.0, ys.1).map { ($0 + $1) * 0.5 }
        let width = db(rms(sides, from: n / 2) / rms(mids, from: n / 2))
        let sumMiss = zip(mids, plain.0).dropFirst(n / 2).map { abs($0 - $1) }.max() ?? 1
        line(width > -14, String(format: "STEREOIZE MODE %@, 8 ms: mono noise gains sides %.1f dB under the mid (over −14)", name, width))
        line(sumMiss < 1e-5, String(format: "…its mono sum is the mid untouched (largest difference %.1e)", sumMiss))
        let lowIn = sine(60, 0.1, seconds: 1)
        let yl = run(st, (lowIn, lowIn))
        let lowSide = db(amplitude(zip(yl.0, yl.1).map { ($0 - $1) * 0.5 }, 60) / 0.1)
        line(lowSide < -20, String(format: "…and a 60 Hz bass stays centred: its sides %.0f dB (under −20)", lowSide))
    }
    do {
        var st = neutral; st["finisher.img.on"] = 1; st["finisher.img.st.on"] = 1; st["finisher.img.st.delay"] = 0
        let y0 = run(st, (mono, mono))
        let side0 = zip(y0.0, y0.1).dropFirst(n / 2).map { abs($0 - $1) }.max() ?? 1
        line(side0 < 1e-5, String(format: "STEREOIZE DELAY 0 ms adds nothing (largest side %.1e)", side0))
        // The made side is the middle's copy, lagging by DELAY: find the lag from a click.
        var click = [Float](repeating: 0, count: n); click[n / 2] = 0.5
        for ms in [2.0, 12.0] {
            st["finisher.img.st.delay"] = ms
            let yc = run(st, (click, click))
            // Against the click as it comes out (the suite's own latency delays both alike).
            let side = zip(yc.0, yc.1).map { abs($0 - $1) }, mid = zip(yc.0, yc.1).map { abs($0 + $1) }
            let peakAt = side.indices.dropFirst(n / 2).max { side[$0] < side[$1] } ?? 0
            let clickAt = mid.indices.dropFirst(n / 2).max { mid[$0] < mid[$1] } ?? 0
            let lagMs = Double(peakAt - clickAt) / rate * 1000
            line(abs(lagMs - ms) < 0.5, String(format: "STEREOIZE DELAY %.0f ms: the made sides lag the middle %.2f ms", ms, lagMs))
        }
    }
}

do {
    // MAXIMIZER: CEILING −1 dB with 15 dB into it, each mode, TRUE PEAK on: the 16× true peak.
    // The song is low-passed at 20 kHz first, as a 48 kHz recording is (a 4× interpolator reads
    // test noise in the last 4 kHz below Nyquist low; tools/truepeak measures that limit apart).
    let x = { (s: ([Float], [Float])) in (band(s.0), band(s.1)) }(song(seconds: 4, level: 0.5))
    var louder: [Double] = []
    for mode in 0..<4 {
        let y = run(["finisher.assist.on": 0, "finisher.gain": 15, "finisher.ceiling": -1, "finisher.max.mode": Double(mode)], x)
        let tail = (Array(y.0[Int(rate)...]), Array(y.1[Int(rate)...]))
        let tp = db(max(truePeak(Array(tail.0.prefix(Int(2 * rate)))), truePeak(Array(tail.1.prefix(Int(2 * rate))))))
        let lufs = loudness(y, lastSeconds: 3)
        louder.append(lufs)
        line(tp <= -1 + 0.15, String(format: "MAXIMIZER %@: true peak %.2f dBTP under CEILING −1 (+0.15), %.1f LUFS", S.maximizerModes[mode], tp, lufs))
    }
    // A 12 kHz sine at 45°: its samples sit 3 dB under its true peak.
    let hi = (0..<Int(rate)).map { i -> Float in
        let fade: Float = i < 480 ? Float(0.5 - 0.5 * cos(Double.pi * Double(i) / 480)) : 1
        return fade * 3.5 * Float(sin(2 * Double.pi * 12_000 * Double(i) / rate + Double.pi / 4))
    }
    let yh = run(["finisher.assist.on": 0, "finisher.ceiling": -1], (hi, hi))
    let tph = db(truePeak(Array(yh.0[Int(0.3 * rate)..<Int(0.6 * rate)])))
    line(tph <= -1 + 0.1, String(format: "MAXIMIZER, a 12 kHz sine at 45° 11 dB over: %.2f dBTP (CEILING −1, +0.1)", tph))
    line(louder[3] > louder[0], String(format: "LOUD is louder than CLEAN: %.1f against %.1f LUFS", louder[3], louder[0]))
    let tr = run(["finisher.assist.on": 0, "finisher.gain": 15, "finisher.ceiling": -1, "finisher.max.transient": 100], x)
    let sp = db(Double(max(tr.0.map { abs($0) }.max()!, tr.1.map { abs($0) }.max()!)))
    line(sp <= -1 + 1e-3, String(format: "TRANSIENT 100 %%: the sample peak stays at %.2f dB (CEILING −1)", sp))
    // Without TRUE PEAK the samples still hold.
    let off = run(["finisher.assist.on": 0, "finisher.gain": 15, "finisher.ceiling": -1, "finisher.max.tp": 0], x)
    let sp2 = db(Double(max(off.0.map { abs($0) }.max()!, off.1.map { abs($0) }.max()!)))
    line(sp2 <= -1 + 1e-3, String(format: "TRUE PEAK off: the samples hold at %.2f dB", sp2))
    // Latency: a quiet click comes out exactly `latencySamples` later, bypassed or not.
    var click = [Float](repeating: 0, count: 2000); click[100] = 0.1
    for on in [1.0, 0.0] {
        let y = run(["finisher.assist.on": 0, "finisher.on": on], (click, click))
        let at = y.0.indices.max { abs(y.0[$0]) < abs(y.0[$1]) }!
        line(at - 100 == latency, "latency \(on == 1 ? "on" : "bypassed"): the click comes out \(at - 100) samples late (reported \(latency))")
    }
}

do {
    // STEREO INDEPENDENCE: a loud left side over a quiet steady right side. Linked, the right
    // side is pulled down with the left; independent, it keeps its level. TRANSIENT acts on
    // attacks only, SUSTAIN on held sound; CEILING holds whatever the setting.
    let n = Int(2 * rate)
    let quietR = sine(330, 0.2, seconds: 2)
    let heldL = sine(110, 2.0, seconds: 2)
    let hitsL = (0..<n).map { i -> Float in
        let t = Double(i % Int(0.25 * rate)) / rate
        return 2.5 * Float(exp(-t / 0.006)) * Float(sin(2 * Double.pi * 90 * t))
    }
    func rightLevel(_ set: [String: Double], _ left: [Float]) -> Double {
        var s: [String: Double] = ["finisher.assist.on": 0, "finisher.ceiling": -1]
        for (k, v) in set { s[k] = v }
        let y = run(s, (left, quietR))
        return db(amplitude(Array(y.1[Int(rate)...]), 330, seconds: 0.9) / 0.2)
    }
    let linkedHeld = rightLevel([:], heldL)
    let sustainHeld = rightLevel(["finisher.max.ind.sustain": 100], heldL)
    let transientHeld = rightLevel(["finisher.max.ind.transient": 100], heldL)
    line(linkedHeld < -6, String(format: "STEREO INDEPENDENCE 0 %%: a loud held left side pulls the quiet right side down %.1f dB (more than 6)", -linkedHeld))
    line(sustainHeld > -0.5, String(format: "…SUSTAIN 100 %%: the right side keeps its level (%.2f dB; within 0.5)", sustainHeld))
    line(abs(transientHeld - linkedHeld) < 1, String(format: "…TRANSIENT 100 %% leaves held sound linked: %.1f dB against %.1f (± 1)", transientHeld, linkedHeld))
    let linkedHits = rightLevel([:], hitsL), transientHits = rightLevel(["finisher.max.ind.transient": 100], hitsL)
    line(linkedHits < -1 && transientHits > linkedHits * 0.5,
         String(format: "…TRANSIENT 100 %%: under left-side hits the right side is pulled down %.1f dB instead of %.1f (under half)", -transientHits, -linkedHits))
    let x = { (s: ([Float], [Float])) in (band(s.0), band(s.1)) }(song(seconds: 4, level: 0.5))
    var worst = -120.0
    for mode in 0..<4 {
        let y = run(["finisher.assist.on": 0, "finisher.gain": 15, "finisher.ceiling": -1, "finisher.max.mode": Double(mode),
                     "finisher.max.ind.transient": 100, "finisher.max.ind.sustain": 60], x)
        worst = max(worst, db(max(truePeak(Array(y.0[Int(rate)..<Int(3 * rate)])), truePeak(Array(y.1[Int(rate)..<Int(3 * rate)])))))
    }
    line(worst <= -1 + 0.15, String(format: "…TRANSIENT 100 %%, SUSTAIN 60 %%, every mode: true peak %.2f dBTP (CEILING −1, +0.15)", worst))
}

do {
    // IMAGER's WIDTH SPECTRUM (the face's analyser): mono reads 0, two unrelated sides 0.5,
    // opposite sides 1; a mono bass under wide highs reads narrow low and wide high; each look
    // costs the main thread under a millisecond.
    func look(_ l: [Float], _ r: [Float]) -> FinisherWidthSpectrum {
        let a = FinisherWidthSpectrum()
        var pairs = [Float](repeating: 0, count: 2 * l.count)
        for i in l.indices { pairs[2 * i] = l[i]; pairs[2 * i + 1] = r[i] }
        pairs.withUnsafeBufferPointer { a.feed($0.baseAddress!, count: l.count) }
        for _ in 0..<40 { a.analyse(sampleRate: rate, seconds: 1.0 / 30) }
        return a
    }
    func mean(_ a: FinisherWidthSpectrum, from lo: Double, to hi: Double) -> Float {
        let bands = (0..<FinisherWidthSpectrum.bandCount).filter { FinisherWidthSpectrum.centreHz($0) >= lo && FinisherWidthSpectrum.centreHz($0) <= hi }
        return bands.reduce(Float(0)) { $0 + a.width[$1] } / Float(bands.count)
    }
    let count = FinisherWidthSpectrum.size
    let noiseA = (0..<count).map { _ in 0.3 * white() }, noiseB = (0..<count).map { _ in 0.3 * white() }
    let mono = mean(look(noiseA, noiseA), from: 30, to: 18_000)
    let wide = mean(look(noiseA, noiseB), from: 200, to: 18_000)
    let flipped = mean(look(noiseA, noiseA.map { -$0 }), from: 30, to: 18_000)
    line(mono < 0.001, String(format: "WIDTH SPECTRUM: mono noise reads %.4f (0)", mono))
    line(abs(wide - 0.5) < 0.08, String(format: "…two unrelated sides read %.2f (0.5 ± 0.08)", wide))
    line(flipped > 0.999, String(format: "…opposite sides read %.4f (1)", flipped))
    let bass = sine(80, 0.5, seconds: Double(count) / rate)
    // Wide noise tilted to the highs (each sample less the one before: −40 dB at 80 Hz).
    let tilt = { (x: [Float]) in x.indices.map { $0 == 0 ? x[0] : x[$0] - x[$0 - 1] } }
    let hiL = tilt(noiseA), hiR = tilt(noiseB)
    let mix = look(zip(bass, hiL).map { $0 + 0.3 * $1 }, zip(bass, hiR).map { $0 + 0.3 * $1 })
    let low = mix.width[(0..<FinisherWidthSpectrum.bandCount).min { abs(FinisherWidthSpectrum.centreHz($0) - 80) < abs(FinisherWidthSpectrum.centreHz($1) - 80) }!]
    let high = mean(mix, from: 2_000, to: 16_000)
    line(low < 0.02 && high > 0.35, String(format: "…a mono 80 Hz bass under wide noise: %.3f at 80 Hz, %.2f from 2 to 16 kHz", low, high))
    let bins = FinisherWidthSpectrum.bins(sampleRate: rate)
    line(bins.allSatisfy { $0.0 >= 1 && $0.1 >= $0.0 && $0.1 < count / 2 }, "…every one of its \(bins.count) bands reads at least one bin")
    let a = FinisherWidthSpectrum()
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<60 { a.analyse(sampleRate: rate, seconds: 1.0 / 30) }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 / 60
    line(ms < 1, String(format: "…one look takes %.2f ms on the main thread (under 1; 30 a second)", ms))
}

do {
    // TARGET LOCK: −10 LUFS from a quiet song within 30 s; GAIN MATCH evens the loudness.
    let x = song(seconds: 30, level: 0.15)
    let quietSong = (Array(x.0.prefix(Int(8 * rate))) + Array(x.0.prefix(Int(8 * rate))) + Array(x.0.prefix(Int(8 * rate))) + Array(x.0.prefix(Int(6 * rate))),
                     Array(x.1.prefix(Int(8 * rate))) + Array(x.1.prefix(Int(8 * rate))) + Array(x.1.prefix(Int(8 * rate))) + Array(x.1.prefix(Int(6 * rate))))
    let dsp = FinisherDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
    let y = run(["finisher.assist.on": 0, "finisher.lock": 1, "finisher.lufs": -10, "finisher.ceiling": -1], quietSong, dsp: dsp)
    let st = loudness(y, lastSeconds: 3)
    line(abs(st + 10) < 1.5, String(format: "TARGET LOCK −10 LUFS: short-term %.1f LUFS after 30 s (ride %+.1f dB; ± 1.5)", st, dsp.lockOffset))
    // The lock comes off: the ride holds (no dip) until LOUDNESS GAIN takes it, then clears.
    let ride = dsp.lockOffset, tail = (Array(quietSong.0.suffix(Int(rate))), Array(quietSong.1.suffix(Int(rate))))
    let held = run(["finisher.assist.on": 0, "finisher.lufs": -10, "finisher.ceiling": -1], tail, dsp: dsp)
    let heldST = loudness(held, lastSeconds: 0.5), heldRide = dsp.lockOffset
    line(heldRide == ride && abs(heldST - st) < 1.5, String(format: "TARGET LOCK off: the ride holds (%+.1f dB of %+.1f; %.1f LUFS)", heldRide, ride, heldST))
    _ = run(["finisher.assist.on": 0, "finisher.lufs": -10, "finisher.ceiling": -1, "finisher.gain": Double(ride)], tail, dsp: dsp)
    line(dsp.lockOffset == 0, String(format: "TARGET LOCK off: written into LOUDNESS GAIN the ride clears (%+.1f dB left)", dsp.lockOffset))
    let base = loudness(quietSong, lastSeconds: 4)
    let gm = run(["finisher.assist.on": 0, "finisher.gain": 10, "finisher.gainmatch": 1], quietSong)
    let matched = loudness(gm, lastSeconds: 4)
    line(abs(matched - base) < 1.5, String(format: "GAIN MATCH: 10 dB into the limiter comes back to %.1f LUFS (in %.1f; ± 1.5)", matched, base))
}

do {
    // CPU: every module on and working, TRUE PEAK, DYNAMICS mid / side with ADAPTIVE, STEREOIZE,
    // STEREO INDEPENDENCE, LISTEN off.
    var set: [String: Double] = ["finisher.gain": 8, "finisher.dyn.on": 1, "finisher.exc.on": 1, "finisher.img.on": 1,
                                 "finisher.dyn.mode": 1, "finisher.dyn.adaptive": 1, "finisher.dyn.auto": 1, "finisher.glue": 50,
                                 "finisher.gainmatch": 1, "finisher.max.transient": 50, "finisher.max.mode": 2,
                                 "finisher.img.st.on": 1, "finisher.max.ind.transient": 50, "finisher.max.ind.sustain": 50]
    for b in 1...4 { set["finisher.dyn.cthr\(b)"] = -24; set["finisher.dyn.lthr\(b)"] = -12; set["finisher.img.width\(b)"] = 80 + Double(b) * 20 }
    let x = song(seconds: 10, level: 0.4)
    let dsp = FinisherDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
    _ = run(set, x, dsp: dsp)
    var best = Double.infinity
    for _ in 0..<3 {
        let t = DispatchTime.now().uptimeNanoseconds
        _ = run(set, x, dsp: dsp)
        best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9 / 10 * 100)
    }
    line(best < 2, String(format: "CPU, every module on and working: %.2f %% of one core (< 2)", best))
    var light = ["finisher.gain": 8.0]
    light["finisher.glue"] = 30
    let d2 = FinisherDSP(); d2.prepare(sampleRate: rate, maximumFrames: 256)
    _ = run(light, x, dsp: d2)
    let t = DispatchTime.now().uptimeNanoseconds
    _ = run(light, x, dsp: d2)
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU as it loads (ASSIST + MAXIMIZER, TRUE PEAK): %.2f %% of one core", pct))
}

do {
    // Insta-Master: the whole song measured, then FINISHER set from it (as it loads, and with
    // DYNAMICS and EXCITER also on) lands on the LOUDNESS TARGET, run for real; a song already
    // louder gets no gain; silence gets nothing.
    func master(_ x: ([Float], [Float]), _ set: [String: Double]) -> Finisher.InstaMaster? {
        var values = Finisher.ix.defaults
        for (k, v) in set { values[Finisher.ix[k]] = v }
        return x.0.withUnsafeBufferPointer { l in x.1.withUnsafeBufferPointer { r in
            let heard = Finisher.hear(left: l.baseAddress!, right: r.baseAddress!, frames: x.0.count, sampleRate: rate)
            return Finisher.instaMaster(heard, values: values, left: l.baseAddress!, right: r.baseAddress!, frames: x.0.count, sampleRate: rate)
        } }
    }
    func integratedLUFS(_ y: ([Float], [Float])) -> Double {
        y.0.withUnsafeBufferPointer { l in y.1.withUnsafeBufferPointer { r in
            Finisher.dynamics(of: Finisher.envelope(left: l.baseAddress!, right: r.baseAddress!, frames: y.0.count, sampleRate: rate)).lufs } }
    }
    let quiet = song(seconds: 20, level: 0.12)
    for (target, aim, extra) in [(1, -14.0, [String: Double]()), (2, -11.0, [:]), (0, -16.0, [:]),
                                 (3, -9.0, ["finisher.dyn.on": 1, "finisher.exc.on": 1])] {
        var set = extra
        set["finisher.target"] = Double(target)
        let t0 = DispatchTime.now().uptimeNanoseconds
        guard let m = master(quiet, set) else { line(false, "INSTA-MASTER \(aim) LUFS: no settings"); continue }
        let seconds = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
        for i in 0..<6 { set["finisher.eq\(i + 1)"] = m.eq[i] }
        set["finisher.gain"] = m.gain; set["finisher.input"] = m.input; set["finisher.lufs"] = m.aimLUFS
        let y = run(set, quiet)
        let out = integratedLUFS(y)
        let peak = 20 * log10(Double(max(y.0.map(abs).max() ?? 0, y.1.map(abs).max() ?? 0)))
        let modules = extra.isEmpty ? "" : " (DYNAMICS + EXCITER on)"
        line(abs(out - aim) <= 0.5,
             String(format: "INSTA-MASTER %.0f LUFS%@: gain %+.1f dB, input %+.1f dB, FINISHER gives %.2f LUFS (target ±0.5); worked out in %.1f s for 20 s of song",
                    aim, modules, m.gain, m.input, out, seconds))
        line(peak <= -0.95, String(format: "INSTA-MASTER %.0f LUFS: peak %.2f dBFS under CEILING -1 dB", aim, peak))
    }
    let loud = song(seconds: 20, level: 0.9)
    let m = master(loud, ["finisher.target": 0, "finisher.glue": 0])
    line(m?.gain == 0, String(format: "INSTA-MASTER: a song already at -15.7 LUFS aimed at -16 gets no gain (gain %+.1f dB)", m?.gain ?? .nan))
    let silent = ([Float](repeating: 0, count: Int(rate * 5)), [Float](repeating: 0, count: Int(rate * 5)))
    line(master(silent, ["finisher.target": 1]) == nil, "INSTA-MASTER: a silent song gets no settings")
}

print(failures == 0 ? "FINISHER: all lines pass" : "FINISHER: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
