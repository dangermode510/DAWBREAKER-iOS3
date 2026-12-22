// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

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
        let corner = a0 / a1 / (2 * Double.pi)
        let wp = a0 / a1, fp = min(wp / (2 * Double.pi), fs * 0.49)
        let fallback = PrismSection.first(g: tan(Double.pi * fp / fs), m0: b1 * wp / a0, m2: b0 / a0 - b1 * wp / a0)
        return fitted(sampleRate: fs, matchHz: matchHz ?? corner, fallback: fallback) { w in
            (b0 * b0 + b1 * b1 * w * w) / (a0 * a0 + a1 * a1 * w * w)
        }
    }

    /// A one-pole digital section whose magnitude equals `mag2` (an analog squared magnitude of
    /// ω in rad/s) at DC, at Nyquist and at `matchHz` (at most a third of the rate).
    static func fitted(sampleRate fs: Double, matchHz: Double, fallback: PrismSection, _ mag2: (Double) -> Double) -> PrismSection {
        let fm = min(matchHz, fs / 3)
        let wm = 2 * Double.pi * fm / fs
        let M0 = mag2(0), Mn = mag2(Double.pi * fs), Mm = mag2(2 * Double.pi * fm), c = cos(wm)
        // Mm(1 + p² + 2pc) = [M0(1+p)²(1+c) + Mn(1−p)²(1−c)] / 2, a quadratic in the pole p.
        let qa = Mm - 0.5 * (M0 * (1 + c) + Mn * (1 - c))
        let qb = 2 * Mm * c - (M0 * (1 + c) - Mn * (1 - c))
        let qc = qa
        var p = Double.nan
        if abs(qa) < 1e-14 { p = abs(qb) > 1e-14 ? -qc / qb : .nan } else {
            let disc = qb * qb - 4 * qa * qc
            if disc >= 0 {
                let r1 = (-qb + disc.squareRoot()) / (2 * qa), r2 = (-qb - disc.squareRoot()) / (2 * qa)
                p = abs(r1) < 1 ? r1 : r2
            }
        }
        guard p.isFinite, abs(p) < 1 else { return fallback }
        let s0 = M0.squareRoot() * (1 + p), s1 = Mn.squareRoot() * (1 - p)
        return PrismSection.fromFirstOrder(b0: 0.5 * (s0 + s1), b1: 0.5 * (s0 - s1), a1: p)
    }

    /// The channel's top end: second-order Butterworth, −3 dB at `hz`. Well below Nyquist it is
    /// matched; within an octave of Nyquist (40 kHz at 88.2 / 96 kHz) it is the plain pre-warped
    /// form, exact at the corner and never above 0 dB (matching there would lift the top of the
    /// audio band); above Nyquist it is fitted as one pole (exact at DC, a third of the rate and Nyquist).
    static func topRollOff(_ hz: Double, sampleRate fs: Double) -> PrismSection {
        let w0 = w(hz)
        if hz < fs * 0.25 { return second(b2: 0, b1: 0, b0: w0 * w0, a2: 1, a1: w0 * 2.0.squareRoot(), a0: w0 * w0, sampleRate: fs) }
        if hz < fs * 0.49 { return PrismSection.second(g: tan(Double.pi * hz / fs), k: 2.0.squareRoot(), m0: 0, m1: 0, m2: 1) }
        return fitted(sampleRate: fs, matchHz: fs / 3, fallback: .identity) { x in
            let r = x / w0
            return 1 / (1 + r * r * r * r)
        }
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

    /// First-order high shelf: unity at DC, `gainDB` at the top, midpoint `hz` (exactly half
    /// the gain there, matched at the midpoint).
    static func highShelf1(_ hz: Double, gainDB: Double, sampleRate fs: Double) -> PrismSection {
        let g = pow(10, gainDB / 20), wp = w(hz) * g.squareRoot()
        return first(b1: g, b0: wp, a1: 1, a0: wp, sampleRate: fs, matchHz: hz)
    }

    static func highPass2(_ hz: Double, q: Double, sampleRate fs: Double) -> PrismSection {
        let w0 = w(hz)
        return second(b2: 1, b1: 0, b0: 0, a2: 1, a1: w0 / q, a0: w0 * w0, sampleRate: fs)
    }

    static func highPass1(_ hz: Double, sampleRate fs: Double) -> PrismSection {
        first(b1: 1, b0: 0, a1: 1, a0: w(hz), sampleRate: fs)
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

/// A small passive circuit (resistors, capacitors, inductors) driven by one ideal voltage
/// source, solved every sample by nodal analysis with trapezoidal companions: the network itself,
/// so every control interacts with every other the way the real parts do. Node 0 is ground, node
/// 1 the input; the others are solved. Each reactive part may be pre-warped to the frequency it
/// works at (its companion then matches the part exactly there), so a 16 kHz resonance stays at
/// 16 kHz at 44.1 kHz. Values change between samples without allocation; the matrix is inverted
/// again only when a value changed.
final class VintageCircuit {
    enum Kind { case resistor, capacitor, inductor }
    struct Part { var kind: Kind; var a: Int; var b: Int; var value: Double; var warpHz: Double }

    let nodes: Int, unknowns: Int
    let parts: KitStore<Part>
    private let conductance: KitStore<Double>
    private let inverse: KitStore<Double>, fromInput: KitStore<Double>, work: KitStore<Double>
    private let rhs: KitStore<Double>, solved: KitStore<Double>
    /// Per channel: each part's last voltage and current.
    private let lastV: KitStore<Double>, lastI: KitStore<Double>
    private var rate = 48000.0
    private var dirty = true
    /// Each part's kind (0 resistor, 1 capacitor, 2 inductor) and nodes, for the native solve.
    private let kinds: KitStore<Int32>, nodeA: KitStore<Int32>, nodeB: KitStore<Int32>
    /// The network as the native core solves it (every pointer allocated once, here).
    private var native: daw_circuit

    init(nodes: Int, parts: [Part]) {
        self.nodes = nodes
        unknowns = nodes - 2
        self.parts = KitStore(repeating: parts[0], count: parts.count)
        for (i, p) in parts.enumerated() { self.parts[i] = p }
        conductance = KitStore(repeating: 0, count: parts.count)
        inverse = KitStore(repeating: 0, count: unknowns * unknowns)
        fromInput = KitStore(repeating: 0, count: unknowns)
        work = KitStore(repeating: 0, count: unknowns * unknowns * 2)
        rhs = KitStore(repeating: 0, count: unknowns)
        solved = KitStore(repeating: 0, count: nodes)
        lastV = KitStore(repeating: 0, count: parts.count * 2)
        lastI = KitStore(repeating: 0, count: parts.count * 2)
        kinds = KitStore(repeating: 0, count: parts.count)
        nodeA = KitStore(repeating: 0, count: parts.count)
        nodeB = KitStore(repeating: 0, count: parts.count)
        for (i, p) in parts.enumerated() {
            kinds[i] = p.kind == .resistor ? 0 : (p.kind == .capacitor ? 1 : 2)
            nodeA[i] = Int32(p.a); nodeB[i] = Int32(p.b)
        }
        native = daw_circuit(unknowns: nodes - 2, parts: parts.count, kind: kinds.base, a: nodeA.base, b: nodeB.base,
                             conductance: conductance.base, inverse: inverse.base, fromInput: fromInput.base,
                             rhs: rhs.base, solved: solved.base, lastV: lastV.base, lastI: lastI.base)
    }
    deinit {
        parts.free(); conductance.free(); inverse.free(); fromInput.free(); work.free()
        rhs.free(); solved.free(); lastV.free(); lastI.free(); kinds.free(); nodeA.free(); nodeB.free()
    }

    func prepare(sampleRate fs: Double) { rate = fs; dirty = true; reset() }
    func reset() { for i in lastV.indices { lastV[i] = 0; lastI[i] = 0 } }

    /// A part's value (ohms, farads, henries; a resistor never below 10 mΩ).
    func set(_ i: Int, _ value: Double, warpHz: Double? = nil) {
        let v = parts[i].kind == .resistor ? max(value, 0.01) : value
        if parts[i].value != v { parts[i].value = v; dirty = true }
        if let w = warpHz, parts[i].warpHz != w { parts[i].warpHz = w; dirty = true }
    }

    /// The companions' conductances and the inverted node matrix.
    private func rebuild() {
        dirty = false
        let m = unknowns, w2 = 2 * m
        for i in 0..<(m * w2) { work[i] = 0 }
        for i in 0..<m { fromInput[i] = 0 }
        for i in parts.indices {
            let p = parts[i]
            var k = 2 * rate
            if p.warpHz > 0 {
                let w = 2 * Double.pi * min(p.warpHz, rate * 0.45)
                k = w / tan(w / (2 * rate))
            }
            let g: Double
            switch p.kind {
            case .resistor: g = 1 / p.value
            case .capacitor: g = p.value * k
            case .inductor: g = 1 / (p.value * k)
            }
            conductance[i] = g
            let a = p.a - 2, b = p.b - 2
            if a >= 0 { work[a * w2 + a] += g }
            if b >= 0 { work[b * w2 + b] += g }
            if a >= 0 && b >= 0 { work[a * w2 + b] -= g; work[b * w2 + a] -= g }
            // The driven input node's column moves to the right-hand side.
            if p.a == 1 && b >= 0 { fromInput[b] += g }
            if p.b == 1 && a >= 0 { fromInput[a] += g }
        }
        // Gauss–Jordan with partial pivoting on [G | I].
        for i in 0..<m { work[i * w2 + m + i] = 1 }
        for c in 0..<m {
            var pivot = c
            for r in (c + 1)..<max(m, c + 1) where abs(work[r * w2 + c]) > abs(work[pivot * w2 + c]) { pivot = r }
            if pivot != c { for j in 0..<w2 { let t = work[c * w2 + j]; work[c * w2 + j] = work[pivot * w2 + j]; work[pivot * w2 + j] = t } }
            let d = work[c * w2 + c]
            let inv = abs(d) > 1e-300 ? 1 / d : 0
            for j in 0..<w2 { work[c * w2 + j] *= inv }
            for r in 0..<m where r != c {
                let f = work[r * w2 + c]
                if f == 0 { continue }
                for j in 0..<w2 { work[r * w2 + j] -= f * work[c * w2 + j] }
            }
        }
        for r in 0..<m { for c in 0..<m { inverse[r * m + c] = work[r * w2 + m + c] } }
    }

    /// `count` samples on `channel` (0 or 1), in place: each drives the input and becomes the
    /// voltage on node `out` (to ground) times `scale`. The solve each sample,
    /// x = inverse · (fromInput · vin + history currents), runs in the native core
    /// (Native/VintageAnalog.cpp).
    func run(_ x: UnsafeMutablePointer<Float>, _ count: Int, channel: Int, out: Int, scale: Double) {
        if dirty { rebuild() }
        daw_circuit_run(&native, channel, out, scale, x, count)
    }

    /// Tests: the analog network's gain at `hz` (complex nodal solve, no discretisation).
    func analogGain(_ hz: Double, out: Int) -> Double {
        let m = unknowns, w = 2 * Double.pi * hz
        var re = [Double](repeating: 0, count: m * m), im = re
        var bre = [Double](repeating: 0, count: m), bim = bre
        for i in parts.indices {
            let p = parts[i]
            var gr = 0.0, gi = 0.0
            switch p.kind {
            case .resistor: gr = 1 / p.value
            case .capacitor: gi = w * p.value
            case .inductor: gi = -1 / (w * p.value)
            }
            let a = p.a - 2, b = p.b - 2
            if a >= 0 { re[a * m + a] += gr; im[a * m + a] += gi }
            if b >= 0 { re[b * m + b] += gr; im[b * m + b] += gi }
            if a >= 0 && b >= 0 { re[a * m + b] -= gr; im[a * m + b] -= gi; re[b * m + a] -= gr; im[b * m + a] -= gi }
            if p.a == 1 && b >= 0 { bre[b] += gr; bim[b] += gi }
            if p.b == 1 && a >= 0 { bre[a] += gr; bim[a] += gi }
        }
        // Complex Gaussian elimination.
        for c in 0..<m {
            var pivot = c
            for r in c..<m where hypot(re[r * m + c], im[r * m + c]) > hypot(re[pivot * m + c], im[pivot * m + c]) { pivot = r }
            if pivot != c {
                for j in 0..<m { re.swapAt(c * m + j, pivot * m + j); im.swapAt(c * m + j, pivot * m + j) }
                bre.swapAt(c, pivot); bim.swapAt(c, pivot)
            }
            let dr = re[c * m + c], di = im[c * m + c], dd = dr * dr + di * di
            for r in (c + 1)..<max(m, c + 1) {
                let nr = re[r * m + c], ni = im[r * m + c]
                let fr = (nr * dr + ni * di) / dd, fi = (ni * dr - nr * di) / dd
                for j in c..<m {
                    let xr = re[c * m + j], xi = im[c * m + j]
                    re[r * m + j] -= fr * xr - fi * xi; im[r * m + j] -= fr * xi + fi * xr
                }
                bre[r] -= fr * bre[c] - fi * bim[c]; bim[r] -= fr * bim[c] + fi * bre[c]
            }
        }
        var xr = [Double](repeating: 0, count: m), xi = xr
        for r in stride(from: m - 1, through: 0, by: -1) {
            var sr = bre[r], si = bim[r]
            for j in (r + 1)..<max(m, r + 1) {
                sr -= re[r * m + j] * xr[j] - im[r * m + j] * xi[j]
                si -= re[r * m + j] * xi[j] + im[r * m + j] * xr[j]
            }
            let dr = re[r * m + r], di = im[r * m + r], dd = dr * dr + di * di
            xr[r] = (sr * dr + si * di) / dd; xi[r] = (si * dr - sr * di) / dd
        }
        return out == 1 ? 1 : hypot(xr[out - 2], xi[out - 2])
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

    /// The transformer as the native core's `daw_transformer`.
    var native: daw_transformer {
        get { daw_transformer(flux: flux, fluxK: fluxK, hfState: hfState, hfK: hfK, dc: dc, dcR: dcR, drive: drive, amount: amount) }
        set { flux = newValue.flux; hfState = newValue.hfState; dc = newValue.dc }
    }

    // One sample (VU volts) per step: Native/VintageAnalog.cpp `transformer`.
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
    /// The stage as the native core's `daw_stage`.
    var native: daw_stage {
        get { daw_stage(even: even, odd: odd, ceiling: ceiling, dc: dc, dcK: dcK) }
        set { dc = newValue.dc }
    }

    // One sample per step: Native/VintageAnalog.cpp `stage`.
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

/// Two 64-sample work buffers (the dry copy an IN switch blends against) and two of twice the
/// length (a chunk at twice the rate).
final class VintageScratch {
    static let size = 64
    let left = UnsafeMutablePointer<Float>.allocate(capacity: VintageScratch.size)
    let right = UnsafeMutablePointer<Float>.allocate(capacity: VintageScratch.size)
    let twiceLeft = UnsafeMutablePointer<Float>.allocate(capacity: 2 * VintageScratch.size)
    let twiceRight = UnsafeMutablePointer<Float>.allocate(capacity: 2 * VintageScratch.size)
    init() {
        left.initialize(repeating: 0, count: Self.size); right.initialize(repeating: 0, count: Self.size)
        twiceLeft.initialize(repeating: 0, count: 2 * Self.size); twiceRight.initialize(repeating: 0, count: 2 * Self.size)
    }
    deinit { left.deallocate(); right.deallocate(); twiceLeft.deallocate(); twiceRight.deallocate() }
}

/// Mains hum and hiss of a tube unit (each unit's own MAINS selector).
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

    /// Midrange hardware: low peak and dip reach 10 dB; high peak reaches 8 dB.
    /// The printed knob travel stays 0...10, including existing automation and presets.
    static let midMax = 10.0, midHighMax = 8.0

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
        .knob("vtube.midgain", "MIDRANGE GAIN", -18, 18, 0, .decibels),
        .steps("vtube.midmains", "MIDRANGE MAINS", ["OFF", "60 Hz", "50 Hz"], 0)
    ]
    static let ix = KitIndex(params)
    enum P {
        static let progIn = 0, lowFreq = 1, lowBoost = 2, lowAtten = 3, highFreq = 4, highBoost = 5, bandwidth = 6,
                   highAtten = 7, attenSel = 8, mains = 9, gain = 10, midIn = 11, peakLowFreq = 12, peakLow = 13,
                   dipFreq = 14, dip = 15, peakHighFreq = 16, peakHigh = 17, midGain = 18, midMains = 19
    }
    /// Meter slots: the program and midrange needles (VU volts, 1 = 0 VU), each section's lamp.
    enum Meter { static let programNeedle = 0, midNeedle = 1 }

    // The program equaliser is its passive network, part for part: one series loop from the
    // input through the high boost (a pot across a series LC tuned to HIGH FREQ, BANDWIDTH a
    // resistance in that branch), a parallel pair (the high attenuator's pot and capacitor; the
    // low attenuator's capacitor and pot in series with the 11 kΩ make-up amplifier load) and
    // the low boost (a pot across a capacitor) in the return leg. The output is the load's top
    // to ground, so LOW BOOST and LOW ATTEN act at the same time on the same parts: boosting and
    // cutting one frequency together leaves a lift below and a dip above, as on the hardware.
    // Values: the published circuit with the frequency capacitors fitted to measured curves of
    // the hardware (max boost +16 dB, max cut −20 dB at 20 Hz on the 100 Hz setting).
    enum Net {
        static let nodes = 11
        static let input = 1, a = 2, b = 3, c = 4, d = 5, e = 6, out = 7, g = 8, h = 9, i = 10
        static let rB = 0, c1 = 1, l1 = 2, rQ = 3, rD = 4, rE = 5, rF = 6, cHi = 7, r91 = 8, cLo1 = 9, rLoCut = 10,
                   r2 = 11, r3 = 12, rLoBoost = 13, cLo2 = 14
        static let highBoostPot = 12_000.0, bandwidthPot = 3_900.0, bandwidthFloor = 390.0, highAttenPot = 1_000.0
        static let lowBoostPot = 8_200.0, lowAttenPot = 110_000.0, load1 = 1_000.0, load2 = 10_000.0
        /// L / C of the high boost's tuned branch (its characteristic impedance squared).
        static let highLC = 12e6
        /// Low frequency capacitors (the attenuator's is a thirtieth of the boost's).
        static let lowCaps: [Double] = [2.2e-6, 1.1e-6, 560e-9, 330e-9]
        static let attenCaps: [Double] = [270e-9, 135e-9, 68e-9]
        /// The loss of the flat network, made up by the amplifier (≈ +23.8 dB).
        static let makeup: Double = {
            let par = 1 / (1 / highAttenPot + 1 / (load1 + load2))
            return (highBoostPot + par) / par * (load1 + load2) / load2
        }()

        static func make() -> VintageCircuit {
            typealias Part = VintageCircuit.Part
            return VintageCircuit(nodes: nodes, parts: [
                Part(kind: .resistor, a: input, b: a, value: highBoostPot, warpHz: 0),
                Part(kind: .capacitor, a: a, b: g, value: 1e-8, warpHz: 0),
                Part(kind: .inductor, a: g, b: h, value: 0.1, warpHz: 0),
                Part(kind: .resistor, a: h, b: b, value: bandwidthFloor, warpHz: 0),
                Part(kind: .resistor, a: a, b: b, value: 0.01, warpHz: 0),
                Part(kind: .resistor, a: b, b: d, value: highAttenPot, warpHz: 0),
                Part(kind: .resistor, a: d, b: c, value: 0.01, warpHz: 0),
                Part(kind: .capacitor, a: d, b: i, value: attenCaps[1], warpHz: 10_000),
                Part(kind: .resistor, a: i, b: c, value: 91, warpHz: 0),
                Part(kind: .capacitor, a: b, b: e, value: lowCaps[2] / 30, warpHz: 0),
                Part(kind: .resistor, a: b, b: e, value: 0.01, warpHz: 0),
                Part(kind: .resistor, a: e, b: out, value: load1, warpHz: 0),
                Part(kind: .resistor, a: out, b: c, value: load2, warpHz: 0),
                Part(kind: .resistor, a: c, b: 0, value: 0.01, warpHz: 0),
                Part(kind: .capacitor, a: c, b: 0, value: lowCaps[2], warpHz: 0)
            ])
        }
    }

    /// Sets the network's parts from the program controls (knobs 0…10 are the pots' travel).
    static func designProgram(_ v: KitValues, into n: VintageCircuit) {
        func knob(_ i: Int) -> Double { min(max(v[i], 0), 10) / 10 }
        let hb = knob(P.highBoost), bw = knob(P.bandwidth), ha = knob(P.highAtten)
        let lb = knob(P.lowBoost), la = knob(P.lowAtten)
        let hf = highFrequencies[min(max(v.int(P.highFreq), 0), 6)]
        let w = 2 * Double.pi * hf
        let cHigh = (1 / (Net.highLC * w * w)).squareRoot()
        n.set(Net.rB, (1 - hb) * Net.highBoostPot)
        n.set(Net.rD, hb * Net.highBoostPot)
        n.set(Net.c1, cHigh, warpHz: hf)
        n.set(Net.l1, Net.highLC * cHigh, warpHz: hf)
        n.set(Net.rQ, bw * Net.bandwidthPot + Net.bandwidthFloor)
        let sel = min(max(v.int(P.attenSel), 0), 2)
        n.set(Net.rE, (1 - ha) * Net.highAttenPot)
        n.set(Net.rF, ha * Net.highAttenPot)
        n.set(Net.cHi, Net.attenCaps[sel], warpHz: attenFrequencies[sel])
        let lc = Net.lowCaps[min(max(v.int(P.lowFreq), 0), 3)]
        n.set(Net.cLo1, lc / 30)
        n.set(Net.cLo2, lc)
        n.set(Net.rLoCut, la * Net.lowAttenPot)
        n.set(Net.rLoBoost, lb * Net.lowBoostPot)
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
            c.sections[2] = VintageAnalog.poleBell(f, q: 1.0, gain: pow(10, midHighMax * hp / 20), sampleRate: fs)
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
    /// Both channels (VU volts) through the stage and the transformer, in place (Native/VintageAnalog.cpp).
    mutating func run(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) {
        daw_stage_transformer_run(&stageL.native, &xfL.native, l, n)
        daw_stage_transformer_run(&stageR.native, &xfR.native, r, n)
    }
}

final class VintageTubeEQDSP: KitEffectDSP {
    private let program = VintageTubeEQ.Net.make(), mid = VintageChain(3)
    /// Below 80 kHz the passive network runs at twice the rate, so its top-end boosts and cuts
    /// keep their shape at 44.1 and 48 kHz instead of bunching up against half the sample rate.
    private let osL = Oversampler2x(), osR = Oversampler2x()
    private var twice = true
    /// The dry side's matching delay (the oversampler's latency), per channel.
    private let dryDelay = KitStore(repeating: Float(0), count: Oversampler2x.latency * 2)
    private var delayAt = 0
    private let saved = KitStore(repeating: Double.nan, count: VintageTubeEQ.params.count)
    private var rate: Double = 48000
    private var progAmp = VintageTubeAmp(), midAmp = VintageTubeAmp()
    private var progGain = GainRamp(), midGain = GainRamp(), progMix = GainRamp(), midMix = GainRamp()
    private var progNeedle = VintageVUNeedle(), midNeedle = VintageVUNeedle()
    private var hum = VintageHum(), midHum = VintageHum()
    private var humOn = false, humHz: Double = 0, midHumOn = false, midHumHz: Double = 0
    private let scratch = VintageScratch()
    var latencySamples: Int { twice ? Oversampler2x.latency : 0 }
    deinit { saved.free(); dryDelay.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate)
        twice = rate < 80_000
        for i in saved.indices { saved[i] = .nan }
        program.prepare(sampleRate: twice ? rate * 2 : rate)
        progAmp.prepare(sampleRate: rate); midAmp.prepare(sampleRate: rate)
        progNeedle.prepare(sampleRate: rate); midNeedle.prepare(sampleRate: rate)
        humHz = 0; midHumHz = 0
        reset()
    }
    func reset() {
        program.reset(); mid.reset(); progAmp.reset(); midAmp.reset()
        osL.reset(); osR.reset()
        for i in dryDelay.indices { dryDelay[i] = 0 }
        delayAt = 0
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
        if changed(v, P.lowFreq...P.attenSel) { VintageTubeEQ.designProgram(v, into: program) }
        if changed(v, P.peakLowFreq...P.peakHigh) { VintageTubeEQ.designMid(v, into: mid, sampleRate: rate) }
        let mains = v.int(P.mains)
        humOn = mains > 0
        let hz: Double = mains == 2 ? 50 : 60
        if humOn && hz != humHz { humHz = hz; hum.prepare(hz: hz, sampleRate: rate) }
        // The midrange unit has its own mains and its own hum (its own MAINS selector).
        let midMains = v.int(P.midMains)
        midHumOn = midMains > 0
        let midHz: Double = midMains == 2 ? 50 : 60
        if midHumOn && midHz != midHumHz { midHumHz = midHz; midHum.prepare(hz: midHz, sampleRate: rate) }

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
            let out = VintageTubeEQ.Net.out, makeup = VintageTubeEQ.Net.makeup
            if twice {
                // The dry side, delayed by the oversampler's latency (IN off, and the IN crossfade).
                let lag = Oversampler2x.latency
                for i in 0..<m {
                    dl[i] = dryDelay[delayAt]; dr[i] = dryDelay[lag + delayAt]
                    dryDelay[delayAt] = pl[i]; dryDelay[lag + delayAt] = pr[i]
                    delayAt += 1; if delayAt == lag { delayAt = 0 }
                }
                let ul = scratch.twiceLeft, ur = scratch.twiceRight
                osL.upsample(pl, into: ul, m); osR.upsample(pr, into: ur, m)
                program.run(ul, 2 * m, channel: 0, out: out, scale: makeup)
                program.run(ur, 2 * m, channel: 1, out: out, scale: makeup)
                osL.downsample(ul, into: pl, m); osR.downsample(ur, into: pr, m)
            } else {
                dl.update(from: pl, count: m); dr.update(from: pr, count: m)
                program.run(pl, m, channel: 0, out: out, scale: makeup)
                program.run(pr, m, channel: 1, out: out, scale: makeup)
            }
            for i in 0..<m {
                let w = progMix.next()
                pl[i] = (dl[i] + (pl[i] - dl[i]) * w) * VintageLevel.toVU
                pr[i] = (dr[i] + (pr[i] - dr[i]) * w) * VintageLevel.toVU
                if humOn { let h = hum.tick(); pl[i] += h; pr[i] += h }
            }
            progAmp.run(pl, pr, m)
            for i in 0..<m {
                let g = progGain.next()
                let a = pl[i] * g, b = pr[i] * g
                // Rectify before combining stereo channels: opposite polarity must not hide signal.
                _ = progNeedle.tick(0.5 * (abs(a) + abs(b)))
                pl[i] = a * VintageLevel.fromVU; pr[i] = b * VintageLevel.fromVU
            }
            // Midrange, after the program unit (the usual pairing).
            dl.update(from: pl, count: m); dr.update(from: pr, count: m)
            mid.run(pl, pr, m)
            for i in 0..<m {
                let w = midMix.next()
                pl[i] = (dl[i] + (pl[i] - dl[i]) * w) * VintageLevel.toVU
                pr[i] = (dr[i] + (pr[i] - dr[i]) * w) * VintageLevel.toVU
                if midHumOn { let h = midHum.tick(); pl[i] += h; pr[i] += h }
            }
            midAmp.run(pl, pr, m)
            for i in 0..<m {
                let g = midGain.next()
                let a = pl[i] * g, b = pr[i] * g
                _ = midNeedle.tick(0.5 * (abs(a) + abs(b)))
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
        (20 * log10(program.analogGain(hz, out: VintageTubeEQ.Net.out) * VintageTubeEQ.Net.makeup), mid.magnitudeDB(hz, sampleRate: rate))
    }
}

// MARK: - VINTAGE GRAPHIC EQ: ten octave bands, proportional Q, discrete op-amp, output transformer

enum VintageGraphicEQ {
    static let centers: [Double] = [31, 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let bandNames = ["31", "63", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    /// ±12 dB a band.
    static let range = 12.0

    // One amplifier for all ten bands, as on the hardware: each slider is a pot between the
    // amplifier's input side and its feedback side, its wiper to ground through a series LC
    // tuned to the band. At the centre a band adds the same to both sides (flat); up, it feeds
    // the output; down, it shunts the input. All ten share the one summing node, so neighbours
    // interact the way the hardware's do, a cut is the exact mirror of the same boost, and the
    // pot's resistance in the branch is what makes the Q proportional (broad near the centre,
    // tight at ±12). Values relative to the amplifier's input and feedback resistors (1):
    /// the branch's own loss (sets ±12 dB at the ends, the other sliders at 0),
    static let seriesR = 0.1364
    /// the slider pot (±4 dB at half travel: the extra resolution round the centre detent),
    static let potR = 0.6628
    /// and the branches' characteristic impedance √(L/C) (one octave wide at half gain at ±12,
    /// so neighbouring bands meet at their half-gain points).
    static let branchZ = 0.3

    /// Slider `band`'s gain at its own frequency from its travel (−1 … 1; the wiper at
    /// (1 + t) / 2), with the other nine at 0. The end bands have one neighbour, not two, so
    /// each band's scale is its own.
    static func dB(travel t: Double, band: Int = 5) -> Double {
        var nr = 1.0, ni = 0.0, dr = 1.0, di = 0.0
        let f = centers[band]
        for i in 0..<10 {
            let k = i == band ? (1 + min(max(t, -1), 1)) / 2 : 0.5
            let r = seriesR + potR * k * (1 - k)
            let x = branchZ * (f / centers[i] - centers[i] / f)
            let m = r * r + x * x, yr = r / m, yi = -x / m
            nr += k * yr; ni += k * yi; dr += (1 - k) * yr; di += (1 - k) * yi
        }
        return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
    }
    static func travel(dB d: Double, band: Int = 5) -> Double {
        let want = min(max(d, -range), range)
        var lo = -1.0, hi = 1.0
        for _ in 0..<44 { let mid = 0.5 * (lo + hi); if dB(travel: mid, band: band) < want { lo = mid } else { hi = mid } }
        return 0.5 * (lo + hi)
    }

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

}

/// The graphic's band network around its amplifier, solved each sample: every branch is its LC
/// admittance (bilinear, pre-warped to its own centre), and the one node they share is solved
/// directly, so no band is a separate filter. The DSP runs it at twice the rate, so the broad
/// top bands keep their analog skirts all the way up.
final class VintageGraphicNetwork {
    static let count = 10
    private let wiper = KitStore(repeating: 0.5, count: count)
    private let b0 = KitStore(repeating: 0.0, count: count), a1 = KitStore(repeating: 0.0, count: count), a2 = KitStore(repeating: 0.0, count: count)
    private let s1 = KitStore(repeating: 0.0, count: count * 2), s2 = KitStore(repeating: 0.0, count: count * 2)
    private var inSide = 1.0
    private var rate = 48000.0
    deinit { wiper.free(); b0.free(); a1.free(); a2.free(); s1.free(); s2.free() }

    func prepare(sampleRate fs: Double) {
        rate = fs
        for i in 0..<Self.count { place(i, travel: 2 * wiper[i] - 1) }
        reset()
    }
    func reset() { for i in s1.indices { s1[i] = 0; s2[i] = 0 } }

    /// Moves slider `i` (travel −1 … 1).
    func place(_ i: Int, travel t: Double) {
        let k = (1 + min(max(t, -1), 1)) / 2
        wiper[i] = k
        let w0 = 2 * Double.pi * min(VintageGraphicEQ.centers[i], rate * 0.45)
        let K = w0 / tan(w0 / (2 * rate))
        let r = VintageGraphicEQ.seriesR + VintageGraphicEQ.potR * k * (1 - k)
        let x = K * K / (w0 * w0), y = K * r / (VintageGraphicEQ.branchZ * w0)
        let n = 1 / (x + y + 1)
        b0[i] = K / (VintageGraphicEQ.branchZ * w0) * n
        a1[i] = (2 - 2 * x) * n
        a2[i] = (x - y + 1) * n
        var d = 1.0
        for j in 0..<Self.count { d += (1 - wiper[j]) * b0[j] }
        inSide = d
    }

    /// `count` samples on `channel` (0 or 1) through the network, in place (Native/VintageAnalog.cpp).
    func run(_ x: UnsafeMutablePointer<Float>, _ count: Int, channel: Int) {
        daw_graphic_run(wiper.base, b0.base, a1.base, a2.base, s1.base, s2.base, inSide, channel, x, count)
    }

    /// Tests and the face: the network's analog gain in dB at `hz`.
    func analogDB(_ hz: Double) -> Double {
        var nr = 1.0, ni = 0.0, dr = 1.0, di = 0.0
        let w = 2 * Double.pi * hz
        for i in 0..<Self.count {
            let w0 = 2 * Double.pi * VintageGraphicEQ.centers[i], k = wiper[i]
            let r = VintageGraphicEQ.seriesR + VintageGraphicEQ.potR * k * (1 - k)
            let xr = VintageGraphicEQ.branchZ * (w / w0 - w0 / w)
            let m = r * r + xr * xr, yr = r / m, yi = -xr / m
            nr += k * yr; ni += k * yi; dr += (1 - k) * yr; di += (1 - k) * yi
        }
        return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
    }
}

final class VintageGraphicEQDSP: KitEffectDSP {
    private let network = VintageGraphicNetwork()
    private let osL = Oversampler2x(), osR = Oversampler2x()
    /// The dry side's matching delay (the oversampler's latency), per channel.
    private let dryDelay = KitStore(repeating: Float(0), count: Oversampler2x.latency * 2)
    private var delayAt = 0
    private let saved = KitStore(repeating: Double.nan, count: 10)
    private let scratch = VintageScratch()
    private var rate: Double = 48000
    private var mix = GainRamp(), out = GainRamp(), colour = GainRamp(), flip = GainRamp()
    private var opL = VintageStage(), opR = VintageStage()
    private var xfL = VintageTransformer(), xfR = VintageTransformer()
    private var needleL = VintageVUNeedle(), needleR = VintageVUNeedle()
    private var peak: Float = 0
    var latencySamples: Int { Oversampler2x.latency }
    deinit { saved.free(); dryDelay.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = max(8000, sampleRate)
        for i in saved.indices { saved[i] = .nan }
        // Discrete op-amp: 0.05 % at +20 dBu (mostly third), rail at +28 dBu (= 24 dB over 0 VU).
        var op = VintageStage(); op.even = 0.000_05; op.odd = 0.000_02; op.ceiling = 22.4; op.prepare(sampleRate: rate)
        opL = op; opR = op
        var xf = VintageTransformer(); xf.drive = 0.035; xf.prepare(sampleRate: rate, fluxHz: 18, topHz: 60000, lowHz: 4)
        xfL = xf; xfR = xf
        needleL.prepare(sampleRate: rate); needleR.prepare(sampleRate: rate)
        network.prepare(sampleRate: rate * 2)
        reset()
    }
    func reset() {
        network.reset(); osL.reset(); osR.reset()
        for i in dryDelay.indices { dryDelay[i] = 0 }
        delayAt = 0
        opL.reset(); opR.reset(); xfL.reset(); xfR.reset(); needleL.reset(); needleR.reset()
        mix.snap(); out.snap(); colour.snap(); flip.snap(); peak = 0
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        typealias P = VintageGraphicEQ.P
        for i in 0..<10 where saved[i] != v[i] {
            saved[i] = v[i]
            network.place(i, travel: VintageGraphicEQ.travel(dB: v[i], band: i))
        }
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
            // The dry side, delayed by the oversampler's latency (IN off, and the IN crossfade).
            let lag = Oversampler2x.latency
            for i in 0..<m {
                dl[i] = dryDelay[delayAt]; dr[i] = dryDelay[lag + delayAt]
                dryDelay[delayAt] = pl[i]; dryDelay[lag + delayAt] = pr[i]
                delayAt += 1; if delayAt == lag { delayAt = 0 }
            }
            // The network at twice the rate.
            let ul = scratch.twiceLeft, ur = scratch.twiceRight
            osL.upsample(pl, into: ul, m); osR.upsample(pr, into: ur, m)
            network.run(ul, 2 * m, channel: 0); network.run(ur, 2 * m, channel: 1)
            osL.downsample(ul, into: pl, m); osR.downsample(ur, into: pr, m)
            // IN's blend (VU volts), then the op-amp and transformer on a copy (ANALOG blends it in).
            for i in 0..<m {
                let w = mix.next()
                pl[i] = (dl[i] + (pl[i] - dl[i]) * w) * VintageLevel.toVU
                pr[i] = (dr[i] + (pr[i] - dr[i]) * w) * VintageLevel.toVU
            }
            dl.update(from: pl, count: m); dr.update(from: pr, count: m)
            daw_stage_transformer_run(&opL.native, &xfL.native, dl, m)
            daw_stage_transformer_run(&opR.native, &xfR.native, dr, m)
            for i in 0..<m {
                let c = colour.next(), s = flip.next() * out.next()
                var a = pl[i], b = pr[i]
                // ANALOG: the op-amp and transformer, blended in (a switch never clicks).
                a += (dl[i] - a) * c; b += (dr[i] - b) * c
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

    func curveDB(_ hz: Double) -> Double { network.analogDB(hz) }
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
    /// The channel's −3 dB point at the top (published: −3 dB at 40 kHz).
    static let topHz = 40000.0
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
        .steps("vconsole.midfreq", "MID FREQ", ["OFF", "360 Hz", "700 Hz", "1.6 kHz", "3.2 kHz", "4.8 kHz", "7.2 kHz"], 0),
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
    /// The input transformer's low corner (−3 dB near 6 Hz with a +0.5 dB lift around 15 Hz)
    /// and the channel's published top: ±0.5 dB to 20 kHz, −3 dB at 40 kHz.
    private let input = VintageChain(2)
    private let saved = KitStore(repeating: Double.nan, count: VintageConsoleEQ.params.count)
    private let scratch = VintageScratch()
    /// Below 80 kHz the channel runs at twice the rate (input, amplifiers, EQ, output stage and
    /// transformer), so its top-end bells and shelf keep their shape at 44.1 and 48 kHz and the
    /// amplifiers' harmonics don't fold back. Two-rate buffers per channel, and the dry side's
    /// matching delay.
    private let osL = Oversampler2x(), osR = Oversampler2x()
    private var twice = true
    private let up = KitStore(repeating: Float(0), count: VintageScratch.size * 8)
    private let dryDelay = KitStore(repeating: Float(0), count: Oversampler2x.latency * 2)
    private var delayAt = 0
    private var rate: Double = 48000
    private var pre = GainRamp(), post = GainRamp(), eqMix = GainRamp(), on = GainRamp()
    private var ampL = VintageStage(), ampR = VintageStage()
    private var outL = VintageStage(), outR = VintageStage()
    private var xfL = VintageTransformer(), xfR = VintageTransformer()
    private var seed: UInt32 = 0x2468_ACE1
    private var noise: Float = 0
    private var peak: Float = 0
    var latencySamples: Int { twice ? Oversampler2x.latency : 0 }
    deinit { saved.free(); up.free(); dryDelay.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        twice = max(8000, sampleRate) < 80_000
        rate = max(8000, sampleRate) * (twice ? 2 : 1)
        for i in saved.indices { saved[i] = .nan }
        input.sections[0] = VintageAnalog.highPass2(7.15, q: 0.88, sampleRate: rate)
        input.sections[1] = VintageAnalog.topRollOff(VintageConsoleEQ.topHz, sampleRate: rate)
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
        osL.reset(); osR.reset()
        for i in up.indices { up[i] = 0 }
        for i in dryDelay.indices { dryDelay[i] = 0 }
        delayAt = 0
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
        // White noise at twice the rate puts half its power above the audio band, which the
        // way down removes: √2 keeps the hiss heard at the published floor.
        let k = twice ? 2 : 1
        let hiss = twice ? noise * Float(2).squareRoot() : noise
        let lag = Oversampler2x.latency
        // Four twice-rate buffers: left, right, and their copies before the EQ.
        let size = VintageScratch.size
        let ul = up.base, ur = up.base + 2 * size, tl = up.base + 4 * size, tr = up.base + 6 * size
        var start = 0
        while start < n {
            let m = min(size, n - start)
            let pl = l + start, pr = r + start
            let dl = scratch.left, dr = scratch.right
            // Up to twice the rate; the bypass side (POWER off) delayed by the same latency.
            if twice {
                for i in 0..<m {
                    dl[i] = dryDelay[delayAt]; dr[i] = dryDelay[lag + delayAt]
                    dryDelay[delayAt] = pl[i]; dryDelay[lag + delayAt] = pr[i]
                    delayAt += 1; if delayAt == lag { delayAt = 0 }
                }
                osL.upsample(pl, into: ul, m); osR.upsample(pr, into: ur, m)
            } else {
                for i in 0..<m { dl[i] = pl[i]; dr[i] = pr[i]; ul[i] = pl[i]; ur[i] = pr[i] }
            }
            let m2 = k * m
            input.run(ul, ur, m2)
            // Preamp: gain (and the input-referred hiss) into the class-A amplifier.
            for i in 0..<m2 {
                let g = i % k == 0 ? pre.next() : pre.value
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let h1 = Float(Int32(bitPattern: seed)) / 2_147_483_648
                seed = seed &* 1_664_525 &+ 1_013_904_223
                let h2 = Float(Int32(bitPattern: seed)) / 2_147_483_648
                ul[i] = ul[i] * VintageLevel.toVU * g + hiss * h1
                ur[i] = ur[i] * VintageLevel.toVU * g + hiss * h2
            }
            daw_stage_run(&ampL.native, ul, m2); daw_stage_run(&ampR.native, ur, m2)
            // EQ, switched in and out by EQ (the amplifiers stay in the path).
            for i in 0..<m2 { tl[i] = ul[i]; tr[i] = ur[i] }
            eq.run(ul, ur, m2)
            for i in 0..<m2 {
                let w = i % k == 0 ? eqMix.next() : eqMix.value
                ul[i] = tl[i] + (ul[i] - tl[i]) * w; ur[i] = tr[i] + (ur[i] - tr[i]) * w
            }
            // The output stage and transformer (Native/VintageAnalog.cpp), then back down.
            daw_stage_transformer_run(&outL.native, &xfL.native, ul, m2)
            daw_stage_transformer_run(&outR.native, &xfR.native, ur, m2)
            if twice { osL.downsample(ul, into: ul, m); osR.downsample(ur, into: ur, m) }
            // Fader and output, and POWER's crossfade to the untouched signal.
            for i in 0..<m {
                var a = ul[i], b = ur[i]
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
    /// Tests: the channel's fixed response (input transformer and top) at `hz`.
    func channelDB(_ hz: Double) -> Double { input.magnitudeDB(hz, sampleRate: rate) }
}
