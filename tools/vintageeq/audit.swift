// The Vintage EQ audit (tools/vintageeq/check.sh): sine tones through the real DSP, measured
// against the published hardware figures. Prints every number and fails on any limit missed.
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "  ok   " : "  FAIL ") + what)
    if !ok { failures += 1 }
}
func f1(_ x: Double) -> String { String(format: "%.1f", x) }
func f2(_ x: Double) -> String { String(format: "%.2f", x) }

/// A DSP with its own value array.
final class Rig {
    let dsp: KitEffectDSP
    let index: KitIndex
    var values: [Double]
    let rate: Double
    init(_ dsp: KitEffectDSP, _ index: KitIndex, rate: Double = 48000, _ set: [String: Double] = [:]) {
        self.dsp = dsp; self.index = index; self.rate = rate
        values = index.defaults
        for (k, v) in set { values[index[k]] = v }
        dsp.prepare(sampleRate: rate, maximumFrames: 512)
    }
    func set(_ s: [String: Double]) { for (k, v) in s { values[index[k]] = v } }
    /// Runs `input` (mono to both sides) through, returns the left output.
    func run(_ input: [Float], block: Int = 256, rightPolarity: Float = 1) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        values.withUnsafeBufferPointer { vb in
            let v = KitValues(base: vb.baseAddress!)
            var i = 0
            while i < input.count {
                let n = min(block, input.count - i)
                for k in 0..<n { l[k] = input[i + k]; r[k] = input[i + k] * rightPolarity }
                dsp.process(StereoBlock(left: l, right: r, frames: n), v)
                for k in 0..<n { out[i + k] = l[k] }
                i += n
            }
        }
        return out
    }
    /// Gain in dB of a sine at `hz` (amplitude `dbfs` peak), after settling.
    func gainDB(_ hz: Double, dbfs: Double = -30) -> Double {
        dsp.reset()
        let a = Float(pow(10, dbfs / 20))
        let skip = Int(rate * max(0.3, 4 / hz)), n = skip + Int(rate * max(0.2, 20 / hz))
        let x = (0..<n).map { a * Float(sin(2 * Double.pi * hz * Double($0) / rate)) }
        let y = run(x)
        var si = 0.0, so = 0.0
        for i in skip..<n { si += Double(x[i] * x[i]); so += Double(y[i] * y[i]) }
        return 10 * log10(so / si)
    }
    /// THD (%) of a sine at `hz` with `dbfs` peak level: harmonics 2…9 against the fundamental.
    func thd(_ hz: Double, dbfs: Double) -> (thd: Double, second: Double, third: Double) {
        dsp.reset()
        let a = Float(pow(10, dbfs / 20))
        let period = rate / hz
        let cycles = Int(rate * 0.4 / period)
        let len = Int(Double(cycles) * period)
        let skip = Int(rate * 0.4)
        let x = (0..<(skip + len)).map { a * Float(sin(2 * Double.pi * hz * Double($0) / rate)) }
        let y = Array(run(x)[skip...])
        func amp(_ h: Int) -> Double {
            var c = 0.0, s = 0.0
            let w = 2 * Double.pi * hz * Double(h) / rate
            for (i, v) in y.enumerated() { c += Double(v) * cos(w * Double(i)); s += Double(v) * sin(w * Double(i)) }
            return 2 * (c * c + s * s).squareRoot() / Double(y.count)
        }
        let f = amp(1)
        var sum = 0.0
        for h in 2...9 where hz * Double(h) < rate / 2 { let a = amp(h); sum += a * a }
        return (100 * sum.squareRoot() / f, 100 * amp(2) / f, 100 * amp(3) / f)
    }
}

func geom(_ lo: Double, _ hi: Double, _ n: Int) -> [Double] { (0..<n).map { lo * pow(hi / lo, Double($0) / Double(n - 1)) } }

// MARK: VINTAGE TUBE EQ

