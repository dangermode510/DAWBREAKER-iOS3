// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// OPTICAL's audit: every line prints what it measured and the limit it is held to. Published
// figures are held to their stated tolerance; modelling choices to the value the DSP documents.
// A miss fails the check. Nothing here is a hardware measurement: it proves the model does what
// Engine/Kit/OpticalDSP.swift says it does.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
func f1(_ x: Double) -> String { String(format: "%.1f", x) }
func f2(_ x: Double) -> String { String(format: "%.2f", x) }
func f3(_ x: Double) -> String { String(format: "%.3f", x) }

let rate = 48_000.0
func dbfs(_ dbu: Double) -> Double { dbu - 22 }

final class Rig {
    let dsp: OpticalDSP
    var values: [Double]
    let meters = UnsafeMutablePointer<Float>.allocate(capacity: 64)
    let r: Double
    init(rate: Double = rate, _ settings: [String: Double] = [:]) {
        r = rate
        dsp = OpticalDSP()
        values = Optical.ix.defaults
        meters.initialize(repeating: 0, count: 64)
        dsp.prepare(sampleRate: rate, maximumFrames: 4096)
        for (k, v) in settings { set(k, v) }
    }
    func set(_ id: String, _ v: Double) { values[Optical.ix[id]] = v }
    func process(_ l: UnsafeMutablePointer<Float>, _ rr: UnsafeMutablePointer<Float>, _ n: Int) {
        values.withUnsafeBufferPointer { vp in
            dsp.process(StereoBlock(left: l, right: rr, frames: n), KitValues(base: vp.baseAddress!))
        }
        dsp.meter(meters)
    }
    func run(_ l: inout [Float], _ rr: inout [Float], block: Int = 256, each: ((Int) -> Void)? = nil) {
        let n = l.count
        l.withUnsafeMutableBufferPointer { lp in
            rr.withUnsafeMutableBufferPointer { rp in
                var i = 0
                while i < n {
                    let m = min(block, n - i)
                    process(lp.baseAddress! + i, rp.baseAddress! + i, m)
                    each?(i + m)
                    i += m
                }
            }
        }
    }
}

func sine(_ dbRMS: Double, seconds: Double, hz: Double = 1000, r: Double = rate, phase: Int = 0) -> [Float] {
    let a = pow(10, dbRMS / 20) * 2.0.squareRoot()
    return (0..<Int(seconds * r)).map { Float(a * sin(2 * .pi * hz * Double($0 + phase) / r)) }
}
func rmsDB(_ x: ArraySlice<Float>) -> Double {
    var s = 0.0
    for v in x { s += Double(v) * Double(v) }
    return 10 * log10(max(s / Double(max(x.count, 1)), 1e-30))
}
/// Amplitude of `hz` in `x` (Goertzel, Hann-free on whole cycles).
func tone(_ x: ArraySlice<Float>, _ hz: Double, _ r: Double) -> Double {
    let w = 2 * Double.pi * hz / r
    var re = 0.0, im = 0.0, k = 0
    for v in x { re += Double(v) * cos(w * Double(k)); im -= Double(v) * sin(w * Double(k)); k += 1 }
    return 2 * (re * re + im * im).squareRoot() / Double(max(k, 1))
}
func thd(_ x: ArraySlice<Float>, _ hz: Double, _ r: Double) -> (Double, Double, Double) {
    let f = tone(x, hz, r)
    var s = 0.0
    for h in 2...9 where hz * Double(h) < r / 2 { let a = tone(x, hz * Double(h), r); s += a * a }
    return (100 * s.squareRoot() / max(f, 1e-30), 100 * tone(x, 2 * hz, r) / max(f, 1e-30), 100 * tone(x, 3 * hz, r) / max(f, 1e-30))
}

/// Steady reduction (dB) of a 1 kHz sine at `dbu` (RMS), measured as input minus output with
/// GAIN at 0 dB (the amplifier and transformers are flat at 1 kHz, checked below).
func steadyGR(_ rig: Rig, dbu: Double, settle: Double = 1.5, hz: Double = 1000) -> Double {
    rig.dsp.reset()
    var l = sine(dbfs(dbu), seconds: settle + 0.5, hz: hz, r: rig.r), r = l
    rig.run(&l, &r)
    return dbfs(dbu) - rmsDB(l[Int(settle * rig.r)...])
}

/// Reduction (dB) traced every `step` samples (from the cell's gain) through a tone stepping
/// `low` → `high` for `hold` s → `low` for `after` s.
func trace(_ rig: Rig, lowDBu: Double, highDBu: Double, hold: Double, after: Double, before: Double = 0.5, step: Int = 8) -> (t0: Int, t1: Int, gr: [Double]) {
    rig.dsp.reset()
    let r = rig.r
    let n0 = Int(before * r), n1 = n0 + Int(hold * r), n = n1 + Int(after * r)
    var l = [Float](repeating: 0, count: n)
    for i in 0..<n {
        let db = i >= n0 && i < n1 ? highDBu : lowDBu
        l[i] = db < -200 ? 0 : Float(pow(10, dbfs(db) / 20) * 2.0.squareRoot() * sin(2 * .pi * 1000 * Double(i) / r))
    }
    var rr = l
    var gr: [Double] = []
    rig.run(&l, &rr, block: step) { _ in gr.append(-20 * log10(Double(rig.dsp.cellGain))) }
    return (n0 / step, n1 / step, gr)
}
/// Seconds from `from` until the trace first covers 90 % of its change towards `target`.
func time90(_ gr: [Double], from: Int, start: Double, target: Double, step: Int, r: Double) -> Double {
    let goal = start + 0.9 * (target - start)
    for i in from..<gr.count where (target > start ? gr[i] >= goal : gr[i] <= goal) {
        return Double((i - from) * step) / r
    }
    return .infinity
}

