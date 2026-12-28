// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - FINISHER's mastering modules: DYNAMICS, EXCITER, IMAGER and MAXIMIZER
//
// FINISHER plays its modules in this order (FinisherDSP.process):
//   INPUT trim → ASSIST (the six-band EQ, CHARACTER, GLUE; LISTEN sets them) → WIDTH →
//   DYNAMICS → EXCITER → IMAGER → MAXIMIZER → GAIN MATCH → OUTPUT trim.
//
// DYNAMICS, EXCITER and IMAGER each split the sound into four bands at their own three
// crossovers (24 dB/oct, the lower bands through allpasses with the higher crossovers' phase,
// so the four sum back flat: `FinisherSplit`). Every band has ON (off: the band passes as it
// came) and SOLO (only the lit bands of that module play). A module switched on or off fades
// over one block, so the switch never clicks; a module that is off costs nothing.
//
//   DYNAMICS  per band a compressor and, after it, a limiter (each THRESHOLD, RATIO, ATTACK,
//             RELEASE, KNEE), PARALLEL (the processed band against the band as it came) and
//             BAND GAIN. DETECT: PEAK (rises at once, falls over 15 ms), ENV (rises over 2 ms,
//             falls over 60 ms) or RMS (10 ms). The gain is worked out every 8 samples and
//             glides there. MODE: STEREO (both sides held by the louder) or MID / SIDE (the
//             middle and the sides each by their own level). ADAPTIVE: a short burst lets go
//             at a third of RELEASE, a held squeeze lets go slowly; AUTO: the compressor's
//             make-up (half its reduction at threshold) added back.
//   EXCITER   per band AMOUNT (0–10: 0–24 dB of drive into the band's curve), MIX (how much of
//             the driven band is heard against the band itself) and TYPE: TAPE (soft, odd
//             harmonics), TUBE and TRIODE (even harmonics joining the odd ones, TRIODE more),
//             HARD (a hard ceiling, brighter). The curves are polynomials run with first-order
//             antiderivative anti-aliasing; the driven band is set back so a sine at −12 dBFS
//             keeps its peak. MODE: STEREO, MID ONLY or SIDE ONLY.
//   IMAGER    per band WIDTH (0 % mono … 100 % as it is … 200 %) on the sides; the middle goes
//             through the same allpasses so the two stay in phase.
//   MAXIMIZER the gain into a look-ahead limiter (THRESHOLD = −LOUDNESS GAIN) held under
//             CEILING. TRUE PEAK reads the sound 4× oversampled so CEILING holds between the
//             samples too (dBTP). CHARACTER sets the release (0 fast … 10 slow, 3 = 80 ms).
//             MODE: CLEAN (one release), PUNCH (light limiting lets go fast, heavy slow),
//             SMOOTH (the release slows while the squeeze is held), LOUD (a soft clip takes
//             the tallest peaks first, so the limiter works less). TRANSIENT lets up to 6 dB of
//             each attack past the limiter into a soft clip under CEILING (sharper hits).
//             TARGET LOCK rides the gain (within LOUDNESS GAIN's 0–24 dB, at most 1 dB a second) until the
//             short-term loudness sits on TARGET; when the lock comes off the ride is written
//             into LOUDNESS GAIN.
//   GAIN MATCH turns the output down by the loudness the chain added (3 s power, input against
//             output), so the comparison with BYPASS is fair. It only ever turns down.
//
// No allocation in `process`; the stages' storage is made in `prepare`.

enum FinisherSuite {
    static let bandCount = 4
    static let bandNames = ["LOW", "LOW MID", "HIGH MID", "HIGH"]
    static let detectors = ["PEAK", "ENV", "RMS"]
    static let dynamicsModes = ["STEREO", "MID / SIDE"]
    static let exciterModes = ["STEREO", "MID ONLY", "SIDE ONLY"]
    static let exciterTypes = ["TAPE", "TUBE", "TRIODE", "HARD"]
    static let maximizerModes = ["CLEAN", "PUNCH", "SMOOTH", "LOUD"]
    /// STEREOIZE: I (a delayed copy of the middle in the sides, wide and roomy) or II (that copy
    /// also through four short allpasses, smoother and tighter on hits).
    static let stereoizeModes = ["I", "II"]
    static let stereoizeMaxMs = 20.0
    /// The modules as the face's tabs show them.
    static let modules = ["ASSIST", "DYNAMICS", "EXCITER", "IMAGER", "MAXIMIZER"]

    static let params: [KitParam] = {
        var p: [KitParam] = [
            .knob("finisher.input", "INPUT", -24, 24, 0, .decibels),
            .knob("finisher.output", "OUTPUT", -24, 0, 0, .decibels),
            .toggle("finisher.gainmatch", "GAIN MATCH"),
            .toggle("finisher.assist.on", "ASSIST", on: true),
            // MAXIMIZER (LOUDNESS GAIN and CEILING are FINISHER's own, finisher.gain / .ceiling).
            .toggle("finisher.max.on", "MAXIMIZER", on: true),
            .knob("finisher.max.char", "MAX CHARACTER", 0, 10, 3),
            .knob("finisher.max.transient", "TRANSIENT", 0, 100, 0, .percent),
            .steps("finisher.max.mode", "LIMIT MODE", maximizerModes, 0),
            .toggle("finisher.max.tp", "TRUE PEAK", on: true),
            .knob("finisher.lufs", "TARGET LUFS", -24, -5, -14),
            .toggle("finisher.lock", "TARGET LOCK", auto: false),
            // DYNAMICS
            .toggle("finisher.dyn.on", "DYNAMICS"),
            .knob("finisher.dyn.x1", "DYN CROSSOVER 1", 40, 1000, 120, .hertz, log: true),
            .knob("finisher.dyn.x2", "DYN CROSSOVER 2", 200, 6000, 650, .hertz, log: true),
            .knob("finisher.dyn.x3", "DYN CROSSOVER 3", 1000, 16000, 4000, .hertz, log: true),
            .steps("finisher.dyn.mode", "DYN MODE", dynamicsModes, 0),
            .steps("finisher.dyn.detect", "DETECT", detectors, 1),
            .toggle("finisher.dyn.adaptive", "ADAPTIVE"),
            .toggle("finisher.dyn.auto", "AUTO GAIN")
        ]
        for b in 1...bandCount {
            let n = bandNames[b - 1]
            p += [
                .toggle("finisher.dyn.on\(b)", "DYN \(n) ON", on: true),
                .toggle("finisher.dyn.solo\(b)", "DYN \(n) SOLO", auto: false),
                .knob("finisher.dyn.cthr\(b)", "\(n) COMP THRESH", -60, 0, 0, .decibels),
                .knob("finisher.dyn.cratio\(b)", "\(n) COMP RATIO", 1, 10, 1.5, log: true),
                .knob("finisher.dyn.catt\(b)", "\(n) COMP ATTACK", 0.5, 200, 27, .milliseconds, log: true),
                .knob("finisher.dyn.crel\(b)", "\(n) COMP RELEASE", 10, 2000, 75, .milliseconds, log: true),
                .knob("finisher.dyn.cknee\(b)", "\(n) COMP KNEE", 0, 12, 4.4, .decibels),
                .knob("finisher.dyn.lthr\(b)", "\(n) LIMIT THRESH", -60, 0, 0, .decibels),
                // The limiter gain itself is attack/release smoothed; a short
                // control glide avoids stacking redundant lag on that envelope.
                KitParam(spec: KitParam.knob("finisher.dyn.lratio\(b)", "\(n) LIMIT RATIO", 1, 20, 6, log: true).spec.gliding(0.0005)),
                .knob("finisher.dyn.latt\(b)", "\(n) LIMIT ATTACK", 0.1, 50, 5, .milliseconds, log: true),
                .knob("finisher.dyn.lrel\(b)", "\(n) LIMIT RELEASE", 5, 1000, 80, .milliseconds, log: true),
                .knob("finisher.dyn.lknee\(b)", "\(n) LIMIT KNEE", 0, 12, 2.8, .decibels),
                .knob("finisher.dyn.par\(b)", "\(n) PARALLEL", 0, 100, 100, .percent),
                .knob("finisher.dyn.gain\(b)", "\(n) BAND GAIN", -12, 12, 0, .decibels)
            ]
        }
        // EXCITER
        p += [
            .toggle("finisher.exc.on", "EXCITER"),
            .knob("finisher.exc.x1", "EXC CROSSOVER 1", 40, 1000, 100, .hertz, log: true),
            .knob("finisher.exc.x2", "EXC CROSSOVER 2", 200, 6000, 550, .hertz, log: true),
            .knob("finisher.exc.x3", "EXC CROSSOVER 3", 1000, 16000, 6000, .hertz, log: true),
            .steps("finisher.exc.mode", "EXC MODE", exciterModes, 0)
        ]
        let amounts: [Double] = [0.1, 0.2, 0.5, 1], types = [0, 0, 1, 2]
        for b in 1...bandCount {
            let n = bandNames[b - 1]
            p += [
                .toggle("finisher.exc.on\(b)", "EXC \(n) ON", on: true),
                .toggle("finisher.exc.solo\(b)", "EXC \(n) SOLO", auto: false),
                .knob("finisher.exc.amount\(b)", "\(n) AMOUNT", 0, 10, amounts[b - 1]),
                .knob("finisher.exc.mix\(b)", "\(n) EXCITE MIX", 0, 100, 50, .percent),
                .steps("finisher.exc.type\(b)", "\(n) EXCITE TYPE", exciterTypes, types[b - 1])
            ]
        }
        // IMAGER (FINISHER's WIDTH, finisher.width, widens the whole sound before it)
        p += [
            .toggle("finisher.img.on", "IMAGER"),
            .knob("finisher.img.x1", "IMG CROSSOVER 1", 40, 1000, 150, .hertz, log: true),
            .knob("finisher.img.x2", "IMG CROSSOVER 2", 200, 6000, 800, .hertz, log: true),
            .knob("finisher.img.x3", "IMG CROSSOVER 3", 1000, 16000, 5000, .hertz, log: true)
        ]
        for b in 1...bandCount {
            let n = bandNames[b - 1]
            p += [
                .toggle("finisher.img.on\(b)", "IMG \(n) ON", on: true),
                .toggle("finisher.img.solo\(b)", "IMG \(n) SOLO", auto: false),
                .knob("finisher.img.width\(b)", "\(n) WIDTH", 0, 200, 100, .percent)
            ]
        }
        // STEREOIZE: width made from the middle itself, for sound that is mono or nearly mono,
        // where WIDTH has no sides to widen; DELAY sets how far the copy lags (0 ms adds nothing).
        // LINK BANDS moves every band's WIDTH together (the face does it).
        p += [
            .toggle("finisher.img.st.on", "STEREOIZE"),
            .knob("finisher.img.st.delay", "STEREOIZE DELAY", 0, stereoizeMaxMs, 5, .milliseconds),
            .steps("finisher.img.st.mode", "STEREOIZE MODE", stereoizeModes, 0),
            .toggle("finisher.img.link", "LINK BANDS", auto: false),
            // MAXIMIZER's STEREO INDEPENDENCE: how far each side is limited by its own peaks
            // instead of the louder side's, for attacks and for sustained sound. LINK moves both
            // together (the face does it).
            .knob("finisher.max.ind.transient", "INDEPENDENCE TRANSIENT", 0, 100, 0, .percent),
            .knob("finisher.max.ind.sustain", "INDEPENDENCE SUSTAIN", 0, 100, 0, .percent),
            .toggle("finisher.max.ind.link", "INDEPENDENCE LINK", on: true, auto: false)
        ]
        return p
    }()