print("VINTAGE TUBE EQ (program + midrange)")
do {
    let rig = Rig(VintageTubeEQDSP(), VintageTubeEQ.ix)
    let flat = geom(30, 15000, 12).map { rig.gainDB($0) }
    check(flat.allSatisfy { abs($0) < 0.4 }, "all knobs at 0: flat ±0.4 dB 30 Hz – 15 kHz through tubes and transformers (worst \(f2(flat.map(abs).max()!)) dB)")
    let dsp = rig.dsp as! VintageTubeEQDSP
    let sweep = geom(10, 20000, 600)
    // Measured hardware curves (an analyser's plot of a reissued unit, every LOW setting at full
    // BOOST, then full ATTEN), read off the plot to about ±0.5 dB: (setting, Hz, dB).
    let measuredBoost: [(Int, Double, Double)] = [
        (3, 25, 16.0), (3, 100, 13.5), (3, 500, 4.0), (3, 1000, 0.6),
        (2, 30, 15.3), (2, 100, 10.6), (2, 200, 6.4), (2, 700, 1.0),
        (1, 30, 13.3), (1, 50, 10.8), (1, 200, 2.7), (1, 300, 1.3),
        (0, 30, 9.5), (0, 50, 6.5), (0, 200, 0.8)]
    let measuredCut: [(Int, Double, Double)] = [
        (0, 25, -15.8), (0, 40, -13.1), (0, 500, -0.2),
        (1, 30, -18.2), (1, 100, -11.8), (1, 200, -7.0), (1, 500, -1.9),
        (2, 30, -19.4), (2, 70, -17.6), (2, 300, -8.9), (2, 1000, -2.1),
        (3, 50, -19.4), (3, 100, -18.2), (3, 150, -16.8)]
    for (label, points, knob) in [("BOOST", measuredBoost, "vtube.lowboost"), ("ATTEN", measuredCut, "vtube.lowatten")] {
        var worst = 0.0, at = ""
        for (setting, hz, want) in points {
            rig.set(["vtube.lowfreq": Double(setting), "vtube.lowboost": 0, "vtube.lowatten": 0]); rig.set([knob: 10]); _ = rig.run([0])
            let got = dsp.curveDB(hz).program
            if abs(got - want) > worst { worst = abs(got - want); at = "\(Int(VintageTubeEQ.lowFrequencies[setting])) Hz setting at \(Int(hz)) Hz: \(f1(got)) vs \(f1(want))" }
        }
        check(worst < 1.5, "LOW \(label) 10 on all four settings against the measured hardware curves: worst \(f2(worst)) dB (\(at)), \(points.count) points")
    }
    for (i, hz) in VintageTubeEQ.lowFrequencies.enumerated() {
        rig.set(["vtube.lowfreq": Double(i), "vtube.lowboost": 10, "vtube.lowatten": 0]); _ = rig.run([0])
        let peak = sweep.map { dsp.curveDB($0).program }.max()!
        rig.set(["vtube.lowboost": 0, "vtube.lowatten": 10]); _ = rig.run([0])
        let cut = sweep.map { dsp.curveDB($0).program }.min()!
        check(peak > 12 && peak < 17.5 && cut < -15 && cut > -21, "LOW \(Int(hz)) Hz: BOOST 10 tops out at \(f1(peak)) dB, ATTEN 10 at \(f1(cut)) dB (measured: +16 / −20 on 100 Hz)")
    }
    // The low-end trick: both at once on one setting.
    for (i, hz) in VintageTubeEQ.lowFrequencies.enumerated() {
        rig.set(["vtube.lowfreq": Double(i), "vtube.lowboost": 10, "vtube.lowatten": 10]); _ = rig.run([0])
        let both = sweep.map { dsp.curveDB($0).program }
        let iv = both.indices.min { both[$0] < both[$1] }!
        let low = dsp.curveDB(20).program
        check(low > 3 && both[iv] < -1 && sweep[iv] > hz,
              "LOW \(Int(hz)) Hz BOOST 10 + ATTEN 10: \(f1(low)) dB at 20 Hz, \(f1(dsp.curveDB(hz).program)) dB at \(Int(hz)) Hz, dip \(f1(both[iv])) dB at \(Int(sweep[iv])) Hz")
    }
    for (b, a) in [(5.0, 5.0), (10.0, 5.0), (5.0, 10.0)] {
        rig.set(["vtube.lowfreq": 1, "vtube.lowboost": b, "vtube.lowatten": a]); _ = rig.run([0])
        print("         30 Hz BOOST \(Int(b)) + ATTEN \(Int(a)): " + [20.0, 30, 50, 80, 120, 200, 300, 500].map { "\(Int($0)) Hz \(f1(dsp.curveDB($0).program))" }.joined(separator: ", "))
    }
    rig.set(["vtube.lowboost": 0, "vtube.lowatten": 0])
    for (i, hz) in VintageTubeEQ.highFrequencies.enumerated() {
        rig.set(["vtube.highfreq": Double(i), "vtube.highboost": 10, "vtube.bandwidth": 0]); _ = rig.run([0])
        let sharp = dsp.curveDB(hz).program, sharpHalf = dsp.curveDB(hz / 2).program
        let peakHz = sweep.max { dsp.curveDB($0).program < dsp.curveDB($1).program }!
        rig.set(["vtube.bandwidth": 10]); _ = rig.run([0])
        let broad = dsp.curveDB(hz).program, broadHalf = dsp.curveDB(hz / 2).program
        let played = rig.gainDB(hz)
        check(sharp > 15 && sharp < 21 && broad < sharp - 6 && abs(peakHz / hz - 1) < 0.08 && abs(played - broad) < 0.5,
              "HIGH \(Int(hz)) Hz BOOST 10: SHARP \(f1(sharp)) dB (peak at \(Int(peakHz)) Hz), BROAD \(f1(broad)) dB; an octave down \(f1(sharpHalf)) / \(f1(broadHalf)) dB; played \(f1(played)) dB")
    }
    rig.set(["vtube.highboost": 0, "vtube.bandwidth": 5])
    for (i, hz) in VintageTubeEQ.attenFrequencies.enumerated() {
        rig.set(["vtube.attensel": Double(i), "vtube.highatten": 10]); _ = rig.run([0])
        let at = dsp.curveDB(hz).program, top = dsp.curveDB(20000).program, low = dsp.curveDB(hz / 8).program
        check(at < -10 && top <= at + 0.01 && low > -4, "HIGH ATTEN \(Int(hz)) Hz at 10: \(f1(low)) dB at \(Int(hz / 8)) Hz, \(f1(at)) dB at \(Int(hz)) Hz, \(f1(top)) dB at 20 kHz")
    }
    rig.set(["vtube.highatten": 0])
    for (name, freqs, sel, knob, sign) in [("LOW PEAK", VintageTubeEQ.peakLowFrequencies, "vtube.peaklowfreq", "vtube.peaklow", 1.0),
                                           ("DIP", VintageTubeEQ.dipFrequencies, "vtube.dipfreq", "vtube.dip", -1.0),
                                           ("HIGH PEAK", VintageTubeEQ.peakHighFrequencies, "vtube.peakhighfreq", "vtube.peakhigh", 1.0)] {
        var worst = 0.0
        for (i, hz) in freqs.enumerated() {
            rig.set([sel: Double(i), knob: 10]); _ = rig.run([0])
            let target = name == "HIGH PEAK" ? 8.0 : 10.0
            worst = max(worst, abs(dsp.curveDB(hz).mid - sign * target))
        }
        rig.set([knob: 0])
        check(worst < 0.2, "\(name) at 10: \(sign > 0 ? "+" : "−")\(name == "HIGH PEAK" ? 8 : 10) dB at every printed frequency (worst error \(f2(worst)) dB, \(freqs.count) positions)")
    }
    // The curve the DSP plays equals the design.
    rig.set(["vtube.highfreq": 3, "vtube.highboost": 6, "vtube.lowboost": 5])
    let played = rig.gainDB(8000), designed = dsp.curveDB(8000).program
    check(abs(played - designed) < 0.3, "audio through the unit matches the drawn curve at 8 kHz (\(f2(played)) vs \(f2(designed)) dB)")
    rig.set(["vtube.highboost": 0, "vtube.lowboost": 0])
    let t0 = rig.thd(1000, dbfs: -18 + 3), t14 = rig.thd(1000, dbfs: -4 + 3), t40 = rig.thd(40, dbfs: -4 + 3)
    check(t0.thd < 0.15 && t14.thd > 0.4 && t14.thd < 3 && t40.thd > t14.thd,
          "tube + transformer: \(f2(t0.thd)) % at 0 VU, \(f2(t14.thd)) % at +14 VU 1 kHz, \(f2(t40.thd)) % at +14 VU 40 Hz (the transformer adds at the bottom)")
    rig.set(["vtube.mains": 1]); rig.dsp.reset()
    let hum = rig.run([Float](repeating: 0, count: 48000))
    let humRMS = (hum[24000...].map { Double($0 * $0) }.reduce(0, +) / 24000).squareRoot()
    check(20 * log10(humRMS) < -95 && 20 * log10(humRMS) > -110, "MAINS 60 Hz: hum and hiss at \(f1(20 * log10(humRMS))) dBFS; OFF: silence")
}

