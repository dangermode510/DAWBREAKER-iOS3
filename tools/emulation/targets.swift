import Foundation
// The bench targets for R EMULATION: for each 500-series module, the circuit class it models and
// that class's published behaviour as numeric windows. Every window is a gate (tools/emulation/
// check.sh fails when it is missed) unless it is marked `known`: a measured gap that is listed as a
// follow-up in docs/EMULATION_AUDIT.md.

struct Check {
    let name: String
    let expected: String
    let lo: Double, hi: Double
    let unit: String
    var known = false
    let measure: () -> Double
}

struct Audit {
    let typeID: String
    let circuit: String
    let checks: [Check]
}

func D(_ id: String) -> ProcessorDescriptor { EffectCatalog.descriptor(for: id)! }
func with(_ base: M.Values, _ extra: M.Values) -> M.Values { base.merging(extra) { $1 } }
func ck(_ name: String, _ expected: String, _ lo: Double, _ hi: Double, _ unit: String, known: Bool = false, _ f: @escaping () -> Double) -> Check {
    Check(name: name, expected: expected, lo: lo, hi: hi, unit: unit, known: known, measure: f)
}

// MARK: Shared check builders

/// Flat response between 30 Hz and 16 kHz (worst deviation from 1 kHz, dB).
func flatness(_ d: ProcessorDescriptor, _ v: M.Values, level: Double = -30, freqs: [Double] = [30, 60, 120, 500, 2000, 5000, 10000, 16000]) -> Double {
    let ref = M.gain(d, v, 1000, level: level)
    return M.response(d, v, freqs, level: level).map { abs($0 - ref) }.max() ?? 0
}
func h2overH3(_ d: ProcessorDescriptor, _ v: M.Values, level: Double, f: Double = 1000) -> Double {
    let h = M.harmonics(d, v, f: f, level: level)
    return h.h2 / max(h.h3, 1e-6)
}
func thd(_ d: ProcessorDescriptor, _ v: M.Values, level: Double, f: Double = 1000) -> Double { M.harmonics(d, v, f: f, level: level).thd }
/// Share (%) of an opto's reduction left `at` seconds after a `hold`-second burst ends.
func glowLeft(_ d: ProcessorDescriptor, _ v: M.Values, hold: Double, at: Double) -> Double {
    let g = M.gainTrack(d, v, low: -60, high: -20, hold: hold, after: at + 0.5)
    let base = g.track[g.stepAt - 40..<g.stepAt - 2].reduce(0, +) / 38
    let start = base - g.track[g.backAt - 1]
    let k = min(g.track.count - 1, g.backAt + Int(at * 4000))
    return (base - g.track[k]) / max(start, 1e-6) * 100
}
func noiseCheck(_ d: ProcessorDescriptor, _ v: M.Values = [:], max: Double = -90, expected: String = "silent in, silent out") -> Check {
    ck("noise floor", expected, -400, max, "dBFS") { M.noise(d, v) }
}
func dcCheck(_ d: ProcessorDescriptor, _ v: M.Values = [:]) -> Check {
    ck("DC on a loud 1 kHz tone", "none (blocked)", -400, -60, "dBFS") { M.dc(d, v) }
}

// MARK: The audits

enum Targets {
    static var audits: [Audit] { dynamics + eqs + amps + saturation + modulation + filters + delays + reverbs }

