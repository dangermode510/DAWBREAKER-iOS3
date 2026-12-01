// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// LOCKSTEP audit: every line prints what it measured and the limit; any miss fails the check.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
setvbuf(stdout, nil, _IOLBF, 0)
typealias P = Lockstep
let rate = 48_000.0
let size = 1 << 17                                  // 2.7 s, circular: no edges to fade

var seed: UInt64 = 0x10C5
func uniform() -> Double {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Double(seed >> 11) / Double(1 << 53)
}
/// One random spectrum (40 Hz to 16 kHz, falling 3 dB an octave) and the sounds made from it:
/// delayed `d` samples (any fraction), phase-turned back by `theta` degrees, flipped if `flip`.
let fft = KitFFT(size: size)
var baseRe = [Float](repeating: 0, count: size), baseIm = baseRe
for f in 1..<(size / 2) {
    let hz = Double(f) * rate / Double(size)
    guard hz >= 40, hz <= 16_000 else { continue }
    let a = 1 / hz.squareRoot(), ph = 2 * Double.pi * uniform()
    baseRe[f] = Float(a * cos(ph)); baseIm[f] = Float(a * sin(ph))
    baseRe[size - f] = baseRe[f]; baseIm[size - f] = -baseIm[f]
}
func sound(delay d: Double = 0, theta: Double = 0, flip: Bool = false, shape: ((Double) -> (Double, Double))? = nil) -> [Float] {
    var re = baseRe, im = baseIm
    for f in 1..<(size / 2) where re[f] != 0 || im[f] != 0 {
        let w = 2 * Double.pi * Double(f) / Double(size)
        var phi = -w * d - theta * Double.pi / 180, gain = flip ? -1.0 : 1.0
        if let shape { let (g, p) = shape(Double(f) * rate / Double(size)); gain *= g; phi += p }
        let c = Float(gain * cos(phi)), s = Float(gain * sin(phi))
        let r = re[f] * c - im[f] * s, i = re[f] * s + im[f] * c
        re[f] = r; im[f] = i; re[size - f] = r; im[size - f] = -i
    }
    re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: true) } }
    let k = 0.5 / basePeak
    return re.map { $0 * k }
}
let basePeak: Float = {
    var p: Float = 0, re = baseRe, im = baseIm
    re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { i in fft.transform(r.baseAddress!, i.baseAddress!, inverse: true) } }
    for x in re { p = max(p, abs(x)) }
    return p
}()
let key = sound()
/// Unrelated noise as loud as the sound (a second microphone hearing other things too).
let otherNoise: [Float] = {
    var s: UInt64 = 77
    return (0..<48_000).map { _ in s = s &* 6364136223846793005 &+ 1442695040888963407; return Float(Int64(bitPattern: s >> 11) % 1_000_000) / 1_000_000 * 0.17 }
}()

/// Runs `track` (mono, both sides) through LOCKSTEP with `keyIn` on the sidechain.
func run(_ set: [String: Double], _ track: [Float], key keyIn: [Float]?, dsp given: LockstepDSP? = nil, block: Int = 256) -> (out: [Float], meter: [Float]) {
    let dsp = given ?? LockstepDSP()
    if given == nil { dsp.prepare(sampleRate: rate, maximumFrames: block) }
    var values = P.ix.defaults
    for (k, v) in set { values[P.ix[k]] = v }
    var out = [Float](repeating: 0, count: track.count)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    let kb = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { l.deallocate(); r.deallocate(); kb.deallocate() }
    var at = 0
    while at < track.count {
        let n = min(block, track.count - at)
        for i in 0..<n { l[i] = track[at + i]; r[i] = track[at + i]; kb[i] = keyIn?[at + i] ?? 0 }
        dsp.setSidechain(left: keyIn == nil ? nil : UnsafePointer(kb), right: keyIn == nil ? nil : UnsafePointer(kb), frames: keyIn == nil ? 0 : n)
        values.withUnsafeBufferPointer { dsp.process(StereoBlock(left: l, right: r, frames: n), KitValues(base: $0.baseAddress!)) }
        for i in 0..<n { out[at + i] = 0.5 * (l[i] + r[i]) }
        at += n
    }
    let m = UnsafeMutablePointer<Float>.allocate(capacity: 64); defer { m.deallocate() }
    m.initialize(repeating: 0, count: 64)
    dsp.meter(m)
    return (out, Array(UnsafeBufferPointer(start: m, count: 4)))
}
/// Where `y` matches `x` best, to a fraction of a sample (y[i] ≈ x[i − lag]), searched 0…maxLag.
func lagOf(_ y: [Float], _ x: [Float], maxLag: Int, from: Int) -> Double {
    func c(_ L: Int) -> Double {
        var s = 0.0
        for i in from..<(y.count - 1) where i - L >= 0 { s += Double(y[i]) * Double(x[i - L]) }
        return s
    }
    var best = 0, top = -Double.infinity
    for L in 0...maxLag { let v = c(L); if v > top { top = v; best = L } }
    let y0 = c(best - 1), y2 = c(best + 1), bend = y0 - 2 * top + y2
    return Double(best) + (bend < 0 ? 0.5 * (y0 - y2) / bend : 0)
}
let lat = P.latency(rate)