// MARK: VINTAGE GRAPHIC EQ

print("VINTAGE GRAPHIC EQ")
do {
    let rig = Rig(VintageGraphicEQDSP(), VintageGraphicEQ.ix)
    let dsp = rig.dsp as! VintageGraphicEQDSP
    let flat = geom(30, 15000, 12).map { rig.gainDB($0) }
    check(flat.allSatisfy { abs($0) < 0.2 }, "all sliders at 0: flat ±0.2 dB 30 Hz – 15 kHz (worst \(f2(flat.map(abs).max()!)) dB)")
    var worst = 0.0
    for (i, hz) in VintageGraphicEQ.centers.enumerated() {
        for g in [12.0, -12.0] {
            rig.set(["vgraphic.band\(i)": g]); _ = rig.run([0])
            worst = max(worst, abs(dsp.curveDB(hz) - g))
        }
        rig.set(["vgraphic.band\(i)": 0])
    }
    check(worst < 0.3, "every band reaches ±12 dB at its centre with the others at 0 (worst error \(f2(worst)) dB, 31 Hz … 16 kHz)")
    let half = VintageGraphicEQ.dB(travel: 0.5)
    check(abs(half - 4) < 0.05, "slider law: half travel = \(f2(half)) dB (published: extra resolution inside ±4 dB)")
    rig.set(["vgraphic.band5": 6, "vgraphic.band8": -9]); _ = rig.run([0])
    let p1 = rig.gainDB(1000), d1 = dsp.curveDB(1000), p8 = rig.gainDB(8000), d8 = dsp.curveDB(8000)
    var sweepWorst = 0.0, sweepAt = 0.0
    for hz in geom(30, 16000, 24) {
        let e = abs(rig.gainDB(hz) - dsp.curveDB(hz))
        if e > sweepWorst { sweepWorst = e; sweepAt = hz }
    }
    check(abs(p1 - d1) < 0.15 && abs(p8 - d8) < 0.25 && sweepWorst < 0.4,
          "audio through the network matches its analog curve: 1 kHz \(f2(p1)) vs \(f2(d1)) dB, 8 kHz \(f2(p8)) vs \(f2(d8)) dB; worst \(f2(sweepWorst)) dB at \(Int(sweepAt)) Hz over 30 Hz – 16 kHz")
    rig.set(["vgraphic.band5": 0, "vgraphic.band8": 0])
    // One amplifier: neighbours share the summing node, so two adjacent boosts are less than
    // the sum of each alone, and all ten up gives a lifted, rippled whole.
    rig.set(["vgraphic.band5": 12]); _ = rig.run([0]); let alone5 = dsp.curveDB(1414)
    rig.set(["vgraphic.band5": 0, "vgraphic.band6": 12]); _ = rig.run([0]); let alone6 = dsp.curveDB(1414)
    rig.set(["vgraphic.band5": 12]); _ = rig.run([0]); let both = dsp.curveDB(1414)
    check(both < alone5 + alone6 - 0.1, "1 kHz and 2 kHz both +12: \(f1(both)) dB between them at 1.4 kHz, against \(f1(alone5 + alone6)) dB if the bands were separate filters")
    for i in 0..<10 { rig.set(["vgraphic.band\(i)": 12]) }
    _ = rig.run([0])
    let allUp = geom(40, 12000, 200).map { dsp.curveDB($0) }
    print("         all ten +12: \(f1(allUp.min()!)) … \(f1(allUp.max()!)) dB from 40 Hz to 12 kHz")
    for i in 0..<10 { rig.set(["vgraphic.band\(i)": 0]) }
    // Proportional Q: half-gain width at +3 vs +12 (octaves).
    func width(_ g: Double) -> Double {
        rig.set(["vgraphic.band5": g]); _ = rig.run([0])
        let f = geom(100, 10000, 800)
        let m = f.map { dsp.curveDB($0) }
        let above = f.indices.filter { m[$0] >= g / 2 }
        return log2(f[above.last!] / f[above.first!])
    }
    let w3 = width(3), w12 = width(12)
    check(w3 > w12 * 1.15, "proportional Q: 1 kHz half-gain width \(f2(w3)) oct at +3 dB, \(f2(w12)) oct at +12 dB")
    rig.set(["vgraphic.band5": 12]); _ = rig.run([0])
    let octave = dsp.curveDB(500), two = dsp.curveDB(250)
    check(octave < 6.5 && two < 1.5, "+12 dB at 1 kHz: \(f1(octave)) dB an octave away, \(f1(two)) dB two octaves away (contained to its octave)")
    rig.set(["vgraphic.band5": -12]); _ = rig.run([0])
    let cutCurve = geom(100, 10000, 40).map { dsp.curveDB($0) }
    rig.set(["vgraphic.band5": 12]); _ = rig.run([0])
    let boostCurve = geom(100, 10000, 40).map { dsp.curveDB($0) }
    let mirror = zip(cutCurve, boostCurve).map { abs($0 + $1) }.max()!
    check(mirror < 0.1, "cut mirrors boost (boost + cut = flat within \(f2(mirror)) dB)")
    rig.set(["vgraphic.band5": 0])
    let a = rig.thd(1000, dbfs: -2 + 3), lo = rig.thd(40, dbfs: -2 + 3)
    check(a.thd <= 0.055 && lo.thd > a.thd, "op-amp + transformer at +20 dBu: \(f2(a.thd)) % at 1 kHz (published ≤ 0.05 % max), \(f2(lo.thd)) % at 40 Hz")
    rig.set(["vgraphic.analog": 0])
    let clean = rig.thd(1000, dbfs: -2 + 3)
    check(clean.thd < 0.001, "ANALOG off: \(String(format: "%.4f", clean.thd)) % (clean)")
    rig.set(["vgraphic.analog": 1, "vgraphic.polarity": 1])
    let x = (0..<4800).map { Float(sin(Double($0) * 0.05)) * 0.01 }
    rig.dsp.reset()
    let y = rig.run(x)
    check(y[3000 + Oversampler2x.latency] * x[3000] < 0 && rig.dsp.latencySamples == Oversampler2x.latency, "POLARITY flips the signal (\(rig.dsp.latencySamples)-sample delay reported for compensation)")
}