    // MARK: Dynamics
    static var dynamics: [Audit] {
        let b76 = D("danger.black76"), glow = D("danger.glow"), glue = D("danger.glue"), press = D("danger.press"), fast = D("danger.fast")
        let desk = D("danger.desk"), eqc = D("danger.eqcomp"), sibil = D("danger.sibil"), silence = D("danger.silence"), brick = D("danger.brick")
        let b12: M.Values = ["b76.input": 12]
        let glowLift: M.Values = ["glow.peak": 40]
        let glueHard: M.Values = ["glue.threshold": -20, "glue.auto": 0]
        let deskComp: M.Values = ["desk.comp.in": 1, "desk.comp.thresh": -30]
        let eqcOnly: M.Values = ["eqc.eqin": 0, "eqc.threshold": -30]
        return [
            Audit(typeID: "danger.black76", circuit: "FET limiting amplifier (class-A line amp, output transformer)", checks: [
                ck("ratio 4 above threshold", "about 4:1 (3 … 5.5)", 3, 5.5, ":1") { M.ratio(b76, b12, from: -20, to: -10) },
                ck("ratio 20 above threshold", "limiting, 12:1 or more", 12, 99, ":1") { M.ratio(b76, with(b12, ["b76.ratio": 3]), from: -20, to: -10) },
                ck("attack, fastest", "20 µs class (≤ 0.5 ms at this resolution)", 0, 0.5, "ms") { M.attackRelease(b76, with(b12, ["b76.attack": 0.02]), low: -50, high: -10).attackMS },
                ck("attack, slowest", "800 µs (0.4 … 1.6 ms)", 0.4, 1.6, "ms") { M.attackRelease(b76, with(b12, ["b76.attack": 0.8]), low: -50, high: -10).attackMS },
                ck("release, fastest (63 %)", "50 ms (25 … 100)", 25, 100, "ms") { M.attackRelease(b76, with(b12, ["b76.release": 50]), low: -50, high: -10).releaseMS },
                ck("release, slowest (63 %)", "1.1 s (0.55 … 2.2 s)", 550, 2200, "ms") { M.attackRelease(b76, with(b12, ["b76.release": 1100]), low: -50, high: -10).releaseMS },
                ck("THD, no reduction (−30 dBFS)", "0.02 … 0.5 %", 0.02, 0.5, "%") { thd(b76, [:], level: -30) },
                ck("THD at ~10 dB reduction", "rises with reduction: 0.3 … 3 %", 0.3, 3, "%") { thd(b76, b12, level: -14) },
                ck("H2 / H3 at ~10 dB reduction", "even-dominant (> 1)", 1, 1e9, "×") { h2overH3(b76, b12, level: -14) },
                ck("response 30 Hz … 16 kHz, no reduction", "flat within 1 dB", 0, 1, "dB") { flatness(b76, [:], level: -40) },
                noiseCheck(b76), dcCheck(b76),
            ]),
            Audit(typeID: "danger.fast", circuit: "FET compressor", checks: [
                ck("ratio 4 above threshold", "about 4:1 (3 … 5.5)", 3, 5.5, ":1") { M.ratio(fast, ["fast.input": 12], from: -14, to: -4) },
                ck("ratio 20 above threshold", "12:1 or more", 12, 99, ":1") { M.ratio(fast, ["fast.input": 12, "fast.ratio": 3], from: -14, to: -4) },
                ck("attack at 0.1 ms", "≤ 0.5 ms", 0, 0.5, "ms") { M.attackRelease(fast, ["fast.attack": 0.1, "fast.input": 12], low: -50, high: -6).attackMS },
                ck("release at 1 (100 ms)", "50 … 200 ms", 50, 200, "ms") { M.attackRelease(fast, ["fast.input": 12], low: -50, high: -6).releaseMS },
                ck("THD, no reduction (−30 dBFS)", "0.02 … 0.5 %", 0.02, 0.5, "%") { thd(fast, [:], level: -30) },
                ck("H2 / H3 at ~10 dB reduction", "even-dominant (> 1)", 1, 1e9, "×") { h2overH3(fast, ["fast.input": 12], level: -10) },
                noiseCheck(fast), dcCheck(fast),
            ]),
            Audit(typeID: "danger.glow", circuit: "optical leveller (electro-luminescent cell, tube make-up)", checks: [
                ck("COMP ratio above the knee", "about 3:1 (2.5 … 4.5)", 2.5, 4.5, ":1") { M.ratio(glow, glowLift, from: -25, to: -15) },
                ck("LIMIT ratio above the knee", "high: 8:1 … 30:1", 8, 30, ":1") { M.ratio(glow, with(glowLift, ["glow.mode": 1]), from: -25, to: -15) },
                ck("attack (63 %)", "about 10 ms (5 … 20)", 5, 20, "ms") { M.attackRelease(glow, glowLift, low: -60, high: -20).attackMS },
                ck("reduction left 60 ms into the release", "about half (0.06 s for 50 %): 35 … 65 %", 35, 65, "%") { glowLeft(glow, glowLift, hold: 1, at: 0.06) },
                ck("time to 90 % release after a 1 s hold", "complete release over 1 … 15 s", 1000, 15000, "ms") { M.attackRelease(glow, glowLift, low: -60, high: -20, hold: 1, after: 18, remaining: 0.1).releaseMS },
                ck("program dependence (left after 1 s: 6 s hold ÷ 0.3 s hold)", "slower after long reduction: 1.2× or more", 1.2, 1e9, "×") {
                    glowLeft(glow, glowLift, hold: 6, at: 1) / glowLeft(glow, glowLift, hold: 0.3, at: 1) },
                ck("THD at −18 dBFS, no reduction", "0.05 … 0.5 %", 0.05, 0.5, "%") { thd(glow, ["glow.peak": 0], level: -18) },
                ck("H2 / H3 at −18 dBFS", "even-dominant (> 1)", 1, 1e9, "×") { h2overH3(glow, ["glow.peak": 0], level: -18) },
                ck("response 30 Hz … 16 kHz", "flat within 0.5 dB", 0, 0.5, "dB") { flatness(glow, ["glow.peak": 0], level: -40) },
                noiseCheck(glow), dcCheck(glow, ["glow.peak": 0]),
            ]),
            Audit(typeID: "danger.glue", circuit: "console VCA bus compressor", checks: [
                ck("ratio 4 above threshold", "about 4:1 (3 … 5)", 3, 5, ":1") { M.ratio(glue, glueHard, from: -8, to: 2) },
                ck("ratio 10 above threshold", "about 10:1 (7 … 14)", 7, 14, ":1") { M.ratio(glue, with(glueHard, ["glue.ratio": 10]), from: -8, to: 2) },
                ck("attack at 10 ms (63 %)", "5 … 20 ms", 5, 20, "ms") { M.attackRelease(glue, glueHard, low: -40, high: 0).attackMS },
                ck("attack at 0.1 ms (63 %)", "≤ 1 ms", 0, 1, "ms") { M.attackRelease(glue, with(glueHard, ["glue.attack": 0.1]), low: -40, high: 0).attackMS },
                ck("release at 0.1 s (63 %)", "50 … 200 ms", 50, 200, "ms") { M.attackRelease(glue, with(glueHard, ["glue.release": 0.1]), low: -40, high: 0).releaseMS },
                ck("release at 1.2 s (63 %)", "0.6 … 2.4 s", 600, 2400, "ms") { M.attackRelease(glue, with(glueHard, ["glue.release": 1.2]), low: -40, high: 0).releaseMS },
                ck("AUTO: release after 5 s ÷ after 0.2 s", "program dependent: 1.5× or more", 1.5, 1e9, "×") {
                    let a: M.Values = ["glue.threshold": -20]
                    return M.attackRelease(glue, a, low: -40, high: 0, hold: 5, after: 6).releaseMS / M.attackRelease(glue, a, low: -40, high: 0, hold: 0.2, after: 6).releaseMS },
                ck("THD, no reduction (−18 dBFS)", "clean VCA: under 0.05 %", 0, 0.05, "%") { thd(glue, ["glue.threshold": 10], level: -18) },
                ck("response 30 Hz … 16 kHz", "flat within 0.3 dB", 0, 0.3, "dB") { flatness(glue, ["glue.threshold": 10]) },
                noiseCheck(glue), dcCheck(glue),
            ]),
            Audit(typeID: "danger.press", circuit: "VCA compressor", checks: [
                ck("ratio 4:1 above threshold", "3 … 5", 3, 5, ":1") { M.ratio(press, ["press.input": 12], from: -14, to: -4) },
                ck("ratio 12:1 above threshold", "8 … 16", 8, 16, ":1") { M.ratio(press, ["press.input": 12, "press.ratio": 3], from: -14, to: -4) },
                ck("attack at 3 ms (63 %)", "1.5 … 6 ms", 1.5, 6, "ms") { M.attackRelease(press, ["press.input": 12], low: -50, high: -6).attackMS },
                ck("release at 150 ms (63 %)", "75 … 300 ms", 75, 300, "ms") { M.attackRelease(press, ["press.input": 12], low: -50, high: -6).releaseMS },
                ck("THD, no reduction (−30 dBFS)", "clean VCA: under 0.05 %", 0, 0.05, "%") { thd(press, [:], level: -30) },
                noiseCheck(press), dcCheck(press),
            ]),
            Audit(typeID: "danger.desk", circuit: "large-format console channel (filters, 4-band EQ, gate, compressor)", checks: [
                ck("HIGH PASS slope (one octave below 200 Hz)", "18 dB/oct console filter (15 … 19)", 15, 19, "dB/oct") { M.slope(desk, ["desk.hpf": 200], 25) },
                ck("LOW PASS slope (6 → 12 kHz, 3 kHz corner)", "12 dB/oct (steeper near the top of the band: 10 … 16)", 10, 16, "dB/oct") { -M.slope(desk, ["desk.lpf": 3000], 6000) },
                ck("HMF bell +15 dB at 1.5 kHz", "14 … 16 dB", 14, 16, "dB") { M.gain(desk, ["desk.hmf.gain": 15], 1500) },
                ck("all EQ at 0", "flat within 0.1 dB", 0, 0.1, "dB") { flatness(desk, [:]) },
                ck("compressor ratio 3 above threshold", "2.5 … 3.6", 2.5, 3.6, ":1") { M.ratio(desk, deskComp, from: -16, to: -6) },
                ck("compressor attack at 3 ms (63 %)", "1.5 … 6 ms", 1.5, 6, "ms") { M.attackRelease(desk, deskComp, low: -50, high: -6).attackMS },
                ck("gate RANGE 30 dB, closed", "27 … 33 dB of attenuation", 27, 33, "dB") { -M.gain(desk, ["desk.gate.in": 1, "desk.gate.thresh": -20], 1000, level: -40, settle: 1) },
                ck("THD at −18 dBFS", "clean console: under 0.01 %", 0, 0.01, "%") { thd(desk, [:], level: -18) },
                noiseCheck(desk), dcCheck(desk),
            ]),
            Audit(typeID: "danger.eqcomp", circuit: "tube EQ into an optical-style compressor", checks: [
                ck("LOW +12 at 30 Hz", "shelf near full: 10 … 12.5 dB", 10, 12.5, "dB") { M.gain(eqc, ["eqc.low": 12, "eqc.compin": 0], 30) },
                ck("HIGH +12 at 16 kHz", "shelf near full: 9 … 12.5 dB", 9, 12.5, "dB") { M.gain(eqc, ["eqc.high": 12, "eqc.compin": 0], 16000) },
                ck("ratio 3 above threshold", "2.4 … 3.8", 2.4, 3.8, ":1") { M.ratio(eqc, eqcOnly, from: -14, to: -4) },
                ck("attack (63 %)", "optical: 5 … 20 ms", 5, 20, "ms") { M.attackRelease(eqc, eqcOnly, low: -60, high: -6).attackMS },
                ck("release at 0.5 s (63 %)", "0.25 … 1 s", 250, 1000, "ms") { M.attackRelease(eqc, eqcOnly, low: -60, high: -6).releaseMS },
                ck("all EQ at 0, comp out", "flat within 0.2 dB", 0, 0.2, "dB") { flatness(eqc, ["eqc.compin": 0]) },
                noiseCheck(eqc), dcCheck(eqc),
            ]),
            Audit(typeID: "danger.sibil", circuit: "de-esser (band-detected ducking)", checks: [
                ck("reduction on a 6.5 kHz tone 20 dB over threshold", "close to RANGE 12 dB (9 … 12.5)", 9, 12.5, "dB") { -M.gain(sibil, [:], 6500, level: 0) },
                ck("reduction on 300 Hz at the same level", "under 1 dB (band only)", 0, 1, "dB") { -M.gain(sibil, [:], 300, level: 0) },
                noiseCheck(sibil), dcCheck(sibil),
            ]),
            Audit(typeID: "danger.silence", circuit: "noise gate / expander", checks: [
                ck("attenuation when closed (RANGE −60)", "55 … 62 dB", 55, 62, "dB") { -M.gain(silence, [:], 1000, level: -60, settle: 1) },
                ck("open above threshold", "0 … 0.5 dB loss", 0, 0.5, "dB") { -M.gain(silence, [:], 1000, level: -20) },
                noiseCheck(silence), dcCheck(silence),
            ]),
            Audit(typeID: "danger.brick", circuit: "digital brickwall limiter (no analog target)", checks: [
                ck("sample peak with +12 dB GAIN on a 0 dBFS tone", "at or under CEILING −0.3 dBFS", -1.5, -0.25, "dBFS") {
                    let y = M.run(brick, ["brick.gain": 12], M.sine(997, 0, 2)).l
                    return M.db(Double(y[M.samples(0.5)...].map { abs($0) }.max() ?? 0)) },
                noiseCheck(brick), dcCheck(brick),
            ]),
        ]
    }