    // Indices (into Finisher.ix: FINISHER's list is its own parameters, then these).
    static let input = Finisher.ix["finisher.input"], output = Finisher.ix["finisher.output"]
    static let gainMatch = Finisher.ix["finisher.gainmatch"], assistOn = Finisher.ix["finisher.assist.on"]
    static let maxOn = Finisher.ix["finisher.max.on"], maxCharacter = Finisher.ix["finisher.max.char"]
    static let transient = Finisher.ix["finisher.max.transient"], maxMode = Finisher.ix["finisher.max.mode"]
    static let truePeak = Finisher.ix["finisher.max.tp"], targetLUFS = Finisher.ix["finisher.lufs"], lock = Finisher.ix["finisher.lock"]
    static let dynOn = Finisher.ix["finisher.dyn.on"], dynX1 = Finisher.ix["finisher.dyn.x1"]
    static let dynMode = Finisher.ix["finisher.dyn.mode"], detect = Finisher.ix["finisher.dyn.detect"]
    static let adaptive = Finisher.ix["finisher.dyn.adaptive"], autoGain = Finisher.ix["finisher.dyn.auto"]
    /// A band's DYNAMICS fields from `dynBand(b)`: on, solo, cthr, cratio, catt, crel, cknee,
    /// lthr, lratio, latt, lrel, lknee, par, gain.
    static func dynBand(_ b: Int) -> Int { Finisher.ix["finisher.dyn.on\(b + 1)"] }
    static let dynFields = 14
    static let excOn = Finisher.ix["finisher.exc.on"], excX1 = Finisher.ix["finisher.exc.x1"], excMode = Finisher.ix["finisher.exc.mode"]
    /// A band's EXCITER fields from `excBand(b)`: on, solo, amount, mix, type.
    static func excBand(_ b: Int) -> Int { Finisher.ix["finisher.exc.on\(b + 1)"] }
    static let excFields = 5
    static let imgOn = Finisher.ix["finisher.img.on"], imgX1 = Finisher.ix["finisher.img.x1"]
    /// A band's IMAGER fields from `imgBand(b)`: on, solo, width.
    static func imgBand(_ b: Int) -> Int { Finisher.ix["finisher.img.on\(b + 1)"] }
    static let imgFields = 3
    static let stereoizeOn = Finisher.ix["finisher.img.st.on"], stereoizeDelay = Finisher.ix["finisher.img.st.delay"]
    static let stereoizeMode = Finisher.ix["finisher.img.st.mode"]
    static let transientIndependence = Finisher.ix["finisher.max.ind.transient"]
    static let sustainIndependence = Finisher.ix["finisher.max.ind.sustain"]

    /// The face's numbers (`KitMailbox.meters`), after FINISHER's own 0…4 (momentary LUFS, peak,
    /// limiting, seconds heard, listening).
    enum Meter {
        static let inPeak = 5, inRMS = 6, outRMS = 7, shortTerm = 8, integrated = 9, range = 10, truePeakMax = 11
        static let lockOffset = 12, releaseMs = 13, gainMatch = 14, correlation = 15, limitNow = 16, measured = 17
        static let compGR = 18, limitGR = 22, bandLevel = 26, harmonics = 30, sideLevel = 34
    }

    /// The crossovers as they play: in order, at least a third of an octave apart.
    static func crossovers(_ a: Double, _ b: Double, _ c: Double) -> (Double, Double, Double) {
        let gap = pow(2, 1.0 / 3)
        let f2 = max(b, a * gap)
        return (a, f2, min(max(c, f2 * gap), 20_000))
    }

    /// MAXIMIZER's release for CHARACTER (0…10): 80 ms at 3, ×√2 a step (28 ms … 905 ms).
    /// EXCITER AMOUNT (0…10) as drive into its curve: 24 dB × √(AMOUNT / 10), so the first steps
    /// are heard (harmonics grow with the drive's square and cube). ParameterDisplay shows the same.
    static func exciterDriveDB(_ amount: Float) -> Float { 24 * (max(amount, 0) / 10).squareRoot() }
    static func releaseMs(character c: Double) -> Double { 80 * pow(2, (min(max(c, 0), 10) - 3) * 0.5) }

    // MARK: Fast level maths (audio thread)

    /// log2 of a positive number: the exponent bits, then 2·atanh((m − 1)/(m + 1)) / ln 2 for the
    /// mantissa m in [1, 2) (four terms: within 2e-4, 0.001 dB).
    @inline(__always) static func log2(_ x: Float) -> Float {
        let bits = max(x, 1e-20).bitPattern
        let e = Float(Int32(bitPattern: (bits >> 23) & 0xFF) - 127)
        let m = Float(bitPattern: (bits & 0x7F_FFFF) | 0x3F80_0000)
        let t = (m - 1) / (m + 1), t2 = t * t
        return e + 2.885_390_08 * t * (1 + t2 * (0.333_333_33 + t2 * (0.2 + t2 * 0.142_857_14)))
    }
    @inline(__always) static func db(_ x: Float) -> Float { 6.020_6 * log2(x) }
    /// |x| lane by lane.
    // Lane by lane, written out: the standard library's generic pointwiseMax / clamped are not
    // inlined in the hot loops (a call per sample), these always are.
    @inline(__always) static func magnitude(_ x: SIMD4<Float>) -> SIMD4<Float> { SIMD4(abs(x[0]), abs(x[1]), abs(x[2]), abs(x[3])) }
    @inline(__always) static func larger(_ a: SIMD4<Float>, _ b: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4(Swift.max(a[0], b[0]), Swift.max(a[1], b[1]), Swift.max(a[2], b[2]), Swift.max(a[3], b[3]))
    }
    /// Each lane held to −1…1.
    @inline(__always) static func unit(_ x: SIMD4<Float>) -> SIMD4<Float> {
        SIMD4(Swift.min(Swift.max(x[0], -1), 1), Swift.min(Swift.max(x[1], -1), 1), Swift.min(Swift.max(x[2], -1), 1), Swift.min(Swift.max(x[3], -1), 1))
    }

    /// Gain change (dB, ≤ 0) of a soft-knee curve for a level in dB.
    @inline(__always) static func curve(_ level: Float, threshold: Float, ratio: Float, knee: Float) -> Float {
        let over = level - threshold, slope = 1 / max(ratio, 1) - 1
        if over >= knee * 0.5 { return slope * over }
        if knee > 0 && over > -knee * 0.5 {
            let x = over + knee * 0.5
            return slope * x * x / (2 * knee)
        }
        return 0
    }