// MARK: VINTAGE CONSOLE EQ

print("VINTAGE CONSOLE EQ")
do {
    let rig = Rig(VintageConsoleEQDSP(), VintageConsoleEQ.ix)
    let dsp = rig.dsp as! VintageConsoleEQDSP
    let flat = geom(30, 15000, 12).map { rig.gainDB($0) }
    check(flat.allSatisfy { abs($0) < 0.2 }, "LINE 0 dB, EQ flat: ±0.2 dB 30 Hz – 15 kHz (worst \(f2(flat.map(abs).max()!)) dB)")
    let bump = rig.gainDB(14, dbfs: -30), corner = rig.gainDB(6, dbfs: -30)
    check(bump > 0.2 && bump < 0.9 && corner < -1.5 && corner > -4.5, "input transformer: \(f2(bump)) dB at 14 Hz (+0.5 published), \(f2(corner)) dB at 6 Hz (−3 published)")
    for (i, g) in VintageConsoleEQ.lineSteps.enumerated() {
        rig.set(["vconsole.linegain": Double(i)])
        let m = rig.gainDB(1000, dbfs: -40)
        if abs(m - g) > 0.2 { check(false, "LINE \(Int(g)) dB measured \(f2(m))") }
    }
    check(true, "LINE gain: all 7 steps −10 … +20 dB in 5 dB steps within 0.2 dB")
    rig.set(["vconsole.linegain": 2, "vconsole.mic": 1, "vconsole.micgain": 12])
    let mic80 = rig.gainDB(1000, dbfs: -70)
    rig.set(["vconsole.mic": 0, "vconsole.pad": 1])
    let pad = rig.gainDB(1000)
    check(abs(mic80 - 30) < 0.3 && abs(pad + 20) < 0.2, "MIC 80: \(f1(mic80)) dB (a mic 50 dB under line), PAD \(f1(pad)) dB")
    rig.set(["vconsole.pad": 0])
    rig.set(["vconsole.hf": 16]); _ = rig.run([0])
    let hf12 = dsp.curveDB(12000), hf2 = dsp.curveDB(2000)
    let hfPlayed = rig.gainDB(12000)
    check(abs(hf12 - 8) < 0.1 && abs(hfPlayed - hf12) < 0.2 && hf2 > 0.3 && hf2 < 3, "played \(f2(hfPlayed)) dB; " + "HF +16: \(f1(hf12)) dB at 12 kHz (the shelf's midpoint), \(f1(hf2)) dB at 2 kHz (the gentle shelf reaches down)")
    rig.set(["vconsole.hf": 0])
    let top20 = rig.gainDB(20000), top20Curve = dsp.channelDB(20000)
    let hi = Rig(VintageConsoleEQDSP(), VintageConsoleEQ.ix, rate: 96000)
    let top40 = (hi.dsp as! VintageConsoleEQDSP).channelDB(40000), top40Played = hi.gainDB(40000)
    check(top20 > -0.5 && top20 < 0.05 && abs(top40 + 3) < 0.3 && abs(top40Played + 3) < 0.4,
          "channel top: \(f2(top20)) dB at 20 kHz (curve \(f2(top20Curve))), at 96 kHz \(f2(top40Played)) dB at 40 kHz (published ±0.5 dB to 20 kHz, −3 dB at 40 kHz)")
    var worst = 0.0
    for i in 1..<VintageConsoleEQ.midFrequencies.count {
        for g in [18.0, -18.0] {
            rig.set(["vconsole.midfreq": Double(i), "vconsole.mid": g]); _ = rig.run([0])
            worst = max(worst, abs(dsp.curveDB(VintageConsoleEQ.midFrequencies[i]) - g))
        }
    }
    check(worst < 0.2, "MID ±18 dB at 360, 700, 1.6k, 3.2k, 4.8k, 7.2k (worst error \(f2(worst)) dB)")
    rig.set(["vconsole.midfreq": 0, "vconsole.mid": 0])
    for i in 1..<VintageConsoleEQ.lowFrequencies.count {
        let hz = VintageConsoleEQ.lowFrequencies[i]
        rig.set(["vconsole.lowfreq": Double(i), "vconsole.low": 16]); _ = rig.run([0])
        let deep = dsp.curveDB(hz / 8), dip = geom(hz, hz * 8, 200).map { dsp.curveDB($0) }.min()!
        check(abs(deep - 16) < 0.6 && dip < -0.2, "LOW \(Int(hz)) Hz +16: \(f1(deep)) dB in the bass, the inductor shelf's dip above it \(f1(dip)) dB")
    }
    rig.set(["vconsole.lowfreq": 0, "vconsole.low": 0])
    for i in 1..<VintageConsoleEQ.hpfFrequencies.count {
        let hz = VintageConsoleEQ.hpfFrequencies[i]
        rig.set(["vconsole.hpf": Double(i)]); _ = rig.run([0])
        let at = dsp.curveDB(hz), slope = dsp.curveDB(hz / 4) - dsp.curveDB(hz / 8)
        check(abs(at + 3) < 0.3 && abs(slope - 18) < 1.5, "HIGH PASS \(Int(hz)) Hz: \(f1(at)) dB at the corner, \(f1(slope)) dB/oct below")
    }
    rig.set(["vconsole.hpf": 0])
    let t4 = rig.thd(1000, dbfs: -18 + 3), t24 = rig.thd(1000, dbfs: 2 + 3)
    check(t4.thd < 0.005 && t24.thd > t4.thd * 10, "class-A line path: \(String(format: "%.4f", t4.thd)) % at +4 dBu (0.003 % published), \(f2(t24.thd)) % at +24 dBu")
    rig.set(["vconsole.power": 0])
    let x = (0..<4800).map { Float(sin(Double($0) * 0.031)) * 0.3 }
    rig.dsp.reset()
    let y = rig.run(x)
    let lag = rig.dsp.latencySamples
    check(lag == Oversampler2x.latency && zip(x[600...], y[(600 + lag)...]).allSatisfy { abs($0 - $1) < 1e-6 },
          "POWER off: the signal passes untouched (\(lag)-sample delay reported for compensation)")
    rig.set(["vconsole.power": 1, "vconsole.fader": VintageConsoleEQ.faderFloor])
    check(rig.gainDB(1000) < -100, "fader at the bottom (∞): silence")
}