    // MARK: EQ and channel strips
    static var eqs: [Audit] {
        let peq = D("danger.programeq"), sculpt = D("danger.sculpt"), tone = D("danger.tonecontrol"), si = D("danger.soundimproved")
        return [
            Audit(typeID: "danger.programeq", circuit: "passive LC program EQ with tube make-up amplifier", checks: [
                ck("LOW BOOST 10 at 60 Hz: most lift, 20 … 100 Hz", "about +13.5 dB (11.5 … 16)", 11.5, 16, "dB") { M.response(peq, ["peq.lowboost": 10], [20, 25, 30, 40, 50, 60, 80, 100]).max() ?? 0 },
                ck("LOW ATTEN 10 at 60 Hz: gain at 20 Hz", "toward −17.5 dB (−19.5 … −12)", -19.5, -12, "dB") { M.gain(peq, ["peq.lowatten": 10], 20) },
                ck("BOOST + ATTEN 10 at 60 Hz: deep bass (40 Hz)", "they don't cancel: net lift +2 … +10 dB", 2, 10, "dB") { M.gain(peq, ["peq.lowboost": 10, "peq.lowatten": 10], 40) },
                ck("BOOST + ATTEN 10 at 60 Hz: dip above", "a dip of −1 … −8 dB (lowest of 80 … 500 Hz)", -8, -1, "dB") {
                    M.response(peq, ["peq.lowboost": 10, "peq.lowatten": 10], [80, 100, 120, 160, 200, 260, 330, 420, 500]).min() ?? 0 },
                ck("HIGH BOOST 10 at 10 kHz", "about +18 dB peak (15 … 19)", 15, 19, "dB") { M.gain(peq, ["peq.highboost": 10], 10000) },
                ck("HIGH ATTEN 10 at 10 kHz: gain at 16 kHz", "shelf toward −16 dB (−17 … −11)", -17, -11, "dB") { M.gain(peq, ["peq.highatten": 10], 16000) },
                ck("all at 0", "flat within 0.5 dB", 0, 0.5, "dB") { flatness(peq, [:]) },
                ck("THD at −18 dBFS", "tube line amp: 0.05 … 0.5 %", 0.05, 0.5, "%") { thd(peq, [:], level: -18) },
                ck("H2 / H3 at −18 dBFS", "even-dominant (> 1)", 1, 1e9, "×") { h2overH3(peq, [:], level: -18) },
                noiseCheck(peq), dcCheck(peq),
            ]),
            Audit(typeID: "danger.sculpt", circuit: "4-band console EQ (shelves and bells)", checks: [
                ck("HM bell +15 dB at 1.5 kHz", "14 … 16 dB", 14, 16, "dB") { M.gain(sculpt, ["sculpt.hm.gain": 15], 1500) },
                ck("LF shelf +15 dB at 20 Hz", "13 … 16 dB", 13, 16, "dB") { M.gain(sculpt, ["sculpt.lf.gain": 15], 20) },
                ck("all at 0", "flat within 0.1 dB", 0, 0.1, "dB") { flatness(sculpt, [:]) },
                ck("THD at −18 dBFS", "under 0.01 %", 0, 0.01, "%") { thd(sculpt, [:], level: -18) },
                noiseCheck(sculpt), dcCheck(sculpt),
            ]),
            Audit(typeID: "danger.tonecontrol", circuit: "active three-band tone control (shelving bass and treble)", checks: [
                ck("BASS +12 at 40 Hz", "9 … 12.5 dB", 9, 12.5, "dB") { M.gain(tone, ["tone.bass": 12], 40) },
                ck("TREBLE +12 at 14 kHz", "9 … 12.5 dB", 9, 12.5, "dB") { M.gain(tone, ["tone.treble": 12], 14000) },
                ck("all at 0", "flat within 0.2 dB", 0, 0.2, "dB") { flatness(tone, [:]) },
                ck("THD at −18 dBFS", "under 0.01 %", 0, 0.01, "%") { thd(tone, [:], level: -18) },
                noiseCheck(tone), dcCheck(tone),
            ]),
            Audit(typeID: "danger.soundimproved", circuit: "phase-alignment enhancer (band delays, dynamic high lift)", checks: [
                ck("low band delayed against the highs (60 Hz, PROCESS IN vs out)", "about 2.5 ms (2 … 3)", 2, 3, "ms") {
                    M.groupDelay(si, ["si.process": 0, "si.locontour": 0], 60) - M.groupDelay(si, ["si.process": 0, "si.locontour": 0, "si.in": 0], 60) },
                ck("LO CONTOUR 10: lift at 60 Hz", "+3 … +12 dB", 3, 12, "dB") { M.gain(si, ["si.process": 0, "si.locontour": 10], 60) - M.gain(si, ["si.process": 0, "si.locontour": 0], 60) },
                noiseCheck(si), dcCheck(si),
            ]),
        ]
    }

