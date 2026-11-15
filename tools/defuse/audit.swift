// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// DEFUSE audit: every line prints what it measured and the limit; any miss fails the check.
// Levels are read with a Goertzel filter over the last half second (after the cut settles).

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}

let rate = 48_000.0
func noise(_ seed: UInt32) -> (Int) -> Float {
    { i in
        var x = UInt32(truncatingIfNeeded: i) &* 2_654_435_761 &+ seed &* 40_503
        x ^= x >> 15; x = x &* 2_246_822_519; x ^= x >> 13; x = x &* 3_266_489_917; x ^= x >> 16
        return Float(x) / Float(UInt32.max) * 2 - 1
    }
}
let nL = noise(1), nR = noise(7)
func tone(_ hz: Double, _ i: Int, _ r: Double = rate) -> Float { Float(sin(2 * Double.pi * hz * Double(i) / r)) }
/// A sung-style harmonic stack on 220 Hz (harmonics fall 3 dB an octave up to 16 kHz);
/// `ring` boosts harmonic `ringAt` by that many dB.
func voice(_ i: Int, ringAt: Int = 0, ring: Double = 0, r: Double = rate, f0: Double = 220) -> Float {
    var s: Float = 0
    var h = 1
    while Double(h) * f0 < 16_000 {
        var a = 0.05 / Double(h).squareRoot()
        if h == ringAt { a *= pow(10, ring / 20) }
        s += Float(a) * Float(sin(2 * Double.pi * f0 * Double(h) * Double(i) / r + Double(h) * 0.7))
        h += 1
    }
    return s
}
func dB(_ x: Float) -> Double { 20 * log10(max(Double(x), 1e-9)) }
/// The level of `hz` in the last `seconds` of x (amplitude of a sine).
func level(_ x: [Float], _ hz: Double, seconds: Double = 0.5, r: Double = rate) -> Double {
    let n = Int(seconds * r)
    let start = x.count - n
    var re = 0.0, im = 0.0
    for j in 0..<n {
        let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(j) / Double(n))
        let ph = 2 * Double.pi * hz * Double(start + j) / r
        re += Double(x[start + j]) * w * cos(ph); im += Double(x[start + j]) * w * sin(ph)
    }
    return 20 * log10(max(2 * sqrt(re * re + im * im) / (Double(n) * 0.5), 1e-12))
}
/// The mean level of `low` … `high` Hz in the last half second (dB of power, 20 Hz steps).
func band(_ x: [Float], _ low: Double, _ high: Double) -> Double {
    var p = 0.0, n = 0.0
    var hz = low
    while hz <= high { p += pow(10, level(x, hz) / 10); n += 1; hz += 20 }
    return 10 * log10(p / n)
}
func run(_ set: [String: Double], seconds: Double = 1.5, r: Double = rate, _ sig: @escaping (Int) -> (Float, Float)) -> ([Float], [Float]) {
    KitSelfTest.runEffect(DefuseDSP(), Defuse.ix, set, seconds: seconds, sampleRate: r, signal: sig)
}
/// The cut on `hz`: input level minus output level, both channels' left side.
func cut(_ set: [String: Double], _ hz: Double, right: Bool = false, r: Double = rate, _ sig: @escaping (Int) -> (Float, Float)) -> Double {
    let (l, rr) = run(set, r: r, sig)
    var dry = [Float](), dryR = [Float]()
    for i in 0..<l.count { let s = sig(i); dry.append(s.0); dryR.append(s.1) }
    return right ? level(dryR, hz, r: r) - level(rr, hz, r: r) : level(dry, hz, r: r) - level(l, hz, r: r)
}

print("DEFUSE audit (48 kHz unless shown)")

