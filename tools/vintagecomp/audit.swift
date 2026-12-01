// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// The vintage compressors' audit: every line prints what it measured and the limit it is held
// to (the published hardware figure, with the tolerance written beside it); any miss fails.

var failures = 0
func line(_ ok: Bool, _ text: String) {
    print((ok ? "  ok    " : "  FAIL  ") + text)
    if !ok { failures += 1 }
}
func f1(_ x: Double) -> String { String(format: "%.1f", x) }
func f2(_ x: Double) -> String { String(format: "%.2f", x) }
func f3(_ x: Double) -> String { String(format: "%.3f", x) }

let rate = 48_000.0

/// A plug-in under test: its DSP and its parameter values.
final class Rig {
    let dsp: KitEffectDSP
    var values: [Double]
    let index: KitIndex
    let meters = UnsafeMutablePointer<Float>.allocate(capacity: 64)
    init(_ dsp: KitEffectDSP, _ params: [KitParam], rate r: Double = rate) {
        self.dsp = dsp
        index = KitIndex(params)
        values = index.defaults
        meters.initialize(repeating: 0, count: 64)
        dsp.prepare(sampleRate: r, maximumFrames: 4096)
    }
    func set(_ id: String, _ v: Double) { values[index[id]] = v }
    /// Runs `left`/`right` through in blocks of `block`, calling `each` after every block.
    func run(_ l: inout [Float], _ r: inout [Float], block: Int = 256, each: ((Int) -> Void)? = nil) {
        let n = l.count
        values.withUnsafeBufferPointer { vp in
            let v = KitValues(base: vp.baseAddress!)
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    var i = 0
                    while i < n {
                        let m = min(block, n - i)
                        dsp.process(StereoBlock(left: lp.baseAddress! + i, right: rp.baseAddress! + i, frames: m), v)
                        dsp.meter(meters)
                        each?(i + m)
                        i += m
                    }
                }
            }
        }
    }
}

func sine(_ db: Double, seconds: Double, hz: Double = 1000, r: Double = rate) -> [Float] {
    let a = pow(10, db / 20) * 2.0.squareRoot()   // db is RMS
    return (0..<Int(seconds * r)).map { Float(a * sin(2 * .pi * hz * Double($0) / r)) }
}
func rmsDB(_ x: ArraySlice<Float>) -> Double {
    var s = 0.0
    for v in x { s += Double(v) * Double(v) }
    return 10 * log10(max(s / Double(max(x.count, 1)), 1e-20))
}
/// Output RMS (dB) of a steady sine at `db` RMS after `settle` seconds.
func steady(_ rig: Rig, _ db: Double, settle: Double = 2.0, hz: Double = 1000) -> Double {
    rig.dsp.reset()
    var l = sine(db, seconds: settle + 0.5, hz: hz), r = l
    rig.run(&l, &r)
    return rmsDB(l[Int(settle * rate)...])
}
/// Gain reduction (dB) every `block` samples while a tone burst steps from `low` to `high` dB
/// for `hold` seconds and back to `low` for `after` seconds.
func trace(_ rig: Rig, low: Double, high: Double, hold: Double, after: Double, before: Double = 1, block: Int = 16, hz: Double = 1000) -> [(Double, Float)] {
    rig.dsp.reset()
    let a = sine(low, seconds: before, hz: hz), b = sine(high, seconds: hold, hz: hz), c = sine(low, seconds: after, hz: hz)
    // Keep the phase continuous across the steps.
    var l: [Float] = []
    let total = a.count + b.count + c.count
    l.reserveCapacity(total)
    for i in 0..<total {
        let db = i < a.count ? low : (i < a.count + b.count ? high : low)
        l.append(Float(pow(10, db / 20) * 2.0.squareRoot() * sin(2 * .pi * hz * Double(i) / rate)))
    }
    var r = l
    var out: [(Double, Float)] = []
    rig.run(&l, &r, block: block) { end in out.append((Double(end) / rate - before, rig.meters[CompMeterSlot.reduction])) }
    return out
}
/// The time (s, from the step) for the reduction to cover `share` of its way from its value
/// at `from` to its value at `to` seconds (the step at 0 or at the release).
func timeTo(_ t: [(Double, Float)], from: Double, settle: Double, share: Double) -> (Double, Double, Double) {
    let start = Double(t.last { $0.0 <= from }?.1 ?? 0)
    let end = Double(t.last { $0.0 <= settle }?.1 ?? 0)
    let goal = start + (end - start) * share
    let rising = end > start
    let hit = t.first { $0.0 > from && (rising ? Double($0.1) >= goal : Double($0.1) <= goal) }
    return ((hit?.0 ?? 99) - from, start, end)
}
/// Harmonic distortion (%) of a 1 kHz sine at `db` RMS.
func thd(_ rig: Rig, _ db: Double) -> Double {
    rig.dsp.reset()
    var l = sine(db, seconds: 2), r = l
    rig.run(&l, &r)
    let x = Array(l[Int(rate)...])
    func amp(_ hz: Double) -> Double {
        var re = 0.0, im = 0.0
        for (i, v) in x.enumerated() { let p = 2 * .pi * hz * Double(i) / rate; re += Double(v) * cos(p); im += Double(v) * sin(p) }
        return 2 * (re * re + im * im).squareRoot() / Double(x.count)
    }
    let f = amp(1000)
    var h = 0.0
    for k in 2...6 { let a = amp(1000 * Double(k)); h += a * a }
    return 100 * h.squareRoot() / max(f, 1e-12)
}
/// The static slope between two input levels: the ratio the curve has there.
func ratio(_ rig: Rig, _ a: Double, _ b: Double, settle: Double = 2) -> Double {
    let oa = steady(rig, a, settle: settle), ob = steady(rig, b, settle: settle)
    let d = ob - oa
    return abs(d) < 1e-6 ? .infinity : (b - a) / d
}
func cpu(_ make: () -> Rig, label: String) {
    let rig = make()
    var l = sine(-12, seconds: 10, hz: 220), r = sine(-14, seconds: 10, hz: 330)
    let t0 = Date()
    rig.run(&l, &r, block: 256)
    let share = Date().timeIntervalSince(t0) / 10 * 100
    line(share < 2, "\(label) CPU \(f2(share)) % of one core, stereo 48 kHz (limit 2 %)")
}

// MARK: The meter movement