    // MARK: EXCITER's curves: f(0) = 0, slope 1 at 0, flat past ±1; F their integrals (F(0) = 0)
    //
    // One family: inside ±1, f(c) = c − k·c³ + e·(c² − c⁴/2), flat beyond (c = u held to ±1).
    // TAPE k = ⅓, e = 0 (odd only); TUBE k = ⅓, e = ¼; TRIODE k = ⅓, e = ½ (the slope
    // (1 − c²)(1 + 2ec) stays ≥ 0 for e ≤ ½, so the curve never turns back); HARD k = 0, e = 0
    // (a hard ceiling). F(u) = G(c) + (u − c)·f(c), G = c²/2 − k·c⁴/4 + e·(c³/3 − c⁵/10).

    static let cubic: [Float] = [1.0 / 3, 1.0 / 3, 1.0 / 3, 0]
    static let even: [Float] = [0, 0.25, 0.5, 0]

    @inline(__always) static func exciterCurve(_ type: Int, _ u: Double) -> Double {
        let k = Double(cubic[type]), e = Double(even[type])
        let c = min(max(u, -1), 1), c2 = c * c
        return c - k * c2 * c + e * (c2 - c2 * c2 / 2)
    }

    /// Four bands at once (Float): each lane its own curve (`k`, `e`).
    @inline(__always) static func exciterCurve(_ u: SIMD4<Float>, k: SIMD4<Float>, e: SIMD4<Float>) -> SIMD4<Float> {
        let c = unit(u)
        let c2 = c * c
        return curveAt(c, c2, k: k, e: e)
    }
    /// f at an already held `c` (and its square).
    @inline(__always) private static func curveAt(_ c: SIMD4<Float>, _ c2: SIMD4<Float>, k: SIMD4<Float>, e: SIMD4<Float>) -> SIMD4<Float> {
        let odd = c - k * c2 * c
        return odd + e * (c2 - c2 * c2 * 0.5)
    }
    @inline(__always) static func exciterIntegral(_ u: SIMD4<Float>, k: SIMD4<Float>, e: SIMD4<Float>) -> SIMD4<Float> {
        let c = unit(u)
        let c2 = c * c, c3 = c2 * c
        let odd = c2 * 0.5 - k * c2 * c2 * 0.25
        let g = odd + e * (c3 * (1.0 / 3) - c3 * c2 * 0.1)
        // Past ±1 the curve is flat at f(c): the same value the held sample gives.
        return g + (u - c) * curveAt(c, c2, k: k, e: e)
    }

    /// The level back after drive `g` (linear) on a curve: a sine at −12 dBFS keeps its peak
    /// (64 points over one cycle, the swing each way from the curve's own mean, the larger).
    static func exciterMakeUp(_ type: Int, drive g: Double) -> Double {
        let a = 0.25
        var hi = -Double.infinity, lo = Double.infinity, sum = 0.0
        for k in 0..<64 {
            let y = exciterCurve(type, g * a * sin(2 * Double.pi * (Double(k) + 0.5) / 64))
            hi = max(hi, y); lo = min(lo, y); sum += y
        }
        let mean = sum / 64, swing = max(hi - mean, mean - lo)
        return swing > 1e-9 ? a / swing : 1 / g
    }

    /// The maximizer's true-peak interpolator: 12 taps per phase, 4 phases, a sinc under a Kaiser
    /// window (β 3), each phase summed to 1 (the 500-series BRICK limiter's design).
    static func interpolator() -> [Float] {
        let taps = 12, phases = 4, n = taps * phases
        func i0(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0, k = 1.0
            while term > 1e-12 * sum { term *= (x / (2 * k)) * (x / (2 * k)); sum += term; k += 1 }
            return sum
        }
        let beta = 3.0, centre = Double(n - 1) / 2
        var h = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = (Double(i) - centre) / Double(phases)
            let sinc = t == 0 ? 1 : sin(Double.pi * t) / (Double.pi * t)
            let r = (Double(i) - centre) / centre
            h[i] = Float(sinc * i0(beta * (1 - r * r).squareRoot()) / i0(beta))
        }
        for p in 0..<phases {
            var sum: Float = 0
            for k in 0..<taps { sum += h[p + phases * k] }
            if sum != 0 { for k in 0..<taps { h[p + phases * k] /= sum } }
        }
        return h
    }
}

// MARK: Four bands

/// Four biquads side by side, each lane its own coefficients (one SIMD instruction works all
/// four): a crossover's low and high halves for two signals at once.
struct FinisherBiquad4 {
    private var b0 = SIMD4<Float>(repeating: 1), b1 = SIMD4<Float>(), b2 = SIMD4<Float>(), a1 = SIMD4<Float>(), a2 = SIMD4<Float>()
    private var x1 = SIMD4<Float>(), x2 = SIMD4<Float>(), y1 = SIMD4<Float>(), y2 = SIMD4<Float>()
    /// Lanes 0 and 1 get `low`, lanes 2 and 3 `high`.
    mutating func set(low: DAWBiquad, high: DAWBiquad) {
        b0 = SIMD4(low.b0, low.b0, high.b0, high.b0); b1 = SIMD4(low.b1, low.b1, high.b1, high.b1)
        b2 = SIMD4(low.b2, low.b2, high.b2, high.b2); a1 = SIMD4(low.a1, low.a1, high.a1, high.a1)
        a2 = SIMD4(low.a2, low.a2, high.a2, high.a2)
    }
    mutating func reset() { x1 = .zero; x2 = .zero; y1 = .zero; y2 = .zero }
    @inline(__always) mutating func process(_ x: SIMD4<Float>) -> SIMD4<Float> {
        var y = b0 * x
        y += b1 * x1
        y += b2 * x2
        y -= a1 * y1
        y -= a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
    /// Flushes tails that have decayed into denormals.
    mutating func flush() {
        let tiny = SIMD4<Float>(repeating: 1e-25)
        if all(FinisherSuite.magnitude(y1) .< tiny) && all(FinisherSuite.magnitude(y2) .< tiny) { y1 = .zero; y2 = .zero }
    }
}

/// Four bands of two signals (left / right, or mid / side): three Linkwitz-Riley crossovers
/// (24 dB/oct, two Butterworth sections each half), the lower bands through allpasses with the
/// higher crossovers' phase, so the four always sum back flat (the whole split's phase is one
/// allpass per crossover). Both signals run in one SIMD lane set.
struct FinisherSplit {
    private let xo = KitStore(repeating: FinisherBiquad4(), count: 6)
    private let ap = KitStore(repeating: DAWBiquadPair(), count: 3)

    func free() { xo.free(); ap.free() }

    func set(_ f: (Double, Double, Double), sampleRate: Double) {
        let q = 1 / 2.0.squareRoot()
        for (k, hz) in [f.0, f.1, f.2].enumerated() {
            var lo = DAWBiquad(), hi = DAWBiquad()
            lo.set(.lowpass, frequency: hz, q: q, sampleRate: sampleRate); hi.set(.highpass, frequency: hz, q: q, sampleRate: sampleRate)
            xo[k * 2].set(low: lo, high: hi); xo[k * 2 + 1].set(low: lo, high: hi)
        }
        // Band 1 passes the phase of crossovers 2 and 3, band 2 that of crossover 3.
        ap[0].set(.allpass, frequency: f.1, q: q, sampleRate: sampleRate)
        ap[1].set(.allpass, frequency: f.2, q: q, sampleRate: sampleRate)
        ap[2].set(.allpass, frequency: f.2, q: q, sampleRate: sampleRate)
    }

    func reset() { for i in 0..<6 { xo[i].reset() }; for i in 0..<3 { ap[i].reset() } }
    func flush() { for i in 0..<6 { xo[i].flush() } }