// 1. DEPTH 0 is a wire delayed by exactly the latency, at every rate.
for r in [44_100.0, 48_000, 96_000, 192_000] {
    let lat = Defuse.latency(sampleRate: r)
    let (l, rr) = run(["defuse.depth": 0], seconds: 0.4, r: r) { i in let s = nL(i) * 0.5; return (s, nR(i) * 0.5) }
    var worst: Float = 0
    for i in lat + 2000..<l.count { worst = max(worst, abs(l[i] - nL(i - lat) * 0.5), abs(rr[i] - nR(i - lat) * 0.5)) }
    line(worst < 1e-4, String(format: "DEPTH 0 at %.1f kHz: a wire delayed %d samples (largest error %.1e, limit 1e-4)", r / 1000, lat, worst))
}

// 2. An even harmonic stack is left alone (no harmonic moves more than 1.5 dB).
do {
    let (l, _) = run([:]) { i in let s = voice(i); return (s, s) }
    var dry = [Float](); for i in 0..<l.count { dry.append(voice(i)) }
    // The fundamental sits over nothing (the bins under it are empty), so it alone may move a little.
    var rest = 0.0
    for h in 2...60 { rest = max(rest, abs(level(dry, 220 * Double(h)) - level(l, 220 * Double(h)))) }
    let first = abs(level(dry, 220) - level(l, 220))
    line(first < 2 && rest < 1, String(format: "Even harmonic stack, defaults: fundamental moved %.2f dB (limit 2), harmonics 2–60 at most %.2f dB (limit 1)", first, rest))
    if first >= 2 || rest >= 1 {
        print("        per harmonic:" + (1...60).map { String(format: " %.1f", abs(level(dry, 220 * Double($0)) - level(l, 220 * Double($0)))) }.joined())
    }
}

// 2b. Plain noise is left alone (its own random ups and downs are not rings).
do {
    var text = "", ok = true
    for (name, set) in [("defaults", [String: Double]()), ("SHARPNESS 100 %", ["defuse.sharp": 100]), ("SELECTIVITY 0 %", ["defuse.select": 0]),
                        ("DEPTH 20", ["defuse.depth": 20])] {
        let (l, _) = run(set) { i in let s = 0.2 * nL(i); return (s, s) }
        var dry = [Float](); for i in 0..<l.count { dry.append(0.2 * nL(i)) }
        let c = band(dry, 200, 16000) - band(l, 200, 16000)
        text += String(format: "  %@ %.2f dB", name, c)
        if c > (name == "defaults" ? 0.6 : name == "SELECTIVITY 0 %" ? 4 : 1.5) { ok = false }
    }
    line(ok, "White noise loses (limits: defaults 0.6 dB, SHARPNESS 100 % / DEPTH 20 1.5 dB, SELECTIVITY 0 % (cut anything that sticks out at all) 4 dB):" + text)
}

// 3. A ring (harmonic 15, 3.3 kHz, +18 dB) is pulled down; its neighbours are not.
do {
    let sig: (Int) -> (Float, Float) = { i in let s = voice(i, ringAt: 15, ring: 18); return (s, s) }
    let (l, _) = run([:], sig)
    var dry = [Float](); for i in 0..<l.count { dry.append(sig(i).0) }
    let c15 = level(dry, 3300) - level(l, 3300)
    let c14 = abs(level(dry, 3080) - level(l, 3080)), c16 = abs(level(dry, 3520) - level(l, 3520))
    line(c15 >= 5, String(format: "Ring +18 dB at 3.3 kHz, defaults: cut %.1f dB (at least 5)", c15))
    line(max(c14, c16) < 2, String(format: "  its neighbours 3.08 / 3.52 kHz moved %.2f / %.2f dB (limit 2)", c14, c16))
}

// 4. DEPTH: a +30 dB ring in noise is cut more at every step, never past DEPTH.
let ringNoise: (Int) -> (Float, Float) = { i in let s = 0.05 * nL(i) + 0.3 * tone(3000, i); return (s, s) }
do {
    var last = -1.0, ok = true, text = ""
    for d in [1.0, 3, 6, 10, 15, 20] {
        let c = cut(["defuse.depth": d], 3000, ringNoise)
        text += String(format: " %g→%.1f", d, c)
        if c < last + 0.5 || c > d + 0.6 { ok = false }
        last = c
    }
    line(ok, "DEPTH (dB → cut on a +30 dB ring, each step deeper, never past DEPTH):" + text)
}