print("METER MOVEMENT (VU standard: 99 % of a step in 300 ms ± 10 %, overshoot 1 … 1.5 %)")
do {
    var m = CompMeter(rest: 0, low: -100, high: 100)
    m.prepare(sampleRate: rate)
    var t99 = -1.0, top: Float = 0
    for i in 0..<Int(rate * 1.5) {
        m.add(10)
        if (i + 1) % CompNeedle.slice == 0 {
            top = max(top, m.reading)
            if t99 < 0 && m.reading >= 9.9 { t99 = Double(i + 1) / rate }
        }
    }
    let over = Double(top - 10) / 10 * 100
    line(abs(t99 - 0.3) <= 0.03, "step to 99 % in \(Int(t99 * 1000)) ms (270 … 330)")
    line(over >= 0.9 && over <= 1.6, "overshoot \(f2(over)) % (0.9 … 1.6)")
}
do {
    // A sine at the reference reads 0 VU on the FET in +4 mode.
    let rig = Rig(CompFetDSP(), CompFet.params)
    rig.set("fet.meter", 2); rig.set("fet.attack", 0)
    var l = sine(-18, seconds: 2), r = l
    rig.run(&l, &r)
    let angle = rig.meters[CompMeterSlot.needle]
    line(abs(angle - CompDials.fetVU.angle(for: 1)) < 1.5, "FET +4: −18 dBFS sine reads 0 VU (needle \(f1(Double(angle)))°, mark \(f1(Double(CompDials.fetVU.angle(for: 1))))°)")
    rig.set("fet.meter", 1)
    var l2 = sine(-18, seconds: 2), r2 = l2
    rig.run(&l2, &r2)
    let a8 = rig.meters[CompMeterSlot.needle]
    let expect = CompDials.fetVU.angle(for: CompLevel.lin(-4))
    line(abs(a8 - expect) < 1.5, "FET +8: the same sine reads −4 VU (needle \(f1(Double(a8)))°, mark \(f1(Double(expect)))°)")
}

// MARK: OPTO

print("OPTO (published: attack 10 ms average; release ~60 ms to 50 %, then 0.5 … 15 s to full depending on program; gain 40 dB)")
do {
    let rig = Rig(CompOptoDSP(), CompOpto.params)
    rig.set("opto.gain", 50); rig.set("opto.peak", 0)
    let unity = steady(rig, -30) - -30
    line(abs(unity) < 0.6, "GAIN 50, PEAK REDUCTION 0: \(f2(unity)) dB (unity at half the pot, the manual's input pad ± 0.6)")
    rig.set("opto.gain", 100)
    let full = steady(rig, -50) - -50
    line(abs(full - (40 - CompOpto.padDB)) < 0.7, "GAIN 100: \(f1(full)) dB (the 40 dB amplifier less the \(f1(CompOpto.padDB)) dB pad ± 0.7)")
    rig.set("opto.gain", 0)
    let shut = steady(rig, -30) - -30
    line(shut < -100, "GAIN 0: \(f1(shut)) dB (pot shut)")
    // GAIN sits after the light cell: it never changes the compression.
    rig.set("opto.peak", 60); rig.set("opto.gain", 30)
    _ = steady(rig, -12, settle: 3); let grLow = rig.meters[CompMeterSlot.reduction]
    rig.set("opto.gain", 80)
    _ = steady(rig, -12, settle: 3); let grHigh = rig.meters[CompMeterSlot.reduction]
    line(abs(grLow - grHigh) < 0.2, "GAIN 30 → 80 leaves the reduction alone: \(f2(Double(grLow))) → \(f2(Double(grHigh))) dB")
    rig.set("opto.peak", 0); rig.set("opto.gain", 50)
    for (pr, lo, hi) in [(30.0, 1.0, 6.0), (50.0, 4.0, 12.0), (70.0, 8.0, 20.0)] {
        rig.set("opto.peak", pr)
        let gr = -18 - steady(rig, -18, settle: 3)
        line(gr >= lo && gr <= hi, "PEAK REDUCTION \(Int(pr)), 0 VU sine: \(f1(gr)) dB reduction (\(f1(lo)) … \(f1(hi)))")
    }
    // Static curve: COMPRESS about 3:1 at depth, LIMIT steeper.
    rig.set("opto.peak", 60)
    let rc = ratio(rig, -10, 0, settle: 4)
    line(rc >= 2.3 && rc <= 4.0, "COMPRESS ratio at depth \(f2(rc)):1 (2.3 … 4)")
    rig.set("opto.mode", 1)
    let rl = ratio(rig, -10, 0, settle: 4)
    line(rl >= 4.5 && rl <= 12 && rl > rc * 1.4, "LIMIT ratio at depth \(f2(rl)):1 (4.5 … 12, steeper than COMPRESS)")
    rig.set("opto.mode", 0)
    // Attack: average 10 ms (63 % of the way to the reduction a 10 dB jump settles at).
    rig.set("opto.peak", 50)
    let at = trace(rig, low: -40, high: -12, hold: 2, after: 0.1)
    let attack = timeTo(at, from: 0, settle: 1.9, share: 0.632)
    line(attack.0 >= 0.004 && attack.0 <= 0.02, "attack \(f1(attack.0 * 1000)) ms to 63 % of \(f1(attack.2)) dB (4 … 20, published 10 average)")
    // Release after a short burst: half the reduction back within ~60 ms, all of it within 0.5 … 2 s.
    let short = trace(rig, low: -60, high: -12, hold: 0.25, after: 6)
    let half = timeTo(short, from: 0.25, settle: 6, share: 0.5)
    line(half.0 >= 0.03 && half.0 <= 0.11, "after 0.25 s: half released in \(f1(half.0 * 1000)) ms (30 … 110, published ~60)")
    let fullShort = timeTo(short, from: 0.25, settle: 6, share: 0.97)
    // After long deep compression: the rest takes much longer.
    let long = trace(rig, low: -60, high: -6, hold: 20, after: 20)
    let halfLong = timeTo(long, from: 20, settle: 40, share: 0.5)
    let fullLong = timeTo(long, from: 20, settle: 40, share: 0.97)
    line(fullShort.0 >= 0.4 && fullShort.0 <= 2.5, "after 0.25 s: released (97 %) in \(f2(fullShort.0)) s (0.4 … 2.5)")
    line(fullLong.0 >= 4 && fullLong.0 <= 15 && fullLong.0 > fullShort.0 * 2.5, "after 20 s deep: released (97 %) in \(f2(fullLong.0)) s (4 … 15, published up to 15), half in \(f1(halfLong.0 * 1000)) ms")
    // EMPHASIS: highs pull harder.
    rig.set("opto.peak", 45); rig.set("opto.emphasis", 0)
    let flat = -12 - steady(rig, -12, settle: 3, hz: 8000)
    rig.set("opto.emphasis", 100)
    let emph = -12 - steady(rig, -12, settle: 3, hz: 8000)
    let lowTone = -12 - steady(rig, -12, settle: 3, hz: 200)
    rig.set("opto.emphasis", 0)
    let lowFlat = -12 - steady(rig, -12, settle: 3, hz: 200)
    line(emph > flat + 2 && abs(lowTone - lowFlat) < 0.5, "EMPHASIS 100: 8 kHz reduced \(f1(emph)) dB vs \(f1(flat)) flat; 200 Hz \(f1(lowTone)) vs \(f1(lowFlat))")
    rig.set("opto.peak", 0)
    let d = thd(rig, -18)
    line(d >= 0.05 && d <= 0.6, "distortion at 0 VU \(f2(d)) % (0.05 … 0.6: valve stage and transformer)")
    rig.set("opto.in", 0); rig.set("opto.peak", 80)
    let wire = steady(rig, -12) - -12
    line(abs(wire) < 0.01, "BYPASS OUT: \(f2(wire)) dB (a wire)")
    rig.set("opto.in", 1); rig.set("opto.power", 0)
    let off = steady(rig, -12) - -12
    line(abs(off) < 0.01 && rig.meters[CompMeterSlot.power] == 0, "POWER off: \(f2(off)) dB, dark")
}
do {
    let rig = Rig(CompOptoDSP(), CompOpto.params)
    rig.set("opto.gain", 50); rig.set("opto.peak", 0); rig.set("opto.meter", 1)
    _ = steady(rig, -18)
    line(abs(rig.meters[CompMeterSlot.needle] - CompDials.optoOutput.angle(for: 1)) < 1, "OPTO GR rests at 0 VU with no reduction")
    rig.set("opto.peak", 80)
    let compressed = steady(rig, -12, settle: 3)
    let reduction = rig.meters[CompMeterSlot.reduction]
    line(reduction > 1 && rig.meters[CompMeterSlot.needle] < CompDials.optoOutput.angle(for: 1), "OPTO GR moves left with real compression")
    rig.set("opto.meter", 2)
    let output = steady(rig, -12, settle: 3)
    line(abs(output - compressed) < 0.01, "OPTO meter selection does not alter sound")
    rig.set("opto.peak", 0)
    _ = steady(rig, -18)
    line(abs(rig.meters[CompMeterSlot.needle] - CompDials.optoOutput.angle(for: 1)) < 2, "OPTO +4: -18 dBFS RMS reads 0 VU")
    rig.set("opto.meter", 0)
    _ = steady(rig, -12)
    line(abs(rig.meters[CompMeterSlot.needle] - CompDials.optoOutput.angle(for: 1)) < 2, "OPTO +10: -12 dBFS RMS reads 0 VU")
}
cpu({ let r = Rig(CompOptoDSP(), CompOpto.params); r.set("opto.peak", 60); r.set("opto.emphasis", 50); return r }, label: "OPTO")

