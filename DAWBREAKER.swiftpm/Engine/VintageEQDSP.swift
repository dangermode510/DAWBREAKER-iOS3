// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The Vintage EQ family: three hardware equalisers, circuit behaviour by circuit behaviour
//
// VINTAGE TUBE EQ (a passive program equaliser and its passive midrange partner, each with a
// tube make-up amplifier, an output transformer and a VU meter), VINTAGE GRAPHIC EQ (a ten-band
// op-amp graphic with proportional Q, an output transformer and two VU meters) and VINTAGE
// CONSOLE EQ (a class-A console channel: stepped line / mic gain, pad, a 12 kHz shelf, a stepped
// mid peak, a stepped low shelf, a stepped 18 dB/oct high-pass, polarity, fader and output).
//
// Every band is the analog prototype of its circuit (a 1st- or 2nd-order section in s), made
// digital by matching its poles and its magnitude at DC, at its own frequency and at Nyquist
// (`PrismSection.matched`, Engine/PrismEQDSP.swift), so a 16 kHz bell keeps its shape at 44.1 kHz.
// Sections are redesigned only when a value changes (the host glides a moving knob in 16-frame
// slices); the SVF form never clicks while coefficients move. The analog stages are calibrated to
// the hardware's published levels: −18 dBFS sine = +4 dBu = 0 VU. Foundation only:
// tools/vintageeq/check.sh compiles this file on Linux and measures every curve.

/// Analog prototypes as zero-delay SVF sections.
enum VintageAnalog {
    /// (b2 s² + b1 s + b0) / (a2 s² + a1 s + a0), s in rad/s, as a matched digital section.
    static func second(b2: Double, b1: Double, b0: Double, a2: Double, a1: Double, a0: Double, sampleRate fs: Double) -> PrismSection {
        let wp = (a0 / a2).squareRoot()
        let k = a1 / (a2 * wp)
        let n2 = b2 * wp * wp / a0, n1 = b1 * wp / a0, n0 = b0 / a0
        let fp = min(wp / (2 * Double.pi), fs * 0.49)
        let g = tan(Double.pi * fp / fs)
        return PrismSection.second(g: g, k: k, m0: n2, m1: n1 - n2 * k, m2: n0 - n2).matched(cutoffHz: fp, sampleRate: fs)
    }

    /// (b1 s + b0) / (a1 s + a0) as a one-pole section whose magnitude equals the analog one at
    /// DC, at Nyquist and at `matchHz` (its corner, or a third of the rate when the corner is
    /// higher): exact where it is heard even when the pole lies above Nyquist (a 12 kHz boost).
    static func first(b1: Double, b0: Double, a1: Double, a0: Double, sampleRate fs: Double, matchHz: Double? = nil) -> PrismSection {
        func mag2(_ w: Double) -> Double { (b0 * b0 + b1 * b1 * w * w) / (a0 * a0 + a1 * a1 * w * w) }
        let corner = a0 / a1 / (2 * Double.pi)
        let fm = min(matchHz ?? corner, fs / 3)
        let wm = 2 * Double.pi * fm / fs
        let M0 = mag2(0), Mn = mag2(Double.pi * fs), Mm = mag2(2 * Double.pi * fm), c = cos(wm)
        // Mm(1 + p² + 2pc) = [M0(1+p)²(1+c) + Mn(1−p)²(1−c)] / 2, a quadratic in the pole p.
        let qa = Mm - 0.5 * (M0 * (1 + c) + Mn * (1 - c))
        let qb = 2 * Mm * c - (M0 * (1 + c) - Mn * (1 - c))
        let qc = Mm - 0.5 * (M0 * (1 + c) + Mn * (1 - c))
        var p = Double.nan
        if abs(qa) < 1e-14 { p = abs(qb) > 1e-14 ? -qc / qb : .nan } else {
            let disc = qb * qb - 4 * qa * qc
            if disc >= 0 {
                let r1 = (-qb + disc.squareRoot()) / (2 * qa), r2 = (-qb - disc.squareRoot()) / (2 * qa)
                p = abs(r1) < 1 ? r1 : r2
            }
        }
        guard p.isFinite, abs(p) < 1 else {
            let wp = a0 / a1
            let fp = min(wp / (2 * Double.pi), fs * 0.49)
            return PrismSection.first(g: tan(Double.pi * fp / fs), m0: b1 * wp / a0, m2: b0 / a0 - b1 * wp / a0)
        }
        let s0 = M0.squareRoot() * (1 + p), s1 = Mn.squareRoot() * (1 - p)
        return PrismSection.fromFirstOrder(b0: 0.5 * (s0 + s1), b1: 0.5 * (s0 - s1), a1: p)
    }

    @inline(__always) static func w(_ hz: Double) -> Double { 2 * Double.pi * hz }

    /// A bell whose poles stay put and whose zeros move (a resonant LC branch in a passive
    /// network, or in an amplifier's feedback when boosting): (s² + k·A·s + 1) / (s² + k·s + 1).
    /// Broad at small amounts, the poles' Q at full.
    static func poleBell(_ hz: Double, q: Double, gain a: Double, sampleRate fs: Double) -> PrismSection {
        let w0 = w(hz), k = 1 / q
        return second(b2: 1, b1: k * a * w0, b0: w0 * w0, a2: 1, a1: k * w0, a0: w0 * w0, sampleRate: fs)
    }

    /// A reciprocal bell (the inductor-in-feedback graphic and console bands): boost moves the
    /// zeros, cut moves the poles, so a cut is the exact mirror of the same boost.
    static func reciprocalBell(_ hz: Double, q: Double, gainDB: Double, sampleRate fs: Double) -> PrismSection {
        let a = pow(10, abs(gainDB) / 20), w0 = w(hz), k = 1 / q
        if gainDB >= 0 {
            return second(b2: 1, b1: k * a * w0, b0: w0 * w0, a2: 1, a1: k * w0, a0: w0 * w0, sampleRate: fs)
        }
        return second(b2: 1, b1: k * w0, b0: w0 * w0, a2: 1, a1: k * a * w0, a0: w0 * w0, sampleRate: fs)
    }