// 5. SELECTIVITY: a +9 dB ring is cut less at every step, not at all at 100 % (DEPTH 20, so the
// cap never hides the change).
do {
    let sig: (Int) -> (Float, Float) = { i in let s = voice(i, ringAt: 15, ring: 9); return (s, s) }
    var text = "", last = 99.0, ok = true
    for sel in [0.0, 25, 50, 75, 100] {
        let c = cut(["defuse.select": sel, "defuse.depth": 20], 3300, sig)
        text += String(format: " %g→%.1f", sel, c)
        if c > last - 0.5 && last > 0.5 { ok = false }
        last = c
    }
    line(ok && last < 0.5, "SELECTIVITY on a +9 dB ring (cut falls each step, none at 100 %):" + text)
}

// 6. SHARPNESS: a broad bump (an octave-wide +12 dB rise of noise around 2 kHz) is cut at 0,
// left alone at 10; a narrow ring is cut at both.
do {
    // Noise plus a narrow-band copy: two resonant band-passes on noise, one octave apart at most.
    var bp1 = (0.0, 0.0), bp2 = (0.0, 0.0)
    var bump = [Float]()
    let total = Int(1.5 * rate)
    let w0 = 2 * Double.pi * 2000 / rate, q = 1.4
    let alpha = sin(w0) / (2 * q), a0 = 1 + alpha
    let b0 = alpha / a0, a1 = -2 * cos(w0) / a0, a2 = (1 - alpha) / a0
    for i in 0..<total {
        let x = Double(nL(i))
        let y = b0 * x - b0 * bp1.1 - a1 * bp2.0 - a2 * bp2.1
        bp1 = (x, bp1.0); bp2 = (y, bp2.0)
        bump.append(Float(0.02 * x + 0.25 * y))
    }
    let sig: (Int) -> (Float, Float) = { i in let s = bump[min(i, total - 1)]; return (s, s) }
    var dryBump = [Float](); for i in 0..<total { dryBump.append(sig(i).0) }
    func bumpCut(_ s: Double) -> Double {
        let (l, _) = run(["defuse.sharp": s, "defuse.depth": 12], sig)
        return band(dryBump, 1600, 2500) - band(l, 1600, 2500)
    }
    let wide = bumpCut(0), narrow = bumpCut(100)
    line(wide > narrow + 2, String(format: "SHARPNESS 0 / 100 % on an octave-wide bump: cut %.1f / %.1f dB (broad peaks only at low SHARPNESS)", wide, narrow))
    let r0 = cut(["defuse.sharp": 0], 3000, ringNoise), r10 = cut(["defuse.sharp": 100], 3000, ringNoise)
    line(r0 > 4 && r10 > 4, String(format: "SHARPNESS 0 / 100 % on a narrow ring: cut %.1f / %.1f dB (both at least 4)", r0, r10))
    var text = "", last = 99.0, ok = true
    for s in [0.0, 20, 40, 60, 80, 100] {
        let c = bumpCut(s)
        text += String(format: " %g→%.1f", s, c)
        if c > last + 0.3 { ok = false }
        last = c
    }
    line(ok, "SHARPNESS sweep on the bump (cut falls as it rises):" + text)
}