    /// Signals `x` (two) into four bands each, low to high: (bands of x.x, bands of x.y).
    @inline(__always) func split(_ x: SIMD2<Float>) -> (SIMD4<Float>, SIMD4<Float>) {
        @inline(__always) func lr(_ k: Int, _ v: SIMD2<Float>) -> (low: SIMD2<Float>, high: SIMD2<Float>) {
            let y = xo[k * 2 + 1].process(xo[k * 2].process(SIMD4(v.x, v.y, v.x, v.y)))
            return (SIMD2(y[0], y[1]), SIMD2(y[2], y[3]))
        }
        let s1 = lr(0, x), s2 = lr(1, s1.high), s3 = lr(2, s2.high)
        let b0 = ap[1].process(ap[0].process(s1.low)), b1 = ap[2].process(s2.low)
        return (SIMD4(b0.x, b1.x, s3.low.x, s3.high.x), SIMD4(b0.y, b1.y, s3.low.y, s3.high.y))
    }
}

/// A module's fade in and out: per sample from where it was toward 1 (on) or 0 (off) across
/// the block, so switching never clicks.
struct FinisherFade {
    private var ramp = GainRamp(0)
    /// True while this block fades (the module must keep the dry to blend against).
    private(set) var fading = false
    /// True when the module was silent (faded out) before this block.
    private(set) var waking = false
    /// At the top of a block: whether the module runs (on, or fading out).
    mutating func start(_ on: Bool, frames: Int) -> Bool {
        let was = ramp.value, aim: Float = on ? 1 : 0
        ramp.set(aim); ramp.begin(frames: frames)
        fading = was != aim
        waking = was == 0 && on
        return on || fading
    }
    mutating func snap() { ramp.snap() }
    @inline(__always) mutating func next() -> Float { ramp.next() }
}

// MARK: DYNAMICS

/// DYNAMICS works out its gain every `FinisherDynamics.step` samples (from the detector's level
/// at that moment) and glides to it in a straight line across the next step: the level is
/// followed every sample, the curves and their timing 6 000 times a second at 48 kHz.
final class FinisherDynamics {
    static let step = 8
    let split = FinisherSplit()
    private let watch: KitWatch
    /// Per signal (0, 1), four bands each: the detector, the gain now and its step a sample.
    private var env0 = SIMD4<Float>(), env1 = SIMD4<Float>()
    private var gain0 = SIMD4<Float>(repeating: 1), gain1 = SIMD4<Float>(repeating: 1)
    private var slope0 = SIMD4<Float>(), slope1 = SIMD4<Float>()
    private var count = 0
    /// Per band, gliding (about 3 ms) so a jump never clicks: ON, SOLO's heard, PARALLEL, BAND GAIN.
    private var onNow = SIMD4<Float>(repeating: 1), heardNow = SIMD4<Float>(repeating: 1)
    private var parNow = SIMD4<Float>(repeating: 1), gainNow = SIMD4<Float>(repeating: 1)
    /// After a reset the next block's settings apply at once.
    private var snap = true
    /// Per band and signal (b · 2 + c): the two gain changes (dB) and ADAPTIVE's held squeeze.
    private let compGR = KitStore(repeating: Float(0), count: 8), limGR = KitStore(repeating: Float(0), count: 8)
    private let held = KitStore(repeating: Float(0), count: 8)
    /// Per band: attack / release coefficients a step (comp, limit), worked out when the knobs move.
    private let cAtt = KitStore(repeating: Float(0), count: 4), cRel = KitStore(repeating: Float(0), count: 4)
    private let lAtt = KitStore(repeating: Float(0), count: 4), lRel = KitStore(repeating: Float(0), count: 4)
    private var rate = 48_000.0
    // Face: per band the deepest change this block (comp, limit) and the band's level in.
    let meterComp = KitStore(repeating: Float(0), count: 4), meterLimit = KitStore(repeating: Float(0), count: 4)
    let meterLevel = KitStore(repeating: Float(-120), count: 4)

    init() {
        var w = [FinisherSuite.dynX1, FinisherSuite.dynX1 + 1, FinisherSuite.dynX1 + 2]
        for b in 0..<4 {
            let base = FinisherSuite.dynBand(b)
            w += [base + 4, base + 5, base + 9, base + 10]
        }
        watch = KitWatch(w)
    }
    deinit { split.free(); watch.free(); compGR.free(); limGR.free(); held.free(); cAtt.free(); cRel.free(); lAtt.free(); lRel.free(); meterComp.free(); meterLimit.free(); meterLevel.free() }

    func prepare(sampleRate: Double) { rate = sampleRate; watch.forget(); reset() }
    func reset() {
        split.reset()
        env0 = .zero; env1 = .zero; gain0 = SIMD4(repeating: 1); gain1 = SIMD4(repeating: 1); slope0 = .zero; slope1 = .zero; count = 0
        snap = true
        for i in 0..<8 { compGR[i] = 0; limGR[i] = 0; held[i] = 0 }
        idle()
    }
    /// Off: the meters rest.
    func idle() { for b in 0..<4 { meterComp[b] = 0; meterLimit[b] = 0; meterLevel[b] = -120 } }

    /// A one-pole coefficient for `ms` over `samples` samples.
    @inline(__always) private func coef(_ ms: Double, samples: Int = 1) -> Float {
        Float(exp(-Double(samples) / (max(ms, 0.01) * 0.001 * rate)))
    }

    /// In place on `l` / `r` (frames `n`).
    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ v: KitValues) {
        let step = FinisherDynamics.step
        if watch.changed(v) {
            split.set(FinisherSuite.crossovers(v[FinisherSuite.dynX1], v[FinisherSuite.dynX1 + 1], v[FinisherSuite.dynX1 + 2]), sampleRate: rate)
            for b in 0..<4 {
                let base = FinisherSuite.dynBand(b)
                cAtt[b] = coef(v[base + 4], samples: step); cRel[b] = coef(v[base + 5], samples: step)
                lAtt[b] = coef(v[base + 9], samples: step); lRel[b] = coef(v[base + 10], samples: step)
            }
        }
        let midSide = v.int(FinisherSuite.dynMode) == 1
        let detect = v.int(FinisherSuite.detect)
        let adaptive = v.on(FinisherSuite.adaptive), auto = v.on(FinisherSuite.autoGain)
        var on = SIMD4<Float>(repeating: 1), heard = SIMD4<Float>(repeating: 1), par = SIMD4<Float>(), gain = SIMD4<Float>()
        var cThr = SIMD4<Float>(), cRatio = SIMD4<Float>(), cKnee = SIMD4<Float>()
        var lThr = SIMD4<Float>(), lRatio = SIMD4<Float>(), lKnee = SIMD4<Float>()
        var anySolo = false
        for b in 0..<4 where v.on(FinisherSuite.dynBand(b) + 1) { anySolo = true }
        for b in 0..<4 {
            let base = FinisherSuite.dynBand(b)
            on[b] = v.on(base) ? 1 : 0
            heard[b] = !anySolo || v.on(base + 1) ? 1 : 0
            cThr[b] = v.f(base + 2); cRatio[b] = v.f(base + 3); cKnee[b] = v.f(base + 6)
            lThr[b] = v.f(base + 7); lRatio[b] = v.f(base + 8); lKnee[b] = v.f(base + 11)
            par[b] = v.f(base + 12) / 100
            var g = v.f(base + 13)
            if auto { g += -cThr[b] * (1 - 1 / max(cRatio[b], 1)) * 0.5 }
            gain[b] = KitMath.dbGain(g)
        }
        if snap { self.onNow = on; self.heardNow = heard; self.parNow = par; self.gainNow = gain; snap = false }
        // The per-sample state in locals (a class's stored properties are checked for exclusive
        // access on every write inside the loop), written back on the way out.
        var env0 = self.env0, env1 = self.env1, gain0 = self.gain0, gain1 = self.gain1
        var slope0 = self.slope0, slope1 = self.slope1, count = self.count
        var onNow = self.onNow, heardNow = self.heardNow, parNow = self.parNow, gainNow = self.gainNow
        defer {
            self.env0 = env0; self.env1 = env1; self.gain0 = gain0; self.gain1 = gain1
            self.slope0 = slope0; self.slope1 = slope1; self.count = count
            self.onNow = onNow; self.heardNow = heardNow; self.parNow = parNow; self.gainNow = gainNow
        }
        let glide = coef(3)
        // Detectors, per sample: PEAK rises at once and falls over 15 ms; ENV rises over 2 ms and
        // falls over 60 ms; RMS is the mean square over 10 ms.
        let peakFall = coef(15), envRise = coef(2), envFall = coef(60), rmsCoef = coef(10)
        let heldCoef = coef(600, samples: step)
        var mComp = SIMD4<Float>(), mLimit = SIMD4<Float>(), mLevel = SIMD4<Float>(repeating: -120)

        /// New gains (linear, per band) for signal slots 0 / 1 from their levels (linear).
        @inline(__always) func aim(_ level: SIMD4<Float>, _ slot: Int) -> SIMD4<Float> {
            var total = SIMD4<Float>()
            for b in 0..<4 {
                let s = b * 2 + slot
                let lv = FinisherSuite.db(level[b])
                mLevel[b] = max(mLevel[b], lv)
                let ct = FinisherSuite.curve(lv, threshold: cThr[b], ratio: cRatio[b], knee: cKnee[b])
                var c = compGR[s], li = limGR[s]
                let lt = FinisherSuite.curve(lv + c, threshold: lThr[b], ratio: lRatio[b], knee: lKnee[b])
                // ADAPTIVE: the held squeeze follows the total slowly; a change much deeper than it
                // (a burst) lets go at a third of RELEASE, a held squeeze at RELEASE.
                var cr = cRel[b], lr = lRel[b]
                if adaptive {
                    held[s] = c + li + heldCoef * (held[s] - c - li)
                    let floor = held[s] * 0.7
                    if c < floor { cr = cr * cr * cr }
                    if li < floor { lr = lr * lr * lr }
                }
                c = ct < c ? ct + cAtt[b] * (c - ct) : ct + cr * (c - ct)
                li = lt < li ? lt + lAtt[b] * (li - lt) : lt + lr * (li - lt)
                compGR[s] = c; limGR[s] = li
                mComp[b] = min(mComp[b], c); mLimit[b] = min(mLimit[b], li)
                total[b] = (c + li) * 0.115_129_25
            }
            let lo = Shaper.expNegative(SIMD2(total[0], total[1])), hi = Shaper.expNegative(SIMD2(total[2], total[3]))
            return SIMD4(lo.x, lo.y, hi.x, hi.y)
        }

        for i in 0..<n {
            let inL = l[i], inR = r[i]
            let x = midSide ? SIMD2((inL + inR) * 0.5, (inL - inR) * 0.5) : SIMD2(inL, inR)
            let (x0, x1) = split.split(x)
            let a0 = FinisherSuite.magnitude(x0), a1 = FinisherSuite.magnitude(x1)
            switch detect {
            case 0:
                env0 = FinisherSuite.larger(a0, env0 * peakFall); env1 = FinisherSuite.larger(a1, env1 * peakFall)
            case 2:
                env0 = x0 * x0 + rmsCoef * (env0 - x0 * x0); env1 = x1 * x1 + rmsCoef * (env1 - x1 * x1)
            default:
                var c0 = SIMD4<Float>(repeating: envFall), c1 = c0
                c0.replace(with: SIMD4(repeating: envRise), where: a0 .> env0)
                c1.replace(with: SIMD4(repeating: envRise), where: a1 .> env1)
                env0 = a0 + c0 * (env0 - a0); env1 = a1 + c1 * (env1 - a1)
            }
            gain0 += slope0; gain1 += slope1
            onNow = on + glide * (onNow - on); heardNow = heard + glide * (heardNow - heard)
            parNow = par + glide * (parNow - par); gainNow = gain + glide * (gainNow - gain)
            // PARALLEL against the band as it came, then BAND GAIN; a band that is off passes.
            let w0 = (x0 + parNow * (x0 * gain0 - x0)) * gainNow, w1 = (x1 + parNow * (x1 * gain1 - x1)) * gainNow
            let y0 = ((x0 + onNow * (w0 - x0)) * heardNow).sum(), y1 = ((x1 + onNow * (w1 - x1)) * heardNow).sum()
            if midSide { l[i] = y0 + y1; r[i] = y0 - y1 } else { l[i] = y0; r[i] = y1 }
            count += 1
            if count == step {
                count = 0
                let lv0 = detect == 2 ? env0.squareRoot() : env0, lv1 = detect == 2 ? env1.squareRoot() : env1
                let t0: SIMD4<Float>, t1: SIMD4<Float>
                if midSide {
                    t0 = aim(lv0, 0); t1 = aim(lv1, 1)
                } else {
                    t0 = aim(FinisherSuite.larger(lv0, lv1), 0); t1 = t0
                }
                let k = 1 / Float(step)
                slope0 = (t0 - gain0) * k; slope1 = (t1 - gain1) * k
            }
        }
        for b in 0..<4 { meterComp[b] = mComp[b]; meterLimit[b] = mLimit[b]; meterLevel[b] = mLevel[b] }
        if all(env0 .< SIMD4(repeating: 1e-20)) { env0 = .zero }
        if all(env1 .< SIMD4(repeating: 1e-20)) { env1 = .zero }
        split.flush()
    }
}