    // MARK: Amps and preamps
    static var amps: [Audit] {
        let btl = D("danger.britishlead"), flexi = D("danger.flexiamp"), jazz = D("danger.jazzamp"), pre = D("danger.preamp"), svt = D("danger.svt"), cab = D("danger.cabinet")
        return [
            Audit(typeID: "danger.britishlead", circuit: "British all-tube lead head (cascaded triodes, passive tone stack, push-pull power amp)", checks: [
                ck("THD at GAIN 6, −18 dBFS", "driven: 10 … 60 %", 10, 60, "%") { thd(btl, [:], level: -18, f: 220) },
                ck("tone stack at noon: mid dip (500 Hz vs mean of 100 Hz, 3 kHz)", "scooped: −2 … −12 dB", -12, -2, "dB") {
                    let v: M.Values = ["btl.gain": 0, "btl.input": 0]
                    let r = M.response(btl, v, [100, 500, 3000], level: -50); return r[1] - (r[0] + r[2]) / 2 },
                ck("PRESENCE 0 → 10 at 3.5 kHz", "+2 … +8 dB", 2, 8, "dB") {
                    let v: M.Values = ["btl.gain": 0, "btl.input": 0]
                    return M.gain(btl, with(v, ["btl.presence": 10]), 3500, level: -50) - M.gain(btl, with(v, ["btl.presence": 0]), 3500, level: -50) },
                dcCheck(btl),
            ]),
            Audit(typeID: "danger.flexiamp", circuit: "multi-channel tube guitar amp", checks: [
                ck("CLEAN, −24 dBFS: THD", "under 3 %", 0, 3, "%") { thd(flexi, ["flexi.voice": 0], level: -24, f: 220) },
                ck("LEAD, −24 dBFS: THD", "10 % or more", 10, 100, "%") { thd(flexi, ["flexi.voice": 2], level: -24, f: 220) },
                dcCheck(flexi),
            ]),
            Audit(typeID: "danger.jazzamp", circuit: "solid-state stereo chorus combo", checks: [
                ck("VOLUME 5, −18 dBFS, effect off: THD", "famously clean: under 1 %", 0, 1, "%") { thd(jazz, ["jazz.depth": 0, "jazz.reverb": 0], level: -18, f: 440) },
                ck("CHORUS: one side dry (pitch wobble, left)", "under 1 cent", 0, 1, "cents") { M.modulation(jazz, ["jazz.reverb": 0], tone: 1000, channel: 0).fmCents },
                ck("CHORUS: other side modulated (pitch wobble, right)", "3 cents or more", 3, 200, "cents") { M.modulation(jazz, ["jazz.reverb": 0], tone: 1000, channel: 1).fmCents },
                dcCheck(jazz),
            ]),
            Audit(typeID: "danger.preamp", circuit: "tube microphone / line preamp (single-ended triode, transformers)", checks: [
                ck("THD at DRIVE 3, −18 dBFS", "0.05 … 1 %", 0.05, 1, "%") { thd(pre, [:], level: -18) },
                ck("H2 / H3 at DRIVE 3", "even-dominant (> 1)", 1, 1e9, "×") { h2overH3(pre, [:], level: -18) },
                ck("THD at DRIVE 10, −12 dBFS", "1 … 15 %", 1, 15, "%") { thd(pre, ["pre.drive": 10], level: -12) },
                ck("H2 / H3 at DRIVE 10", "still even-dominant (> 1)", 1, 1e9, "×") { h2overH3(pre, ["pre.drive": 10], level: -12) },
                ck("HPF 80: gain at 40 Hz", "−6 … −20 dB", -20, -6, "dB") { M.gain(pre, ["pre.hpf": 2], 40) - M.gain(pre, ["pre.hpf": 2], 1000) },
                ck("response 30 Hz … 16 kHz, HPF 20", "flat within 1 dB", 0, 1, "dB") { flatness(pre, [:], level: -40) },
                noiseCheck(pre, max: -80, expected: "tube hiss allowed, under −80 dBFS"), dcCheck(pre),
            ]),
            Audit(typeID: "danger.svt", circuit: "all-tube bass head (published tone-switch curves)", checks: [
                ck("MID FREQ 800 with MID +10: peak frequency", "800 Hz (700 … 920)", 700, 920, "Hz") { M.peakFrequency(svt, ["svt.midfreq": 2, "svt.midlevel": 10, "svt.gain": 0], lo: 300, hi: 2500, level: -50).hz },
                ck("ULTRA HI on: change at 8 kHz", "about +9 dB (6 … 12)", 6, 12, "dB") { M.gain(svt, ["svt.ultrahi": 1, "svt.gain": 0], 8000, level: -50) - M.gain(svt, ["svt.gain": 0], 8000, level: -50) },
                ck("ULTRA LO on: change at 40 Hz", "about +2 dB (0.5 … 4)", 0.5, 4, "dB") { M.gain(svt, ["svt.ultralo": 1, "svt.gain": 0], 40, level: -50) - M.gain(svt, ["svt.gain": 0], 40, level: -50) },
                ck("ULTRA LO on: change at 500 Hz", "about −10 dB (−13 … −6)", -13, -6, "dB") { M.gain(svt, ["svt.ultralo": 1, "svt.gain": 0], 500, level: -50) - M.gain(svt, ["svt.gain": 0], 500, level: -50) },
                dcCheck(svt),
            ]),
            Audit(typeID: "danger.cabinet", circuit: "guitar / bass speaker cabinet and microphone", checks: [
                ck("4×12 CLOSED: 7 kHz vs 1 kHz", "guitar speakers roll off: −10 dB or lower", -60, -10, "dB") { M.gain(cab, [:], 7000) - M.gain(cab, [:], 1000) },
                ck("4×12 CLOSED: 60 Hz vs 1 kHz", "closed-back low end held: −10 … +4 dB", -10, 4, "dB") { M.gain(cab, [:], 60) - M.gain(cab, [:], 1000) },
                ck("1×15 BASS: 50 Hz vs 1 kHz", "bass cabinet reaches low: −6 … +6 dB", -6, 6, "dB") { M.gain(cab, ["cab.cab": 3], 50) - M.gain(cab, ["cab.cab": 3], 1000) },
                noiseCheck(cab), dcCheck(cab),
            ]),
        ]
    }