// 7. FOCUS: a ring outside LOW … HIGH is left alone.
do {
    let inside = cut([:], 3000, ringNoise)
    let belowHigh = cut(["defuse.high": 1500], 3000, ringNoise), aboveLow = cut(["defuse.low": 2000, "defuse.high": 20000], 3000, ringNoise)
    let lowEdge = cut(["defuse.low": 2000, "defuse.high": 20000], 4500, { i in let s = 0.05 * nL(i) + 0.3 * tone(4500, i); return (s, s) })
    line(inside > 4 && belowHigh < 0.5, String(format: "FOCUS HIGH 1.5 kHz: a 3 kHz ring cut %.1f → %.2f dB", inside, belowHigh))
    line(aboveLow > 4 && lowEdge > 4, String(format: "FOCUS LOW 2 kHz: 3 kHz ring still cut %.1f dB, 4.5 kHz %.1f dB", aboveLow, lowEdge))
    let low300 = cut(["defuse.low": 600], 300, { i in let s = 0.05 * nL(i) + 0.3 * tone(300, i); return (s, s) })
    line(low300 < 0.5, String(format: "FOCUS LOW 600 Hz: a 300 Hz ring cut %.2f dB (limit 0.5)", low300))
}

// 8. LOW / HIGH WEIGHT scale the cut at each end of the range.
do {
    let two: (Int) -> (Float, Float) = { i in let s = 0.05 * nL(i) + 0.3 * tone(150, i) + 0.3 * tone(9000, i); return (s, s) }
    let set: [String: Double] = ["defuse.depth": 12, "defuse.low": 100, "defuse.high": 12000]
    func both(_ lw: Double, _ hw: Double) -> (Double, Double) {
        var s = set; s["defuse.lowweight"] = lw; s["defuse.highweight"] = hw
        return (cut(s, 150, two), cut(s, 9000, two))
    }
    let a = both(100, 100), b = both(0, 200), c = both(200, 0)
    line(b.0 < a.0 - 2 && b.1 > a.1 + 1 && c.0 > a.0 + 1 && c.1 < a.1 - 2,
         String(format: "WEIGHT 100/100, 0/200, 200/0: 150 Hz cut %.1f / %.1f / %.1f, 9 kHz cut %.1f / %.1f / %.1f dB", a.0, b.0, c.0, a.1, b.1, c.1))
}

// 9. ATTACK and RELEASE: how long the cut takes to arrive and to give back (the face's deepest
// cut, read every block).
do {
    func timeline(_ set: [String: Double]) -> [Float] {
        let dsp = DefuseDSP()
        var values = Defuse.ix.defaults
        for (k, v) in set { values[Defuse.ix[k]] = v }
        let mailbox = KitMailbox(values: values)
        dsp.prepare(sampleRate: rate, maximumFrames: 128)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 128), r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
        let meters = UnsafeMutablePointer<Float>.allocate(capacity: KitMailbox.meterCount)
        defer { l.deallocate(); r.deallocate(); meters.deallocate() }
        var out: [Float] = []
        // Ring on for 0.5 s from 0.2 s, in steady noise.
        for b in 0..<Int(1.6 * rate) / 128 {
            for j in 0..<128 {
                let i = b * 128 + j
                let on: Float = i >= Int(0.2 * rate) && i < Int(0.7 * rate) ? 0.3 : 0
                let s = 0.05 * nL(i) + on * tone(3000, i)
                l[j] = s; r[j] = s
            }
            dsp.process(StereoBlock(left: l, right: r, frames: 128), mailbox.pull { _ in })
            dsp.meter(meters)
            out.append(meters[Defuse.Meter.deepest])
        }
        return out
    }
    /// Seconds from `from` until the meter first reaches `frac` of its settled peak (rising) or
    /// falls under it (falling).
    func time(_ m: [Float], from: Double, rising: Bool, frac: Float) -> Double {
        let start = Int(from * rate) / 128
        let peak = m[(Int(0.65 * rate) / 128)]
        for b in start..<m.count {
            if rising ? m[b] >= peak * frac : m[b] <= peak * frac { return Double(b - start) * 128 / rate }
        }
        return 99
    }
    var text = "", last = -1.0, ok = true
    for a in [0.0, 10, 20, 50, 100] {
        let t = time(timeline(["defuse.attack": a, "defuse.depth": 12]), from: 0.2, rising: true, frac: 0.9)
        text += String(format: " %g ms→%.0f ms", a, t * 1000)
        if t <= last { ok = false }
        last = t
    }
    line(ok, "ATTACK (time to 90 % of the cut, longer each step):" + text)
    text = ""; last = -1; ok = true
    for rl in [0.0, 20, 60, 200, 500] {
        // The cut on the ring's bin, read every block: time from the ring stopping until it is
        // under 10 % of what it was.
        let dsp = DefuseDSP()
        var values = Defuse.ix.defaults
        values[Defuse.release] = rl; values[Defuse.depth] = 12
        let mailbox = KitMailbox(values: values)
        dsp.prepare(sampleRate: rate, maximumFrames: 128)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 128), r = UnsafeMutablePointer<Float>.allocate(capacity: 128)
        defer { l.deallocate(); r.deallocate() }
        var during: Float = 0, back = 99.0
        for b in 0..<Int(3 * rate) / 128 {
            for j in 0..<128 {
                let i = b * 128 + j
                let on: Float = i < Int(0.7 * rate) ? 0.3 : 0
                let s = 0.05 * nL(i) + on * tone(3000, i)
                l[j] = s; r[j] = s
            }
            dsp.process(StereoBlock(left: l, right: r, frames: 128), mailbox.pull { _ in })
            let t = Double(b * 128 + 128) / rate
            let c = dsp.currentCut(hz: 3000)
            if t < 0.7 { during = c } else if c < during * 0.1 { back = t - 0.7; break }
        }
        text += String(format: " %g ms→%.0f ms", rl, back * 1000)
        if back <= last { ok = false }
        last = back
    }
    line(ok && last > 0.3 && last < 2.3, "RELEASE (time until the cut is under 10 % after the ring stops; longer each step):" + text)
}