    /// Second-order low shelf (midpoint `hz`, total `gainDB`, resonance `q`): q above 0.707
    /// overshoots below the midpoint and dips above it, the way an inductor shelf does.
    static func lowShelf(_ hz: Double, gainDB: Double, q: Double, sampleRate fs: Double) -> PrismSection {
        let A = pow(10, gainDB / 40), sA = A.squareRoot(), w0 = w(hz)
        return second(b2: A, b1: A * sA / q * w0, b0: A * A * w0 * w0, a2: A, a1: sA / q * w0, a0: w0 * w0, sampleRate: fs)
    }

    /// First-order low shelf: DC gain `gainDB`, unity at the top, midpoint `hz`.
    static func lowShelf1(_ hz: Double, gainDB: Double, sampleRate fs: Double) -> PrismSection {
        let g = pow(10, gainDB / 20), wp = w(hz) / g.squareRoot()
        return first(b1: 1, b0: g * wp, a1: 1, a0: wp, sampleRate: fs)
    }

    /// First-order high shelf: unity at DC, `gainDB` at the top, midpoint `hz`.
    static func highShelf1(_ hz: Double, gainDB: Double, sampleRate fs: Double) -> PrismSection {
        let g = pow(10, gainDB / 20), wp = w(hz) * g.squareRoot()
        return first(b1: g, b0: wp, a1: 1, a0: wp, sampleRate: fs)
    }

    static func highPass2(_ hz: Double, q: Double, sampleRate fs: Double) -> PrismSection {
        let w0 = w(hz)
        return second(b2: 1, b1: 0, b0: 0, a2: 1, a1: w0 / q, a0: w0 * w0, sampleRate: fs)
    }

    static func highPass1(_ hz: Double, sampleRate fs: Double) -> PrismSection {
        first(b1: 1, b0: 0, a1: 1, a0: w(hz), sampleRate: fs)
    }

    static func lowPass1(_ hz: Double, sampleRate fs: Double) -> PrismSection {
        let w0 = w(hz)
        return first(b1: 0, b0: w0, a1: 1, a0: w0, sampleRate: fs)
    }
}

/// A fixed set of sections run on both channels (the audio thread's only filter loop).
final class VintageChain {
    let sections: KitStore<PrismSection>
    private let lanesL: KitStore<PrismSection.Lane>, lanesR: KitStore<PrismSection.Lane>
    let count: Int
    init(_ count: Int) {
        self.count = count
        sections = KitStore(repeating: .identity, count: count)
        lanesL = KitStore(repeating: PrismSection.Lane(), count: count)
        lanesR = KitStore(repeating: PrismSection.Lane(), count: count)
    }
    deinit { sections.free(); lanesL.free(); lanesR.free() }
    func reset() { for i in 0..<count { lanesL[i] = PrismSection.Lane(); lanesR[i] = PrismSection.Lane() } }
    /// Section `i` off: a wire (its memory kept, so turning it back on is smooth).
    func clear(_ i: Int) { sections[i] = .identity }
    func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        for i in 0..<count {
            let s = sections[i]
            if !s.firstOrder && s.m0 == 1 && s.m1 == 0 && s.m2 == 0 { continue }
            s.run2(l, r, n, lanesL.base + i, lanesR.base + i)
        }
    }
    /// The chain's analog-matched magnitude in dB at `hz` (tests and the face's readouts).
    func magnitudeDB(_ hz: Double, sampleRate fs: Double) -> Double {
        var db = 0.0
        let t = tan(Double.pi * min(hz, fs * 0.4999) / fs)
        for i in 0..<count { db += sections[i].magnitudeDB(tanW: t) }
        return db
    }
}

/// The analog colour shared by the three units. All levels in volts relative to 0 VU
/// (+4 dBu): a −18 dBFS sine is 1.0 here.
enum VintageLevel {
    /// dBFS of 0 VU (+4 dBu).
    static let zeroVU: Float = -18
    static let toVU: Float = 7.943_282   // 10^(18/20)
    static let fromVU: Float = 0.125_893 // 10^(-18/20)
}

/// A transformer: the core's flux (the signal's low-passed integral) saturates, so the
/// distortion is mostly at low frequencies and rises fast near the core's limit; a gentle
/// high-frequency fall and a low corner a few hertz up.
struct VintageTransformer {
    private var flux: Float = 0
    private var fluxK: Float = 0.003
    private var hfState: Float = 0
    private var hfK: Float = 1
    private var dc: Float = 0, dcR: Float = 0.9995
    /// How hard the core is pushed at 0 VU (bigger = saturates sooner).
    var drive: Float = 0.08
    /// Mix of the flux error fed back into the signal.
    var amount: Float = 1

    mutating func prepare(sampleRate fs: Double, fluxHz: Double, topHz: Double, lowHz: Double) {
        fluxK = Float(1 - exp(-2 * Double.pi * fluxHz / fs))
        hfK = topHz >= fs * 0.45 ? 1 : Float(1 - exp(-2 * Double.pi * topHz / fs))
        dcR = Float(exp(-2 * Double.pi * lowHz / fs))
        reset()
    }
    mutating func reset() { flux = 0; hfState = 0; dc = 0 }

    /// One sample in VU volts.
    @inline(__always) mutating func tick(_ x: Float) -> Float {
        flux += (x - flux) * fluxK
        let f = flux * drive
        // tanh-like soft limit of the flux: f − f³/3 + …, bounded.
        let sat = f / (1 + abs(f) * (0.5 + 0.5 * abs(f)))
        var y = x + amount * (sat - f) / max(drive, 1e-6) * 0.9
        hfState += (y - hfState) * hfK
        y = hfState
        // Coupling: a one-pole DC block (the winding's low corner).
        let o = y - dc
        dc = y - o * dcR
        return o
    }
}