// MARK: VU needle

print("VU NEEDLE")
do {
    var n = VintageVUNeedle()
    let fs = 48000.0
    n.prepare(sampleRate: fs)
    var t99 = -1.0, top: Float = 0
    for i in 0..<Int(fs * 1.5) {
        let p = n.tick(Float(sin(2 * Double.pi * 1000 * Double(i) / fs)) * 1.414)  // 0 VU sine
        if t99 < 0 && p >= 0.99 { t99 = Double(i) / fs }
        top = max(top, p)
    }
    check(abs(t99 - 0.3) < 0.03 && top > 1.005 && top < 1.02,
          "0 VU step: 99 % at \(Int(t99 * 1000)) ms (300 ms standard), overshoot \(f2(Double(top - 1) * 100)) % (1–1.5 %)")
}

// The stock tube EQ is stereo. Equal-amplitude antiphase inputs must still meter normally.
do {
    let rig = Rig(VintageTubeEQDSP(), VintageTubeEQ.ix)
    let meters = UnsafeMutablePointer<Float>.allocate(capacity: 64)
    meters.initialize(repeating: 0, count: 64)
    defer { meters.deallocate() }
    let x = (0..<48_000).map { Float(sin(2 * Double.pi * 1000 * Double($0) / 48_000)) * 0.14 }
    _ = rig.run(x)
    rig.dsp.meter(meters)
    let normal = [meters[VintageTubeEQ.Meter.programNeedle], meters[VintageTubeEQ.Meter.midNeedle]]
    rig.dsp.reset()
    _ = rig.run(x, rightPolarity: -1)
    rig.dsp.meter(meters)
    let opposite = [meters[VintageTubeEQ.Meter.programNeedle], meters[VintageTubeEQ.Meter.midNeedle]]
    check(zip(normal, opposite).allSatisfy { pair in pair.0 > 0.1 && abs(pair.0 - pair.1) < 0.05 },
          "tube EQ program and mid meters do not cancel on antiphase stereo")
}

// MARK: Faces: every control pressed, turned and dragged through the face's own touch code

/// What a face's touches read and write, over a rig's values (FaceState on the iPad).
final class FaceStore: VintageParameters {
    let rig: Rig
    var gestures = 0, open = 0
    init(_ rig: Rig) { self.rig = rig }
    func value(_ id: String) -> Double { rig.values[rig.index[id]] }
    func range(_ id: String) -> (min: Double, max: Double, def: Double) {
        let s = rig.index.params[rig.index[id]].spec
        return (s.minimum, s.maximum, s.defaultValue)
    }
    func begin() { gestures += 1; open += 1 }
    func set(_ id: String, _ v: Double) { rig.values[rig.index[id]] = v }
    func end() { open -= 1 }
}

/// A finger: lands on the control's own spot, slides `dy` points (up is negative) at `speed`
/// points per second (a steady hand by default), lifts.
@discardableResult
func drag(_ panel: VintagePanel, _ store: FaceStore, _ i: Int, dy: CGFloat, scale: CGFloat = 0.5, fine: Bool = false,
          speed: Double = 250, taps: inout VintageTaps) -> Int? {
    let p = panel.controls[i].hit.target
    let screen = CGPoint(x: p.x * scale, y: p.y * scale)
    guard var t = VintageTouch(panel: panel, plate: p, screen: screen, scale: scale, params: store) else { return nil }
    var y = screen.y
    if dy != 0 {
        let dir: CGFloat = dy < 0 ? -1 : 1
        var clock = Date(timeIntervalSinceReferenceDate: 0)
        y += dir * (VintageFeel.slack + 1)                       // the break-away
        t.move(to: CGPoint(x: screen.x, y: y), fine: fine, params: store, time: clock)
        var left = abs(dy)
        while left > 0 {
            let step = min(4, left); left -= step
            y += dir * step
            clock = clock.addingTimeInterval(Double(step) / speed)
            t.move(to: CGPoint(x: screen.x + 0.3, y: y), fine: fine, params: store, time: clock)
        }
    }
    t.end(params: store, now: Date(), taps: &taps)
    return t.index
}

func top(_ a: VintageAction, _ r: (min: Double, max: Double, def: Double)) -> Double {
    switch a {
    case let .selector(t, values): return values?.last ?? r.min + Double(t.detents.count - 1)
    default: return r.max
    }
}
func bottom(_ a: VintageAction, _ r: (min: Double, max: Double, def: Double)) -> Double {
    switch a {
    case let .selector(_, values): return values?.first ?? r.min
    default: return r.min
    }
}