    // MARK: Saturation, tape, distortion
    static var saturation: [Audit] {
        let reel = D("danger.reel"), tc = D("danger.tapecassette"), phono = D("danger.phonograph"), satx = D("danger.satx"), dist = D("danger.distortion"), over = D("danger.over")
        let reelQuiet: M.Values = ["reel.wow": 0, "reel.hiss": 0]
        let tcQuiet: M.Values = ["tc.wow": 0, "tc.flutter": 0, "tc.noise": 0]
        return [
            Audit(typeID: "danger.reel", circuit: "open-reel tape machine (record/replay heads, bias, tape)", checks: [
                ck("THD at reference level (−18 dBFS), DRIVE 0", "0.2 … 1.5 %", 0.2, 1.5, "%") { thd(reel, reelQuiet, level: -18, f: 1000) },
                ck("H3 / H2 at reference level", "odd-dominant tape (H3 > H2)", 1, 1e9, "×") { 1 / h2overH3(reel, reelQuiet, level: -18) },
                ck("THD at +12 DRIVE (past the operating level)", "2 … 8 %", 2, 8, "%") { thd(reel, with(reelQuiet, ["reel.drive": 12]), level: -18) },
                ck("head bump at 15 ips (peak 30 … 150 Hz vs 1 kHz)", "+0.5 … +3 dB", 0.5, 3, "dB") {
                    let r = M.response(reel, reelQuiet, [30, 40, 50, 63, 80, 100, 125, 150], level: -30); return (r.max() ?? 0) - M.gain(reel, reelQuiet, 1000) },
                ck("HF compression: 10 kHz at −6 vs −30 dBFS, DRIVE +6", "high-level highs drop: −0.5 dB or lower", -12, -0.5, "dB") {
                    let v = with(reelQuiet, ["reel.drive": 6]); return M.gain(reel, v, 10000, level: -6) - M.gain(reel, v, 10000, level: -30) },
                ck("wow and flutter at WOW 20 (pitch, peak to peak)", "pro machine: 0.5 … 8 cents", 0.5, 8, "cents") { M.modulation(reel, ["reel.hiss": 0]).fmCents },
                ck("hiss at HISS 10", "−95 … −65 dBFS", -95, -65, "dBFS") { M.noise(reel, ["reel.wow": 0]) },
                dcCheck(reel, reelQuiet),
            ]),
            Audit(typeID: "danger.tapecassette", circuit: "compact-cassette deck (narrow tape, low speed)", checks: [
                ck("TYPE II at −30 dBFS: 12 kHz vs 1 kHz", "−8 … 0 dB", -8, 0, "dB") { M.gain(tc, tcQuiet, 12000) - M.gain(tc, tcQuiet, 1000) },
                ck("HF saturation: 10 kHz at −6 vs −30 dBFS", "early HF overload: −1 dB or lower", -20, -1, "dB") { M.gain(tc, tcQuiet, 10000, level: -6) - M.gain(tc, tcQuiet, 10000, level: -30) },
                ck("THD at −18 dBFS, SATURATION 4", "0.5 … 4 %", 0.5, 4, "%") { thd(tc, tcQuiet, level: -18) },
                ck("H3 / H2", "odd-dominant (> 1)", 1, 1e9, "×") { 1 / h2overH3(tc, tcQuiet, level: -18) },
                ck("wow and flutter at 2 / 2 (pitch, peak to peak)", "3 … 20 cents", 3, 20, "cents") { M.modulation(tc, ["tc.noise": 0]).fmCents },
                ck("hiss at NOISE 2", "−70 … −45 dBFS", -70, -45, "dBFS") { M.noise(tc, ["tc.wow": 0, "tc.flutter": 0]) },
                dcCheck(tc, tcQuiet),
            ]),
            Audit(typeID: "danger.phonograph", circuit: "acoustic / early electric record playback", checks: [
                ck("78 rpm: 8 kHz vs 1 kHz", "narrow band: −6 dB or lower", -80, -6, "dB") { let v: M.Values = ["phono.rpm": 2, "phono.crackle": 0, "phono.noise": 0, "phono.wobble": 0]; return M.gain(phono, v, 8000) - M.gain(phono, v, 1000) },
                ck("78 rpm: 60 Hz vs 1 kHz", "thin lows: −3 dB or lower", -80, -3, "dB") { let v: M.Values = ["phono.rpm": 2, "phono.crackle": 0, "phono.noise": 0, "phono.wobble": 0]; return M.gain(phono, v, 60) - M.gain(phono, v, 1000) },
                dcCheck(phono, ["phono.crackle": 0, "phono.noise": 0]),
            ]),
            Audit(typeID: "danger.satx", circuit: "multiband saturation: tube / tape / transistor transfer curves", checks: [
                ck("TUBE at MID 3: H2 / H3 at −12 dBFS", "even-dominant (> 1)", 1, 1e9, "×") { h2overH3(satx, [:], level: -12) },
                ck("TUBE at MID 6: H2 / H3 at −12 dBFS", "still even-dominant when driven (> 1)", 1, 1e9, "×") { h2overH3(satx, ["satx.mid": 6], level: -12) },
                ck("TAPE: H3 / H2", "odd-dominant (> 1)", 1, 1e9, "×") { 1 / h2overH3(satx, ["satx.mid": 6, "satx.mode": 1], level: -12) },
                ck("TRANS: H3 / H2", "odd-dominant (> 1)", 1, 1e9, "×") { 1 / h2overH3(satx, ["satx.mid": 6, "satx.mode": 2], level: -12) },
                ck("TRANS vs TAPE THD at the same drive", "transistor clips harder (> 1×)", 1, 1e9, "×") { thd(satx, ["satx.mid": 6, "satx.mode": 2], level: -12) / max(thd(satx, ["satx.mid": 6, "satx.mode": 1], level: -12), 1e-6) },
                dcCheck(satx),
            ]),
            Audit(typeID: "danger.distortion", circuit: "solid-state hard-clipping pedal (op-amp gain, diodes to ground)", checks: [
                ck("THD at DRIVE 6, −18 dBFS", "heavy: 15 % or more", 15, 200, "%") { thd(dist, [:], level: -18, f: 220) },
                ck("H3 / H2 at BIAS 0", "symmetric clipping: odd-dominant (> 3)", 3, 1e9, "×") { 1 / h2overH3(dist, [:], level: -18, f: 220) },
                ck("H2 / H3 at BIAS +1", "asymmetry adds even: 0.2 or more", 0.2, 1e9, "×") { h2overH3(dist, ["dist.bias": 1], level: -18, f: 220) },
                dcCheck(dist),
            ]),
            Audit(typeID: "danger.over", circuit: "overdrive: TUBE (triode stage) or DIODE (diodes in the op-amp loop)", checks: [
                ck("TUBE: H2 / H3 at DRIVE 4, −18 dBFS", "even present (> 0.3)", 0.3, 1e9, "×") { h2overH3(over, [:], level: -18, f: 220) },
                ck("DIODE: H3 / H2", "symmetric: odd-dominant (> 3)", 3, 1e9, "×") { 1 / h2overH3(over, ["over.circuit": 1], level: -18, f: 1000) },
                ck("DIODE: 100 Hz kept clean (THD on 100 Hz ÷ on 1 kHz)", "lows pass under the clipping (< 0.7)", 0, 0.7, "×") {
                    thd(over, ["over.circuit": 1], level: -18, f: 100) / max(thd(over, ["over.circuit": 1], level: -18, f: 1000), 1e-6) },
                dcCheck(over),
            ]),
        ]
    }