print("OPTICAL (tools/optical/audit.swift)")

// MARK: Threshold and ratio (manual: threshold = 1 dB of reduction, +20 … −40 dBu; ratio 2 … 10:1)
print("threshold and ratio")
for t in [20.0, 0, -20, -40] {
    for ratio in [2.0, 4, 10] {
        let rig = Rig(["optical.threshold": t, "optical.ratio": ratio, "optical.timing": 0])
        let gr = steadyGR(rig, dbu: t)
        line(abs(gr - 1) <= 0.2, "THRESHOLD \(f1(t)) dBu, RATIO \(f1(ratio)):1: 1 kHz at threshold reduced \(f2(gr)) dB (1.0 ± 0.2)")
    }
}
for ratio in [2.0, 3, 5, 10] {
    let rig = Rig(["optical.threshold": -20, "optical.ratio": ratio, "optical.timing": 0])
    let a = steadyGR(rig, dbu: 0), b = steadyGR(rig, dbu: 10)
    let outSlope = (10 - (b - a)) / 10, want = 1 / ratio
    line(abs(outSlope - want) <= 0.03, "RATIO \(f1(ratio)):1: output rises \(f3(outSlope)) dB per input dB 20 … 30 dB over threshold (\(f3(want)) ± 0.03)")
}
do {
    let rig = Rig(["optical.threshold": Optical.thresholdOff])
    let gr = steadyGR(rig, dbu: 20)
    line(abs(gr) < 0.1, "THRESHOLD OFF: +20 dBu passes with \(f2(gr)) dB of reduction (0)")
}

// MARK: Make-up gain
print("gain")
do {
    let base = Rig(["optical.threshold": -10, "optical.ratio": 4, "optical.timing": 0])
    _ = steadyGR(base, dbu: 4)
    let g0 = -20 * log10(Double(base.dsp.cellGain))
    for g in [10.0, 20, 30] {
        let rig = Rig(["optical.threshold": -10, "optical.ratio": 4, "optical.timing": 0, "optical.gain": g])
        rig.dsp.reset()
        var l = sine(dbfs(4), seconds: 2), r = l
        rig.run(&l, &r)
        // The element's own reduction (the amplifier rounds +24 dBu out a little; that is not the
        // compressor's threshold).
        let gr = -20 * log10(Double(rig.dsp.cellGain))
        line(abs(gr - g0) < 0.1, "GAIN +\(Int(g)) dB leaves the reduction at \(f2(gr)) dB (\(f2(g0)) without it: never moves the threshold)")
    }
    // +30 dB on a quiet signal below threshold: the manual's basic-gain check (−30 dBu in, +30 → 0 dBu).
    let rig = Rig(["optical.threshold": Optical.thresholdOff, "optical.ratio": 2, "optical.gain": 30])
    var l = sine(dbfs(-30), seconds: 1), r = l
    rig.run(&l, &r)
    let out = rmsDB(l[Int(0.5 * rate)...]) + 22
    line(abs(out) < 0.3, "basic gain: −30 dBu in, GAIN full, ratio 2:1 → \(f2(out)) dBu out (0.0 ± 0.3)")
    let off = Rig(["optical.gain": -30])
    var lo = sine(-18, seconds: 0.5), ro = lo
    off.run(&lo, &ro)
    line(rmsDB(lo[12_000...]) < -200, "GAIN off: silent (\(f1(rmsDB(lo[12_000...]))) dB)")
    line(Optical.gainText(-30) == "OFF" && Optical.gainText(0) == "0.0 dB" && Optical.gainText(30) == "+30.0 dB",
         "GAIN readouts: \(Optical.gainText(-30)) · \(Optical.gainText(-20)) · \(Optical.gainText(0)) · \(Optical.gainText(30))")
    line(Optical.thresholdText(Optical.thresholdOff) == "OFF" && Optical.thresholdText(20) == "+20.0 dBu" && Optical.thresholdText(-40) == "-40.0 dBu",
         "THRESHOLD readouts: \(Optical.thresholdText(Optical.thresholdOff)) · \(Optical.thresholdText(20)) · \(Optical.thresholdText(-40))")
}