func faceAudit(_ name: String, _ panel: VintagePanel, _ make: () -> KitEffectDSP, _ index: KitIndex, setup: [String: Double]) {
    print("\(name): every control through the face")
    let store = FaceStore(Rig(make(), index, setup))
    var taps = VintageTaps()
    // Every parameter has a control on the face.
    var reached = Set<String>()
    for c in panel.controls { reached.insert(c.id); if let a = c.altID { reached.insert(a) } }
    let missing = index.params.map { $0.spec.id.rawValue }.filter { !reached.contains($0) }
    check(missing.isEmpty, "every parameter has a control on the face" + (missing.isEmpty ? "" : ": missing \(missing)"))
    // Blank plate takes nothing (a corner of each edge).
    let corners = [CGPoint(x: 3, y: 3), CGPoint(x: panel.size.width - 3, y: 3), CGPoint(x: 3, y: panel.size.height - 3),
                   CGPoint(x: panel.size.width - 3, y: panel.size.height - 3)]
    check(corners.allSatisfy { panel.control(at: $0) == nil }, "the bare plate's corners take no touch")
    var dead: [String] = []
    for (i, c) in panel.controls.enumerated() {
        for alt in (c.switchID == nil ? [false] : [false, true]) {
            if let sw = c.switchID { store.set(sw, alt ? 1 : 0) }
            let (id, action) = c.resolved(store.value)
            let r = store.range(id)
            let label = id + (alt ? " (switched)" : "")
            guard panel.control(at: c.hit.target) == i else { dead.append(label + ": its spot belongs to another control"); continue }
            switch action {
            case .toggle:
                let before = store.value(id)
                drag(panel, store, i, dy: 0, taps: &taps)
                let once = store.value(id)
                taps = VintageTaps()
                drag(panel, store, i, dy: 0, taps: &taps)
                taps = VintageTaps()
                if !((once >= 0.5) != (before >= 0.5) && (store.value(id) >= 0.5) == (before >= 0.5)) { dead.append(label + ": a tap does not flip it") }
            default:
                drag(panel, store, i, dy: 4000, taps: &taps)
                let low = store.value(id)
                drag(panel, store, i, dy: -4000, taps: &taps)
                let high = store.value(id)
                if abs(low - bottom(action, r)) > 1e-6 || abs(high - top(action, r)) > 1e-6 {
                    dead.append(label + ": drag reached \(f2(low))…\(f2(high)), range \(f2(bottom(action, r)))…\(f2(top(action, r)))")
                }
                // Double-tap: back to the default.
                taps = VintageTaps()
                drag(panel, store, i, dy: 0, taps: &taps)
                drag(panel, store, i, dy: 0, taps: &taps)
                if case .knob = action, abs(store.value(id) - r.def) > 1e-6 { dead.append(label + ": double-tap does not reset it") }
                taps = VintageTaps()
            }
            if let sw = c.switchID { store.set(sw, setup[sw] ?? index.defaults[index[sw]]) }
        }
    }
    check(dead.isEmpty, "every control answers the finger (\(panel.controls.count) controls)" + (dead.isEmpty ? "" : ":\n        " + dead.joined(separator: "\n        ")))
    check(store.open == 0, "every gesture that opened an undo step closed it")
    // A greased pot's weight (KnobWeight): half the travel after the break-away = half a knob,
    // whatever the window's size; Shift = a fifth; a fast flick gets only part of its distance.
    let half = CGFloat(VintageFeel.knobTravel / 2)
    if let k = panel.controls.indices.first(where: { if case .knob = panel.controls[$0].action { return true } else { return false } }) {
        let id = panel.controls[k].id, r = store.range(id)
        var halves: [Double] = []
        for scale in [0.3, 1.0] as [CGFloat] {
            store.set(id, r.min)
            drag(panel, store, k, dy: -half, scale: scale, taps: &taps); taps = VintageTaps()
            halves.append((store.value(id) - r.min) / (r.max - r.min))
        }
        store.set(id, r.min)
        drag(panel, store, k, dy: -half, fine: true, taps: &taps); taps = VintageTaps()
        let fine = (store.value(id) - r.min) / (r.max - r.min)
        store.set(id, r.min)
        drag(panel, store, k, dy: -half, speed: 3000, taps: &taps); taps = VintageTaps()
        let flick = (store.value(id) - r.min) / (r.max - r.min)
        check(halves.allSatisfy { abs($0 - 0.5) < 0.02 } && abs(fine - 0.1) < 0.01 && flick < 0.4 && flick >= 0.25,
              "\(id): \(Int(half)) pt turns it \(halves.map { f2($0 * 100) }) % at 0.3× and 1× windows (50 %), Shift \(f2(fine * 100)) % (10 %), a 3000 pt/s flick \(f2(flick * 100)) % (25 … 40 %)")
    }
}

// MARK: Every knob's whole range reaches the sound

/// The output at a few probe tones (complex, so polarity counts) for a multi-tone input.
/// `silent`: no input, for what a unit adds on its own (the MAINS selectors' hum).
func probe(_ rig: Rig, silent: Bool = false) -> [Double] {
    let hz: [Double] = silent ? [50, 60, 100, 120, 150, 180] : [50, 60, 120, 220, 700, 1500, 3200, 7000, 12000, 17000]
    rig.dsp.reset()
    let n = 24000, skip = 12000
    let x: [Float] = silent ? [Float](repeating: 0, count: n) : (0..<n).map { i in
        Float(hz.enumerated().reduce(0.0) { $0 + 0.02 * sin(2 * Double.pi * $1.element * Double(i) / rig.rate + Double($1.offset)) })
    }
    let y = rig.run(x)
    var out: [Double] = []
    for f in hz {
        var c = 0.0, s = 0.0
        let w = 2 * Double.pi * f / rig.rate
        for i in skip..<n { c += Double(y[i]) * cos(w * Double(i)); s += Double(y[i]) * sin(w * Double(i)) }
        out += [c / Double(n - skip), s / Double(n - skip)]
    }
    return out
}
func distance(_ a: [Double], _ b: [Double]) -> Double {
    var d = 0.0, m = 0.0
    for i in a.indices { d += (a[i] - b[i]) * (a[i] - b[i]); m += max(a[i] * a[i], b[i] * b[i]) }
    return (d / max(m, 1e-30)).squareRoot()
}