    // MARK: Modulation
    static var modulation: [Audit] {
        let c1 = D("danger.chorus1"), ens = D("danger.stringensemble"), opto = D("danger.optotremolo"), p90 = D("danger.phazer90"), p10 = D("danger.phazer10")
        let small = D("danger.smallphazer"), rot = D("danger.rotary"), flanger = D("danger.flanger")
        return [
            Audit(typeID: "danger.chorus1", circuit: "bucket-brigade chorus / vibrato ensemble", checks: [
                ck("VIBRATO: wet path 10 kHz vs 1 kHz", "BBD clock filters: −3 … −30 dB", -30, -3, "dB") { let v: M.Values = ["c1.mode": 1, "c1.vibdepth": 0]; return M.gain(c1, v, 10000) - M.gain(c1, v, 1000) },
                ck("VIBRATO at RATE 4, DEPTH 4: pitch swing", "5 … 60 cents", 5, 60, "cents") { M.modulation(c1, ["c1.mode": 1]).fmCents },
                ck("VIBRATO rate at 4", "1 … 6 Hz", 1, 6, "Hz") { M.modulation(c1, ["c1.mode": 1]).fmHz },
                ck("noise floor", "BBD hiss: −95 … −65 dBFS", -95, -65, "dBFS") { M.noise(c1, [:]) },
                dcCheck(c1),
            ]),
            Audit(typeID: "danger.stringensemble", circuit: "string-machine ensemble (three BBD lines, slow + fast LFOs)", checks: [
                ck("ENSEMBLE: pitch swing", "5 … 60 cents", 5, 60, "cents") { M.modulation(ens, ["ens.drive": 0]).fmCents },
                ck("ENSEMBLE: fast LFO rate", "vibrato component 4 … 9 Hz (strongest in the pitch track)", 4, 9, "Hz") { M.modulation(ens, ["ens.drive": 0]).fmPeakHz },
                dcCheck(ens),
            ]),
            Audit(typeID: "danger.optotremolo", circuit: "photocell amp tremolo (lamp / LED into an LDR)", checks: [
                ck("DEPTH 100: level swing", "deep: 12 dB or more", 12, 80, "dB") { M.modulation(opto, ["ot.depth": 100]).amDB },
                ck("RATE 5: rate", "amp tremolo range: 3 … 8 Hz", 3, 8, "Hz") { M.modulation(opto, ["ot.depth": 100]).amHz },
                ck("DEPTH 50: level swing", "6 … 20 dB", 6, 20, "dB") { M.modulation(opto, [:]).amDB },
                dcCheck(opto),
            ]),
            Audit(typeID: "danger.phazer90", circuit: "four-stage all-pass phaser (orange pedal)", checks: [
                ck("notches, SPEED 0", "two (four stages)", 2, 2, "") { Double(M.notchCount(M.impulseSpectrum(p90, ["p90.speed": 0]))) },
                ck("BLOCK peak above SCRIPT peak (resonance)", "feedback adds 1 … 8 dB", 1, 8, "dB") {
                    (M.impulseSpectrum(p90, ["p90.speed": 0, "p90.script": 1]).db.max() ?? 0) - (M.impulseSpectrum(p90, ["p90.speed": 0]).db.max() ?? 0) },
                dcCheck(p90),
            ]),
            Audit(typeID: "danger.phazer10", circuit: "two-to-ten stage all-pass phaser", checks: [
                ck("notches at 4 stages", "two", 2, 2, "") { Double(M.notchCount(M.impulseSpectrum(p10, ["p10.speed": 0, "p10.stages": 4], seconds: 0.3, lo: 15, hi: 22000))) },
                ck("notches at 10 stages", "five", 5, 5, "") { Double(M.notchCount(M.impulseSpectrum(p10, ["p10.speed": 0, "p10.stages": 10], seconds: 0.3, lo: 15, hi: 22000))) },
                dcCheck(p10),
            ]),
            Audit(typeID: "danger.smallphazer", circuit: "small all-pass phaser (four stages, as built)", checks: [
                ck("notches", "two (four stages)", 2, 2, "") { Double(M.notchCount(M.impulseSpectrum(small, ["sp.rate": 0.1]))) },
                dcCheck(small),
            ]),
            Audit(typeID: "danger.rotary", circuit: "rotating horn and drum speaker cabinet", checks: [
                ck("FAST: horn rate (pitch on 3 kHz)", "about 6.7 Hz (5.5 … 7.5)", 5.5, 7.5, "Hz") { M.modulation(rot, ["rot.speed": 1], tone: 3000, seconds: 8).fmHz },
                ck("FAST: drum rate (level on 150 Hz)", "a little slower, 4.5 … 6.8 Hz", 4.5, 6.8, "Hz") { M.modulation(rot, ["rot.speed": 1], tone: 150, seconds: 8).amHz },
                ck("SLOW: horn rate", "about 0.8 Hz (0.5 … 1.2)", 0.5, 1.2, "Hz") { M.modulation(rot, [:], tone: 3000, seconds: 12).fmHz },
                ck("FAST: horn pitch swing", "Doppler: 10 … 80 cents", 10, 80, "cents") { M.modulation(rot, ["rot.speed": 1], tone: 3000, seconds: 8).fmCents },
                dcCheck(rot),
            ]),
            Audit(typeID: "danger.flanger", circuit: "flanger (short swept delay with feedback)", checks: [
                ck("notches with feedback 0, DEPTH 0, DELAY 2 ms", "comb: 8 or more", 8, 100, "") { Double(M.notchCount(M.impulseSpectrum(flanger, ["fl.depth": 0, "fl.feedback": 0]), depth: 6)) },
                dcCheck(flanger),
            ]),
        ]
    }