// MARK: Timing (90 % of the change in dB)
print("timing")
func attackRelease(_ s: [String: Double], hold: Double = 1.5, after: Double = 3) -> (Double, Double) {
    let rig = Rig(s.merging(["optical.threshold": -20, "optical.ratio": 10], uniquingKeysWith: { $1 }))
    let step = 4
    let tr = trace(rig, lowDBu: -300, highDBu: 0, hold: hold, after: after, step: step)
    let peak = tr.gr[tr.t1 - 1]
    let a = time90(tr.gr, from: tr.t0, start: 0, target: peak, step: step, r: rate)
    let rel = time90(tr.gr, from: tr.t1, start: peak, target: 0, step: step, r: rate)
    return (a, rel)
}
do {
    let (a, r) = attackRelease(["optical.timing": 0])
    line(a > 0.0007 && a < 0.0016, "FIXED attack \(f2(a * 1000)) ms (1 ms ± 0.3, plus the cell's 0.2 ms rise)")
    line(r > 0.042 && r < 0.065, "FIXED release \(f1(r * 1000)) ms (50 ms, −15 / +30 %: the cell's own fall adds a little)")
    // The manual knobs have no effect in FIXED: the very same output.
    var outs: [[Float]] = []
    for (atk, rel) in [(0.5, 50.0), (300.0, 10_000.0)] {
        let rig = Rig(["optical.timing": 0, "optical.threshold": -20, "optical.attack": atk, "optical.release": rel])
        var l = sine(-10, seconds: 1), rr = l
        rig.run(&l, &rr)
        outs.append(l)
    }
    line(outs[0] == outs[1], "FIXED: ATTACK and RELEASE knobs change nothing (outputs identical)")
}
for (atk, want) in [(0.5, 0.0005), (300.0, 0.300)] {
    let (a, _) = attackRelease(["optical.timing": 2, "optical.attack": atk, "optical.release": 50], hold: 2)
    let lo = want < 0.001 ? 0.0003 : want * 0.85, hi = want < 0.001 ? 0.0011 : want * 1.15
    line(a >= lo && a <= hi, "MANUAL attack at \(f1(atk)) ms: \(f2(a * 1000)) ms")
}
for (rel, want) in [(50.0, 0.050), (1000.0, 1.0), (10_000.0, 10.0)] {
    let (_, r) = attackRelease(["optical.timing": 2, "optical.attack": 0.5, "optical.release": rel], hold: 1, after: want * 2 + 0.5)
    line(r >= want * 0.85 && r <= want * 1.3, "MANUAL release at \(f1(rel)) ms: \(f1(r * 1000)) ms")
}
do {
    // The manual's release check: 10 dB of reduction on the meter, attack fast, release slow:
    // the meter is back at 0 VU in about 10 s.
    let rig = Rig(["optical.timing": 2, "optical.attack": 0.5, "optical.release": 10_000, "optical.meter": 1, "optical.ratio": 2])
    var t = -20.0
    for _ in 0..<12 { rig.set("optical.threshold", t); let gr = steadyGR(rig, dbu: 0, settle: 3); t += (gr - 10) * 0.7 }
    rig.set("optical.threshold", t)
    let step = 256
    let tr = trace(rig, lowDBu: -300, highDBu: 0, hold: 4, after: 14, step: step)
    let start = tr.gr[tr.t1 - 1]
    var back = Double.infinity
    for i in tr.t1..<tr.gr.count where tr.gr[i] < 1.0 { back = Double((i - tr.t1) * step) / rate; break }
    var half = Double.infinity
    for i in tr.t1..<tr.gr.count where tr.gr[i] < 0.5 { half = Double((i - tr.t1) * step) / rate; break }
    line(abs(start - 10) < 0.6 && back > 8.5 && back < 12, "release check: \(f1(start)) dB on the meter → −1 VU (90 %) in \(f1(back)) s, −0.5 VU in \(f1(half)) s (about 10 s)")
}

// MARK: FIX/MAN
print("fix/man")
func burst(_ s: [String: Double], hold: Double) -> (peak: Double, at150: Double, at1s: Double, attack: Double) {
    let rig = Rig(s.merging(["optical.threshold": -20, "optical.ratio": 10], uniquingKeysWith: { $1 }))
    let step = 4
    let tr = trace(rig, lowDBu: -300, highDBu: 0, hold: hold, after: 2, step: step)
    let peak = tr.gr[tr.t0..<tr.t1].max() ?? 0
    let k150 = tr.t1 + Int(0.15 * rate) / step, k1 = tr.t1 + Int(1.0 * rate) / step
    let a = time90(tr.gr, from: tr.t0, start: 0, target: tr.gr[tr.t1 - 1], step: step, r: rate)
    return (peak, tr.gr[k150] / peak, tr.gr[k1] / peak, a)
}
do {
    let fm: [String: Double] = ["optical.timing": 1, "optical.attack": 100, "optical.release": 3000]
    let short = burst(fm, hold: 0.020), long = burst(fm, hold: 2.0)
    let fixedShort = burst(["optical.timing": 0], hold: 0.020)
    let manualShort = burst(["optical.timing": 2, "optical.attack": 100, "optical.release": 3000], hold: 0.020)
    line(short.attack < 0.002, "FIX/MAN attack stays fast with ATTACK at 100 ms: \(f2(short.attack * 1000)) ms")
    line(short.peak > manualShort.peak + 3, "short peak (20 ms): FIX/MAN catches it (\(f1(short.peak)) dB) where MANUAL's 100 ms attack only reaches \(f1(manualShort.peak)) dB")
    line(short.at150 > 0.15 && short.at150 < 0.45 && short.at1s > 0.06,
         "short peak lets go fast, then the slow release holds what the manual circuit gathered: \(f2(short.at150)) of the peak at 150 ms (0.15 … 0.45), \(f2(short.at1s)) at 1 s (> 0.06)")
    line(fixedShort.at150 < 0.02, "the same peak in FIXED is gone by 150 ms (\(f3(fixedShort.at150)) of the peak)")
    line(long.at150 > 0.8, "sustained (2 s) peak in FIX/MAN recovers as MANUAL: \(f2(long.at150)) of the reduction left at 150 ms (> 0.8)")
    let lateCW = burst(["optical.timing": 1, "optical.attack": 300, "optical.release": 3000], hold: 0.020)
    let lateCCW = burst(["optical.timing": 1, "optical.attack": 30, "optical.release": 3000], hold: 0.020)
    line(lateCW.at150 < lateCCW.at150 - 0.1, "more ATTACK (CW) = longer before the slow release takes over: \(f2(lateCW.at150)) at 300 ms vs \(f2(lateCCW.at150)) at 30 ms")
    let ccw = burst(["optical.timing": 1, "optical.attack": 0.5, "optical.release": 3000], hold: 0.020)
    let man = burst(["optical.timing": 2, "optical.attack": 0.5, "optical.release": 3000], hold: 0.020)
    line(abs(ccw.at150 - man.at150) < 0.03 && abs(ccw.at1s - man.at1s) < 0.03, "ATTACK fully CCW: FIX/MAN responds as MANUAL (\(f2(ccw.at150)) vs \(f2(man.at150)) at 150 ms)")
    // Mixed material: short hits (10 ms) a second apart over a quiet bed, then a sustained loud
    // passage. FIX/MAN lets each hit go fast and holds the sustained passage at the slow release.
    let rig = Rig(fm.merging(["optical.threshold": -10, "optical.ratio": 4], uniquingKeysWith: { $1 }))
    let n = Int(6 * rate)
    var l = [Float](repeating: 0, count: n)
    for i in 0..<n {
        let t = Double(i) / rate
        let bed = 0.02 * sin(2 * .pi * 220 * t)
        let k = i % Int(rate)
        let hit = t < 3 && k < 480 ? 0.9 * sin(2 * .pi * 1800 * t) : 0
        let held = t >= 3 && t < 4.5 ? 0.9 * sin(2 * .pi * 1800 * t) : 0
        l[i] = Float(bed + hit + held)
    }
    var r = l
    var g: [Double] = []
    rig.run(&l, &r, block: 16) { _ in g.append(-20 * log10(Double(rig.dsp.cellGain))) }
    func at(_ t: Double) -> Double { g[min(Int(t * rate) / 16, g.count - 1)] }
    let hitPeak = g[(Int(2 * rate) / 16)..<(Int(2.02 * rate) / 16)].max() ?? 0
    let heldPeak = at(4.49)
    line(at(2.16) / hitPeak < 0.45 && at(4.65) / heldPeak > 0.8,
         "mixed program: a 10 ms hit (\(f1(hitPeak)) dB) is \(f2(at(2.16) / hitPeak)) of itself 150 ms later; after 1.5 s held (\(f1(heldPeak)) dB) \(f2(at(4.65) / heldPeak)) remains")
}