// MARK: FET

print("FET (published: attack 20 µs … 800 µs, release 50 ms … 1.1 s; ratios 4, 8, 12, 20; all buttons)")
do {
    let rig = Rig(CompFetDSP(), CompFet.params)
    rig.set("fet.attack", 0)
    let unity = steady(rig, -30) - -30
    line(abs(unity) < 0.3, "INPUT 24, OUTPUT 24, ATTACK OFF: \(f2(unity)) dB (unity ± 0.3)")
    rig.set("fet.attack", 3)
    let expected: [Double] = [4, 8, 12, 20]
    for b in 0..<4 {
        rig.set("fet.ratio", Double((1 << b) - 1))
        rig.set("fet.input", 48)
        let r = ratio(rig, -14, -4, settle: 4)   // the slowest of the four to settle after the attack overshoot
        let tol = expected[b] * 0.3
        line(abs(r - expected[b]) <= tol || (b == 3 && r > 14), "button \(Int(expected[b])): ratio \(f1(r)):1 (\(f1(expected[b])) ± \(f1(tol)))")
    }
    line(CompFet.effectiveMask(11) == 15 && CompFet.effectiveMask(13) == 15 && CompFet.effectiveMask(7) == 7 && CompFet.effectiveMask(14) == 14, "outer-button triples resolve to the ALL circuit; adjacent triples remain distinct")
    for mask in [11, 13] {
        rig.set("fet.ratio", Double(mask - 1)); let equivalent = steady(rig, -10, settle: 2)
        rig.set("fet.ratio", 14); let all = steady(rig, -10, settle: 2)
        line(abs(equivalent - all) < 0.01, "outer-button combination \(mask) matches ALL audio")
    }
    rig.set("fet.ratio", 14)
    let o1 = steady(rig, -20, settle: 1), o2 = steady(rig, -10, settle: 1), o3 = steady(rig, -2, settle: 1)
    line(o3 < o2 && o2 - o1 < 3, "ALL buttons: out \(f1(o1)) → \(f1(o2)) → \(f1(o3)) dB for in −20 → −10 → −2 (falls past the knee)")
    rig.set("fet.input", 30)
    let dAll = thd(rig, -14)
    rig.set("fet.ratio", 0)
    let d4 = thd(rig, -14)
    line(dAll > d4 * 1.3, "ALL buttons distort more: \(f2(dAll)) % vs \(f2(d4)) % at 4")
    rig.set("fet.input", 30)
    // Attack: use a DC step (a rectifier sees it at once) to time the loop itself.
    func dcTrace(attack: Double, release: Double, hold: Double, after: Double, block: Int) -> [(Double, Float)] {
        rig.set("fet.attack", attack); rig.set("fet.release", release)
        rig.dsp.reset()
        let n0 = Int(0.2 * rate), n1 = Int(hold * rate), n2 = Int(after * rate)
        var l = [Float](repeating: 0.01, count: n0) + [Float](repeating: 0.5, count: n1) + [Float](repeating: 0.01, count: n2)
        var r = l
        var out: [(Double, Float)] = []
        rig.run(&l, &r, block: block) { end in out.append((Double(end) / rate - 0.2, rig.meters[CompMeterSlot.reduction])) }
        return out
    }
    let fast = dcTrace(attack: 7, release: 4, hold: 0.05, after: 0.1, block: 1)
    let slowA = dcTrace(attack: 1, release: 4, hold: 0.05, after: 0.1, block: 1)
    let tf = timeTo(fast, from: 0, settle: 0.04, share: 0.632).0, ts = timeTo(slowA, from: 0, settle: 0.04, share: 0.632).0
    // The feedback loop speeds the attack up by its loop gain; the published figures are the
    // time constants of the attack network, so the loop's 63 % times are held to them / loop.
    line(tf <= 0.000_1 && ts >= 0.000_1 && ts <= 0.001, "attack 7: \(f1(tf * 1e6)) µs, attack 1: \(f1(ts * 1e6)) µs to 63 % (≤ 100 µs; 100 … 1000 µs)")
    let r7 = dcTrace(attack: 4, release: 7, hold: 0.2, after: 2, block: 16)
    let r1 = dcTrace(attack: 4, release: 1, hold: 0.2, after: 4, block: 16)
    let tr7 = timeTo(r7, from: 0.2, settle: 2.1, share: 0.632).0, tr1 = timeTo(r1, from: 0.2, settle: 4.1, share: 0.632).0
    line(abs(tr7 - 0.05) / 0.05 < 0.1, "release 7: \(f1(tr7 * 1000)) ms to 63 % (published 50 ± 10 %)")
    line(abs(tr1 - 1.1) / 1.1 < 0.1, "release 1: \(f2(tr1)) s to 63 % (published 1.1 ± 10 %)")
    rig.set("fet.input", 36); rig.set("fet.meter", 0)
    let working = steady(rig, -12)
    rig.set("fet.meter", 3)
    let dark = steady(rig, -12)
    line(abs(dark - working) < 0.001 && rig.meters[CompMeterSlot.power] == 0,
         "METER OFF: the meter goes dark and the sound is unchanged (\(f2(working)) dB both ways, \(f2(working - -12)) dB of gain)")
    line(CompFet.attackDetent(0.3) == 0 && CompFet.attackDetent(0.7) == 1 && CompFet.attackDetent(3.2) == 3.2,
         "ATTACK OFF is a detent: the knob snaps OFF ↔ 1, no dead travel between")
}
cpu({ let r = Rig(CompFetDSP(), CompFet.params); r.set("fet.input", 40); r.set("fet.attack", 7); r.set("fet.ratio", 14); return r }, label: "FET")