/// Sweeps every parameter over its range (21 points, or every step) from two different settings
/// of everything else: each step must change the sound, the output must stay finite, and the
/// sound must hold still while nothing moves.
func sweepAudit(_ name: String, _ make: () -> KitEffectDSP, _ index: KitIndex, bases: [[String: Double]], needs: [String: [String: Double]] = [:], hum: Set<String> = []) {
    print("\(name): every value of every control reaches the sound")
    var dead: [String] = []
    var bad = false
    for (bi, base) in bases.enumerated() {
        for p in index.params {
            let id = p.spec.id.rawValue, s = p.spec
            let rig = Rig(make(), index, base.merging(needs[id] ?? [:]) { $1 })
            let steps = s.stepNames.isEmpty ? (s.maximum - s.minimum == 1 ? 2 : 21) : s.stepNames.count
            var last: [Double]? = nil
            for k in 0..<steps {
                let v = steps == 2 && s.stepNames.isEmpty ? s.minimum + Double(k) : (s.stepNames.isEmpty ? s.minimum + (s.maximum - s.minimum) * Double(k) / Double(steps - 1) : s.minimum + Double(k))
                rig.set([id: v])
                let o = probe(rig) + (hum.contains(id) ? probe(rig, silent: true).map { $0 * 1e4 } : [])
                if o.contains(where: { !$0.isFinite }) { bad = true }
                if let l = last, distance(o, l) < 2e-4 { dead.append("\(id) \(f2(rig.values[index[id]] - (s.maximum - s.minimum) / Double(steps - 1)))→\(f2(v)) (setting \(bi + 1))") }
                last = o
            }
        }
    }
    check(!bad, "the output stays finite at every value")
    check(dead.isEmpty, "no dead values: every step of every control changes the sound, from two settings of the rest" + (dead.isEmpty ? "" : ":\n        " + dead.prefix(30).joined(separator: "\n        ")))
    // Nothing switches itself: the same settings, the same sound, a second apart.
    let rig = Rig(make(), index, bases[0])
    let a = probe(rig)
    _ = rig.run([Float](repeating: 0.01, count: 48000))
    let b = probe(rig)
    check(distance(a, b) < 1e-3, "the sound holds still while nothing moves (\(String(format: "%.1e", distance(a, b))))")
}

faceAudit("VINTAGE TUBE EQ", VintagePanels.tube, { VintageTubeEQDSP() }, VintageTubeEQ.ix, setup: [:])
faceAudit("VINTAGE GRAPHIC EQ", VintagePanels.graphic, { VintageGraphicEQDSP() }, VintageGraphicEQ.ix, setup: [:])
faceAudit("VINTAGE CONSOLE EQ", VintagePanels.console, { VintageConsoleEQDSP() }, VintageConsoleEQ.ix, setup: [:])

let tubeA: [String: Double] = ["vtube.lowboost": 4, "vtube.lowatten": 3, "vtube.highboost": 5, "vtube.highatten": 4,
                               "vtube.peaklow": 5, "vtube.dip": 4, "vtube.peakhigh": 5]
let tubeB: [String: Double] = ["vtube.lowboost": 7, "vtube.lowatten": 6, "vtube.highboost": 3, "vtube.highatten": 7, "vtube.bandwidth": 8,
                               "vtube.peaklow": 2, "vtube.dip": 8, "vtube.peakhigh": 7, "vtube.lowfreq": 1, "vtube.highfreq": 1,
                               "vtube.attensel": 2, "vtube.peaklowfreq": 3, "vtube.dipfreq": 8, "vtube.peakhighfreq": 1, "vtube.gain": -4, "vtube.midgain": 3]
// MAINS on each unit adds that unit's own hum (−84 dB): heard with no input.
sweepAudit("VINTAGE TUBE EQ", { VintageTubeEQDSP() }, VintageTubeEQ.ix, bases: [tubeA, tubeB], hum: ["vtube.mains", "vtube.midmains"])
let graphicA = Dictionary(uniqueKeysWithValues: (0..<10).map { ("vgraphic.band\($0)", Double($0 % 3) * 3 - 3) })
let graphicB = Dictionary(uniqueKeysWithValues: (0..<10).map { ("vgraphic.band\($0)", Double(5 - $0)) }).merging(["vgraphic.output": -3]) { $1 }
sweepAudit("VINTAGE GRAPHIC EQ", { VintageGraphicEQDSP() }, VintageGraphicEQ.ix, bases: [graphicA, graphicB])
let consoleA: [String: Double] = ["vconsole.linegain": 4, "vconsole.hf": 5, "vconsole.midfreq": 3, "vconsole.mid": 6, "vconsole.lowfreq": 2, "vconsole.low": 5, "vconsole.hpf": 1]
let consoleB: [String: Double] = ["vconsole.hf": -4, "vconsole.midfreq": 5, "vconsole.mid": -5, "vconsole.lowfreq": 4, "vconsole.low": -6, "vconsole.hpf": 2,
                                  "vconsole.mic": 1, "vconsole.micgain": 4, "vconsole.pad": 1, "vconsole.fader": -6, "vconsole.output": 3]
// MIC GAIN is heard with the MIC input picked, LINE GAIN with the line input. (With both gains at
// their defaults the two inputs are level-matched, so LINE / MIC is swept with LINE at +10.)
sweepAudit("VINTAGE CONSOLE EQ", { VintageConsoleEQDSP() }, VintageConsoleEQ.ix, bases: [consoleA, consoleB],
           needs: ["vconsole.micgain": ["vconsole.mic": 1], "vconsole.linegain": ["vconsole.mic": 0]])