// MARK: The optical element
print("optical element")
do {
    func fixedRelease(after hold: Double) -> Double {
        let rig = Rig(["optical.timing": 0, "optical.threshold": -20, "optical.ratio": 10])
        let tr = trace(rig, lowDBu: -300, highDBu: 4, hold: hold, after: 0.5, step: 2)
        return time90(tr.gr, from: tr.t1, start: tr.gr[tr.t1 - 1], target: 0, step: 2, r: rate)
    }
    let shortHit = fixedRelease(after: 0.2), longHit = fixedRelease(after: 10)
    line(longHit > shortHit + 0.002 && longHit < shortHit + 0.02,
         "cell memory: FIXED release \(f1(shortHit * 1000)) ms after a 0.2 s hit, \(f1(longHit * 1000)) ms after 10 s of deep work (2 … 20 ms slower)")
}

// MARK: Transformers, amplifier, response
print("harmonics and response")
func thdAt(dbuIn: Double, hz: Double, gain: Double = 0, r: Double = rate) -> (Double, Double, Double) {
    let rig = Rig(rate: r, ["optical.threshold": Optical.thresholdOff, "optical.gain": gain])
    var l = sine(dbfs(dbuIn), seconds: 2, hz: hz, r: r), rr = l
    rig.run(&l, &rr)
    let cycles = Int((1.0 * hz).rounded()), n = Int(Double(cycles) / hz * r)
    return thd(l[(l.count - n)...], hz, r)
}
do {
    for dbu in [0.0, 10] {
        let t = thdAt(dbuIn: dbu, hz: 40)
        line(t.0 < 0.15, "THD at 40 Hz, \(Int(dbu)) dBu: \(f3(t.0)) % (< 0.15 %; H2 \(f3(t.1)) %, H3 \(f3(t.2)) %)")
    }
    let tin = thdAt(dbuIn: 21, hz: 40)
    line(tin.0 > 0.6 && tin.0 < 1.6, "maximum input: +21 dBu at 40 Hz gives \(f2(tin.0)) % THD (1 %, ± a few tenths)")
    let tout = thdAt(dbuIn: 6, hz: 40, gain: 20)
    line(tout.0 > 0.6 && tout.0 < 1.6, "maximum output: +26 dBu out at 40 Hz gives \(f2(tout.0)) % THD (1 %)")
    let k1 = thdAt(dbuIn: 10, hz: 1000)
    line(k1.0 < 0.05, "1 kHz at +10 dBu: \(f3(k1.0)) % THD (the cores only bite at low frequencies)")
    var oddRules = true
    var levels = ""
    for (dbu, g) in [(0.0, 0.0), (10, 0), (6, 14), (6, 20)] {
        let t = thdAt(dbuIn: dbu, hz: 1000, gain: g)
        levels += " \(Int(dbu + g)) dBu: H2 \(f3(t.1)) H3 \(f3(t.2));"
        if dbu + g >= 16 && t.2 <= t.1 { oddRules = false }
    }
    line(oddRules, "push-pull amplifier: third harmonic above the second at high output, rising with level (%):\(levels)")
    // Response with the compressor out of the way (threshold OFF), small signal.
    func response(_ hz: Double, r: Double) -> Double {
        let rig = Rig(rate: r, ["optical.threshold": Optical.thresholdOff])
        let secs = max(2.0, 30 / hz)
        var l = sine(-30, seconds: secs, hz: hz, r: r), rr = l
        rig.run(&l, &rr)
        let n = Int(Double(max(1, Int(hz * 0.5))) / hz * r)
        return 20 * log10(tone(l[(l.count - n)...], hz, r) / (pow(10, -30.0 / 20) * 2.0.squareRoot()))
    }
    let r5 = response(5, r: 96_000), r1k = response(1000, r: 96_000), r25k = response(25_000, r: 96_000)
    line(abs(r5 + 3) < 1.0 && abs(r1k) < 0.1 && abs(r25k + 3) < 1.0, "response at 96 kHz: 5 Hz \(f2(r5)) dB, 1 kHz \(f2(r1k)) dB, 25 kHz \(f2(r25k)) dB (−3 dB ± 1 at both ends)")
    var inBand = true, worst = 0.0
    for hz in [20.0, 50, 100, 1000, 5000, 10_000, 15_000, 20_000] {
        let d = response(hz, r: 48_000); worst = min(worst, d)
        if d > 0.5 || d < -3 { inBand = false }
    }
    line(inBand, "20 Hz … 20 kHz at 48 kHz within +0.5 / −3 dB (lowest \(f2(worst)) dB)")
    // Aliasing: a 9 kHz tone at +20 dBu out (the stages' harmonics fold at 48 kHz). Everything
    // that isn't the tone or its harmonics below Nyquist is alias.
    let rig = Rig(["optical.threshold": Optical.thresholdOff, "optical.gain": 10])
    var l = sine(dbfs(10), seconds: 1.5, hz: 9000), rr = l
    rig.run(&l, &rr)
    let seg = l[(l.count - 48_000)...]
    let fund = tone(seg, 9000, rate)
    var worstAlias = 0.0
    for k in 2...9 {
        let f = 9000.0 * Double(k)
        let folded = abs(f - 48_000 * (f / 48_000).rounded())
        if f > 24_000 { worstAlias = max(worstAlias, tone(seg, folded, rate)) }
    }
    let ad = 20 * log10(max(worstAlias, 1e-12) / fund)
    line(ad < -80, "aliasing at +20 dBu out, 9 kHz: strongest folded harmonic \(f1(ad)) dB with the amplifier at 2× (< −80 dB; −54 dB at 1×)")
    line(rig.dsp.latencySamples == Oversampler2x.latency, "latency reported: \(rig.dsp.latencySamples) samples (\(f2(Double(rig.dsp.latencySamples) / rate * 1000)) ms at 48 kHz)")
}

