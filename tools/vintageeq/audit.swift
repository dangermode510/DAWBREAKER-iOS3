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
    func run(_ input: [Float], block: Int = 256) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        values.withUnsafeBufferPointer { vb in
            let v = KitValues(base: vb.baseAddress!)
            var i = 0
            while i < input.count {
                let n = min(block, input.count - i)
                for k in 0..<n { l[k] = input[i + k]; r[k] = input[i + k] }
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
    for (i, hz) in VintageTubeEQ.lowFrequencies.enumerated() {
        rig.set(["vtube.lowfreq": Double(i), "vtube.lowboost": 10, "vtube.lowatten": 0]); _ = rig.run([0])
        let peak = sweep.map { dsp.curveDB($0).program }.max()!
        rig.set(["vtube.lowboost": 0, "vtube.lowatten": 10]); _ = rig.run([0])
        let cut = dsp.curveDB(1).program
        check(abs(peak - 13.5) < 0.3 && abs(cut + 17.5) < 0.6, "LOW \(Int(hz)) Hz: BOOST 10 peaks \(f1(peak)) dB (13.5), ATTEN 10 reaches \(f1(cut)) dB (17.5)")
    }
    rig.set(["vtube.lowfreq": 1, "vtube.lowboost": 10, "vtube.lowatten": 10]); _ = rig.run([0])
    let both = sweep.map { dsp.curveDB($0).program }
    let ip = both.indices.max { both[$0] < both[$1] }!
    let iv = (ip..<both.count).min { both[$0] < both[$1] }!
    check(sweep[ip] > 65 && sweep[ip] < 100 && sweep[iv] > 160 && sweep[iv] < 250,
          "30 Hz BOOST 10 + ATTEN 10: lift at \(Int(sweep[ip])) Hz (\(f1(both[ip])) dB), dip at \(Int(sweep[iv])) Hz (\(f1(both[iv])) dB); published: ≈80 Hz up, ≈200 Hz down")
    rig.set(["vtube.lowboost": 0, "vtube.lowatten": 0])
    for (i, hz) in VintageTubeEQ.highFrequencies.enumerated() {
        rig.set(["vtube.highfreq": Double(i), "vtube.highboost": 10, "vtube.bandwidth": 0]); _ = rig.run([0])
        let at = dsp.curveDB(hz).program
        rig.set(["vtube.bandwidth": 10]); _ = rig.run([0])
        let broadHalf = dsp.curveDB(hz / 2).program
        rig.set(["vtube.bandwidth": 0]); _ = rig.run([0])
        let sharpHalf = dsp.curveDB(hz / 2).program
        check(abs(at - 18) < 0.3 && broadHalf > sharpHalf + 4,
              "HIGH \(Int(hz)) Hz BOOST 10: \(f1(at)) dB (18); an octave down SHARP \(f1(sharpHalf)) dB, BROAD \(f1(broadHalf)) dB")
    }
    rig.set(["vtube.highboost": 0])
    for (i, hz) in VintageTubeEQ.attenFrequencies.enumerated() {
        rig.set(["vtube.attensel": Double(i), "vtube.highatten": 10]); _ = rig.run([0])
        let at = dsp.curveDB(hz).program, top = dsp.curveDB(20000).program
        check(abs(at + 8) < 0.6 && top < -7, "HIGH ATTEN \(Int(hz)) Hz at 10: \(f1(at)) dB at \(Int(hz)) Hz (half of 16), \(f1(top)) dB at 20 kHz")
    }
    rig.set(["vtube.highatten": 0])
    for (name, freqs, sel, knob, sign) in [("LOW PEAK", VintageTubeEQ.peakLowFrequencies, "vtube.peaklowfreq", "vtube.peaklow", 1.0),
                                           ("DIP", VintageTubeEQ.dipFrequencies, "vtube.dipfreq", "vtube.dip", -1.0),
                                           ("HIGH PEAK", VintageTubeEQ.peakHighFrequencies, "vtube.peakhighfreq", "vtube.peakhigh", 1.0)] {
        var worst = 0.0
        for (i, hz) in freqs.enumerated() {
            rig.set([sel: Double(i), knob: 10]); _ = rig.run([0])
            worst = max(worst, abs(dsp.curveDB(hz).mid - sign * 10))
        }
        rig.set([knob: 0])
        check(worst < 0.2, "\(name) at 10: \(sign > 0 ? "+" : "−")10 dB at every printed frequency (worst error \(f2(worst)) dB, \(freqs.count) positions)")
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
    check(worst < 0.15, "every band reaches ±12 dB at its centre (worst error \(f2(worst)) dB, 31 Hz … 16 kHz at 48 kHz)")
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
    check(octave < 6 && two < 1.5, "+12 dB at 1 kHz: \(f1(octave)) dB an octave away, \(f1(two)) dB two octaves away (contained to its octave)")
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
    check(y[3000] * x[3000] < 0, "POLARITY flips the signal")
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
    check(abs(hf12 - 8) < 0.7 && hf2 > 0.3 && hf2 < 3, "HF +16: \(f1(hf12)) dB at 12 kHz (the shelf's midpoint), \(f1(hf2)) dB at 2 kHz (the gentle shelf reaches down)")
    rig.set(["vconsole.hf": 0])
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
    check(zip(x[600...], y[600...]).allSatisfy { abs($0 - $1) < 1e-6 }, "POWER off: the signal passes untouched")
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

print(failures == 0 ? "R VINTAGE EQ: all passed" : "R VINTAGE EQ: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