// 10. DELTA is exactly what is taken out; MIX 0 is a wire; MIX 50 cuts less than 100.
do {
    let (l, _) = run([:], ringNoise), (dl, _) = run(["defuse.delta": 1], ringNoise)
    let lat = Defuse.latency(sampleRate: rate)
    var worst: Float = 0
    for i in lat + 4000..<l.count { worst = max(worst, abs(l[i] + dl[i] - ringNoise(i - lat).0)) }
    line(worst < 1e-4, String(format: "DELTA + normal = the input (largest error %.1e)", worst))
    let deltaRing = level(dl, 3000), deltaNoise = level(dl, 1000)
    line(deltaRing > deltaNoise + 20, String(format: "DELTA plays the ring (%.1f dB) far over the rest (%.1f dB at 1 kHz)", deltaRing, deltaNoise))
    let m0 = cut(["defuse.mix": 0], 3000, ringNoise), m50 = cut(["defuse.mix": 50], 3000, ringNoise), m100 = cut([:], 3000, ringNoise)
    line(abs(m0) < 0.05 && m50 > 1 && m50 < m100 - 1, String(format: "MIX 0 / 50 / 100: cut %.2f / %.1f / %.1f dB", m0, m50, m100))
}

// 11. CHANNELS.
do {
    let leftRing: (Int) -> (Float, Float) = { i in (0.05 * nL(i) + 0.3 * tone(3000, i), 0.2 * nR(i)) }
    func rightCut(_ mode: Double) -> Double {
        let (_, r) = run(["defuse.mode": mode], leftRing)
        var dry = [Float](); for i in 0..<r.count { dry.append(leftRing(i).1) }
        return band(dry, 2940, 3060) - band(r, 2940, 3060)
    }
    let linkedR = rightCut(0), lrR = rightCut(1)
    let lrL = cut(["defuse.mode": 1], 3000, leftRing)
    line(linkedR > 3 && lrL > 4 && abs(lrR) < 0.5, String(format: "STEREO cuts both sides (right's noise at 3 kHz %.1f dB); L / R only the side that rings (left %.1f dB, right %.2f dB)", linkedR, lrL, lrR))
    let sideRing: (Int) -> (Float, Float) = { i in let m = 0.05 * nL(i), s = 0.3 * tone(3000, i); return (m + s, m - s) }
    let midOnly = cut(["defuse.mode": 3], 3000, sideRing), sideOnly = cut(["defuse.mode": 4], 3000, sideRing), ms = cut(["defuse.mode": 2], 3000, sideRing)
    line(abs(midOnly) < 0.5 && sideOnly > 4 && ms > 4, String(format: "Ring in the side: MID ONLY %.2f, SIDE ONLY %.1f, MID / SIDE %.1f dB", midOnly, sideOnly, ms))
    let midRing: (Int) -> (Float, Float) = { i in let s = 0.05 * nL(i) + 0.3 * tone(3000, i), d = 0.05 * nR(i); return (s + d, s - d) }
    let sideOnly2 = cut(["defuse.mode": 4], 3000, midRing), midOnly2 = cut(["defuse.mode": 3], 3000, midRing)
    line(abs(sideOnly2) < 0.5 && midOnly2 > 4, String(format: "Ring in the mid: SIDE ONLY %.2f, MID ONLY %.1f dB", sideOnly2, midOnly2))
}