// MARK: Meter
print("meter")
do {
    let dial = Optical.dial
    func settled(_ s: [String: Double], dbfsIn: Double) -> Float {
        let rig = Rig(s)
        var l = sine(dbfsIn, seconds: 2), r = l
        rig.run(&l, &r)
        return rig.meters[OpticalMeterSlot.needle]
    }
    let zero = Optical.meterAngle(vu: 0), m10 = Optical.meterAngle(vu: -10)
    let a = settled(["optical.meter": 0, "optical.threshold": Optical.thresholdOff], dbfsIn: -18)
    line(abs(a - zero) < 0.6, "INPUT: +4 dBu (−18 dBFS RMS) reads \(f1(Double(a)))° (0 VU at \(f1(Double(zero)))°)")
    let b = settled(["optical.meter": 0, "optical.threshold": Optical.thresholdOff], dbfsIn: -28)
    line(abs(b - m10) < 0.8, "INPUT: −6 dBu reads \(f1(Double(b)))° (−10 VU at \(f1(Double(m10)))°)")
    let c = settled(["optical.meter": 2, "optical.threshold": Optical.thresholdOff, "optical.gain": 10], dbfsIn: -28)
    line(abs(c - zero) < 0.6, "OUTPUT includes GAIN: −6 dBu in, GAIN +10 reads \(f1(Double(c)))° (0 VU)")
    let input = settled(["optical.meter": 0, "optical.threshold": -20, "optical.ratio": 4, "optical.timing": 0], dbfsIn: -18)
    line(abs(input - zero) < 0.6, "INPUT reads before the compressor (\(f1(Double(input)))° while it compresses)")
    let rest = Rig(["optical.meter": 1])
    var sl = [Float](repeating: 0, count: 24_000), sr = sl
    rest.run(&sl, &sr)
    line(abs(rest.meters[OpticalMeterSlot.needle] - zero) < 0.3, "COMPRESSION rests at 0 VU (\(f1(Double(rest.meters[OpticalMeterSlot.needle])))°)")
    // Gain reduction on the needle against the measured attenuation.
    for depth in [3.0, 10.0, 15.0] {
        let rig = Rig(["optical.meter": 1, "optical.ratio": 10, "optical.timing": 0])
        var t = 0.0
        for _ in 0..<10 { rig.set("optical.threshold", t); let gr = steadyGR(rig, dbu: 4); t += (gr - depth) * 1.05 }
        rig.set("optical.threshold", t)
        let measured = steadyGR(rig, dbu: 4, settle: 2.5)
        // What the needle shows, read back through the printed scale.
        let angle = rig.meters[OpticalMeterSlot.needle]
        var lo = -25.0, hi = 0.0
        for _ in 0..<50 { let mid = (lo + hi) / 2; if dial.angle(for: Float(pow(10, mid / 20))) < angle { lo = mid } else { hi = mid } }
        line(abs(-lo - measured) < 0.5, "COMPRESSION shows \(f2(-lo)) dB for \(f2(measured)) dB measured (± 0.5 dB, the manual's meter accuracy)")
    }
    let off = Rig(["optical.power": 0, "optical.meter": 0])
    var ol = sine(-10, seconds: 1), orr = ol
    let inCopy = ol
    off.run(&ol, &orr)
    let lat = Oversampler2x.latency
    line(off.meters[OpticalMeterSlot.power] == 0 && off.meters[OpticalMeterSlot.needle] <= dial.restAngle + 0.01
         && Array(ol[lat...]) == Array(inCopy[..<(inCopy.count - lat)]),
         "POWER off: lamp dark, needle on its pin, the signal passes untouched (delayed by the reported \(Oversampler2x.latency) samples)")
    let out = Rig(["optical.in": 0, "optical.meter": 1, "optical.threshold": -30])
    var xl = sine(-10, seconds: 1), xr = xl
    out.run(&xl, &xr)
    line(abs(out.meters[OpticalMeterSlot.needle] - zero) < 0.3 && out.meters[OpticalMeterSlot.reduction] < 0.01,
         "OUT: no reduction applied, the COMPRESSION needle stays at 0 VU")
}