// MARK: VCA

print("VCA (published: true RMS; attack 15 ms for 10 dB over, 5 ms for 20, 3 ms for 30; release 120 dB/s; threshold 10 mV … 3 V)")
do {
    let rig = Rig(CompVcaDSP(), CompVca.params)
    // Threshold calibration: 100 mV = −17.8 dBu = −39.8 dBFS.
    let t = CompVca.thresholdDBFS(100)
    line(abs(t - -39.78) < 0.05, "THRESHOLD 100 mV = \(f2(t)) dBFS (−17.8 dBu, +4 dBu = −18 dBFS)")
    rig.set("vca.threshold", 245)   // −30 dBFS
    for (pos, r) in [(1.0, 1.5), (2.0, 2.0), (3.0, 3.0), (4.0, 4.0), (5.0, 6.0), (6.0, 10.0), (7.0, 20.0)] {
        rig.set("vca.ratio", pos)
        let m = ratio(rig, -20, -10, settle: 1.5)
        line(abs(m - r) / r < 0.05, "COMPRESSION \(f1(r)):1 measures \(f2(m)):1 (± 5 %, hard knee)")
    }
    rig.set("vca.ratio", 8)
    let oi1 = steady(rig, -20, settle: 1.5), oi2 = steady(rig, -5, settle: 1.5)
    line(abs(oi2 - oi1) < 0.3, "COMPRESSION ∞: output moves \(f2(oi2 - oi1)) dB for 15 dB more input (< 0.3)")
    rig.set("vca.ratio", 8)
    let below = steady(rig, -40, settle: 1.5) - -40
    line(abs(below) < 0.05, "below threshold: \(f2(below)) dB (untouched)")
    // Attack times (63 % of the final reduction) for 10 / 20 / 30 dB over threshold, at ∞:1.
    for (over, published, lo, hi) in [(10.0, 15.0, 11.0, 20.0), (20.0, 5.0, 3.5, 8.0), (30.0, 3.0, 1.8, 4.5)] {
        let tr = trace(rig, low: -60, high: -30 + over, hold: 1, after: 0.1, block: 8, hz: 2000)
        let a = timeTo(tr, from: 0, settle: 0.9, share: 0.632)
        line(a.0 * 1000 >= lo && a.0 * 1000 <= hi, "attack \(Int(over)) dB over: \(f1(a.0 * 1000)) ms (published \(f1(published)), \(f1(lo)) … \(f1(hi)))")
    }
    // Release rate: 120 dB/s, measured between 80 % and 20 % of a 30 dB release.
    let rel = trace(rig, low: -70, high: 0, hold: 1, after: 1, block: 16, hz: 2000)
    let a80 = timeTo(rel, from: 1, settle: 1.9, share: 0.2), a20 = timeTo(rel, from: 1, settle: 1.9, share: 0.8)
    let dbs = (a80.1 - a80.2) * 0.6 / max(a20.0 - a80.0, 1e-6)
    line(abs(dbs - 120) < 12, "release rate \(f1(dbs)) dB/s (120 ± 12)")
    rig.set("vca.output", 20)
    let up = steady(rig, -60) - -60
    line(abs(up - 20) < 0.1, "OUTPUT GAIN +20: \(f2(up)) dB")
    rig.set("vca.output", 0); rig.set("vca.ratio", 8)
    let d = thd(rig, -10)
    line(d < 0.4, "distortion at 20 dB reduction \(f2(d)) % (published < 0.2 typical at 1 kHz; < 0.4 with the detector's ripple)")
    _ = steady(rig, -50)
    let lampsBelow = (rig.meters[CompMeterSlot.lampA], rig.meters[CompMeterSlot.lampB])
    _ = steady(rig, -10)
    let lampsAbove = (rig.meters[CompMeterSlot.lampA], rig.meters[CompMeterSlot.lampB])
    line(lampsBelow == (1, 0) && lampsAbove == (0, 1), "threshold lamps: BELOW lit under, ABOVE lit over")
}
do {
    // PULL/SC: the detector hears the key, not the input; nothing patched = its own input.
    let rig = Rig(CompVcaDSP(), CompVca.params)
    rig.set("vca.threshold", 100); rig.set("vca.ratio", 8)
    let quiet = sine(-50, seconds: 1.5), loudKey = sine(-6, seconds: 1.5, hz: 200)
    func keyed(_ key: [Float]?, monoRight: Bool = false) -> Double {
        rig.dsp.reset()
        var l = quiet, r = quiet
        let n = l.count
        rig.values.withUnsafeBufferPointer { vp in
            let v = KitValues(base: vp.baseAddress!)
            var i = 0
            while i < n {
                let m = min(256, n - i)
                l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                    if let key { key.withUnsafeBufferPointer { kp in
                        (rig.dsp as? KitSidechainDSP)?.setSidechain(left: monoRight ? nil : kp.baseAddress! + i, right: kp.baseAddress! + i, frames: m)
                        rig.dsp.process(StereoBlock(left: lp.baseAddress! + i, right: rp.baseAddress! + i, frames: m), v)
                    } } else {
                        (rig.dsp as? KitSidechainDSP)?.setSidechain(left: nil, right: nil, frames: 0)
                        rig.dsp.process(StereoBlock(left: lp.baseAddress! + i, right: rp.baseAddress! + i, frames: m), v)
                    }
                } }
                rig.dsp.meter(rig.meters)
                i += m
            }
        }
        return rmsDB(l[Int(rate)...]) - -50
    }
    rig.set("vca.sc", 0)
    let inside = keyed(loudKey)
    line(abs(inside) < 0.1, "PULL/SC in: a loud key is ignored, a −50 dB input passes at \(f2(inside)) dB")
    rig.set("vca.sc", 1)
    let ducked = keyed(loudKey)
    line(ducked < -30 && rig.meters[CompMeterSlot.key] == 1, "PULL/SC out, loud key: the quiet input is pushed down \(f1(ducked)) dB (∞:1 on the key's 34 dB over)")
    let mono = keyed(loudKey, monoRight: true)
    line(abs(mono - ducked) < 0.05 && rig.meters[CompMeterSlot.key] == 1, "PULL/SC right-only mono key matches dual-mono key")
    let none = keyed(nil)
    line(abs(none) < 0.1 && rig.meters[CompMeterSlot.key] == 0, "PULL/SC out, nothing patched, quiet input: \(f2(none)) dB, KEY lamp dark")
    rig.set("vca.sc", 0)
    let ownLoud = steady(rig, -6)
    rig.set("vca.sc", 1)
    rig.dsp.reset(); (rig.dsp as? KitSidechainDSP)?.setSidechain(left: nil, right: nil, frames: 0)
    let pulledLoud = steady(rig, -6)
    line(abs(pulledLoud - ownLoud) < 0.05, "PULL/SC out, nothing patched: it keeps compressing its own input (\(f2(pulledLoud)) vs \(f2(ownLoud)) dB), never dead")
}
cpu({ let r = Rig(CompVcaDSP(), CompVca.params); r.set("vca.threshold", 50); r.set("vca.ratio", 6); return r }, label: "VCA")