/// An amplifier stage's curve: asymmetric (even harmonics) with a soft ceiling at `ceiling` VU
/// volts. `even` and `odd` are the 2nd / 3rd-order coefficients at small levels.
struct VintageStage {
    var even: Float = 0.002
    var odd: Float = 0.001
    var ceiling: Float = 12
    private var dc: Float = 0
    private var dcK: Float = 0.0005

    mutating func prepare(sampleRate fs: Double) { dcK = Float(1 - exp(-2 * Double.pi * 1 / fs)); dc = 0 }
    mutating func reset() { dc = 0 }

    @inline(__always) mutating func tick(_ x: Float) -> Float {
        var y = x + even * x * x - odd * x * x * x
        // Soft ceiling (rail): smooth knee above about two thirds of the ceiling.
        let c = ceiling
        let a = abs(y)
        if a > c * 0.66 {
            let over = (a - c * 0.66) / (c * 0.34)
            let squash = c * 0.66 + c * 0.34 * over / (1 + over)
            y = y < 0 ? -squash : squash
        }
        // The even term's offset, removed the way a coupling capacitor does.
        dc += (y - dc) * dcK
        return y - dc
    }
}

/// A VU meter's needle: full-wave average-responding rectifier driving a damped second-order
/// movement (99 % of a step in 300 ms, about 1.5 % overshoot), reading 1.0 at 0 VU. The needle
/// stops against its pins at −0.02 and 1.6 (above +4 VU).
struct VintageVUNeedle {
    private var x: Float = 0, v: Float = 0
    private var w2dt: Float = 0, zw2dt: Float = 0, dt: Float = 0
    /// Average to RMS of a sine (π / 2√2), per VU volt.
    private let sine: Float = 1.110_72

    mutating func prepare(sampleRate fs: Double) {
        let omega = 2 * Double.pi * 2.1, zeta = 0.80
        dt = Float(1 / fs)
        w2dt = Float(omega * omega / fs)
        zw2dt = Float(2 * zeta * omega / fs)
        x = 0; v = 0
    }
    mutating func reset() { x = 0; v = 0 }

    /// One sample of the signal in VU volts.
    @inline(__always) mutating func tick(_ s: Float) -> Float {
        let u = abs(s) * sine
        v += (u - x) * w2dt - v * zw2dt
        x += v * dt
        if x < -0.02 { x = -0.02; v = 0 }
        if x > 1.6 { x = 1.6; v = 0 }
        return x
    }
    var position: Float { x }
}

/// Two 64-sample work buffers (the dry copy an IN switch blends against).
final class VintageScratch {
    static let size = 64
    let left = UnsafeMutablePointer<Float>.allocate(capacity: VintageScratch.size)
    let right = UnsafeMutablePointer<Float>.allocate(capacity: VintageScratch.size)
    init() { left.initialize(repeating: 0, count: Self.size); right.initialize(repeating: 0, count: Self.size) }
    deinit { left.deallocate(); right.deallocate() }
}

/// Mains hum and hiss of a tube unit (MAINS on the program equaliser).
struct VintageHum {
    private var c: Float = 1, s: Float = 0
    private var rc: Float = 1, rs: Float = 0
    private var seed: UInt32 = 0x1234_5678
    mutating func prepare(hz: Double, sampleRate fs: Double) {
        let w = 2 * Double.pi * hz / fs
        rc = Float(cos(w)); rs = Float(sin(w)); c = 1; s = 0
    }
    /// One sample: the fundamental, its second and third harmonics, and a little hiss (VU volts).
    @inline(__always) mutating func tick() -> Float {
        let nc = c * rc - s * rs, ns = c * rs + s * rc
        // Renormalise slowly so the rotation never drifts.
        let m = 1.5 - 0.5 * (nc * nc + ns * ns)
        c = nc * m; s = ns * m
        let h2 = 2 * c * c - 1, h3 = c * (4 * c * c - 3)
        seed = seed &* 1_664_525 &+ 1_013_904_223
        let noise = Float(Int32(bitPattern: seed)) / 2_147_483_648
        // −84 dB under 0 VU of hum (mostly the second harmonic: full-wave heater ripple), −90 dB of hiss.
        return 0.000_012 * c + 0.000_045 * h2 + 0.000_010 * h3 + 0.000_032 * noise
    }
}

// MARK: - VINTAGE TUBE EQ: passive program equaliser + passive midrange equaliser

enum VintageTubeEQ {
    static let lowFrequencies: [Double] = [20, 30, 60, 100]
    static let highFrequencies: [Double] = [3000, 4000, 5000, 8000, 10000, 12000, 16000]
    static let attenFrequencies: [Double] = [5000, 10000, 20000]
    static let peakLowFrequencies: [Double] = [200, 300, 500, 700, 1000]
    static let dipFrequencies: [Double] = [200, 300, 500, 700, 1000, 1500, 2000, 3000, 4000, 5000, 7000]
    static let peakHighFrequencies: [Double] = [1500, 2000, 3000, 4000, 5000]

    /// Published maxima of the program section (dB at 10 on the knob).
    static let lowBoostMax = 13.5, lowAttenMax = 17.5, highBoostMax = 18.0, highAttenMax = 16.0
    /// The midrange section's peaks and dip: 10 dB at 10.
    static let midMax = 10.0
    /// The low boost is a resonant shelf whose midpoint sits 4.25× above the printed frequency;
    /// the attenuator a first-order shelf at 4.5×. Boosting and cutting the same setting gives the
    /// published result: a lift a little above it and a dip about 6.7× above it (30 Hz: ≈ 80 Hz
    /// up, ≈ 200 Hz down), because the cut's slope is gentler than the boost's.
    static let boostMidpoint = 4.25, boostQ = 1.1, boostShelfDB = 12.31, attenMidpoint = 4.5