// MARK: EXCITER

final class FinisherExciter {
    let split = FinisherSplit()
    private let watch = KitWatch([FinisherSuite.excX1, FinisherSuite.excX1 + 1, FinisherSuite.excX1 + 2])
    /// Per signal, four bands each: the last driven sample and its integral (antiderivative
    /// anti-aliasing).
    private var last0 = SIMD4<Float>(), last1 = SIMD4<Float>(), lastF0 = SIMD4<Float>(), lastF1 = SIMD4<Float>()
    /// The curves the integrals were last worked out for (a TYPE change works them out again).
    private var curveK = SIMD4<Float>(repeating: -1), curveE = SIMD4<Float>(repeating: -1)
    /// Per band: the AMOUNT / TYPE the make-up was last worked out for, and that make-up.
    private let madeFor = KitStore(repeating: (Float.nan, -1), count: 4)
    private var madeUp = SIMD4<Float>(repeating: 1)
    private var drive = SIMD4<Float>(repeating: 1), mix = SIMD4<Float>()
    /// SOLO's share of each band, and of the untouched signal in MID ONLY / SIDE ONLY (glide across a block).
    private var heardNow = SIMD4<Float>(repeating: 1), restNow: Float = 1
    /// The added part's DC blocker (TUBE and TRIODE's even harmonics carry DC), per signal.
    private var dcIn = SIMD2<Float>(), dcOut = SIMD2<Float>(), dcCoef: Float = 0
    private var rate = 48_000.0
    /// Face: per band, the harmonics added against the band (power, ~300 ms).
    private var added = SIMD4<Float>(), body = SIMD4<Float>()

    deinit { split.free(); watch.free(); madeFor.free() }

    func prepare(sampleRate: Double) { rate = sampleRate; dcCoef = Float(exp(-2 * Double.pi * 5 / sampleRate)); watch.forget(); reset() }
    func reset() {
        split.reset()
        last0 = .zero; last1 = .zero; lastF0 = .zero; lastF1 = .zero; curveK = SIMD4(repeating: -1); curveE = SIMD4(repeating: -1)
        added = .zero; body = .zero; dcIn = .zero; dcOut = .zero; heardNow = SIMD4(repeating: 1); restNow = 1
    }

    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ v: KitValues) {
        if watch.changed(v) {
            split.set(FinisherSuite.crossovers(v[FinisherSuite.excX1], v[FinisherSuite.excX1 + 1], v[FinisherSuite.excX1 + 2]), sampleRate: rate)
        }
        // The per-sample state in locals (no exclusive-access check per write), written back on the way out.
        var last0 = self.last0, last1 = self.last1, lastF0 = self.lastF0, lastF1 = self.lastF1
        var drive = self.drive, mix = self.mix, heardNow = self.heardNow, restNow = self.restNow
        var dcIn = self.dcIn, dcOut = self.dcOut
        defer {
            self.last0 = last0; self.last1 = last1; self.lastF0 = lastF0; self.lastF1 = lastF1
            self.drive = drive; self.mix = mix; self.heardNow = heardNow; self.restNow = restNow
            self.dcIn = dcIn; self.dcOut = dcOut
        }
        let mode = v.int(FinisherSuite.excMode)          // 0 stereo, 1 mid only, 2 side only
        var heard = SIMD4<Float>(repeating: 1), k = SIMD4<Float>(), e = SIMD4<Float>()
        var newDrive = SIMD4<Float>(), newMix = SIMD4<Float>()
        var anySolo = false
        for b in 0..<4 where v.on(FinisherSuite.excBand(b) + 1) { anySolo = true }
        for b in 0..<4 {
            let base = FinisherSuite.excBand(b)
            let amount = v.f(base + 2), t = min(max(v.int(base + 4), 0), 3)
            heard[b] = !anySolo || v.on(base + 1) ? 1 : 0
            k[b] = FinisherSuite.cubic[t]; e[b] = FinisherSuite.even[t]
            let g = KitMath.dbGain(FinisherSuite.exciterDriveDB(amount))
            if madeFor[b].0 != g || madeFor[b].1 != t { madeFor[b] = (g, t); madeUp[b] = Float(FinisherSuite.exciterMakeUp(t, drive: Double(g))) }
            newDrive[b] = g
            // AMOUNT 0 adds nothing; its first 1 % fades the mix in. A band off: none.
            newMix[b] = v.on(base) ? MixLaw.wet(v.f(base + 3) / 100) * min(1, amount * 10) : 0
        }
        if k != curveK || e != curveE {
            curveK = k; curveE = e
            lastF0 = FinisherSuite.exciterIntegral(last0, k: k, e: e); lastF1 = FinisherSuite.exciterIntegral(last1, k: k, e: e)
        }
        // Drive and mix glide across the block.
        let inv = 1 / Float(max(n, 1))
        let dStep = (newDrive - drive) * inv, mStep = (newMix - mix) * inv
        let hStep = (heard - heardNow) * inv, rest: Float = anySolo ? 0 : 1, rStep = (rest - restNow) * inv
        let wanted = any(newMix .> 0) || any(mix .> 0)
        let one = SIMD4<Float>(repeating: 1), small = SIMD4<Float>(repeating: 1e-3)
        var sAdded = SIMD4<Float>(), sBody = SIMD4<Float>()
        let stereo = mode == 0
        /// One signal's bands: (the bands set back and mixed, the bent part added) summed.
        @inline(__always) func excite(_ x: SIMD4<Float>, _ last: inout SIMD4<Float>, _ lastF: inout SIMD4<Float>) -> (Float, Float) {
            let mk = mix * madeUp
            let straight = x * (one + mix * (drive * madeUp - one))
            guard wanted else { return ((straight * heardNow).sum(), 0) }
            let u = x * drive, d = u - last
            let fu = FinisherSuite.exciterIntegral(u, k: k, e: e)
            let mid = (u + last) * 0.5
            var curved = FinisherSuite.exciterCurve(mid, k: k, e: e)
            let far = FinisherSuite.magnitude(d) .> small
            if any(far) {
                let safe = d.replacing(with: one, where: .!far)
                curved.replace(with: (fu - lastF) / safe, where: far)
            }
            last = u; lastF = fu
            let bent = (curved - mid) * mk
            sAdded += bent * bent; sBody += x * x
            return ((straight * heardNow).sum(), (bent * heardNow).sum())
        }
        for i in 0..<n {
            drive += dStep; mix += mStep; heardNow += hStep; restNow += rStep
            let inL = l[i], inR = r[i]
            let m = (inL + inR) * 0.5, s = (inL - inR) * 0.5
            let a: SIMD2<Float>
            switch mode {
            case 1: a = SIMD2(m, s)
            case 2: a = SIMD2(s, m)
            default: a = SIMD2(inL, inR)
            }
            let (x0, x1) = split.split(a)
            let o0 = excite(x0, &last0, &lastF0)
            var y = SIMD2<Float>(o0.0, 0), bent = SIMD2<Float>(o0.1, 0)
            if stereo {
                let o1 = excite(x1, &last1, &lastF1)
                y.y = o1.0; bent.y = o1.1
            } else {
                // The untouched signal: its bands summed (the split's phase); a solo silences it.
                y.y = x1.sum() * restNow
            }
            // The added part loses its DC (5 Hz).
            let dc = bent - dcIn + dcCoef * dcOut
            dcIn = bent; dcOut = dc
            let out = y + dc
            switch mode {
            case 1: l[i] = out.x + out.y; r[i] = out.x - out.y
            case 2: l[i] = out.y + out.x; r[i] = out.y - out.x
            default: l[i] = out.x; r[i] = out.y
            }
        }
        drive = newDrive; mix = newMix; heardNow = heard; restNow = rest
        if abs(dcOut.x) < 1e-25 && abs(dcOut.y) < 1e-25 { dcOut = .zero }
        let kk = 1 - expf(-Float(n) / (0.3 * Float(rate)))
        added += kk * (sAdded - added); body += kk * (sBody - body)
        split.flush()
    }

    func harmonics(_ b: Int) -> Float { body[b] > 1e-12 ? min(1, (added[b] / body[b]).squareRoot()) : 0 }
}