// MARK: BUS COMP

print("BUS COMP (published: threshold ±15, ratio 2 / 4 / 10, attack 0.1 … 30 ms, release 0.1 … 1.2 s + AUTO, make-up 0 … 15, SC filter 20 … 500 Hz 12 dB/oct, mix, auto fade 1 … 60 s)")
do {
    let rig = Rig(CompBusDSP(), CompBus.params)
    rig.set("buscomp.threshold", -15)
    for (i, r) in [(0, 2.0), (1, 4.0), (2, 10.0)] {
        rig.set("buscomp.ratio", Double(i))
        let m = ratio(rig, -15, -5, settle: 1.5)
        line(abs(m - r) / r < 0.12, "RATIO \(Int(r)):1 measures \(f2(m)):1 (± 12 %)")
    }
    rig.set("buscomp.ratio", 1); rig.set("buscomp.release", 0)
    var last = -1.0
    for a in 0..<6 {
        rig.set("buscomp.attack", Double(a))
        let tr = trace(rig, low: -60, high: -3, hold: 0.4, after: 0.1, block: 4, hz: 3000)
        let t = timeTo(tr, from: 0, settle: 0.35, share: 0.632).0
        let pub = CompBus.attackMs[a] / 1000
        line(t > last && t <= pub * 2.5 + 0.0005, "ATTACK \(CompBus.attackMs[a]) ms: \(f2(t * 1000)) ms to 63 % (rises step to step, ≤ 2.5× + 0.5 ms)")
        last = t
    }
    rig.set("buscomp.attack", 0)
    for r in 0..<4 {
        rig.set("buscomp.release", Double(r))
        let tr = trace(rig, low: -60, high: -3, hold: 0.3, after: 4, block: 16, hz: 3000)
        let t = timeTo(tr, from: 0.3, settle: 4.2, share: 0.632).0
        let pub = CompBus.releaseSeconds[r]
        line(abs(t - pub) / pub < 0.35, "RELEASE \(pub) s: \(f2(t)) s to 63 % (± 35 %)")
    }
    rig.set("buscomp.release", 4)
    let longPoleResidual = exp(-CompBus.autoLongRecovery / CompBus.autoSlow)
    line(abs(longPoleResidual - 0.03) < 0.0001, "AUTO slow stage reaches 97% recovery at 12 s (calibrated time convention)")
    let shortAuto = trace(rig, low: -60, high: -3, hold: 0.03, after: 4, block: 16, hz: 3000)
    let longAuto = trace(rig, low: -60, high: -3, hold: 4, after: 6, block: 16, hz: 3000)
    let ts = timeTo(shortAuto, from: 0.03, settle: 4, share: 0.632).0, tl = timeTo(longAuto, from: 4, settle: 9.9, share: 0.632).0
    line(ts < 0.25 && tl > 0.7, "AUTO: \(f2(ts)) s after a 30 ms burst, \(f2(tl)) s after 4 s of compression (program dependent)")
    rig.set("buscomp.release", 1); rig.set("buscomp.threshold", -10)
    rig.set("buscomp.hpf", 20)
    let bassFlat = -6 - steady(rig, -6, settle: 1, hz: 60)
    rig.set("buscomp.hpf", 500)
    let bassCut = -6 - steady(rig, -6, settle: 1, hz: 60)
    line(bassCut < bassFlat - 3, "SC FILTER 500 Hz: a 60 Hz tone reduced \(f1(bassCut)) dB vs \(f1(bassFlat)) OFF")
    rig.set("buscomp.hpf", 20); rig.set("buscomp.mix", 0)
    let dry = steady(rig, -6) - -6
    line(abs(dry) < 0.05, "MIX 0: \(f2(dry)) dB (dry)")
    rig.set("buscomp.mix", 100); rig.set("buscomp.in", 0)
    let out = steady(rig, -6) - -6
    line(abs(out) < 0.01, "IN off: \(f2(out)) dB")
    rig.set("buscomp.in", 1); rig.set("buscomp.threshold", 15); rig.set("buscomp.makeup", 15)
    let mk = steady(rig, -40) - -40
    line(abs(mk - 15) < 0.1, "MAKE-UP 15: \(f2(mk)) dB")
    rig.set("buscomp.makeup", 0); rig.set("buscomp.fade", 1); rig.set("buscomp.rate", 2)
    rig.dsp.reset()
    var l = sine(-12, seconds: 3), r = l
    rig.run(&l, &r)
    let at1 = rmsDB(l[Int(0.95 * rate)..<Int(1.05 * rate)]) - -12, at3 = rmsDB(l[Int(2.5 * rate)...])
    line(abs(at1 - -40) < 3 && at3 < -150, "AUTO FADE, RATE 2 s: \(f1(at1)) dB at 1 s (−40 ± 3, straight in dB), silent at 2.5 s")
}
cpu({ let r = Rig(CompBusDSP(), CompBus.params); r.set("buscomp.threshold", -10); r.set("buscomp.hpf", 100); r.set("buscomp.mix", 70); return r }, label: "BUS COMP")

// MARK: RED COMP