// MARK: Bus link
print("sidechain bus link")
do {
    func pair(_ busA: Int, _ busB: Int, sameDomain: Bool = true, order: Bool = true, bInDB: Double = -300, seconds: Double = 2,
              bSettings: [String: Double] = [:]) -> (grA: Double, grB: Double, outB: [Float]) {
        let d1 = OpticalLinkDomain(), d2 = OpticalLinkDomain()
        let a = Rig(["optical.bus": Double(busA), "optical.threshold": -20, "optical.ratio": 4, "optical.timing": 0])
        let b = Rig(["optical.bus": Double(busB), "optical.threshold": Optical.thresholdOff, "optical.ratio": 4, "optical.timing": 0])
        for (k, v) in bSettings { b.set(k, v) }
        a.dsp.link.join(d1); b.dsp.link.join(sameDomain ? d1 : d2)
        let n = Int(seconds * rate)
        var al = sine(-14, seconds: seconds), ar = al
        var bl = bInDB < -200 ? [Float](repeating: 0, count: n) : sine(bInDB, seconds: seconds, hz: 700), br = bl
        var i = 0
        let block = 256
        al.withUnsafeMutableBufferPointer { alp in ar.withUnsafeMutableBufferPointer { arp in
            bl.withUnsafeMutableBufferPointer { blp in br.withUnsafeMutableBufferPointer { brp in
                while i < n {
                    let m = min(block, n - i)
                    d1.beginCycle(); d2.beginCycle()
                    if order {
                        a.process(alp.baseAddress! + i, arp.baseAddress! + i, m); b.process(blp.baseAddress! + i, brp.baseAddress! + i, m)
                    } else {
                        b.process(blp.baseAddress! + i, brp.baseAddress! + i, m); a.process(alp.baseAddress! + i, arp.baseAddress! + i, m)
                    }
                    i += m
                }
            } }
        } }
        return (-20 * log10(Double(a.dsp.cellGain)), -20 * log10(Double(b.dsp.cellGain)), bl)
    }
    let linked = pair(1, 1)
    line(linked.grA > 6 && abs(linked.grB - linked.grA) < 1, "bus 1: the quiet unit follows the loud one (\(f2(linked.grB)) vs \(f2(linked.grA)) dB; tracking ± 1 dB)")
    line(pair(1, 2).grB < 0.01, "bus 1 and bus 2 never meet (bus 2 unit: \(f3(pair(1, 2).grB)) dB)")
    line(pair(1, 0).grB < 0.01, "BUS OFF: works on its own (\(f3(pair(1, 0).grB)) dB)")
    line(pair(1, 1, sameDomain: false).grB < 0.01, "another engine's bus 1 is a different bus (\(f3(pair(1, 1, sameDomain: false).grB)) dB)")
    line(pair(1, 1, bInDB: -20).outB == pair(1, 1, order: false, bInDB: -20).outB, "render order changes nothing (outputs identical whichever unit runs first)")
    let silent = pair(1, 1)
    line(silent.outB.allSatisfy { $0 == 0 }, "no audio crosses the link: the linked unit's silent input stays exactly silent")
    let slaveTiming = pair(1, 1, bSettings: ["optical.timing": 2, "optical.attack": 300, "optical.release": 10_000])
    line(abs(slaveTiming.grB - linked.grB) < 0.05, "the slave's ATTACK/RELEASE have no effect (\(f2(slaveTiming.grB)) vs \(f2(linked.grB)) dB)")
    let slaveRatio = pair(1, 1, bSettings: ["optical.ratio": 2])
    line(slaveRatio.grB < linked.grB - 1, "the slave's own RATIO scales what it takes from the bus (2:1 slave \(f2(slaveRatio.grB)) dB vs 4:1 \(f2(linked.grB)) dB)")
    // Switched OUT, removed: the unit leaves the bus on the next cycle.
    let d = OpticalLinkDomain()
    let a = Rig(["optical.bus": 1, "optical.threshold": -20, "optical.timing": 0]), b = Rig(["optical.bus": 1, "optical.threshold": Optical.thresholdOff, "optical.timing": 0])
    a.dsp.link.join(d); b.dsp.link.join(d)
    var al = sine(-14, seconds: 1), ar = al
    var bl = [Float](repeating: 0, count: 48_000), br = bl
    func both(_ seconds: Double) {
        let n = Int(seconds * rate)
        var i = 0
        while i < n {
            d.beginCycle()
            al.withUnsafeMutableBufferPointer { p in ar.withUnsafeMutableBufferPointer { q in a.process(p.baseAddress! + i % 40_000, q.baseAddress! + i % 40_000, 256) } }
            bl.withUnsafeMutableBufferPointer { p in br.withUnsafeMutableBufferPointer { q in b.process(p.baseAddress! + i % 40_000, q.baseAddress! + i % 40_000, 256) } }
            i += 256
        }
    }
    both(0.6)
    let before = -20 * log10(Double(b.dsp.cellGain))
    a.set("optical.in", 0); both(0.3)
    let afterOut = -20 * log10(Double(b.dsp.cellGain))
    a.set("optical.in", 1); both(0.6)
    a.dsp.link.leave(); both(0.3)
    let afterLeave = -20 * log10(Double(b.dsp.cellGain))
    line(before > 6 && afterOut < 0.1 && afterLeave < 0.1, "switched OUT or removed, a unit lets go of the bus (\(f2(before)) → \(f2(afterOut)) dB OUT, \(f2(afterLeave)) dB removed)")
    // Stereo: one unit, loud left / quiet right: both sides get the same gain (image stays).
    let st = Rig(["optical.threshold": -20, "optical.ratio": 4, "optical.timing": 0])
    var sl = sine(-10, seconds: 1.5), sr = sine(-30, seconds: 1.5)
    let inL = sl, inR = sr
    st.run(&sl, &sr)
    let gl = rmsDB(sl[60_000...]) - rmsDB(inL[60_000...]), gr = rmsDB(sr[60_000...]) - rmsDB(inR[60_000...])
    line(abs(gl - gr) < 0.05, "stereo: loud left, quiet right reduced alike (\(f2(gl)) / \(f2(gr)) dB): the image doesn't move")
    // Two mono units as a linked left / right pair: equal gains.
    let lr = pair(1, 1, bInDB: -30, bSettings: ["optical.threshold": -20])
    line(abs(lr.grA - lr.grB) < 0.3, "two mono units on one bus as left and right: \(f2(lr.grA)) / \(f2(lr.grB)) dB")
    let full = OpticalLinkDomain()
    var ports: [OpticalLinkPort] = []
    for _ in 0..<(OpticalLinkDomain.capacity + 3) { let p = OpticalLinkPort(); p.join(full); ports.append(p) }
    line(ports.filter { $0.isJoined }.count == OpticalLinkDomain.capacity, "\(OpticalLinkDomain.capacity) units fit on one engine's buses; any beyond run on their own")
}