// MARK: IMAGER

/// STEREOIZE's side signal, made from the middle: it is added to the sides only, so it cancels
/// in a mono sum (L + R keeps exactly the middle it had). Below about 180 Hz nothing is added
/// (the low end stays centred). The copy lags by DELAY, read between samples and gliding, so a
/// moved DELAY never clicks; under 1 ms it fades out, and at 0 ms nothing is added. Mode II
/// runs the copy through four Schroeder allpasses too; both run while on, so MODE crossfades.
struct FinisherStereoize {
    private static let size = 4096, mask = size - 1
    /// How loud the made sides are against the middle.
    static let amount: Float = 0.35
    private let line = UnsafeMutablePointer<Float>.allocate(capacity: FinisherStereoize.size)
    private static let diffuseMs: [Double] = [1.3, 2.9, 4.7, 7.3]
    private let aps = UnsafeMutablePointer<Float>.allocate(capacity: 4 * FinisherStereoize.size)
    private var at = 0
    private var apDelay = (62, 139, 226, 350)
    private var hp = DAWBiquad()
    private var rate: Float = 48_000
    /// The lag now, in samples (glides toward the aim), the level and mode II's share.
    private var lag: Float = 0, gain: Float = 0, blend: Float = 0

    init() {
        line.initialize(repeating: 0, count: Self.size)
        aps.initialize(repeating: 0, count: 4 * Self.size)
    }
    func free() { line.deallocate(); aps.deallocate() }

    mutating func prepare(sampleRate: Double) {
        rate = Float(sampleRate)
        let ms = { (x: Double) in min(Self.size - 1, Int(x * sampleRate / 1000)) }
        apDelay = (ms(Self.diffuseMs[0]), ms(Self.diffuseMs[1]), ms(Self.diffuseMs[2]), ms(Self.diffuseMs[3]))
        hp.set(.highpass, frequency: 180, q: 0.707, sampleRate: sampleRate)
        reset()
    }
    mutating func reset() {
        line.update(repeating: 0, count: Self.size); aps.update(repeating: 0, count: 4 * Self.size)
        hp.reset(); gain = 0; lag = 0; at = 0
    }
    var isSilent: Bool { gain == 0 }

    @inline(__always) private func allpass(_ k: Int, _ x: Float, _ d: Int, _ at: Int) -> Float {
        let buf = aps + k * Self.size
        let old = buf[(at &- d) & Self.mask]
        let w = x + 0.6 * old
        buf[at] = w
        return old - 0.6 * w
    }

    /// Adds the made sides to `l`, `r`. `ms`: DELAY (0 = nothing added); `on`; `diffuse`: mode
    /// II's share 0…1. Level and mode glide across the block, the lag follows within ~5 ms.
    mutating func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, ms: Float, on: Bool, diffuse: Float) {
        let maxLag = Float(Self.size - 2)
        let aimLag = min(maxLag, max(0, ms) * rate / 1000)
        let aimGain = on ? Self.amount * min(1, max(0, ms)) : 0
        let inv = 1 / Float(max(n, 1))
        let gStep = (aimGain - gain) * inv, bStep = (diffuse - blend) * inv
        let follow = 1 - expf(-1 / (0.005 * rate))
        var lag = self.lag, gain = self.gain, blend = self.blend, at = self.at
        defer { self.lag = lag; self.gain = aimGain; self.blend = diffuse; self.at = at }
        for i in 0..<n {
            gain += gStep; blend += bStep
            lag += follow * (aimLag - lag)
            let low = hp.process((l[i] + r[i]) * 0.5)
            line[at] = low
            // `lag` samples back, read between the two samples around it.
            let back = Float(at) - lag + Float(Self.size)
            let k = Int(back), frac = back - Float(k)
            let a = line[k & Self.mask]
            let copy = a + frac * (line[(k &+ 1) & Self.mask] - a)
            var d = allpass(0, copy, apDelay.0, at)
            d = allpass(1, d, apDelay.1, at); d = allpass(2, d, apDelay.2, at); d = allpass(3, d, apDelay.3, at)
            let side = gain * (copy + blend * (d - copy))
            l[i] += side; r[i] -= side
            at = (at &+ 1) & Self.mask
        }
    }
}

final class FinisherImager {
    let split = FinisherSplit()
    private var stereoize = FinisherStereoize()
    private let watch = KitWatch([FinisherSuite.imgX1, FinisherSuite.imgX1 + 1, FinisherSuite.imgX1 + 2])
    private var width = SIMD4<Float>(repeating: 1)
    private var rate = 48_000.0
    /// Face: per band, the sides' power after the imager (~300 ms), measured with IMAGER off too.
    private(set) var sidePower = SIMD4<Float>()

    deinit { split.free(); watch.free(); stereoize.free() }

    func prepare(sampleRate: Double) { rate = sampleRate; stereoize.prepare(sampleRate: sampleRate); watch.forget(); reset() }
    func reset() { split.reset(); stereoize.reset(); sidePower = .zero; heardNow = SIMD4(repeating: 1) }
    /// SOLO's share of each band now (glides across a block).
    private var heardNow = SIMD4<Float>(repeating: 1)

    @inline(__always) private func follow(_ v: KitValues) {
        if watch.changed(v) {
            split.set(FinisherSuite.crossovers(v[FinisherSuite.imgX1], v[FinisherSuite.imgX1 + 1], v[FinisherSuite.imgX1 + 2]), sampleRate: rate)
        }
    }

    /// ~300 ms of each band's side power, from one block's sum of squares.
    @inline(__always) private func meter(_ power: SIMD4<Float>, _ n: Int) {
        let k = 1 - expf(-Float(n) / (0.3 * Float(rate)))
        sidePower += k * (power / Float(max(n, 1)) - sidePower)
    }

    /// IMAGER off: each band's sides are still measured for the face (the sound is not touched).
    func measure(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ n: Int, _ v: KitValues) {
        follow(v)
        var power = SIMD4<Float>()
        for i in 0..<n {
            let sb = split.split(SIMD2((l[i] + r[i]) * 0.5, (l[i] - r[i]) * 0.5)).1
            power += sb * sb
        }
        meter(power, n)
        split.flush()
    }

    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, _ v: KitValues) {
        follow(v)
        var width = self.width, heardNow = self.heardNow
        defer { self.width = width; self.heardNow = heardNow }
        var anySolo = false
        for b in 0..<4 where v.on(FinisherSuite.imgBand(b) + 1) { anySolo = true }
        var heard = SIMD4<Float>(repeating: 1), aim = SIMD4<Float>()
        for b in 0..<4 {
            let base = FinisherSuite.imgBand(b)
            heard[b] = !anySolo || v.on(base + 1) ? 1 : 0
            aim[b] = v.on(base) ? v.f(base + 2) / 100 : 1
        }
        // WIDTH and SOLO glide across the block.
        let inv = 1 / Float(max(n, 1))
        let step = (aim - width) * inv, hStep = (heard - heardNow) * inv
        var power = SIMD4<Float>()
        for i in 0..<n {
            width += step; heardNow += hStep
            let (mb, sb) = split.split(SIMD2((l[i] + r[i]) * 0.5, (l[i] - r[i]) * 0.5))
            let shaped = sb * width * heardNow
            power += shaped * shaped
            let side = shaped.sum(), mid = (mb * heardNow).sum()
            l[i] = mid + side; r[i] = mid - side
        }
        width = aim; heardNow = heard
        meter(power, n)
        split.flush()
        // STEREOIZE after the bands, the same for all of them.
        let st = v.on(FinisherSuite.stereoizeOn)
        if st || !stereoize.isSilent {
            if st && stereoize.isSilent { stereoize.reset() }   // starts from silence, not from old audio
            stereoize.process(l, r, n, ms: v.f(FinisherSuite.stereoizeDelay), on: st,
                              diffuse: v.int(FinisherSuite.stereoizeMode) == 1 ? 1 : 0)
        }
    }
}