print("RED COMP (published: ratio 1.5, 2, 3, 5, 7, 10; threshold −24 … +12 dBu; attack 300 µs … 90 ms; release 0.1 … 4 s + auto; make-up 0 … +20 dB; limiter −24 … +12 dBu in 3 dB steps after the compressor; meter 0 VU = +4 or +14 dBu; soft knee; INPUT and DRY/WET are additions)")
do {
    let rig = Rig(CompRedDSP(), CompRed.params)
    rig.set("redcomp.threshold", -18)     // −18 dBu = −40 dBFS
    for (i, r) in CompRed.ratios.enumerated() {
        rig.set("redcomp.ratio", Double(i))
        let m = ratio(rig, -24, -14, settle: 1.5)
        line(abs(m - Double(r)) / Double(r) < 0.06, "RATIO \(f1(Double(r))):1 measures \(f2(m)):1")
    }
    rig.set("redcomp.ratio", 2)
    let knee = (-40 - steady(rig, -40)) - 0
    line(knee > 0.5 && knee < 2.5, "soft knee: \(f2(knee)) dB of reduction right at threshold")
    rig.set("redcomp.release", 0.1)
    var last = -1.0
    for a in [0.0, 2.5, 5, 7.5, 10] {
        rig.set("redcomp.attack", a)
        let tr = trace(rig, low: -70, high: -10, hold: 0.5, after: 0.1, block: 4, hz: 3000)
        let t = timeTo(tr, from: 0, settle: 0.45, share: 0.632).0
        line(t > last && (a > 0 || t < 0.0006), "ATTACK \(a)/10 (\(f2(CompRed.attackMs(a))) ms): \(f2(t * 1000)) ms to 63 %\(a == 0 ? " (fastest < 0.6 ms)" : "")")
        last = t
    }
    rig.set("redcomp.attack", 0)
    for s in [0.1, 1, 4] {
        rig.set("redcomp.release", s)
        let tr = trace(rig, low: -70, high: -10, hold: 0.3, after: 9, block: 16, hz: 3000)
        let t = timeTo(tr, from: 0.3, settle: 9.2, share: 0.632).0
        line(abs(t - s) / s < 0.3, "RELEASE \(s) s: \(f2(t)) s to 63 % (± 30 %)")
    }
    rig.set("redcomp.auto", 1); rig.set("redcomp.release", 0.1)
    let near = trace(rig, low: -70, high: -36, hold: 1, after: 6, block: 16, hz: 3000)
    let far = trace(rig, low: -70, high: -6, hold: 1, after: 9, block: 16, hz: 3000)
    let tn = timeTo(near, from: 1, settle: 6.9, share: 0.632).0, tf = timeTo(far, from: 1, settle: 9.9, share: 0.632).0
    line(tf > tn * 2, "AUTO RELEASE: \(f2(tn)) s from 4 dB over, \(f2(tf)) s from 34 dB over (further over, longer)")
    rig.set("redcomp.release", 0.4)
    let slower = trace(rig, low: -70, high: -36, hold: 1, after: 6, block: 16, hz: 3000)
    let ts4 = timeTo(slower, from: 1, settle: 6.9, share: 0.632).0
    line(ts4 > tn * 3, "AUTO RELEASE follows the RELEASE knob: \(f2(tn)) s at 0.1 s, \(f2(ts4)) s at 0.4 s (the knob is never dead)")
    rig.set("redcomp.auto", 0); rig.set("redcomp.threshold", 12); rig.set("redcomp.makeup", 20)
    let mk = steady(rig, -70) - -70
    line(abs(mk - 20) < 0.1, "MAKE-UP +20: \(f2(mk)) dB")
    rig.set("redcomp.makeup", 0); rig.set("redcomp.input", 18)
    let inp = steady(rig, -70) - -70
    line(abs(inp - 18) < 0.1, "INPUT +18: \(f2(inp)) dB")
    rig.set("redcomp.input", 0); rig.set("redcomp.threshold", -24); rig.set("redcomp.mix", 0)
    let dry = steady(rig, -10) - -10
    line(abs(dry) < 0.05, "DRY/WET 0: \(f2(dry)) dB (dry)")
    rig.set("redcomp.mix", 100); rig.set("redcomp.comp", 0)
    let out = steady(rig, -10) - -10
    line(abs(out) < 0.1 && rig.meters[CompMeterSlot.reduction] == 0, "COMPRESSOR OFF: \(f2(out)) dB, no reduction 14 dB over")
    rig.set("redcomp.comp", 1)
    // Both meter sources use a single +4 dBu reference; INPUT is pre-trim,
    // OUTPUT is the actual final signal. Changing meter source is audio-neutral.
    rig.set("redcomp.comp", 0); rig.set("redcomp.threshold", 12)
    rig.set("redcomp.input", 0); rig.set("redcomp.makeup", 6)
    rig.set("redcomp.meter", 0)
    let inLevel = steady(rig, -24, settle: 1.5)
    let inAngle = rig.meters[CompMeterSlot.needle]
    let grIn = rig.meters[CompMeterSlot.needle2]
    rig.set("redcomp.meter", 1)
    let outLevel = steady(rig, -24, settle: 1.5)
    let outAngle = rig.meters[CompMeterSlot.needle]
    let grOut = rig.meters[CompMeterSlot.needle2]
    line(abs(outAngle - CompDials.redLevel.angle(for: 1)) < 1.5 && outAngle > inAngle,
         "RED COMP OUTPUT reads the +6 dB makeup gain, INPUT reads the incoming tone")
    line(abs(inLevel - outLevel) < 0.05 && abs(grIn - grOut) < 0.05,
         "RED COMP meter source does not affect output audio or GR meter")
    rig.set("redcomp.meter", 0); rig.set("redcomp.input", 6)
    _ = steady(rig, -24, settle: 1.5)
    line(abs(rig.meters[CompMeterSlot.needle] - inAngle) < 1.5,
         "RED COMP INPUT reads the inlet before input trim")
}
do {
    // The limiter: after compression, an absolute ceiling in dBu, ∞:1, LIMIT lit while it works.
    let rig = Rig(CompRedDSP(), CompRed.params)
    rig.set("redcomp.threshold", 12); rig.set("redcomp.makeup", 20)
    rig.set("redcomp.limit", 1)
    for step in [4, 8, 12] {
        rig.set("redcomp.limthresh", Double(step))
        let ceiling = Double(CompRed.limitDBU(step: step))
        rig.dsp.reset()
        var l = sine(-20, seconds: 1.5), r = l          // +20 make-up: 0 dBFS RMS, +3 dBFS peaks
        rig.run(&l, &r)
        var top: Float = 0
        for x in l[Int(rate)...] { top = max(top, abs(x)) }
        let topDBU = CompLevel.db(top) - CompLevel.dbuToDBFS
        line(abs(Double(topDBU) - ceiling) < 0.5 && rig.meters[CompMeterSlot.lampB] == 1,
             "LIMITER \(Int(ceiling)) dBu: peaks held at \(f1(Double(topDBU))) dBu (± 0.5), LIMIT lit")
    }
    rig.set("redcomp.limthresh", 12)
    let under = steady(rig, -50) - -50
    line(abs(under - 20) < 0.1 && rig.meters[CompMeterSlot.lampB] == 0, "LIMITER under its threshold: \(f2(under)) dB (only the make-up), LIMIT dark")
    rig.set("redcomp.limit", 0)
    rig.dsp.reset()
    var l = sine(-20, seconds: 1), r = l
    rig.run(&l, &r)
    var top: Float = 0
    for x in l[Int(0.5 * rate)...] { top = max(top, abs(x)) }
    line(CompLevel.db(top) > 2.5, "LIMITER out: peaks pass at \(f1(Double(CompLevel.db(top)))) dBFS")
}
cpu({ let r = Rig(CompRedDSP(), CompRed.params); r.set("redcomp.threshold", -8); r.set("redcomp.auto", 1); r.set("redcomp.limit", 1); r.set("redcomp.limthresh", 4); return r }, label: "RED COMP")

