// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// PHANTOM audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
AudioRandom.fixedSeed = 0x9A47
typealias P = Phantom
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

/// Runs PHANTOM over `input` for `seconds` with `set` on top of the defaults; `during` may change
/// settings at a frame.
func run(_ set: [String: Double], seconds: Double, rate: Double = 48_000, block: Int = 256, dsp given: PhantomDSP? = nil,
         input: (Int) -> (Float, Float), during: ((Int, inout [Double]) -> Void)? = nil) -> ([Float], [Float]) {
    let resolution = Int(set["ph.res"] ?? 1)
    let dsp = given ?? PhantomDSP.at(resolution: resolution)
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

print("PHANTOM")
do {
    var worstA: Float = 0, worstS: Float = 0
    for k in 0..<20_000 {
        let p = Float(k) / 20_000 * 2 * Float.pi - Float.pi
        let (s, c) = Phantom.sincos(p)
        worstS = max(worstS, abs(s - sinf(p)), abs(c - cosf(p)))
        let y = sinf(Float(k) * 0.37) * Float(k % 7 + 1), x = cosf(Float(k) * 0.91) * Float(k % 5 + 1)
        worstA = max(worstA, abs(Phantom.atan2(y, x) - atan2f(y, x)))
    }
    line(worstA < 2e-5 && worstS < 2e-6, String(format: "the fast phase maths: atan2 within %.1e rad, sin and cos within %.1e", worstA, worstS))
    // The eight-lane versions against the library, including the wrap into −π … π.
    var worstV: Float = 0
    for k in stride(from: 0, to: 20_000, by: 8) {
        var y = Phantom.Lanes(), x = Phantom.Lanes(), p = Phantom.Lanes(), big = Phantom.Lanes()
        for l in 0..<8 {
            let i = Float(k + l)
            y[l] = sinf(i * 0.37) * (Float((k + l) % 7) - 3); x[l] = cosf(i * 0.91) * (Float((k + l) % 5) - 2)
            p[l] = i / 20_000 * 2 * Float.pi - Float.pi; big[l] = (i - 10_000) * 0.013
        }
        let a = Phantom.atan2(y, x), (s, c) = Phantom.sincos(p), w = Phantom.wrap(big)
        for l in 0..<8 {
            // An angle of π and one of −π are the same phase (y = −0 gives −π in the library); a bin
            // with no level has no phase (both give a number; neither is right or wrong), so it is skipped.
            let da = a[l] - atan2f(y[l], x[l])
            let angle = x[l] == 0 && y[l] == 0 ? 0 : abs(da - 2 * Float.pi * (da / (2 * Float.pi)).rounded())
            worstV = max(worstV, angle, abs(s[l] - sinf(p[l])), abs(c[l] - cosf(p[l])))
            let back = w[l] - big[l], turns = back / (2 * Float.pi)
            if abs(w[l]) > Float.pi + 1e-4 || abs(turns - turns.rounded()) > 1e-4 { worstV = 1 }
        }
    }
    line(worstV < 2e-5, String(format: "the same maths eight bins at a time: within %.1e (and the wrap lands in −π … π)", worstV))
}
// Delay and the transparent path.
do {
    var ok = true
    for (rate, mult) in [(44_100.0, 1), (48_000.0, 1), (96_000.0, 2), (192_000.0, 4)] {
        for r in 0..<3 {
            let d = PhantomDSP.at(resolution: r)
            d.prepare(sampleRate: rate, maximumFrames: 512)
            if d.latencySamples != (1024 << r) * mult { ok = false; print("        \(rate) Hz, \(P.resolutions[r]): \(d.latencySamples)") }
        }
    }
    line(ok, "the delay is one frame: FAST 1024, FINE 2048, ULTRA 4096 at 44.1 / 48 kHz, ×2 at 96, ×4 at 192")
    for r in 0..<3 {
        let lag = 1024 << r
        let input = noise()
        let out = run(["ph.res": Double(r)], seconds: 1, input: input)
        let err = delayedError(out, input, lag: lag, from: lag * 2)
        line(err < 1e-4, String(format: "at rest, %@ plays the input back exactly, %d samples late (worst error %.1e, < 1e-4)", P.resolutions[r], lag, err))
    }
    let input = noise()
    let out = run(["ph.mix": 0, "ph.freeze": 1, "ph.pitch": 7, "ph.smear": 80, "ph.atmos": 100, "ph.harm": 60, "ph.decay": 3000], seconds: 1, input: input)
    let err = delayedError(out, input, lag: 2048, from: 4096)
    line(err < 1e-4, String(format: "MIX 0 is the delayed input with every control turned (worst error %.1e)", err))
    let (s, _) = run([:], seconds: 0.5, input: { _ in (0, 0) })
    line(s.allSatisfy { $0 == 0 }, "silence in, silence out")
    var latencyOK = true
    for r in 0..<3 { let d = PhantomDSP(); d.setLatencyValues([Double(r)]); d.prepare(sampleRate: 48_000, maximumFrames: 256); latencyOK = latencyOK && d.latencySamples == 1024 << r }
    line(latencyOK && PhantomDSP().latencyParameters == ["ph.res"], "the engine reads RESOLUTION for the delay (the saved value sets it)")
}
// FREEZE.
do {
    let rate = 48_000.0
    // A 440 Hz tone that stops at 1 s; FREEZE pressed at 0.6 s.
    let tone: (Int) -> (Float, Float) = { i in i < 48_000 ? sine(440)(i) : (0, 0) }
    let (l, _) = run(["ph.fade": 60], seconds: 3, input: tone) { at, v in
        v[P.freeze] = at >= Int(0.6 * rate) && at < Int(2.2 * rate) ? 1 : 0
    }
    let before = level(l, 440, from: 20_000)
    let held = level(l, 440, from: Int(1.4 * rate))
    let after = rms(l, from: Int(2.5 * rate), to: Int(3 * rate))
    line(abs(db(held) - db(before)) < 3, String(format: "FREEZE holds a tone after the input stops: %.1f dB against %.1f dB (within 3)", db(held), db(before)))
    line(db(after) < -70, String(format: "FREEZE off: the held sound goes over FREEZE FADE (then %.0f dB, < −70)", db(after)))
    // Frozen noise stays steady.
    let (n, _) = run(["ph.atmos": 40, "ph.fade": 60], seconds: 3, input: { i in i < 48_000 ? noise()(i) : (0, 0) }) { at, v in
        v[P.freeze] = at >= Int(0.6 * rate) ? 1 : 0
    }
    let a = rms(n, from: Int(1.3 * rate), to: Int(1.8 * rate)), b = rms(n, from: Int(2.4 * rate), to: Int(2.9 * rate))
    let live = rms(n, from: 10_000, to: 40_000)
    line(abs(db(a) - db(b)) < 1.5 && abs(db(a) - db(live)) < 4,
         String(format: "frozen noise plays on steady: %.1f / %.1f dB (live %.1f)", db(a), db(b), db(live)))
    let (f, _) = run(["ph.fade": 1000], seconds: 1.2, input: sine(440)) { at, v in v[P.freeze] = at >= Int(0.2 * rate) ? 1 : 0 }
    var jump: Float = 0
    for i in 1..<f.count { jump = max(jump, abs(f[i] - f[i - 1])) }
    let slope = Float(2 * Double.pi * 440 / rate * 0.3)
    line(jump < slope * 1.6, String(format: "FREEZE FADE crossfades in without a click (largest step %.4f, a 440 Hz sine's own %.4f)", jump, slope))
}
// PITCH.
do {
    var ok = true
    var report = ""
    for (st, hz) in [(12.0, 300.0), (-12.0, 300.0), (7.0, 300.0), (24.0, 200.0), (-24.0, 800.0)] {
        let (l, _) = run(["ph.pitch": st], seconds: 1.5, input: sine(hz))
        let to = hz * pow(2, st / 12)
        let moved = db(level(l, to, from: 30_000, n: 16_384)), left = db(level(l, hz, from: 30_000, n: 16_384))
        report += String(format: " %+.0f: %.1f / %.1f dB;", st, moved, left)
        if !(moved > db(0.3) - 3 && left < moved - 24) { ok = false }
    }
    line(ok, "PITCH moves a tone (level within 3 dB, the old pitch 24 dB under):" + report)
    let (l, _) = run(["ph.pitch": 12, "ph.res": 2], seconds: 1.5, input: sine(110))
    let lowMoved = db(level(l, 220, from: 30_000, n: 16_384))
    line(lowMoved > db(0.3) - 3, String(format: "ULTRA moves a low tone (110 → 220 Hz at %.1f dB)", lowMoved))
}
// DECAY.
do {
    let burst: (Int) -> (Float, Float) = { i in i < 9_600 ? sine(1000)(i) : (0, 0) }
    let (a, _) = run(["ph.decay": 2000], seconds: 1.5, input: burst)
    let (b, _) = run([:], seconds: 1.5, input: burst)
    // DECAY is the time to fall 60 dB: 0.5 s after the tone stops, 2 s leaves it about 15 dB down.
    let tail = db(level(a, 1000, from: 9_600 + 2048 + 24_000, n: 4096)) - db(0.3), none = db(rms(b, from: 9_600 + 4096 + 24_000, to: 72_000))
    line(tail > -22 && tail < -9 && none < -90,
         String(format: "DECAY 2 s keeps a stopped tone's pitch sounding (0.5 s later %.1f dB, −22 … −9; off: %.0f dB)", tail, none))
    let late = db(rms(a, from: 60_000, to: 72_000)), early = db(rms(a, from: 30_000, to: 42_000))
    line(early - late > 10 && early - late < 26, String(format: "and falls 60 dB over DECAY (%.1f dB over 0.625 s, about 19)", early - late))
}
// SMEAR.
do {
    let (a, _) = run([:], seconds: 1, input: sine(2000))
    let (b, _) = run(["ph.smear": 100], seconds: 1, input: sine(2000))
    let side0 = db(level(a, 2250, from: 20_000, n: 16_384)), side1 = db(level(b, 2250, from: 20_000, n: 16_384))
    line(side1 > side0 + 20, String(format: "SMEAR 100 %% spreads a tone over its neighbours (250 Hz away: %.0f → %.0f dB)", side0, side1))
    let (c, _) = run(["ph.smear": 1], seconds: 1, input: sine(2000))
    let side2 = db(level(c, 2250, from: 20_000, n: 16_384))
    line(side2 > side0 + 3, String(format: "SMEAR acts from 1 %% (%.0f dB)", side2))
}
// HARMONICS.
do {
    let mix: (Int) -> (Float, Float) = { i in let s = sine(1000, 0.3)(i).0, n = noise(0.05)(i); return (s + n.0, s + n.1) }
    let (a, _) = run([:], seconds: 1.5, input: mix)
    let (t, _) = run(["ph.harm": 100], seconds: 1.5, input: mix)
    let (z, _) = run(["ph.harm": -100], seconds: 1.5, input: mix)
    func noiseLevel(_ x: [Float]) -> Double { (level(x, 3_700, from: 30_000, n: 16_384) + level(x, 7_300, from: 30_000, n: 16_384) + level(x, 11_900, from: 30_000, n: 16_384)) / 3 }
    let tone0 = db(level(a, 1000, from: 30_000, n: 16_384)), toneT = db(level(t, 1000, from: 30_000, n: 16_384)), toneZ = db(level(z, 1000, from: 30_000, n: 16_384))
    let n0 = db(noiseLevel(a)), nT = db(noiseLevel(t)), nZ = db(noiseLevel(z))
    line(abs(toneT - tone0) < 3 && nT < n0 - 6,
         String(format: "HARMONICS +100 %% keeps the tone (%.1f → %.1f dB) and drops the noise (%.0f → %.0f dB)", tone0, toneT, n0, nT))
    line(toneZ < tone0 - 20 && abs(nZ - n0) < 4,
         String(format: "HARMONICS −100 %% drops the tone (%.1f → %.1f dB) and keeps the noise (%.0f → %.0f dB)", tone0, toneZ, n0, nZ))
}
// ATMOSPHERE.
do {
    let chord: (Int) -> (Float, Float) = { i in let x = sine(220, 0.15)(i).0 + sine(330, 0.15)(i).0 + sine(440, 0.1)(i).0; return (x, x) }
    let (l, r) = run(["ph.atmos": 100], seconds: 1.5, input: chord)
    var sab = 0.0, saa = 0.0, sbb = 0.0
    for i in 30_000..<72_000 { sab += Double(l[i] * r[i]); saa += Double(l[i] * l[i]); sbb += Double(r[i] * r[i]) }
    let corr = sab / sqrt(saa * sbb + 1e-20)
    line(corr < 0.7, String(format: "ATMOSPHERE 100 %% makes a mono chord wide and diffuse (L/R correlation %.2f, < 0.7)", corr))
    let out = run([:], seconds: 2.5, input: chord) { at, v in v[P.atmosphere] = at < 48_000 ? 100 : 0 }
    let err = delayedError(out, chord, lag: 2048, from: Int(2.0 * 48_000))
    line(err < 1e-3, String(format: "ATMOSPHERE back to 0 %%: the drift falls away and the input returns (error %.1e)", err))
    var jump: Float = 0
    for i in (48_000 + 2048)..<(60_000) { jump = max(jump, abs(out.0[i] - out.0[i - 1])) }
    line(jump < 0.2, String(format: "and it returns without a click (largest step %.3f)", jump))
}
// OUTPUT and RESOLUTION changes.
do {
    let (a, _) = run(["ph.output": 6, "ph.atmos": 1], seconds: 1, input: sine(500))
    let (b, _) = run(["ph.atmos": 1], seconds: 1, input: sine(500))
    let d = db(level(a, 500, from: 20_000)) - db(level(b, 500, from: 20_000))
    line(abs(d - 6) < 0.2, String(format: "OUTPUT +6 dB raises the wet by %.2f dB", d))
    let dsp = PhantomDSP.at(resolution: 1)
    dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
    let input = noise()
    _ = run([:], seconds: 0.5, dsp: dsp, input: input)
    dsp.setLatencyValues([2])
    let out = run([:], seconds: 1, dsp: dsp, input: { input($0 + 24_000) })
    let err = delayedError(out, { input($0 + 24_000) }, lag: 4096, from: 8192)
    line(dsp.latencySamples == 4096 && err < 1e-4 && (out.0 + out.1).allSatisfy { $0.isFinite },
         String(format: "a new RESOLUTION starts clean at its own delay (error %.1e)", err))
}
// The actual rack processor, its mailbox tap, and the native analyzer's input path.
do {
    let box = KitMailbox(values: P.ix.defaults)
    let proc = KitEffectProcessor(typeID: P.typeID, index: P.ix, dsp: PhantomDSP(), mailbox: box)
    proc.prepare(sampleRate: 48_000, maximumFrames: 256)
    let a = box.faceTap.open(), b = box.faceTap.open()
    let isolated = KitMailbox(values:P.ix.defaults).faceTap
    let isolatedRings = isolated.open()
    let left = UnsafeMutablePointer<Float>.allocate(capacity:256)
    let right = UnsafeMutablePointer<Float>.allocate(capacity:256)
    let pairs = UnsafeMutablePointer<Float>.allocate(capacity:StereoFieldRing.capacity*2)
    defer { left.deallocate(); right.deallocate(); pairs.deallocate(); isolated.close() }
    let specA = FaceSpectrum(), specB = FaceSpectrum()
    specA.stereoEnergy = true; specB.stereoEnergy = true
    var markA = -1, markB = -1
    var time = 0
    func render(_ sound: Bool, blocks: Int) {
        for _ in 0..<blocks {
            for i in 0..<256 {
                let v = sound ? sine(937.5,0.5)(time+i).0 : 0
                left[i] = v; right[i] = -v
            }
            let block = StereoBlock(left:left,right:right,frames:256)
            proc.process(block)
            proc.observeSlotOutput(block)
            time += 256
            let n = a.input.copyNew(since:&markA,into:pairs,maxPairs:StereoFieldRing.capacity)
            specA.push(pairs,count:n)
            let m = b.input.copyNew(since:&markB,into:pairs,maxPairs:StereoFieldRing.capacity)
            specB.push(pairs,count:m)
        }
    }
    render(true, blocks:32)
    let peak = specA.db.max() ?? -120
    line(abs(peak + 6.02) < 1 && specA.db == specB.db && isolatedRings.input.written == 0,
         "actual rack input: opposite polarity is visible in two independent windows and isolated from other instances")
    let first = a.input.written
    box.faceTap.close()
    var v = P.ix.defaults; v[P.freeze] = 1; box.publish(v)
    render(true,blocks:32)
    let meters = box.readMeters()
    let maxBand = meters.prefix(P.displayBands).enumerated().max(by: {$0.element < $1.element})!
    line(a.input.written > first && maxBand.element > -8 && abs(log2(P.displayHz(maxBand.offset)/937.5)) < 0.2 && meters[P.Meter.frozen] > 0.9,
         "closing first window preserves the second's tap, actual frozen spectrum matches the input frequency and fade")
    render(false,blocks:500)
    line(!specB.hasSound && box.readMeters()[P.Meter.frozen] > 0.9,
         "silence decays live spectrum but preserves DSP hold")
    box.faceTap.close()
}
// Extremes and CPU.
do {
    var ok = true
    for p in P.params.indices {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            var set = ["ph.freeze": 1.0, "ph.atmos": 50]
            set[P.params[p].spec.id.rawValue] = end
            let (x, y) = run(set, seconds: 0.6, input: sine(220, 0.9))
            let bound: Float = P.params[p].spec.id.rawValue == "ph.output" && end > 0 ? 16 : 4
            if !(x + y).allSatisfy({ $0.isFinite && abs($0) < bound }) {
                ok = false
                print("        out of bounds: \(P.params[p].spec.id.rawValue) = \(end), peak \((x + y).map { abs($0) }.max() ?? 0)")
            }
        }
    }
    line(ok, "every setting at both ends stays finite and under 4 (16 at OUTPUT +12 dB)")
    var worst = 0.0, name = ""
    for r in 0..<3 {
        let set: [String: Double] = ["ph.res": Double(r), "ph.freeze": 1, "ph.pitch": 5, "ph.smear": 60, "ph.harm": 40, "ph.atmos": 50, "ph.decay": 1500]
        let dsp = PhantomDSP.at(resolution: r)
        dsp.prepare(sampleRate: 48_000, maximumFrames: 256)
        _ = run(set, seconds: 1, dsp: dsp, input: noise())
        let t0 = DispatchTime.now().uptimeNanoseconds
        _ = run(set, seconds: 10, dsp: dsp, input: noise())
        let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
        print(String(format: "        %@: %.2f %%", P.resolutions[r], pct))
        if pct > worst { worst = pct; name = P.resolutions[r] }
    }
    line(worst < 2, String(format: "CPU, every control working (%@ the busiest): %.2f %% of one core (< 2)", name, worst))
}
print(failures == 0 ? "PHANTOM: all lines pass" : "PHANTOM: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