    // MARK: Filters
    static var filters: [Audit] {
        let fm = D("danger.filterm"), fr = D("danger.filterr"), fc = D("danger.filterc"), wah = D("danger.wah"), aw = D("danger.autowah")
        return [
            Audit(typeID: "danger.filterm", circuit: "four-pole transistor-ladder low-pass", checks: [
                ck("24 dB slope (2 → 4 kHz above a 500 Hz cutoff)", "−21 … −25 dB/oct", -25, -21, "dB/oct") { M.slope(fm, ["fm2.cutoff": 500, "fm2.emphasis": 0, "fm2.drive": 0], 2000) },
                ck("gain at cutoff, EMPHASIS 0", "four poles at −3 dB each: −14 … −9 dB", -14, -9, "dB") { M.gain(fm, ["fm2.cutoff": 500, "fm2.emphasis": 0, "fm2.drive": 0], 500) - M.gain(fm, ["fm2.cutoff": 500, "fm2.emphasis": 0, "fm2.drive": 0], 30) },
                ck("bass loss at EMPHASIS 8 (60 Hz)", "ladder loses lows: −2 … −9 dB", -9, -2, "dB") {
                    M.gain(fm, ["fm2.cutoff": 500, "fm2.emphasis": 8, "fm2.drive": 0], 60) - M.gain(fm, ["fm2.cutoff": 500, "fm2.emphasis": 0, "fm2.drive": 0], 60) },
                ck("12 dB setting slope", "−10 … −13 dB/oct", -13, -10, "dB/oct") { M.slope(fm, ["fm2.cutoff": 500, "fm2.emphasis": 0, "fm2.drive": 0, "fm2.poles": 1], 2000) },
                dcCheck(fm),
            ]),
            Audit(typeID: "danger.filterr", circuit: "four-pole OTA synth low-pass", checks: [
                ck("24 dB slope", "−21 … −25 dB/oct", -25, -21, "dB/oct") { M.slope(fr, ["fr.cutoff": 500, "fr.res": 0], 2000) },
                ck("12 dB slope", "−10 … −13 dB/oct", -13, -10, "dB/oct") { M.slope(fr, ["fr.cutoff": 500, "fr.res": 0, "fr.slope": 0], 2000) },
                dcCheck(fr),
            ]),
            Audit(typeID: "danger.filterc", circuit: "two-pole state-variable synth filter", checks: [
                ck("12 dB slope", "−10 … −13 dB/oct", -13, -10, "dB/oct") { M.slope(fc, ["fc.cutoff": 500, "fc.res": 0, "fc.drive": 0], 2000) },
                ck("bass held at RES 8 (60 Hz)", "no ladder loss: −1.5 … +1.5 dB", -1.5, 1.5, "dB") {
                    M.gain(fc, ["fc.cutoff": 500, "fc.res": 8, "fc.drive": 0], 60) - M.gain(fc, ["fc.cutoff": 500, "fc.res": 0, "fc.drive": 0], 60) },
                dcCheck(fc),
            ]),
            Audit(typeID: "danger.wah", circuit: "inductor wah pedal (resonant band-pass)", checks: [
                ck("heel down: centre", "300 … 550 Hz", 300, 550, "Hz") { M.peakFrequency(wah, ["wah.position": 0], lo: 150, hi: 4000).hz },
                ck("toe down: centre", "1.6 … 2.8 kHz", 1600, 2800, "Hz") { M.peakFrequency(wah, ["wah.position": 10], lo: 300, hi: 6000).hz },
                ck("peak Q at Q 5", "2 … 8", 2, 8, "") {
                    let pk = M.peakFrequency(wah, [:], lo: 200, hi: 4000); return M.qAround(wah, [:], f0: pk.hz, g0: pk.db) },
                dcCheck(wah),
            ]),
            Audit(typeID: "danger.autowah", circuit: "envelope-controlled filter pedal", checks: [
                ck("UP: louder input moves the peak up (−10 vs −40 dBFS)", "an octave or more (≥ 2×)", 2, 1e9, "×") {
                    M.peakFrequency(aw, [:], lo: 150, hi: 6000, level: -10).hz / M.peakFrequency(aw, [:], lo: 150, hi: 6000, level: -40).hz },
                dcCheck(aw),
            ]),
        ]
    }