// MARK: Sample rates

print("SAMPLE RATES (timing the same at 44.1 … 192 kHz)")
var reference = 0.0
for r in [48_000.0, 44_100, 96_000, 192_000] {
    let rig = Rig(CompVcaDSP(), CompVca.params, rate: r)
    rig.set("vca.threshold", 245); rig.set("vca.ratio", 8)
    rig.dsp.reset()
    var gr: [(Double, Float)] = []
    let n0 = Int(0.5 * r), n1 = Int(0.5 * r)
    var l = (0..<(n0 + n1)).map { i -> Float in Float((i < n0 ? 0.0001 : 0.3) * sin(2 * .pi * 2000 * Double(i) / r)) }
    var rr = l
    rig.run(&l, &rr, block: 16) { end in gr.append((Double(end) / r - 0.5, rig.meters[CompMeterSlot.reduction])) }
    let t = timeTo(gr, from: 0, settle: 0.45, share: 0.632).0
    if r == 48_000 { reference = t }
    line(abs(t - reference) / reference < 0.1, "VCA at \(Int(r)) Hz: attack \(f2(t * 1000)) ms for 16.5 dB over (48 kHz: \(f2(reference * 1000)) ms, ± 10 %)")
}

// MARK: Readouts (the tag shows what the DSP does)

print("READOUTS (ParameterDisplay against each unit's own formula, every 1 % of travel)")
do {
    func spec(_ params: [KitParam], _ id: String) -> ParameterSpec { params.first { $0.spec.id.rawValue == id }!.spec }
    func text(_ p: ParameterSpec, _ v: Double) -> String { ParameterDisplay.text(p, v, context: nil) ?? "?" }
    func value(_ p: ParameterSpec, _ t: Double) -> Double { p.minimum + (p.maximum - p.minimum) * t }
    var misses: [String] = []
    func hold(_ params: [KitParam], _ id: String, _ expect: (Double) -> String) {
        let p = spec(params, id)
        for k in 0...100 {
            let v = value(p, Double(k) / 100)
            if text(p, v) != expect(v) { misses.append("\(id) at \(v): \(text(p, v)) ≠ \(expect(v))"); return }
        }
    }
    hold(CompOpto.params, "opto.gain") { v in v <= 0 ? "-inf dB" : ParameterDisplay.db(CompOpto.gainDB(v)) }
    for id in ["fet.input", "fet.output"] {
        hold(CompFet.params, id) { v in
            let d = CompFet.attenuationDB(v)
            return d.isInfinite ? "−∞ dB" : String(format: "%.1f dB", d == 0 ? 0 : d)
        }
        let p = spec(CompFet.params, id)
        line(text(p, -12) == "−∞ dB" && text(p, 0) == "-48.0 dB" && text(p, 48) == "0.0 dB",
             "\(id): reference end marks and 48 dB attenuation")
    }
    line(CompLevel.lin(Float(CompFet.inputDB(-12))) == 0 && CompLevel.lin(Float(CompFet.outputDB(-12))) == 0,
         "FET both attenuators reach true zero gain")
    line(CompFet.attenuationDB(-6) < -48 && CompFet.inputDB(24) == 0 && CompFet.outputDB(24) == 0,
         "FET extends below 48 dB attenuation, preserves calibrated unity at 24")
    line((0...48).allSatisfy { CompFet.inputDB(Double($0)) == Double($0) - 24 && CompFet.outputDB(Double($0)) == Double($0) - 24 },
         "FET legacy absolute input/output settings retain gain")
    hold(CompFet.params, "fet.attack") { CompFet.attackOff($0) ? "OFF" : ParameterDisplay.ms(1000 * CompFet.attackSeconds($0)) }
    hold(CompFet.params, "fet.release") { ParameterDisplay.ms(1000 * CompFet.releaseSeconds($0)) }
    hold(CompVca.params, "vca.ratio") { v in let r = CompVca.ratio(v); return r.isInfinite ? "∞:1" : ParameterDisplay.ratio(r) }
    hold(CompBus.params, "buscomp.hpf") { CompBus.filterOff($0) ? "OFF" : ParameterDisplay.hz($0) }
    hold(CompRed.params, "redcomp.attack") { ParameterDisplay.ms(CompRed.attackMs($0)) }
    line(misses.isEmpty, misses.isEmpty ? "every readout matches its unit's formula" : misses.joined(separator: "; "))
    line(text(spec(CompOpto.params, "opto.gain"), 50) == "+0.0 dB", "OPTO GAIN at 50: \(text(spec(CompOpto.params, "opto.gain"), 50)) (unity)")
    line(CompRed.limitNames.first == "-24 dBu" && CompRed.limitNames[8] == "0 dBu" && CompRed.limitNames.last == "+12 dBu",
         "RED COMP LIMIT THRESHOLD steps: \(CompRed.limitNames.joined(separator: " "))")
    line(text(spec(CompVca.params, "vca.threshold"), 3000) == "3.00 V", "VCA THRESHOLD top: \(text(spec(CompVca.params, "vca.threshold"), 3000))")
}