// MARK: Robustness
print("robustness")
do {
    // Sample rate and block size.
    var srOK = true, srText = ""
    for r in [44_100.0, 96_000, 192_000] {
        let rig = Rig(rate: r, ["optical.threshold": -20, "optical.ratio": 4, "optical.timing": 0])
        let gr = steadyGR(rig, dbu: -20)
        let base = Rig(["optical.threshold": -20, "optical.ratio": 4, "optical.timing": 0])
        let g48 = steadyGR(base, dbu: -20)
        srText += " \(Int(r / 1000)) kHz \(f2(gr));"
        if abs(gr - g48) > 0.1 { srOK = false }
    }
    line(srOK, "sample rate: threshold reduction the same (dB):\(srText)")
    var outs: [[Float]] = []
    for block in [1, 16, 64, 1024, 4096] {
        let rig = Rig(["optical.threshold": -20, "optical.timing": 1])
        var l = sine(-10, seconds: 1), r = l
        rig.run(&l, &r, block: block)
        outs.append(l)
    }
    line(outs.allSatisfy { $0 == outs[0] }, "block size: 1, 16, 64, 1024 and 4096 frames give identical output")
    // Wild automation on loud noise.
    var seed: UInt64 = 0x9E37_79B9
    func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 11) / Double(1 << 53) }
    let rig = Rig()
    var finite = true, maxOut: Float = 0
    var l = [Float](repeating: 0, count: 256), r = l
    for _ in 0..<2000 {
        for p in Optical.params { rig.set(p.spec.id.rawValue, p.spec.minimum + rnd() * (p.spec.maximum - p.spec.minimum)) }
        rig.set("optical.power", 1)
        for i in 0..<256 { l[i] = Float((rnd() * 2 - 1) * 4); r[i] = Float((rnd() * 2 - 1) * 4) }
        rig.run(&l, &r)
        for v in l + r { if !v.isFinite { finite = false }; maxOut = max(maxOut, abs(v)) }
    }
    line(finite && maxOut < 400, "every control thrown at random every block on +12 dBFS noise: finite, peak \(f1(Double(maxOut)))")
    // Overload, then recovery.
    let ov = Rig(["optical.threshold": 10, "optical.timing": 0])
    var hot = sine(40, seconds: 0.5), hr = hot
    ov.run(&hot, &hr)
    var calm = sine(-30, seconds: 1), cr = calm
    ov.run(&calm, &cr)
    line(hot.allSatisfy { $0.isFinite } && abs(rmsDB(calm[30_000...]) - (-30)) < 0.5, "+40 dBFS overload stays finite and the unit recovers (\(f2(rmsDB(calm[30_000...]))) dB after)")
    // Silence, NaN / Inf, denormals.
    let s = Rig()
    var z = [Float](repeating: 0, count: 48_000), zr = z
    s.run(&z, &zr)
    line(z.allSatisfy { $0 == 0 }, "silence in, exact silence out")
    var bad = sine(-10, seconds: 0.2)
    bad[100] = .nan; bad[200] = .infinity; bad[300] = -.infinity
    var br = bad
    s.run(&bad, &br)
    var after = sine(-10, seconds: 0.5), ar2 = after
    s.run(&after, &ar2)
    line(bad.allSatisfy { $0.isFinite } && after.allSatisfy { $0.isFinite }, "NaN and ±Inf samples come out finite and leave no trace")
    var tiny = [Float](repeating: 1e-38, count: 48_000), tr = tiny
    s.run(&tiny, &tr)
    var subnormal = 0
    for v in tiny where v != 0 && abs(v) < Float.leastNormalMagnitude { subnormal += 1 }
    line(subnormal == 0, "denormal input: \(subnormal) subnormal output samples")
    // Click-free IN/OUT: the worst sample step while switching vs the tone's own.
    let sw = Rig(["optical.threshold": -20, "optical.ratio": 10, "optical.timing": 0, "optical.gain": 0])
    var x = sine(-12, seconds: 1, hz: 200), xr = x
    var worst: Float = 0, own: Float = 0
    x.withUnsafeMutableBufferPointer { p in xr.withUnsafeMutableBufferPointer { q in
        var i = 0
        while i < 48_000 {
            if i == 24_000 { sw.set("optical.in", 0) }
            if i == 36_000 { sw.set("optical.in", 1) }
            let m = min(256, 48_000 - i)
            sw.process(p.baseAddress! + i, q.baseAddress! + i, m)
            i += m
        }
    } }
    for i in 12_001..<48_000 {
        let d = abs(x[i] - x[i - 1])
        if (i > 23_990 && i < 24_600) || (i > 35_990 && i < 36_600) { worst = max(worst, d) } else { own = max(own, d) }
    }
    line(worst < own * 2.2, "IN/OUT is click-free: largest step while switching \(f3(Double(worst))) vs \(f3(Double(own))) in the tone itself (a 10 ms crossfade)")
}