// MARK: MAXIMIZER

/// The smallest of the last `size` values, each new value in constant time on average (a
/// monotonic queue): exactly what scanning the whole window gives, without the scan.
struct FinisherRunningMin {
    private var values = KitStore(repeating: Float(1), count: 2), stamps = KitStore(repeating: 0, count: 2)
    private var head = 0, count = 0, now = 0, size = 1, capacity = 2

    /// Main thread (prepare): a window of `n` values, all 1 to begin with.
    mutating func resize(_ n: Int) {
        values.free(); stamps.free()
        size = max(1, n); capacity = size + 1
        values = KitStore(repeating: Float(1), count: capacity); stamps = KitStore(repeating: 0, count: capacity)
        reset()
    }
    /// The window back to all 1 (one entry standing for them, gone once they would have left).
    mutating func reset() { head = 0; count = 1; values[0] = 1; stamps[0] = -1; now = 0 }
    func free() { values.free(); stamps.free() }
    /// Takes `other`'s window (the same size) into this one's own storage.
    mutating func copy(from other: FinisherRunningMin) {
        guard other.capacity == capacity else { return }
        for i in 0..<capacity { values[i] = other.values[i]; stamps[i] = other.stamps[i] }
        head = other.head; count = other.count; now = other.now
    }

    /// Adds `v` (≤ 1) and returns the smallest of the last `size` values, `v` included.
    @inline(__always) mutating func push(_ v: Float) -> Float {
        // Older values no smaller than `v` can never be the smallest again.
        while count > 0 {
            var back = head + count - 1
            if back >= capacity { back -= capacity }
            if values[back] >= v { count -= 1 } else { break }
        }
        var slot = head + count
        if slot >= capacity { slot -= capacity }
        values[slot] = v; stamps[slot] = now; count += 1
        if stamps[head] <= now - size { head += 1; if head == capacity { head = 0 }; count -= 1 }
        now += 1
        return values[head]
    }
}

/// MAXIMIZER's release coefficients for one block.
struct FinisherRelease {
    let slow: Float, fast: Float, sustain: Float
}

/// One limiter gain: the deepest need over the lookahead, averaged over a box as long as the
/// lookahead (so the gain is down by the time the peak comes out), then let go by MODE.
struct FinisherGainFollower {
    private var window = FinisherRunningMin()
    private var box = KitStore(repeating: Float(1), count: 1)
    private var bw = 0, boxSum = 0.0
    private(set) var gain: Float = 1
    private var sustain: Float = 1
    /// The release coefficient used last.
    private(set) var coef: Float = 0

    /// Main thread (prepare).
    mutating func resize(_ lookahead: Int) {
        window.resize(lookahead + 1)
        box.free()
        box = KitStore(repeating: Float(1), count: lookahead)
        reset()
    }
    mutating func reset() {
        window.reset()
        for i in box.indices { box[i] = 1 }
        boxSum = Double(box.count); bw = 0; gain = 1; sustain = 1
    }
    func free() { window.free(); box.free() }
    /// Takes `other`'s state (the same lookahead) into this one's own storage.
    mutating func copy(from other: FinisherGainFollower) {
        guard other.box.count == box.count else { return }
        window.copy(from: other.window)
        for i in box.indices { box[i] = other.box[i] }
        bw = other.bw; boxSum = other.boxSum; gain = other.gain; sustain = other.sustain; coef = other.coef
    }

    /// The gain after this sample, `want` being what this sample's peak needs (≤ 1).
    @inline(__always) mutating func next(_ want: Float, mode: Int, release: FinisherRelease) -> Float {
        let m = window.push(want)
        let nb = box.count
        boxSum += Double(m) - Double(box[bw]); box[bw] = m
        bw += 1; if bw >= nb { bw = 0 }
        let need = min(1, Float(boxSum / Double(nb)))
        var c = release.slow
        if mode == 1 {
            // PUNCH: under 3 dB of limiting lets go five times faster.
            let depth = min(max(-FinisherSuite.db(gain) / 3, 0), 1)
            c = release.fast + (release.slow - release.fast) * depth
        }
        if need < gain {
            gain = need
        } else if mode == 2 {
            // SMOOTH: back quickly halfway (in dB) toward the held squeeze, then slowly with it.
            let aim = min(need, sustain.squareRoot())
            gain = gain < aim ? aim + release.fast * (gain - aim) : need + release.slow * (gain - need)
        } else {
            gain = need + c * (gain - need)
        }
        sustain = gain + release.sustain * (sustain - gain)
        coef = c
        return gain
    }
}

final class FinisherMaximizer {
    /// The interpolated points sit 5–6 samples back: each need counts for the sample 6 back.
    static let peakDelay = 6
    private(set) var lookahead = 64
    var latency: Int { lookahead + FinisherMaximizer.peakDelay }
    private var la = (KitDelay(capacity: 8), KitDelay(capacity: 8))
    /// The gain from both sides together (the louder one sets it), and (STEREO INDEPENDENCE)
    /// each side's own.
    private var linked = FinisherGainFollower(), left = FinisherGainFollower(), right = FinisherGainFollower()
    /// STEREO INDEPENDENCE: 0 = sustained sound, 1 = an attack (and the limiting it causes).
    private var attackHold: Float = 0
    private var transientIndependence = GainRamp(0), sustainIndependence = GainRamp(0)
    /// The interpolator's largest phase sum of |taps|.
    private let reach: Float = {
        let d = FinisherSuite.interpolator()
        var best: Float = 1
        for p in 0..<4 { var s: Float = 0; for k in 0..<12 { s += abs(d[p + 4 * k]) }; best = max(best, s) }
        return best * 1.0001
    }()
    /// The last 12 samples, each written twice (at `hw` and `hw + 12`) so the window always lies
    /// in one run, oldest to newest from `hw + 1`: read four at a time.
    private let histL = KitStore(repeating: Float(0), count: 24), histR = KitStore(repeating: Float(0), count: 24)
    private var hw = 0
    /// The interpolator's taps by phase, reversed to run oldest to newest with the window.
    private let taps: KitStore<Float> = {
        let d = FinisherSuite.interpolator()
        let s = KitStore(repeating: Float(0), count: 48)
        for p in 0..<4 { for m in 0..<12 { s[p * 12 + m] = d[p + 4 * (11 - m)] } }
        return s
    }()
    private var lastL: (Float, Float) = (0, 0), lastR: (Float, Float) = (0, 0)
    private var fastEnv: Float = 0, slowEnv: Float = 0
    private var driveRamp = GainRamp(), transientRamp = GainRamp()
    private var rate = 48_000.0
    private(set) var releaseNowMs: Float = 80
    /// The deepest limiting this block (dB, ≤ 0).
    private(set) var deepest: Float = 0

    deinit { linked.free(); left.free(); right.free(); taps.free(); histL.free(); histR.free() }

    func prepare(sampleRate: Double) {
        rate = sampleRate
        lookahead = max(16, Int((sampleRate * 0.0013).rounded()))
        la = (KitDelay(capacity: latency + 8), KitDelay(capacity: latency + 8))
        linked.resize(lookahead); left.resize(lookahead); right.resize(lookahead)
        reset()
    }

    func reset() {
        la.0.reset(); la.1.reset()
        linked.reset(); left.reset(); right.reset()
        for i in 0..<24 { histL[i] = 0; histR[i] = 0 }
        hw = 0; lastL = (0, 0); lastR = (0, 0)
        fastEnv = 0; slowEnv = 0; attackHold = 0
        driveRamp.snap(); transientRamp.snap(); transientIndependence.snap(); sustainIndependence.snap()
    }

    /// The top of the parabola through three equally spaced magnitudes when the middle one is the
    /// highest (else 0).
    @inline(__always) private static func top(_ y0: Float, _ y1: Float, _ y2: Float) -> Float {
        guard y1 >= y0, y1 >= y2 else { return 0 }
        let curve = y0 - 2 * y1 + y2
        guard curve < -1e-12 else { return y1 }
        let d = y0 - y2
        return y1 - d * d / (8 * curve)
    }