    static func names(_ hz: [Double]) -> [String] {
        hz.map { $0 >= 1000 ? ($0.truncatingRemainder(dividingBy: 1000) == 0 ? String(Int($0 / 1000)) + "k" : String(format: "%.1fk", $0 / 1000)) : String(Int($0)) }
    }

    static let params: [KitParam] = [
        .toggle("vtube.in", "PROGRAM IN", on: true),
        .steps("vtube.lowfreq", "LOW FREQ", names(lowFrequencies).map { $0 + " Hz" }, 2),
        .knob("vtube.lowboost", "LOW BOOST", 0, 10, 0),
        .knob("vtube.lowatten", "LOW ATTEN", 0, 10, 0),
        .steps("vtube.highfreq", "HIGH FREQ", names(highFrequencies).map { $0 + "Hz" }, 4),
        .knob("vtube.highboost", "HIGH BOOST", 0, 10, 0),
        .knob("vtube.bandwidth", "BANDWIDTH", 0, 10, 5),
        .knob("vtube.highatten", "HIGH ATTEN", 0, 10, 0),
        .steps("vtube.attensel", "ATTEN SEL", names(attenFrequencies).map { $0 + "Hz" }, 1),
        .steps("vtube.mains", "MAINS", ["OFF", "60 Hz", "50 Hz"], 0),
        .knob("vtube.gain", "PROGRAM GAIN", -18, 18, 0, .decibels),
        .toggle("vtube.midin", "MIDRANGE IN", on: true),
        .steps("vtube.peaklowfreq", "LOW PEAK FREQ", names(peakLowFrequencies).map { $0 + "Hz" }, 1),
        .knob("vtube.peaklow", "LOW PEAK", 0, 10, 0),
        .steps("vtube.dipfreq", "DIP FREQ", names(dipFrequencies).map { $0 + "Hz" }, 4),
        .knob("vtube.dip", "DIP", 0, 10, 0),
        .steps("vtube.peakhighfreq", "HIGH PEAK FREQ", names(peakHighFrequencies).map { $0 + "Hz" }, 2),
        .knob("vtube.peakhigh", "HIGH PEAK", 0, 10, 0),
        .knob("vtube.midgain", "MIDRANGE GAIN", -18, 18, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    enum P {
        static let progIn = 0, lowFreq = 1, lowBoost = 2, lowAtten = 3, highFreq = 4, highBoost = 5, bandwidth = 6,
                   highAtten = 7, attenSel = 8, mains = 9, gain = 10, midIn = 11, peakLowFreq = 12, peakLow = 13,
                   dipFreq = 14, dip = 15, peakHighFreq = 16, peakHigh = 17, midGain = 18
    }
    /// Meter slots: the program and midrange needles (VU volts, 1 = 0 VU), each section's lamp.
    enum Meter { static let programNeedle = 0, midNeedle = 1 }

    /// The high boost's Q from BANDWIDTH (0 sharp … 10 broad): 2.6 down to 0.36, even in log.
    static func highQ(_ bandwidth: Double) -> Double { 2.6 * pow(0.36 / 2.6, min(max(bandwidth, 0), 10) / 10) }

    /// Program sections (4): low boost, low atten, high boost, high atten.
    static func designProgram(_ v: KitValues, into c: VintageChain, sampleRate fs: Double) {
        let lf = lowFrequencies[min(max(v.int(P.lowFreq), 0), 3)]
        let boost = min(max(v[P.lowBoost], 0), 10) / 10, atten = min(max(v[P.lowAtten], 0), 10) / 10
        if boost > 0 {
            c.sections[0] = VintageAnalog.lowShelf(lf * boostMidpoint, gainDB: boostShelfDB * boost, q: boostQ, sampleRate: fs)
        } else { c.clear(0) }
        if atten > 0 {
            c.sections[1] = VintageAnalog.lowShelf1(lf * attenMidpoint, gainDB: -lowAttenMax * atten, sampleRate: fs)
        } else { c.clear(1) }
        let hf = highFrequencies[min(max(v.int(P.highFreq), 0), 6)]
        let hb = min(max(v[P.highBoost], 0), 10) / 10
        if hb > 0 {
            c.sections[2] = VintageAnalog.poleBell(hf, q: highQ(v[P.bandwidth]), gain: pow(10, highBoostMax * hb / 20), sampleRate: fs)
        } else { c.clear(2) }
        let ha = min(max(v[P.highAtten], 0), 10) / 10
        if ha > 0 {
            let af = attenFrequencies[min(max(v.int(P.attenSel), 0), 2)]
            c.sections[3] = VintageAnalog.highShelf1(af, gainDB: -highAttenMax * ha, sampleRate: fs)
        } else { c.clear(3) }
    }

    /// Midrange sections (3): low peak, dip, high peak. Passive LC bells (poles fixed).
    static func designMid(_ v: KitValues, into c: VintageChain, sampleRate fs: Double) {
        let lp = min(max(v[P.peakLow], 0), 10) / 10
        if lp > 0 {
            let f = peakLowFrequencies[min(max(v.int(P.peakLowFreq), 0), 4)]
            c.sections[0] = VintageAnalog.poleBell(f, q: 0.9, gain: pow(10, midMax * lp / 20), sampleRate: fs)
        } else { c.clear(0) }
        let d = min(max(v[P.dip], 0), 10) / 10
        if d > 0 {
            let f = dipFrequencies[min(max(v.int(P.dipFreq), 0), 10)]
            c.sections[1] = VintageAnalog.poleBell(f, q: 0.8, gain: pow(10, -midMax * d / 20), sampleRate: fs)
        } else { c.clear(1) }
        let hp = min(max(v[P.peakHigh], 0), 10) / 10
        if hp > 0 {
            let f = peakHighFrequencies[min(max(v.int(P.peakHighFreq), 0), 4)]
            c.sections[2] = VintageAnalog.poleBell(f, q: 1.0, gain: pow(10, midMax * hp / 20), sampleRate: fs)
        } else { c.clear(2) }
    }
}

/// One tube unit's amplifier: push-pull make-up stage then the output transformer, per channel.
struct VintageTubeAmp {
    var stageL = VintageStage(), stageR = VintageStage()
    var xfL = VintageTransformer(), xfR = VintageTransformer()
    mutating func prepare(sampleRate fs: Double) {
        // Push-pull: the even harmonics mostly cancel; a little second remains from imbalance.
        // ≈0.1 % at 0 VU, ≈1 % at +14 VU, rail near +26 dBu (+4 dBFS).
        var st = VintageStage(); st.even = 0.0009; st.odd = 0.0004; st.ceiling = 17.8; st.prepare(sampleRate: fs)
        var xf = VintageTransformer(); xf.drive = 0.16; xf.prepare(sampleRate: fs, fluxHz: 20, topHz: 50000, lowHz: 5)
        stageL = st; stageR = st; xfL = xf; xfR = xf
    }
    mutating func reset() { stageL.reset(); stageR.reset(); xfL.reset(); xfR.reset() }
}

final class VintageTubeEQDSP: KitEffectDSP {
    private let program = VintageChain(4), mid = VintageChain(3)
    private let saved = KitStore(repeating: Double.nan, count: VintageTubeEQ.params.count)
    private var rate: Double = 48000
    private var progAmp = VintageTubeAmp(), midAmp = VintageTubeAmp()
    private var progGain = GainRamp(), midGain = GainRamp(), progMix = GainRamp(), midMix = GainRamp()
    private var progNeedle = VintageVUNeedle(), midNeedle = VintageVUNeedle()
    private var hum = VintageHum()
    private var humOn = false, humHz: Double = 0
    private let scratch = VintageScratch()
    var latencySamples: Int { 0 }
    deinit { saved.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate)
        for i in saved.indices { saved[i] = .nan }
        progAmp.prepare(sampleRate: rate); midAmp.prepare(sampleRate: rate)
        progNeedle.prepare(sampleRate: rate); midNeedle.prepare(sampleRate: rate)
        humHz = 0
        reset()
    }
    func reset() {
        program.reset(); mid.reset(); progAmp.reset(); midAmp.reset()
        progNeedle.reset(); midNeedle.reset()
        progGain.snap(); midGain.snap(); progMix.snap(); midMix.snap()
    }

    private func changed(_ v: KitValues, _ range: ClosedRange<Int>) -> Bool {
        var any = false
        for i in range where saved[i] != v[i] { saved[i] = v[i]; any = true }
        return any
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        typealias P = VintageTubeEQ.P
        if changed(v, P.lowFreq...P.attenSel) { VintageTubeEQ.designProgram(v, into: program, sampleRate: rate) }
        if changed(v, P.peakLowFreq...P.peakHigh) { VintageTubeEQ.designMid(v, into: mid, sampleRate: rate) }
        let mains = v.int(P.mains)
        humOn = mains > 0
        let hz: Double = mains == 2 ? 50 : 60
        if humOn && hz != humHz { humHz = hz; hum.prepare(hz: hz, sampleRate: rate) }

        let n = block.frames, l = block.left, r = block.right
        // IN switches: the passive network in or out; the amplifiers stay in the path, as on the
        // hardware (the make-up stage is always there). A switch crossfades over the block.
        progMix.set(v.on(P.progIn) ? 1 : 0); progMix.begin(frames: n)
        midMix.set(v.on(P.midIn) ? 1 : 0); midMix.begin(frames: n)
        progGain.set(KitMath.dbGain(v.f(P.gain))); progGain.begin(frames: n)
        midGain.set(KitMath.dbGain(v.f(P.midGain))); midGain.begin(frames: n)

        var start = 0
        while start < n {
            let m = min(VintageScratch.size, n - start)
            let pl = l + start, pr = r + start
            let dl = scratch.left, dr = scratch.right
            // Program: the passive network (wet) blended with the unequalised signal by IN.
            for i in 0..<m { dl[i] = pl[i]; dr[i] = pr[i] }
            program.run(pl, pr, m)
            for i in 0..<m {
                let w = progMix.next()
                var a = (dl[i] + (pl[i] - dl[i]) * w) * VintageLevel.toVU
                var b = (dr[i] + (pr[i] - dr[i]) * w) * VintageLevel.toVU
                if humOn { let h = hum.tick(); a += h; b += h }
                a = progAmp.xfL.tick(progAmp.stageL.tick(a))
                b = progAmp.xfR.tick(progAmp.stageR.tick(b))
                let g = progGain.next()
                a *= g; b *= g
                _ = progNeedle.tick(0.5 * (a + b))
                pl[i] = a * VintageLevel.fromVU; pr[i] = b * VintageLevel.fromVU
            }
            // Midrange, after the program unit (the usual pairing).
            for i in 0..<m { dl[i] = pl[i]; dr[i] = pr[i] }
            mid.run(pl, pr, m)
            for i in 0..<m {
                let w = midMix.next()
                var a = (dl[i] + (pl[i] - dl[i]) * w) * VintageLevel.toVU
                var b = (dr[i] + (pr[i] - dr[i]) * w) * VintageLevel.toVU
                a = midAmp.xfL.tick(midAmp.stageL.tick(a))
                b = midAmp.xfR.tick(midAmp.stageR.tick(b))
                let g = midGain.next()
                a *= g; b *= g
                _ = midNeedle.tick(0.5 * (a + b))
                pl[i] = a * VintageLevel.fromVU; pr[i] = b * VintageLevel.fromVU
            }
            start += m
        }
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[VintageTubeEQ.Meter.programNeedle] = progNeedle.position
        out[VintageTubeEQ.Meter.midNeedle] = midNeedle.position
    }

    /// Tests: the program and midrange curves (dB) at `hz` as designed now.
    func curveDB(_ hz: Double) -> (program: Double, mid: Double) {
        (program.magnitudeDB(hz, sampleRate: rate), mid.magnitudeDB(hz, sampleRate: rate))
    }
}

// MARK: - VINTAGE GRAPHIC EQ: ten octave bands, proportional Q, discrete op-amp, output transformer

enum VintageGraphicEQ {
    static let centers: [Double] = [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let bandNames = ["31", "63", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    /// ±12 dB a band; 12 dB/oct skirts at full boost or cut.
    static let range = 12.0
    /// Proportional Q: the bands' resonance rises with the amount, 0.6 near the centre detent to
    /// 2.0 at ±12 dB (half-gain width ≈ 1.7 octaves at 3 dB, ≈ 1.4 at 12 dB).
    static let qCentre = 0.6, qFull = 2.0
    static func q(_ gainDB: Double) -> Double { qCentre + (qFull - qCentre) * min(abs(gainDB), range) / range }

    static let bands: [KitParam] = (0..<10).map { (i: Int) -> KitParam in
        let label: String = bandNames[i] + (i < 5 ? " Hz" : "Hz")
        return KitParam.knob("vgraphic.band" + String(i), label, -range, range, 0, .decibels)
    }
    static let params: [KitParam] = bands + [
        .toggle("vgraphic.in", "EQ IN", on: true),
        .toggle("vgraphic.polarity", "POLARITY"),
        .toggle("vgraphic.analog", "ANALOG", on: true),
        .knob("vgraphic.output", "OUTPUT", -18, 18, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    enum P { static let eqIn = 10, polarity = 11, analog = 12, output = 13 }
    enum Meter { static let left = 0, right = 1, overload = 2 }

    /// Slider travel (−1 … 1) to dB: the middle of the travel is spread out, so ±4 dB takes
    /// about half of each side (the hardware's extra resolution around the centre detent).
    static func dB(travel t: Double) -> Double { let a = min(abs(t), 1); return (t < 0 ? -1 : 1) * range * a * (0.35 + 0.65 * a) }
    static func travel(dB d: Double) -> Double {
        let x = min(abs(d) / range, 1)
        // Inverse of a·(0.35 + 0.65a) = x.
        let a = (-0.35 + (0.35 * 0.35 + 4 * 0.65 * x).squareRoot()) / (2 * 0.65)
        return d < 0 ? -a : a
    }

    static func design(_ v: KitValues, into c: VintageChain, sampleRate fs: Double) {
        for i in 0..<10 {
            let g = min(max(v[i], -range), range)
            if abs(g) < 0.01 { c.clear(i); continue }
            c.sections[i] = VintageAnalog.reciprocalBell(centers[i], q: q(g), gainDB: g, sampleRate: fs)
        }
    }
}

final class VintageGraphicEQDSP: KitEffectDSP {
    private let chain = VintageChain(10)
    private let saved = KitStore(repeating: Double.nan, count: 10)
    private let scratch = VintageScratch()
    private var rate: Double = 48000
    private var mix = GainRamp(), out = GainRamp(), colour = GainRamp(), flip = GainRamp()
    private var opL = VintageStage(), opR = VintageStage()
    private var xfL = VintageTransformer(), xfR = VintageTransformer()
    private var needleL = VintageVUNeedle(), needleR = VintageVUNeedle()
    private var peak: Float = 0
    var latencySamples: Int { 0 }
    deinit { saved.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate)
        for i in saved.indices { saved[i] = .nan }
        // Discrete op-amp: 0.05 % at +20 dBu (mostly third), rail at +28 dBu (= 24 dB over 0 VU).
        var op = VintageStage(); op.even = 0.000_05; op.odd = 0.000_02; op.ceiling = 22.4; op.prepare(sampleRate: rate)
        opL = op; opR = op
        var xf = VintageTransformer(); xf.drive = 0.035; xf.prepare(sampleRate: rate, fluxHz: 18, topHz: 60000, lowHz: 4)
        xfL = xf; xfR = xf
        needleL.prepare(sampleRate: rate); needleR.prepare(sampleRate: rate)
        reset()
    }
    func reset() {
        chain.reset(); opL.reset(); opR.reset(); xfL.reset(); xfR.reset(); needleL.reset(); needleR.reset()
        mix.snap(); out.snap(); colour.snap(); flip.snap(); peak = 0
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        typealias P = VintageGraphicEQ.P
        var redesign = false
        for i in 0..<10 where saved[i] != v[i] { saved[i] = v[i]; redesign = true }
        if redesign { VintageGraphicEQ.design(v, into: chain, sampleRate: rate) }
        let n = block.frames, l = block.left, r = block.right
        mix.set(v.on(P.eqIn) ? 1 : 0); mix.begin(frames: n)
        out.set(KitMath.dbGain(v.f(P.output))); out.begin(frames: n)
        colour.set(v.on(P.analog) ? 1 : 0); colour.begin(frames: n)
        flip.set(v.on(P.polarity) ? -1 : 1); flip.begin(frames: n)
        var top = peak
        var start = 0
        while start < n {
            let m = min(VintageScratch.size, n - start)
            let pl = l + start, pr = r + start
            let dl = scratch.left, dr = scratch.right
            for i in 0..<m { dl[i] = pl[i]; dr[i] = pr[i] }
            chain.run(pl, pr, m)
            for i in 0..<m {
                let w = mix.next(), c = colour.next(), s = flip.next() * out.next()
                var a = (dl[i] + (pl[i] - dl[i]) * w) * VintageLevel.toVU
                var b = (dr[i] + (pr[i] - dr[i]) * w) * VintageLevel.toVU
                // ANALOG: the op-amp and transformer, blended in (a switch never clicks).
                let ca = xfL.tick(opL.tick(a)), cb = xfR.tick(opR.tick(b))
                a += (ca - a) * c; b += (cb - b) * c
                a *= s; b *= s
                _ = needleL.tick(a); _ = needleR.tick(b)
                let ya = a * VintageLevel.fromVU, yb = b * VintageLevel.fromVU
                top = max(top, max(abs(ya), abs(yb)))
                pl[i] = ya; pr[i] = yb
            }
            start += m
        }
        peak = top
    }

    func meter(_ o: UnsafeMutablePointer<Float>) {
        o[VintageGraphicEQ.Meter.left] = needleL.position
        o[VintageGraphicEQ.Meter.right] = needleR.position
        o[VintageGraphicEQ.Meter.overload] = peak
        peak = 0
    }

    func curveDB(_ hz: Double) -> Double { chain.magnitudeDB(hz, sampleRate: rate) }
}

// MARK: - VINTAGE CONSOLE EQ: a class-A console channel

enum VintageConsoleEQ {
    static let lineSteps: [Double] = [-10, -5, 0, 5, 10, 15, 20]
    static let micSteps: [Double] = [20, 25, 30, 35, 40, 45, 50, 55, 60, 65, 70, 75, 80]
    /// MIC treats the input as a microphone 50 dB under line level: MIC 50 is unity.
    static let micReference = 50.0
    static let midFrequencies: [Double] = [0, 360, 700, 1600, 3200, 4800, 7200]
    static let lowFrequencies: [Double] = [0, 35, 60, 110, 220]
    static let hpfFrequencies: [Double] = [0, 50, 80, 160, 300]
    static let highShelfHz = 12000.0
    static let highRange = 16.0, midRange = 18.0, lowRange = 16.0
    /// Mid peak's pole Q, low shelf's resonance (the inductor shelf's lift-and-dip).
    static let midQ = 1.4, lowQ = 0.95
    static let faderFloor = -60.0

    static func names(_ hz: [Double]) -> [String] {
        hz.map { $0 == 0 ? "OFF" : ($0 >= 1000 ? String(format: "%.1f", $0 / 1000) + "k" : String(Int($0))) }
    }

    static let params: [KitParam] = [
        .toggle("vconsole.power", "POWER", on: true),
        .toggle("vconsole.mic", "LINE / MIC"),
        .toggle("vconsole.pad", "PAD −20 dB"),
        .steps("vconsole.linegain", "LINE GAIN", lineSteps.map { ($0 > 0 ? "+" : "") + String(Int($0)) + " dB" }, 2),
        .steps("vconsole.micgain", "MIC GAIN", micSteps.map { String(Int($0)) + " dB" }, 6),
        .knob("vconsole.hf", "HF 12k", -highRange, highRange, 0, .decibels),
        .steps("vconsole.midfreq", "MID FREQ", names(midFrequencies).map { $0 == "OFF" ? $0 : $0 + "Hz" }, 0),
        .knob("vconsole.mid", "MID GAIN", -midRange, midRange, 0, .decibels),
        .steps("vconsole.lowfreq", "LOW FREQ", names(lowFrequencies).map { $0 == "OFF" ? $0 : $0 + " Hz" }, 0),
        .knob("vconsole.low", "LOW GAIN", -lowRange, lowRange, 0, .decibels),
        .steps("vconsole.hpf", "HIGH PASS", names(hpfFrequencies).map { $0 == "OFF" ? $0 : $0 + " Hz" }, 0),
        .toggle("vconsole.eq", "EQ", on: true),
        .toggle("vconsole.phase", "PHASE"),
        .knob("vconsole.fader", "FADER", faderFloor, 10, 0, .decibels),
        .knob("vconsole.output", "OUTPUT", -24, 24, 0, .decibels)
    ]
    static let ix = KitIndex(params)
    enum P {
        static let power = 0, mic = 1, pad = 2, lineGain = 3, micGain = 4, hf = 5, midFreq = 6, mid = 7,
                   lowFreq = 8, low = 9, hpf = 10, eq = 11, phase = 12, fader = 13, output = 14
    }
    enum Meter { static let level = 0 }

    /// The preamp's gain into the amplifier in dB (MIC relative to a line-level input).
    static func preampDB(_ v: KitValues) -> Double {
        let pad = v.on(P.pad) ? -20.0 : 0
        if v.on(P.mic) { return micSteps[min(max(v.int(P.micGain), 0), 12)] - micReference + pad }
        return lineSteps[min(max(v.int(P.lineGain), 0), 6)] + pad
    }

    /// EQ sections (6): HPF one-pole, HPF two-pole (18 dB/oct together), HF shelf, mid peak, low shelf.
    static func designEQ(_ v: KitValues, into c: VintageChain, sampleRate fs: Double) {
        let h = hpfFrequencies[min(max(v.int(P.hpf), 0), 4)]
        if h > 0 {
            // Third-order Butterworth: one pole at the corner, a pair at Q 1.
            c.sections[0] = VintageAnalog.highPass1(h, sampleRate: fs)
            c.sections[1] = VintageAnalog.highPass2(h, q: 1, sampleRate: fs)
        } else { c.clear(0); c.clear(1) }
        let hf = min(max(v[P.hf], -highRange), highRange)
        if abs(hf) > 0.01 {
            c.sections[2] = VintageAnalog.highShelf1(highShelfHz, gainDB: hf, sampleRate: fs)
        } else { c.clear(2) }
        let mf = midFrequencies[min(max(v.int(P.midFreq), 0), 6)], mg = min(max(v[P.mid], -midRange), midRange)
        if mf > 0, abs(mg) > 0.01 {
            c.sections[3] = VintageAnalog.reciprocalBell(mf, q: midQ, gainDB: mg, sampleRate: fs)
        } else { c.clear(3) }
        let lf = lowFrequencies[min(max(v.int(P.lowFreq), 0), 4)], lg = min(max(v[P.low], -lowRange), lowRange)
        if lf > 0, abs(lg) > 0.01 {
            c.sections[4] = VintageAnalog.lowShelf(lf, gainDB: lg, q: lowQ, sampleRate: fs)
        } else { c.clear(4) }
    }
}

final class VintageConsoleEQDSP: KitEffectDSP {
    private let eq = VintageChain(5)
    /// The input transformer's low corner: −3 dB near 6 Hz with a +0.5 dB lift around 15 Hz.
    private let input = VintageChain(1)
    private let saved = KitStore(repeating: Double.nan, count: VintageConsoleEQ.params.count)
    private let scratch = VintageScratch(), scratch2 = VintageScratch()
    private var rate: Double = 48000
    private var pre = GainRamp(), post = GainRamp(), eqMix = GainRamp(), on = GainRamp()
    private var ampL = VintageStage(), ampR = VintageStage()
    private var outL = VintageStage(), outR = VintageStage()
    private var xfL = VintageTransformer(), xfR = VintageTransformer()
    private var seed: UInt32 = 0x2468_ACE1
    private var noise: Float = 0
    private var peak: Float = 0
    var latencySamples: Int { 0 }
    deinit { saved.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate)
        for i in saved.indices { saved[i] = .nan }
        input.sections[0] = VintageAnalog.highPass2(7.15, q: 0.88, sampleRate: rate)
        // Class-A transistor stages: single-ended, so the second harmonic leads. 0.003 % at
        // +4 dBu out, rising fast past +20 dBu; rail at +28 dBu.
        var a = VintageStage(); a.even = 0.000_015; a.odd = 0.000_004; a.ceiling = 22.4; a.prepare(sampleRate: rate)
        ampL = a; ampR = a
        var o = VintageStage(); o.even = 0.000_02; o.odd = 0.000_005; o.ceiling = 22.4; o.prepare(sampleRate: rate)
        outL = o; outR = o
        var xf = VintageTransformer(); xf.drive = 0.05; xf.prepare(sampleRate: rate, fluxHz: 16, topHz: 85000, lowHz: 1)
        xfL = xf; xfR = xf
        reset()
    }
    func reset() {
        eq.reset(); input.reset(); ampL.reset(); ampR.reset(); outL.reset(); outR.reset(); xfL.reset(); xfR.reset()
        pre.snap(); post.snap(); eqMix.snap(); on.snap(); peak = 0
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        typealias P = VintageConsoleEQ.P
        var redesign = false
        for i in P.hf...P.hpf where saved[i] != v[i] { saved[i] = v[i]; redesign = true }
        if redesign { VintageConsoleEQ.designEQ(v, into: eq, sampleRate: rate) }
        let n = block.frames, l = block.left, r = block.right
        let preDB = VintageConsoleEQ.preampDB(v)
        pre.set(KitMath.dbGain(Float(preDB)) * (v.on(P.phase) ? -1 : 1)); pre.begin(frames: n)
        let fader = v[P.fader] <= VintageConsoleEQ.faderFloor + 0.01 ? Float(0) : KitMath.dbGain(v.f(P.fader))
        post.set(fader * KitMath.dbGain(v.f(P.output))); post.begin(frames: n)
        eqMix.set(v.on(P.eq) ? 1 : 0); eqMix.begin(frames: n)
        on.set(v.on(P.power) ? 1 : 0); on.begin(frames: n)
        // Input-referred noise: −127 dBu on the mic input, 93 dB under +4 dBu on the line input,
        // raised by the gain like the real preamp's hiss (VU volts, uniform noise's RMS = peak / √3).
        let mic = v.on(P.mic)
        let floorDB = mic ? -131.0 + (preDB + VintageConsoleEQ.micReference) : -93.0
        noise = Float(pow(10, floorDB / 20) * 1.732)
        var top = peak
        var start = 0
        while start < n {
            let m = min(VintageScratch.size, n - start)
            let pl = l + start, pr = r + start
            let dl = scratch.left, dr = scratch.right
            // Bypass copy (POWER off passes the signal untouched).
            for i in 0..<m { dl[i] = pl[i]; dr[i] = pr[i] }
            input.run(pl, pr, m)
            // Preamp: gain into the class-A amplifier.
            for i in 0..<m {
                let g = pre.next()
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let h1 = Float(Int32(bitPattern: seed)) / 2_147_483_648
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let h2 = Float(Int32(bitPattern: seed)) / 2_147_483_648
                pl[i] = ampL.tick(pl[i] * VintageLevel.toVU * g + noise * h1)
                pr[i] = ampR.tick(pr[i] * VintageLevel.toVU * g + noise * h2)
            }
            // EQ, switched in and out by EQ (the amplifiers stay in the path).
            let tl = scratch2.left, tr = scratch2.right
            for i in 0..<m { tl[i] = pl[i]; tr[i] = pr[i] }
            eq.run(pl, pr, m)
            for i in 0..<m {
                let w = eqMix.next()
                var a = tl[i] + (pl[i] - tl[i]) * w, b = tr[i] + (pr[i] - tr[i]) * w
                a = xfL.tick(outL.tick(a)); b = xfR.tick(outR.tick(b))
                let p = post.next(), o = on.next()
                a = a * VintageLevel.fromVU * p; b = b * VintageLevel.fromVU * p
                a = dl[i] + (a - dl[i]) * o; b = dr[i] + (b - dr[i]) * o
                top = max(top, max(abs(a), abs(b)))
                pl[i] = a; pr[i] = b
            }
            start += m
        }
        peak = top
    }

    func meter(_ o: UnsafeMutablePointer<Float>) { o[VintageConsoleEQ.Meter.level] = peak; peak = 0 }

    func curveDB(_ hz: Double) -> Double { eq.magnitudeDB(hz, sampleRate: rate) }
}