// MARK: Controls
print("controls")
do {
    let sweeps: [(String, [Double])] = [("optical.gain", [-30, -20, -10, 0, 10, 20, 30]), ("optical.ratio", [2, 3, 5, 10]),
                                        ("optical.threshold", [Optical.thresholdOff, 20, 0, -20, -40]), ("optical.attack", [0.5, 5, 50, 300]),
                                        ("optical.release", [50, 300, 3000, 10_000]), ("optical.timing", [0, 1, 2]), ("optical.in", [0, 1]),
                                        ("optical.power", [0, 1])]
    for (id, values) in sweeps {
        var prints = Set<String>()
        for v in values {
            let rig = Rig(["optical.threshold": -20, "optical.ratio": 4, "optical.timing": 2, "optical.attack": 5, "optical.release": 300])
            rig.set(id, v)
            var l = [Float](repeating: 0, count: 36_000)
            for i in l.indices { l[i] = Float(0.5 * sin(2 * .pi * 300 * Double(i) / rate) * (i / 6000 % 2 == 0 ? 1 : 0.05)) }
            var r = l
            rig.run(&l, &r)
            prints.insert(f3(rmsDB(l[...])) + "/" + f3(Double(l[35_999])))
        }
        line(prints.count == values.count, "\(id): every setting is heard (\(prints.count) of \(values.count) distinct)")
    }
    var meterPrints = Set<String>()
    for m in 0...2 {
        let rig = Rig(["optical.meter": Double(m), "optical.threshold": -20])
        var l = sine(-12, seconds: 1), r = l
        rig.run(&l, &r)
        meterPrints.insert(f1(Double(rig.meters[OpticalMeterSlot.needle])))
    }
    line(meterPrints.count == 3, "METER INPUT · COMPRESSION · OUTPUT: three different readings")
    let ids = Set(Optical.params.map { $0.spec.id.rawValue })
    line(ids.count == 10, "ten front-panel controls, each a parameter: \(ids.sorted().joined(separator: ", "))")
    var auto = Optical.params.filter { $0.automatable }.map { $0.spec.id.rawValue }.sorted()
    auto.removeAll { $0.isEmpty }
    line(auto == ["optical.attack", "optical.gain", "optical.in", "optical.ratio", "optical.release", "optical.threshold", "optical.timing"],
         "automatable: \(auto.joined(separator: ", ")) (METER, BUS SELECT and POWER are set by hand)")
    var shown = true
    for p in Optical.params where ParameterDisplay.text(p.spec, p.spec.defaultValue, context: nil) == nil && p.spec.unit != .steps && p.spec.unit != .toggle {
        print("    no readout for \(p.spec.id.rawValue)"); shown = false
    }
    line(shown, "every knob has its own readout (ParameterDisplay)")
    var same = true
    for v in stride(from: -30.0, through: 30, by: 0.5) where ParameterDisplay.text(Optical.params[Optical.gain].spec, v, context: nil) != Optical.gainText(v) { same = false }
    for v in stride(from: -40.0, through: Optical.thresholdOff, by: 0.25) where ParameterDisplay.text(Optical.params[Optical.threshold].spec, v, context: nil) != Optical.thresholdText(v) { same = false }
    line(same, "the host's GAIN and THRESHOLD readouts match the DSP's laws at every half dB")
}

// MARK: Factory presets (levelled within 1 dB on a steady −18 dBFS tone)
print("Factory presets")
for preset in OpticalPresets.all {
    let rig = Rig(preset.values)
    var l = sine(-18, seconds: 3), r = l
    rig.run(&l, &r)
    let change = rmsDB(l[96_000...]) + 18
    let reduction = -Double(rig.dsp.gainReductionDB)
    line(abs(change) <= 1 && reduction > 0.5 && reduction < 20,
         "\(preset.name): level \(f2(change)) dB (limit ±1), reduction \(f1(reduction)) dB (0.5 … 20), suggested gain \(f1((preset.values["optical.gain"] ?? 0) - change))")
}

// MARK: CPU
print("cpu")
do {
    let rig = Rig(["optical.threshold": -20, "optical.timing": 1, "optical.meter": 2])
    var l = [Float](repeating: 0, count: 256), r = l
    var phase = 0.0
    let seconds = 20.0, blocks = Int(seconds * rate / 256)
    var best = Double.infinity
    for _ in 0..<3 {
        let t0 = Date()
        for _ in 0..<blocks {
            for i in 0..<256 { phase += 0.03; l[i] = Float(0.3 * sin(phase)); r[i] = Float(0.25 * sin(phase * 1.01)) }
            rig.run(&l, &r)
        }
        best = min(best, Date().timeIntervalSince(t0))
    }
    // Subtract the test's own tone generation.
    let t0 = Date()
    for _ in 0..<blocks { for i in 0..<256 { phase += 0.03; l[i] = Float(0.3 * sin(phase)); r[i] = Float(0.25 * sin(phase * 1.01)) } }
    let gen = Date().timeIntervalSince(t0)
    let pct = 100 * max(best - gen, 0) / seconds
    line(pct < 2, "CPU: \(f2(pct)) % of one core, stereo 48 kHz, FIX/MAN compressing (limit 2 %)")
}

print(failures == 0 ? "optical: ok" : "optical: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