print("LOCKSTEP audit (48 kHz)")
do {
    // 1. Latency: at DELAY 0 the output is the input `latency` samples later, nothing else.
    let (y, _) = run([:], key, key: nil)
    var err: Float = 0
    for i in lat..<key.count { err = max(err, abs(y[i] - key[i - lat])) }
    line(err < 1e-5 && lat == 480 + 1023, String(format: "DELAY 0: the input %d samples late (the reported latency), within %.1e", lat, err))
    // 2. DELAY moves by exactly what it reads, fractions too.
    var worst = 0.0
    for ms in [-7.3, -0.0104, 2.5, 9.9] {
        let (y, _) = run(["ls.delay": ms], key, key: nil)
        let want = Double(lat) + ms * 48
        let got = lagOf(y, key, maxLag: lat + 480, from: 2 * lat + 960)
        worst = max(worst, abs(got - want))
    }
    line(worst < 0.05, String(format: "DELAY −7.3 / −0.01 / +2.5 / +9.9 ms moves the sound by what it reads, within %.3f samples (0.05)", worst))
}
do {
    // 3–7. ANALYZE.
    func found(_ t: [Float], _ k: [Float] = key) -> Lockstep.Found? { Lockstep.analyse(track: Array(t[0..<65_536]), key: Array(k[0..<65_536]), rate: rate) }
    var worst = 0.0
    for d in [37.0, -121.0, 12.4, -3.73, 0.0, 455.5] {
        guard let f = found(sound(delay: d)) else { worst = .infinity; continue }
        worst = max(worst, abs(f.delayMs * 48 + d))
    }
    line(worst < 0.1, String(format: "ANALYZE finds 37, −121, 12.4, −3.73, 0 and 455.5 samples apart, within %.3f samples (0.1)", worst))
    let f1 = found(sound(delay: 20, flip: true))
    line(f1 != nil && f1!.invert && abs(f1!.rotateDegrees) < 3 && abs(f1!.delayMs * 48 + 20) < 0.1,
         String(format: "ANALYZE on a flipped copy 20 samples late: INVERT %@, ROTATE %.1f° (±3), DELAY %.2f samples (−20 ± 0.1)",
                f1?.invert == true ? "on" : "off", f1?.rotateDegrees ?? 0, (f1?.delayMs ?? 0) * 48))
    // ROTATE θ with INVERT is the same as θ ± 180° without, so the turn is judged as one angle.
    func angleOff(_ f: Lockstep.Found, _ want: Double) -> Double {
        let d = (f.rotateDegrees + (f.invert ? 180 : 0) - want).truncatingRemainder(dividingBy: 360)
        return abs(d > 180 ? d - 360 : d < -180 ? d + 360 : d)
    }
    var rotWorst = 0.0, lagWorst = 0.0
    for th in [30.0, -60.0, 90.0, 175.0] {
        guard let f = found(sound(delay: 10, theta: th)) else { rotWorst = .infinity; continue }
        rotWorst = max(rotWorst, angleOff(f, -th)); lagWorst = max(lagWorst, abs(f.delayMs * 48 + 10))
    }
    line(rotWorst < 3 && lagWorst < 0.15, String(format: "ANALYZE on copies turned 30°, −60°, 90°, 175° (10 samples late): the turn within %.2f° (3), DELAY within %.3f samples (0.15)", rotWorst, lagWorst))
    let f2 = found(sound(delay: -5, theta: 130))
    line(f2 != nil && f2!.invert && abs(f2!.rotateDegrees - 50) < 3,
         String(format: "a copy turned 130° reads as INVERT on and ROTATE %.1f° (50 ± 3)", f2?.rotateDegrees ?? 0))
    // Under noise on the track (as from a second microphone hearing other things too), 0 dB.
    var noisy = sound(delay: 213.3)
    for i in noisy.indices { noisy[i] += otherNoise[i % otherNoise.count] }
    let f3 = found(noisy)
    line(f3 != nil && abs(f3!.delayMs * 48 + 213.3) < 0.3, String(format: "with as much unrelated noise as sound on the track: DELAY %.2f samples (−213.3 ± 0.3)", (f3?.delayMs ?? 0) * 48))
    line(Lockstep.analyse(track: [Float](repeating: 0, count: 65_536), key: key.prefix(65_536).map { $0 }, rate: rate) == nil
         && Lockstep.analyse(track: Array(key[0..<1000]), key: Array(key[0..<1000]), rate: rate) == nil,
         "silence or under 2048 samples: ANALYZE finds nothing and leaves the settings alone")
}
do {
    // 8. End to end: the capture, ANALYZE, the settings applied; the live correlation meter.
    func endToEnd(_ track: [Float]) -> (before: Float, after: Float, delayOnly: Float, found: Lockstep.Found?) {
        let dsp = LockstepDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
        let cap = LockstepCapture(); dsp.take(cap)
        let (_, m0) = run([:], track, key: key, dsp: dsp)
        let (t, k) = cap.read(65_536)
        guard let f = Lockstep.analyse(track: t, key: k, rate: rate) else { return (m0[0], 0, 0, nil) }
        let full: [String: Double] = ["ls.delay": f.delayMs, "ls.invert": f.invert ? 1 : 0, "ls.rotate": f.rotateDegrees]
        let (_, m1) = run(full, track, key: key)
        let (_, m2) = run(["ls.delay": f.delayMs], track, key: key)
        return (m0[0], m1[0], m2[0], f)
    }
    let a = endToEnd(sound(delay: 96.6, theta: 140))
    line(a.after > 0.99 && a.before < 0.5, String(format: "a copy 2 ms late and turned 140°: the two sum %.3f alike before, %.3f after ANALYZE (0.99)", a.before, a.after))
    // A bass DI and its amp: the amp rolls off above 2 kHz (2 poles) and below 80 Hz (1 pole), 2.1 ms later.
    let amp = sound(delay: 100.8, shape: { hz in
        let lp = 1 / (1 + pow(hz / 2000, 4)).squareRoot(), lpPhase = -atan2(1.414 * hz / 2000, 1 - pow(hz / 2000, 2))
        let hp = (hz / 80) / (1 + pow(hz / 80, 2)).squareRoot(), hpPhase = atan(80 / hz)
        return (lp * hp, lpPhase + hpPhase)
    })
    let b = endToEnd(amp)
    // The best any DELAY and turn can do here, worked out on the spectrum: for a DELAY of d
    // samples the sum's match is largest at the turn arg Z(d), where it is |Z(d)| / √(E_T·E_K),
    // Z(d) = Σ T·K*·e^(−jωd) over positive frequencies. Searched every 0.05 sample around 2.1 ms.
    var tRe = [Double](), tIm = [Double](), kRe = [Double](), kIm = [Double](), om = [Double]()
    var eT = 0.0, eK = 0.0
    for f in 1..<(size / 2) where baseRe[f] != 0 || baseIm[f] != 0 {
        let hz = Double(f) * rate / Double(size), w = 2 * Double.pi * Double(f) / Double(size)
        let lp = 1 / (1 + pow(hz / 2000, 4)).squareRoot(), lpPhase = -atan2(1.414 * hz / 2000, 1 - pow(hz / 2000, 2))
        let hp = (hz / 80) / (1 + pow(hz / 80, 2)).squareRoot(), hpPhase = atan(80 / hz)
        let g = lp * hp, ph = lpPhase + hpPhase - w * 100.8
        let kr = Double(baseRe[f]), ki = Double(baseIm[f])
        tRe.append(g * (kr * cos(ph) - ki * sin(ph))); tIm.append(g * (kr * sin(ph) + ki * cos(ph)))
        kRe.append(kr); kIm.append(ki); om.append(w)
        eT += g * g * (kr * kr + ki * ki); eK += kr * kr + ki * ki
    }
    var bestMatch = 0.0, bestD = 0.0
    for step in -960...960 {
        let d = -100.8 + Double(step) * 0.05
        var zr = 0.0, zi = 0.0
        for i in om.indices {
            // T·K*
            let pr = tRe[i] * kRe[i] + tIm[i] * kIm[i], pi = tIm[i] * kRe[i] - tRe[i] * kIm[i]
            let c = cos(-om[i] * d), s = sin(-om[i] * d)
            zr += pr * c - pi * s; zi += pr * s + pi * c
        }
        let m = (zr * zr + zi * zi).squareRoot() / (eT * eK).squareRoot()
        if m > bestMatch { bestMatch = m; bestD = d }
    }
    let fd = (b.found?.delayMs ?? 0) * 48
    line(b.after >= Float(bestMatch) - 0.01 && abs(fd - bestD) < 1,
         String(format: "a bass's DI and its amp (2.1 ms, filtered): alike %.3f before, %.3f with DELAY alone, %.3f with DELAY and ROTATE; the best any setting can do: %.3f at %.2f samples (ANALYZE: %.2f)",
                b.before, b.delayOnly, b.after, bestMatch, bestD, fd))
}
do {
    // 9. Ends, silence, steps.
    var ok = true
    for p in 0..<P.params.count {
        for end in [P.params[p].spec.minimum, P.params[p].spec.maximum] {
            let (y, _) = run([P.params[p].spec.id.rawValue: end], Array(key[0..<24_000]), key: key)
            if !y.allSatisfy({ $0.isFinite && abs($0) < 2 }) { ok = false; print("    \(P.params[p].spec.id.rawValue) = \(end)") }
        }
    }
    line(ok, "every setting at both ends stays finite and in range")
    let (s, _) = run(["ls.rotate": 45, "ls.delay": 3], [Float](repeating: 0, count: 24_000), key: nil)
    line(s.allSatisfy { $0 == 0 }, "silence in, silence out")
    // Moving DELAY 0 → 8 ms on a held 200 Hz tone glides: no step bigger than the tone's own.
    let tone = (0..<48_000).map { Float(0.5 * sin(2 * Double.pi * 200 * Double($0) / rate)) }
    let dsp = LockstepDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
    _ = run([:], Array(tone[0..<24_000]), key: nil, dsp: dsp)
    let (g, _) = run(["ls.delay": 8, "ls.rotate": 60, "ls.invert": 1], Array(tone[24_000...]), key: nil, dsp: dsp)
    var step: Float = 0
    for i in 1..<g.count { step = max(step, abs(g[i] - g[i - 1])) }
    let own = Float(0.5 * 2 * Double.pi * 200 / rate)
    line(step < own * 1.6, String(format: "turning DELAY, ROTATE and INVERT at once mid-tone: largest step %.4f (tone's own %.4f; under 1.6×)", step, own))
}
do {
    // 10. CPU, ROTATE on (the turner running), stereo, with the key.
    let dsp = LockstepDSP(); dsp.prepare(sampleRate: rate, maximumFrames: 256)
    let ten = (0..<Int(10 * rate)).map { key[$0 % key.count] }
    let set: [String: Double] = ["ls.delay": -3.3, "ls.rotate": 35]
    _ = run(set, Array(ten[0..<48_000]), key: ten, dsp: dsp)
    let t0 = DispatchTime.now().uptimeNanoseconds
    _ = run(set, ten, key: ten, dsp: dsp)
    let pct = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / 10 * 100
    line(pct < 2, String(format: "CPU, ROTATE on, stereo, with the key: %.2f %% of one core (< 2)", pct))
}
print(failures == 0 ? "LOCKSTEP: all lines pass" : "LOCKSTEP: \(failures) line(s) fail")
exit(failures == 0 ? 0 : 1)