    // MARK: Delay
    static var delays: [Audit] {
        let tape = D("danger.tapeecho")
        let dry: M.Values = ["tape.mix": 100, "tape.wow": 0]
        func echoes() -> [(Double, Double)] {
            // A 2 ms click; echo energy and brightness (share above 3 kHz) at each repeat.
            var x = [Float](repeating: 0, count: M.samples(3))
            for k in 0..<96 { x[k] = Float(sin(Double(k) * 0.9)) * 0.5 }
            let y = M.run(tape, dry, x).l
            let t = M.samples(0.42)
            return (1...3).map { n in
                let from = n * t - M.samples(0.03), to = min(y.count, n * t + M.samples(0.08))
                let seg = Array(y[from..<to])
                var hi = 0.0, all = 0.0, prev: Float = 0
                for s in seg { all += Double(s * s); let d = s - prev; hi += Double(d * d); prev = s }
                return (10 * log10(max(all, 1e-20)), hi / max(all, 1e-20))
            }
        }
        return [
            Audit(typeID: "danger.tapeecho", circuit: "tape-loop echo (record/replay heads, saturating feedback)", checks: [
                ck("each repeat darker (brightness repeat 2 ÷ repeat 1)", "under 0.9", 0, 0.9, "×") { let e = echoes(); return e[1].1 / e[0].1 },
                ck("FEEDBACK 110: peak after 8 s", "self-oscillates but stays bounded: −30 … +3 dBFS", -30, 3, "dBFS") {
                    var x = [Float](repeating: 0, count: M.samples(8)); for k in 0..<480 { x[k] = Float(sin(Double(k) * 0.2)) * 0.5 }
                    let y = M.run(tape, with(dry, ["tape.feedback": 110]), x).l
                    return M.db(Double(y[M.samples(6)...].map { abs($0) }.max() ?? 0)) },
                ck("first echo time at 420 ms", "within 3 %", 407, 433, "ms") {
                    var x = [Float](repeating: 0, count: M.samples(1)); x[0] = 0.5
                    let y = M.run(tape, with(dry, ["tape.feedback": 0]), x).l
                    var best = 0, bv: Float = 0
                    for k in M.samples(0.1)..<y.count where abs(y[k]) > bv { bv = abs(y[k]); best = k }
                    return Double(best) / M.rate * 1000 },
                dcCheck(tape),
            ]),
        ]
    }

    // MARK: Reverb
    static var reverbs: [Audit] {
        let plate = D("danger.plate"), spring = D("danger.spring")
        func wetTilt(_ d: ProcessorDescriptor, _ v: M.Values, hi: Double) -> Double {
            // Long-window spectrum of the wet tail: hi vs 1 kHz.
            let s = M.impulseSpectrum(d, v, preroll: 0.01, seconds: 1.0, points: 2, lo: 1000, hi: hi)
            return s.db[1] - s.db[0]
        }
        return [
            Audit(typeID: "danger.plate", circuit: "steel plate reverb (damper-set decay)", checks: [
                ck("decay at DECAY 0", "short plate: 0.4 … 1.5 s", 0.4, 1.5, "s") { M.rt60(plate, ["plate.mix": 10, "plate.decay": 0]) },
                ck("decay at DECAY 10", "long plate: 3.5 … 8 s", 3.5, 8, "s") { M.rt60(plate, ["plate.mix": 10, "plate.decay": 10], seconds: 14) },
                ck("bright: 8 kHz vs 1 kHz in the tail, DAMP 0", "−8 dB or brighter", -8, 20, "dB") { wetTilt(plate, ["plate.mix": 10, "plate.damp": 0], hi: 8000) },
                dcCheck(plate),
            ]),
            Audit(typeID: "danger.spring", circuit: "two/three-spring reverb tank", checks: [
                ck("decay at DECAY 5", "1.5 … 4 s", 1.5, 4, "s") { M.rt60(spring, ["spring.mix": 10]) },
                ck("band-limited: 7 kHz vs 1 kHz in the tail", "springs roll off: −10 dB or lower", -80, -10, "dB") { wetTilt(spring, ["spring.mix": 10], hi: 7000) },
                ck("band-limited: 80 Hz vs 1 kHz in the tail", "thin lows: −6 dB or lower", -80, -6, "dB") {
                    let s = M.impulseSpectrum(spring, ["spring.mix": 10], preroll: 0.01, seconds: 1.0, points: 2, lo: 80, hi: 1000); return s.db[0] - s.db[1] },
                dcCheck(spring),
            ]),
        ]
    }
}