sweepAudit([
    SweepUnit(name: "OPTO", params: CompOpto.params, make: { CompOptoDSP() }, working: ["opto.peak": 70],
              outOfCircuit: ["opto.power": 0, "opto.in": 0],
              allowed: [("opto.peak", 0, ["opto.emphasis", "opto.mode"], "PEAK REDUCTION at 0 asks for no reduction, so EMPHASIS and COMPRESS / LIMIT have none to shape")]),
    SweepUnit(name: "FET", params: CompFet.params, make: { CompFetDSP() }, working: ["fet.input": 36],
              outOfCircuit: ["fet.attack": 0, "fet.input": -12, "fet.output": -12]),
    SweepUnit(name: "VCA", params: CompVca.params, make: { CompVcaDSP() }, working: [:],
              outOfCircuit: ["vca.power": 0], keyed: true),
    SweepUnit(name: "BUS COMP", params: CompBus.params, make: { CompBusDSP() }, working: ["buscomp.threshold": -10],
              outOfCircuit: ["buscomp.in": 0, "buscomp.mix": 0],
              allowed: [("buscomp.fade", 0, ["buscomp.rate"], "RATE is AUTO FADE's own time: it works while AUTO FADE is in")],
              sweepWith: ["buscomp.rate": ["buscomp.fade": 1]]),
    SweepUnit(name: "RED COMP", params: CompRed.params, make: { CompRedDSP() }, working: ["redcomp.threshold": -15, "redcomp.limit": 1, "redcomp.limthresh": 4],
              outOfCircuit: ["redcomp.mix": 0],
              allowed: [("redcomp.comp", 0, ["redcomp.ratio", "redcomp.threshold", "redcomp.attack", "redcomp.release", "redcomp.auto"],
                         "COMPRESSOR OFF takes the compressor section out, as the hardware's switch does: its own knobs wait for it"),
                        ("redcomp.limit", 0, ["redcomp.limthresh"], "LIMIT THRESHOLD is the limiter's own knob: it works while LIMITER is on")])
])

// Every vintage compressor must produce finite stereo output across common session formats.
for (name, params, make) in [
    ("OPTO", CompOpto.params, { CompOptoDSP() as KitEffectDSP }),
    ("FET", CompFet.params, { CompFetDSP() as KitEffectDSP }),
    ("VCA", CompVca.params, { CompVcaDSP() as KitEffectDSP }),
    ("BUS", CompBus.params, { CompBusDSP() as KitEffectDSP }),
    ("RED", CompRed.params, { CompRedDSP() as KitEffectDSP })
] {
    var ok = true
    for fs in [44_100.0, 48_000.0, 96_000.0] {
        let rig = Rig(make(), params, rate: fs)
        for size in [64, 128, 256] {
            var l = sine(-12, seconds: 0.12, r: fs), r = l.map { -$0 }
            rig.run(&l, &r, block: size)
            ok = ok && l.allSatisfy { $0.isFinite } && r.allSatisfy { $0.isFinite } && rig.dsp.latencySamples == 0
            rig.dsp.reset()
            rig.dsp.meter(rig.meters)
            ok = ok && rig.meters[CompMeterSlot.reduction] == 0 && rig.meters[CompMeterSlot.needle].isFinite
        }
    }
    line(ok, "\(name): finite stereo, zero latency and cleared GR after reset at 44.1/48/96 kHz, 64/128/256 frames")
}
// MARK: Every unit at every rate, and what its meter says

// The same settings at 44.1, 96 and 192 kHz as at 48 kHz: the reduction a steady tone gets, the
// attack and release (63 % of the way, read off the reduction meter), and the meter against the
// gain change actually heard (the loud tone's drop through the unit, less the quiet tone's).
print("EVERY UNIT AT EVERY RATE (against 48 kHz: reduction ± 0.5 dB, attack and release ± 10 %) AND THE GR METER (± 0.5 dB of the heard change)")
do {
    let units: [(String, [KitParam], () -> KitEffectDSP, [(String, Double)])] = [
        ("OPTO", CompOpto.params, { CompOptoDSP() }, [("opto.peak", 60)]),
        ("FET", CompFet.params, { CompFetDSP() }, [("fet.input", 40), ("fet.attack", 7), ("fet.ratio", 14)]),
        ("VCA", CompVca.params, { CompVcaDSP() }, [("vca.threshold", 50), ("vca.ratio", 6)]),
        ("BUS COMP", CompBus.params, { CompBusDSP() }, [("buscomp.threshold", -10)]),
        ("RED COMP", CompRed.params, { CompRedDSP() }, [("redcomp.threshold", -8), ("redcomp.limit", 0)]),
    ]
    let low = -40.0, high = -10.0
    func tone(_ parts: [(Double, Double)], _ fs: Double) -> [Float] {
        var x: [Float] = []
        var i = 0
        for (db, seconds) in parts {
            let a = pow(10, db / 20) * 2.0.squareRoot()
            for _ in 0..<Int(seconds * fs) { x.append(Float(a * sin(2 * .pi * 1000 * Double(i) / fs))); i += 1 }
        }
        return x
    }
    for (name, params, make, settings) in units {
        struct Take { var reduction = 0.0, meter = 0.0, attack = 0.0, release = 0.0 }
        func measure(_ fs: Double) -> Take {
            let rig = Rig(make(), params, rate: fs)
            for (id, v) in settings { rig.set(id, v) }
            var t = Take()
            // Steady: quiet then loud, each 3 s; the heard change and the meter at the end.
            func through(_ db: Double) -> (Double, Double) {
                rig.dsp.reset()
                var l = tone([(db, 3.5)], fs), r = l
                rig.run(&l, &r)
                return (db - rmsDB(l[Int(3.0 * fs)...]), Double(rig.meters[CompMeterSlot.reduction]))
            }
            let q = through(low), h = through(high)
            t.reduction = h.0 - q.0
            t.meter = h.1 - q.1
            // Attack and release on the meter, read every sample (a FET attacks in a fraction of a ms).
            rig.dsp.reset()
            var l = tone([(low, 1), (high, 2), (low, 4)], fs), r = l
            var g: [(Double, Float)] = []
            g.reserveCapacity(l.count)
            rig.run(&l, &r, block: 1) { end in g.append((Double(end) / fs - 1, rig.meters[CompMeterSlot.reduction])) }
            t.attack = timeTo(g, from: 0, settle: 1.95, share: 0.632).0
            t.release = timeTo(g, from: 2, settle: 5.95, share: 0.632).0
            return t
        }
        let base = measure(48_000)
        line(abs(abs(base.meter) - base.reduction) < 0.5 && base.reduction > 3,
             "\(name) GR meter: reads \(f1(abs(base.meter))) dB, the tone drops \(f1(base.reduction)) dB (\(f1(high)) dB in)")
        for fs in [44_100.0, 96_000.0, 192_000.0] {
            let t = measure(fs)
            let ok = abs(t.reduction - base.reduction) < 0.5 && abs(t.attack - base.attack) <= 0.1 * base.attack + 2 / 48_000
                && abs(t.release - base.release) <= 0.1 * base.release + 2 / 48_000
            line(ok, "\(name) at \(f1(fs / 1000)) kHz: reduction \(f2(t.reduction)) dB, attack \(f3(t.attack * 1000)) ms, release \(f1(t.release * 1000)) ms (48 kHz: \(f2(base.reduction)), \(f3(base.attack * 1000)), \(f1(base.release * 1000)))")
        }
    }
}

print(failures == 0 ? "VINTAGE COMPRESSORS: all checks pass" : "VINTAGE COMPRESSORS: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