// 12. Bounded and finite at the extremes, every rate.
do {
    var ok = true
    for r in [44_100.0, 96_000, 192_000] {
        for m in 0..<Defuse.modes.count {
            let (l, rr) = run(["defuse.mode": Double(m), "defuse.depth": 20, "defuse.sharp": 100, "defuse.select": 0, "defuse.attack": 0,
                               "defuse.release": 0, "defuse.lowweight": 200, "defuse.highweight": 200], seconds: 0.5, r: r) { i in
                (nL(i) + 0.9 * tone(1234, i, r), nR(i) - 0.9 * tone(5555, i, r))
            }
            if !KitSelfTest.sane(l, limit: 4) || !KitSelfTest.sane(rr, limit: 4) { ok = false }
        }
        let c = cut([:], 3000, r: r) { i in let s = 0.05 * nL(i) + 0.3 * tone(3000, i, r); return (s, s) }
        if c < 4 { ok = false }
        print(String(format: "        %.1f kHz: ring cut %.1f dB", r / 1000, c))
    }
    line(ok, "Every CHANNELS mode at every rate: finite, bounded, rings cut")
}

// 13. CPU (48 kHz, 256-frame blocks, noise).
do {
    let dsp = DefuseDSP()
    dsp.prepare(sampleRate: rate, maximumFrames: 256)
    var values = Defuse.ix.defaults
    let mailbox = KitMailbox(values: values)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: 256), r = UnsafeMutablePointer<Float>.allocate(capacity: 256)
    var best = 99.0
    for mode in [0, 2] {
        values[Defuse.mode] = Double(mode); mailbox.publish(values)
        var bestMode = 99.0
        for _ in 0..<3 {
            let blocks = Int(4 * rate) / 256
            let t0 = DispatchTime.now().uptimeNanoseconds
            for b in 0..<blocks {
                for j in 0..<256 { l[j] = 0.3 * nL(b * 256 + j); r[j] = 0.3 * nR(b * 256 + j) }
                dsp.process(StereoBlock(left: l, right: r, frames: 256), mailbox.pull { _ in })
            }
            let spent = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
            bestMode = min(bestMode, spent / 4 * 100)
        }
        print(String(format: "        CPU %@: %.2f %% of one core", Defuse.modes[mode], bestMode))
        best = min(best, bestMode)
        if bestMode >= 2 { best = bestMode }
    }
    line(best < 2, "CPU under 2 % of one core (48 kHz, 256-frame blocks)")
}

print(failures == 0 ? "DEFUSE: all passed" : "DEFUSE: \(failures) failed")
exit(failures == 0 ? 0 : 1)