// All three stock EQs: process common sample rates / buffer sizes, including stereo antiphase.
for (name, index, make) in [
    ("TUBE", VintageTubeEQ.ix, { VintageTubeEQDSP() as KitEffectDSP }),
    ("GRAPHIC", VintageGraphicEQ.ix, { VintageGraphicEQDSP() as KitEffectDSP }),
    ("CONSOLE", VintageConsoleEQ.ix, { VintageConsoleEQDSP() as KitEffectDSP })
] {
    var ok = true
    for fs in [44_100.0, 48_000.0, 96_000.0] {
        let rig = Rig(make(), index, rate: fs)
        for block in [64, 128, 256] {
            rig.dsp.reset()
            let x = (0..<Int(fs * 0.1)).map { Float(sin(2 * Double.pi * 1000 * Double($0) / fs)) * 0.1 }
            let y = rig.run(x, block: block, rightPolarity: -1)
            ok = ok && y.allSatisfy { $0.isFinite }
            // The declared latency is where an impulse actually comes out (the 2x filters; TUBE and CONSOLE
            // run at the session rate from 88.2 kHz up).
            rig.dsp.reset()
            var click = [Float](repeating: 0, count: 256); click[0] = 0.5
            let heard = rig.run(click, block: block)
            let top = heard.indices.max { abs(heard[$0]) < abs(heard[$1]) } ?? 0
            ok = ok && top == rig.dsp.latencySamples && rig.dsp.latencySamples == (name != "GRAPHIC" && fs > 80_000 ? 0 : Oversampler2x.latency)
        }
    }
    check(ok, "\(name): finite audio, and an impulse lands at the declared latency at 44.1/48/96 kHz, 64/128/256 frames")
}

// MARK: CPU

print("CPU (one instance, stereo, 48 kHz, % of one core)")
func cpu(_ name: String, _ make: () -> KitEffectDSP, _ index: KitIndex, _ set: [String: Double]) {
    let rig = Rig(make(), index, set)
    let block = 256
    let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
    for i in 0..<block { l[i] = Float(sin(Double(i) * 0.1)) * 0.2; r[i] = l[i] }
    var best = Double.infinity
    rig.values.withUnsafeBufferPointer { vb in
        let v = KitValues(base: vb.baseAddress!)
        for _ in 0..<5 {
            let blocks = 48000 * 2 / block
            let t = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<blocks { rig.dsp.process(StereoBlock(left: l, right: r, frames: block), v) }
            let secs = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e9
            best = min(best, secs / 2 * 100)
        }
    }
    check(best < 2, "\(name): \(f2(best)) %")
}
cpu("VINTAGE TUBE EQ, every band in", { VintageTubeEQDSP() }, VintageTubeEQ.ix,
    ["vtube.lowboost": 6, "vtube.lowatten": 4, "vtube.highboost": 5, "vtube.highatten": 3, "vtube.peaklow": 4, "vtube.dip": 3, "vtube.peakhigh": 4, "vtube.mains": 1])
cpu("VINTAGE GRAPHIC EQ, all ten bands moved", { VintageGraphicEQDSP() }, VintageGraphicEQ.ix,
    Dictionary(uniqueKeysWithValues: (0..<10).map { ("vgraphic.band\($0)", Double($0 % 2 == 0 ? 5 : -4)) }))
cpu("VINTAGE CONSOLE EQ, every band in, MIC 60", { VintageConsoleEQDSP() }, VintageConsoleEQ.ix,
    ["vconsole.hf": 6, "vconsole.midfreq": 3, "vconsole.mid": 5, "vconsole.lowfreq": 2, "vconsole.low": 4, "vconsole.hpf": 1, "vconsole.mic": 1, "vconsole.micgain": 8])

// MARK: Sample rates: the same curves at 44.1 and 48 kHz as at 96 kHz

print("SAMPLE RATES (top-band boosts played at 44.1 and 48 kHz against 96 kHz, ±1 dB to 16 kHz)")
do {
    let cases: [(String, () -> KitEffectDSP, KitIndex, [String: Double])] = [
        ("VINTAGE TUBE EQ, HIGH BOOST 10 at 16 kHz", { VintageTubeEQDSP() }, VintageTubeEQ.ix, ["vtube.highfreq": 6, "vtube.highboost": 10]),
        ("VINTAGE TUBE EQ, HIGH ATTEN 10, ATTEN SEL top", { VintageTubeEQDSP() }, VintageTubeEQ.ix,
         ["vtube.highatten": 10, "vtube.attensel": Double(VintageTubeEQ.attenFrequencies.count - 1)]),
        ("VINTAGE GRAPHIC EQ, 8k and 16k bands +12", { VintageGraphicEQDSP() }, VintageGraphicEQ.ix, ["vgraphic.band8": 12, "vgraphic.band9": 12]),
        ("VINTAGE CONSOLE EQ, HF +16, MID 7.2k +18", { VintageConsoleEQDSP() }, VintageConsoleEQ.ix, ["vconsole.hf": 16, "vconsole.midfreq": 6, "vconsole.mid": 18]),
    ]
    let probe: [Double] = [100, 1000, 4000, 8000, 12000, 16000]
    for (name, make, index, set) in cases {
        let ref = Rig(make(), index, rate: 96000, set)
        let want = probe.map { ref.gainDB($0) }
        var worst = 0.0, at = 0.0, rateAt = 0.0
        for fs in [44_100.0, 48_000.0] {
            let rig = Rig(make(), index, rate: fs, set)
            for (k, hz) in probe.enumerated() {
                let e = abs(rig.gainDB(hz) - want[k])
                if e > worst { worst = e; at = hz; rateAt = fs }
            }
        }
        check(worst < 1, "\(name): \(probe.map { f1($0 / 1000) }.joined(separator: "/")) kHz at 96 kHz \(want.map(f1).joined(separator: " ")) dB; worst miss at 44.1/48 kHz \(f2(worst)) dB (\(f1(at / 1000)) kHz, \(f1(rateAt / 1000)) kHz)")
    }
}

print(failures == 0 ? "R VINTAGE EQ: all passed" : "R VINTAGE EQ: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