    /// Each side's highest point around the sample `peakDelay` back: on it only, or
    /// (`interSample`) between the samples too (4 points a sample, refined by a parabola through
    /// each top).
    @inline(__always) private func peak(_ l: Float, _ r: Float, interSample: Bool, floor: Float) -> SIMD2<Float> {
        histL[hw] = l; histR[hw] = r; histL[hw + 12] = l; histR[hw + 12] = r
        // The window, oldest first: hw + 1 … hw + 12 (the newest); the sample `peakDelay` back
        // sits at hw + 12 − 6.
        let wl = UnsafeRawPointer(histL.base + hw + 1), wr = UnsafeRawPointer(histR.base + hw + 1)
        var pl = abs(histL[hw + 6]), pr = abs(histR[hw + 6])
        @inline(__always) func four(_ w: UnsafeRawPointer, _ k: Int) -> SIMD4<Float> { w.loadUnaligned(fromByteOffset: 16 * k, as: SIMD4<Float>.self) }
        let l0 = four(wl, 0), l1 = four(wl, 1), l2 = four(wl, 2), r0 = four(wr, 0), r1 = four(wr, 1), r2 = four(wr, 2)
        var near: Float = 0
        if interSample {
            // Points between samples can't pass the samples around them × `reach`: when that
            // stays under `floor` the interpolation can't change what the limiter does.
            let m = FinisherSuite.larger(FinisherSuite.larger(FinisherSuite.magnitude(l0), FinisherSuite.magnitude(l1)),
                                         FinisherSuite.larger(FinisherSuite.magnitude(l2),
                                                              FinisherSuite.larger(FinisherSuite.magnitude(r0),
                                                                                   FinisherSuite.larger(FinisherSuite.magnitude(r1), FinisherSuite.magnitude(r2)))))
            near = m.max()
        }
        if interSample && near * reach > floor {
            var ql = lastL, qr = lastR
            let t = UnsafeRawPointer(taps.base)
            for p in 0..<4 {
                let t0 = four(t, 3 * p), t1 = four(t, 3 * p + 1), t2 = four(t, 3 * p + 2)
                let a = (t0 * l0 + t1 * l1 + t2 * l2).sum(), b = (t0 * r0 + t1 * r1 + t2 * r2).sum()
                let ma = abs(a), mb = abs(b)
                pl = max(pl, ma, FinisherMaximizer.top(ql.0, ql.1, ma))
                pr = max(pr, mb, FinisherMaximizer.top(qr.0, qr.1, mb))
                ql = (ql.1, ma); qr = (qr.1, mb)
            }
            lastL = ql; lastR = qr
        } else {
            lastL = (0, 0); lastR = (0, 0)
        }
        hw = hw + 1 == 12 ? 0 : hw + 1
        return SIMD2(pl, pr)
    }

    /// A knee from `k` to `c`: straight below `k`, bending smoothly to never reach `c`.
    @inline(__always) private static func soft(_ x: Float, knee k: Float, ceiling c: Float) -> Float {
        let a = abs(x)
        guard a > k else { return x }
        let room = max(c - k, 1e-6)
        let y = k + room * Shaper.tanhFast((a - k) / room)
        return x < 0 ? -y : y
    }

    /// In place. `on` off: the sound passes, delayed the same. STEREO INDEPENDENCE
    /// (`independence`, 0…1 for attacks and for sustained sound): each side limited by its own
    /// peaks instead of the louder side's, that much of the way.
    func process(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int, on: Bool, drive: Float,
                 ceilingDB: Float, mode: Int, characterMs: Double, transient: Float, interSample: Bool,
                 independence: (transient: Float, sustain: Float) = (0, 0)) {
        let delay = latency + 1
        guard on else {
            for i in 0..<n {
                _ = peak(l[i], r[i], interSample: false, floor: 0)
                la.0.push(l[i]); la.1.push(r[i])
                l[i] = la.0.readInt(delay); r[i] = la.1.readInt(delay)
            }
            linked.reset(); deepest = 0
            return
        }
        let ceiling = KitMath.dbGain(ceilingDB)
        self.driveRamp.set(drive); self.driveRamp.begin(frames: n)
        self.transientRamp.set(transient); self.transientRamp.begin(frames: n)
        let independent = independence.transient > 0 || independence.sustain > 0
            || self.transientIndependence.value > 0 || self.sustainIndependence.value > 0
        if independent && self.transientIndependence.value <= 0 && self.sustainIndependence.value <= 0 {
            // Starting: each side's own gain begins where the shared one is.
            left.copy(from: linked); right.copy(from: linked)
        }
        self.transientIndependence.set(independence.transient); self.transientIndependence.begin(frames: n)
        self.sustainIndependence.set(independence.sustain); self.sustainIndependence.begin(frames: n)
        let relSlow = Float(exp(-1 / (characterMs * 0.001 * rate)))
        let release = FinisherRelease(slow: relSlow, fast: Float(exp(-1 / (characterMs * 0.2 * 0.001 * rate))),
                                      sustain: Float(exp(-1 / (0.4 * rate))))
        let fastA = Float(exp(-1 / (0.0005 * rate))), fastR = Float(exp(-1 / (0.015 * rate)))
        let slowA = Float(exp(-1 / (0.01 * rate))), slowR = Float(exp(-1 / (0.15 * rate)))
        // An attack's mark comes at once and lasts as long as the limiting it causes lets go.
        let holdDown = Float(1 - exp(-1 / (characterMs * 0.0015 * rate)))
        // The per-sample state in locals (no exclusive-access check per write), written back on the way out.
        var linked = self.linked, left = self.left, right = self.right
        var fastEnv = self.fastEnv, slowEnv = self.slowEnv, attackHold = self.attackHold
        var driveRamp = self.driveRamp, transientRamp = self.transientRamp
        var transientIndependence = self.transientIndependence, sustainIndependence = self.sustainIndependence
        let (la0, la1) = la
        defer {
            self.linked = linked; self.left = left; self.right = right
            self.fastEnv = fastEnv; self.slowEnv = slowEnv; self.attackHold = attackHold
            self.driveRamp = driveRamp; self.transientRamp = transientRamp
            self.transientIndependence = transientIndependence; self.sustainIndependence = sustainIndependence
        }
        var worst: Float = 1
        for i in 0..<n {
            let g = driveRamp.next(), tr = transientRamp.next()
            var x0 = l[i] * g, x1 = r[i] * g
            if mode == 3 {
                // LOUD: the tallest peaks bend into a soft clip from CEILING to 6 dB over it.
                x0 = FinisherMaximizer.soft(x0, knee: ceiling, ceiling: ceiling * 2)
                x1 = FinisherMaximizer.soft(x1, knee: ceiling, ceiling: ceiling * 2)
            }
            var pk = peak(x0, x1, interSample: interSample, floor: ceiling)
            if tr > 0 || independent {
                // An attack: the 0.5 ms level over the 10 ms level.
                let a = max(abs(x0), abs(x1))
                fastEnv = a > fastEnv ? a + fastA * (fastEnv - a) : a + fastR * (fastEnv - a)
                slowEnv = a > slowEnv ? a + slowA * (slowEnv - a) : a + slowR * (slowEnv - a)
                let attack = min(max(fastEnv / max(slowEnv, 1e-9) - 1, 0), 1)
                // TRANSIENT: up to 6 dB of an attack is hidden from the limiter and reaches the
                // soft clip at the end instead.
                if tr > 0 { pk /= 1 + tr * attack }
                if independent { attackHold = attack > attackHold ? attack : attackHold + holdDown * (attack - attackHold) }
            }
            let top = max(pk.x, pk.y)
            var g0 = linked.next(top > ceiling ? ceiling / top : 1, mode: mode, release: release), g1 = g0
            if independent {
                // Each side's own gain is never deeper than the shared one, and either one keeps
                // that side under CEILING, so any mix of the two does too.
                let own0 = left.next(pk.x > ceiling ? ceiling / pk.x : 1, mode: mode, release: release)
                let own1 = right.next(pk.y > ceiling ? ceiling / pk.y : 1, mode: mode, release: release)
                let ti = transientIndependence.next(), si = sustainIndependence.next()
                let amount = si + (ti - si) * attackHold
                g0 += amount * (own0 - g0); g1 += amount * (own1 - g1)
            }
            la0.push(x0); la1.push(x1)
            var o0 = la0.readInt(delay) * g0, o1 = la1.readInt(delay) * g1
            if tr > 0 {
                let knee = ceiling * (1 - 0.3 * tr)
                o0 = FinisherMaximizer.soft(o0, knee: knee, ceiling: ceiling)
                o1 = FinisherMaximizer.soft(o1, knee: knee, ceiling: ceiling)
            }
            l[i] = max(-ceiling, min(ceiling, o0)); r[i] = max(-ceiling, min(ceiling, o1))
            worst = min(worst, g0, g1)
        }
        deepest = FinisherSuite.db(worst)
        releaseNowMs = Float(-1000 / (log(Double(max(linked.coef, 1e-9))) * rate))
        if !releaseNowMs.isFinite { releaseNowMs = Float(characterMs) }
    }
}
