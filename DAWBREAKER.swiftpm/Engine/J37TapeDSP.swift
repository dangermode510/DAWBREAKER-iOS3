// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - J37 Tape: the engine
//
// The J37 Tape app's signal chain, line for line in Swift (the app's engine is C++, which a
// Swift Playgrounds build cannot compile). Same stages, same constants, same order, so the deck
// sounds like the app:
//   input gain → pre EQ → drive → [oversampled: valve record amp → pre-emphasis → magnetic tape
//   (hysteresis) → de-emphasis] → playback head (low cut, head bump, gap loss, bias and colour
//   shelves) → drive compensation → hiss → transport (wow, flutter, ST offset, head azimuth) →
//   post EQ → MIX with the dry signal → tape echo (Slap, Ping Pong, Loop, Feedback) → output.
// Left out: the app's meters (the deck has its own) and its tape stop / rewind / fast forward
// (the deck's own keys move the tape), so the transport is always at play speed.
// Nothing here allocates, locks or waits once `prepare` has run. Foundation only (the Linux
// check compiles it: tools/j37deck/check.sh).

enum J37Math {
    static let pi = 3.14159265358979323846
    @inline(__always) static func dbToGain(_ db: Double) -> Double { pow(10.0, db / 20.0) }
    @inline(__always) static func gainToDb(_ g: Double) -> Double { 20.0 * log10(max(g, 1e-12)) }
}

// MARK: Filters

struct J37BiquadCoefficients {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    enum Kind { case lowpass, highpass, peak, lowShelf, highShelf }

    /// Cookbook design; the frequency is held below 0.49 × the rate so any rate is safe.
    static func design(_ kind: Kind, _ frequency: Double, _ q: Double, _ gainDB: Double, _ sampleRate: Double) -> J37BiquadCoefficients {
        let f = min(max(frequency, 1.0), sampleRate * 0.49)
        let w0 = 2.0 * J37Math.pi * f / sampleRate
        let cw = cos(w0), sw = sin(w0)
        let alpha = sw / (2.0 * max(q, 0.05))
        let A = pow(10.0, gainDB / 40.0)
        var b0 = 1.0, b1 = 0.0, b2 = 0.0, a0 = 1.0, a1 = 0.0, a2 = 0.0
        switch kind {
        case .lowpass:
            b0 = (1 - cw) / 2; b1 = 1 - cw; b2 = (1 - cw) / 2
            a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .highpass:
            b0 = (1 + cw) / 2; b1 = -(1 + cw); b2 = (1 + cw) / 2
            a0 = 1 + alpha; a1 = -2 * cw; a2 = 1 - alpha
        case .peak:
            b0 = 1 + alpha * A; b1 = -2 * cw; b2 = 1 - alpha * A
            a0 = 1 + alpha / A; a1 = -2 * cw; a2 = 1 - alpha / A
        case .lowShelf:
            let s = 2 * A.squareRoot() * alpha
            b0 = A * ((A + 1) - (A - 1) * cw + s); b1 = 2 * A * ((A - 1) - (A + 1) * cw)
            b2 = A * ((A + 1) - (A - 1) * cw - s)
            a0 = (A + 1) + (A - 1) * cw + s; a1 = -2 * ((A - 1) + (A + 1) * cw)
            a2 = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let s = 2 * A.squareRoot() * alpha
            b0 = A * ((A + 1) + (A - 1) * cw + s); b1 = -2 * A * ((A - 1) + (A + 1) * cw)
            b2 = A * ((A + 1) + (A - 1) * cw - s)
            a0 = (A + 1) - (A - 1) * cw + s; a1 = 2 * ((A - 1) - (A + 1) * cw)
            a2 = (A + 1) - (A - 1) * cw - s
        }
        return J37BiquadCoefficients(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
    }

    /// Linear magnitude at one frequency.
    func magnitude(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2.0 * J37Math.pi * frequency / sampleRate
        let c1 = cos(w), s1 = sin(w), c2 = cos(2 * w), s2 = sin(2 * w)
        let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
        let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
        return ((nr * nr + ni * ni) / max(dr * dr + di * di, 1e-300)).squareRoot()
    }
}

/// Transposed direct form II, double state.
struct J37Biquad {
    var c = J37BiquadCoefficients()
    var z1 = 0.0, z2 = 0.0
    mutating func reset() { z1 = 0; z2 = 0 }
    @inline(__always) mutating func process(_ x: Double) -> Double {
        let y = c.b0 * x + z1
        z1 = c.b1 * x - c.a1 * y + z2
        z2 = c.b2 * x - c.a2 * y
        return y
    }
}

/// One-pole glide.
struct J37Smoother {
    var value = 0.0, target = 0.0, coefficient = 0.0
    static func coefficient(seconds: Double, rate: Double) -> Double {
        seconds <= 0 || rate <= 0 ? 0 : exp(-1.0 / (seconds * rate))
    }
    mutating func snap(_ v: Double) { value = v; target = v }
    @inline(__always) mutating func next() -> Double { value = target + (value - target) * coefficient; return value }
}

/// A straight ramp that lands exactly on its target (so off is zero).
struct J37Ramp {
    var value = 0.0, target = 0.0, step = 0.0
    mutating func snap(_ v: Double) { value = v; target = v }
    @inline(__always) mutating func next() -> Double {
        if value < target { value = min(target, value + step) } else if value > target { value = max(target, value - step) }
        return value
    }
}

/// The linear-phase half-band low-pass of each 2× stage (49 taps, Kaiser β 8, unity DC).
/// A value type over its own history buffer (`make` allocates, `free` releases), so the audio
/// thread mutates it without any exclusivity checks.
struct J37HalfBand {
    static let taps = 49
    static let delay = (taps - 1) / 2

    /// Reversed coefficients (newest sample first in the history walk), shared by every stage.
    static let reversed: UnsafeMutablePointer<Float> = {
        let n = taps, d = delay
        func besselI0(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<30 { term *= (x / Double(2 * k)) * (x / Double(2 * k)); sum += term }
            return sum
        }
        let beta = 8.0
        let den = besselI0(beta)
        var c = [Float](repeating: 0, count: n)
        var total = 0.0
        for i in 0..<n {
            let m = i - d
            let sinc = m == 0 ? 0.5 : sin(J37Math.pi * Double(m) / 2.0) / (J37Math.pi * Double(m))
            let r = 2.0 * Double(i) / Double(n - 1) - 1.0
            let window = besselI0(beta * max(0.0, 1 - r * r).squareRoot()) / den
            c[i] = Float(sinc * window)
            total += Double(c[i])
        }
        for i in 0..<n { c[i] = Float(Double(c[i]) / total) }
        let p = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n { p[i] = c[n - 1 - i] }
        return p
    }()

    private var history: UnsafeMutablePointer<Float>
    private var position = 0

    static func make() -> J37HalfBand {
        let h = UnsafeMutablePointer<Float>.allocate(capacity: 2 * taps)
        h.initialize(repeating: 0, count: 2 * taps)
        _ = reversed
        return J37HalfBand(history: h)
    }
    private init(history: UnsafeMutablePointer<Float>) { self.history = history }
    func free() { history.deallocate() }

    mutating func reset() { history.update(repeating: 0, count: 2 * J37HalfBand.taps); position = 0 }

    @inline(__always) mutating func upsample(_ x: Float) -> (Float, Float) {
        let a = push(2.0 * x)
        let b = push(0)
        return (a, b)
    }

    @inline(__always) mutating func downsample(_ x0: Float, _ x1: Float) -> Float {
        let y = push(x0)
        _ = push(x1)
        return y
    }

    @inline(__always) private mutating func push(_ x: Float) -> Float {
        let n = J37HalfBand.taps
        history[position] = x
        history[position + n] = x
        position = position + 1 == n ? 0 : position + 1
        // A half-band filter's taps are zero at every even distance from the centre: only the
        // odd taps and the centre are summed.
        let h = history + position
        let k = J37HalfBand.reversed
        var acc: Float = 0
        var i = 1
        while i < n { acc += k[i] * h[i]; i += 2 }
        return acc + k[J37HalfBand.delay] * h[J37HalfBand.delay]
    }
}

/// Whole-sample delay line (the dry path), sized once.
struct J37IntegerDelay {
    private var buffer: UnsafeMutablePointer<Float>
    private let size: Int
    private var position = 0
    init(maxDelay: Int) {
        size = maxDelay + 1
        buffer = .allocate(capacity: size)
        buffer.initialize(repeating: 0, count: size)
    }
    func free() { buffer.deallocate() }
    mutating func reset() { buffer.update(repeating: 0, count: size); position = 0 }
    @inline(__always) mutating func process(_ x: Float, _ delay: Int) -> Float {
        buffer[position] = x
        var read = position - delay
        if read < 0 { read += size }
        let y = buffer[read]
        position = position + 1 == size ? 0 : position + 1
        return y
    }
}

/// 4-point cubic Hermite read at a fractional lag behind `write`.
@inline(__always) func j37ReadHermite(_ buffer: UnsafePointer<Float>, _ size: Int, _ write: Int, _ lag: Double) -> Float {
    let position = Double(write) - lag
    let fl = position.rounded(.down)
    let t = position - fl
    var i1 = Int(fl) % size
    if i1 < 0 { i1 += size }
    let i0 = (i1 - 1 + size) % size, i2 = (i1 + 1) % size, i3 = (i1 + 2) % size
    let y0 = Double(buffer[i0]), y1 = Double(buffer[i1]), y2 = Double(buffer[i2]), y3 = Double(buffer[i3])
    let c1 = 0.5 * (y2 - y0)
    let c2 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3
    let c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
    return Float(((c3 * t + c2) * t + c1) * t + y1)
}

// MARK: Voicings (every switch position; retune here, nowhere else)

enum J37Voice {
    struct Formula { let inputScale, coercivity, interDomain, reversibility, midEmphasisDB: Double }
    /// Hot (grainy, extra 1–8 kHz distortion), Warm, Clean (flattest; the default).
    static let formulas: [Formula] = [
        Formula(inputScale: 5.5, coercivity: 1.40, interDomain: 0.032, reversibility: 0.78, midEmphasisDB: 4.0),
        Formula(inputScale: 4.0, coercivity: 1.00, interDomain: 0.026, reversibility: 0.88, midEmphasisDB: 1.5),
        Formula(inputScale: 3.0, coercivity: 0.60, interDomain: 0.020, reversibility: 0.95, midEmphasisDB: 0.0),
    ]

    struct Speed {
        let ips, bumpHz, bumpDB, bumpQ, lowCutHz, highLossHz, emphasisHz, emphasisDB: Double
        let hissHighPassHz, hissLowPassHz, hissOffsetDB, distortionScale, wowDepthScale, wowRateScale, flutterDepthScale: Double
    }
    /// 7.5 ips (early roll-off, strong low bump, most hiss), 15 ips (flattest), 30 ips (least hiss, bump higher).
    static let speeds: [Speed] = [
        Speed(ips: 7.5, bumpHz: 50, bumpDB: 3.0, bumpQ: 1.1, lowCutHz: 22, highLossHz: 10000, emphasisHz: 2000, emphasisDB: 8,
              hissHighPassHz: 150, hissLowPassHz: 8000, hissOffsetDB: 3, distortionScale: 1.25, wowDepthScale: 1.5, wowRateScale: 0.6, flutterDepthScale: 1.4),
        Speed(ips: 15, bumpHz: 65, bumpDB: 1.8, bumpQ: 1.0, lowCutHz: 28, highLossHz: 18000, emphasisHz: 3500, emphasisDB: 6,
              hissHighPassHz: 300, hissLowPassHz: 16000, hissOffsetDB: 0, distortionScale: 1.0, wowDepthScale: 1.0, wowRateScale: 1.0, flutterDepthScale: 1.0),
        Speed(ips: 30, bumpHz: 120, bumpDB: 1.2, bumpQ: 0.9, lowCutHz: 55, highLossHz: 0, emphasisHz: 6000, emphasisDB: 4,
              hissHighPassHz: 600, hissLowPassHz: 22000, hissOffsetDB: -4, distortionScale: 0.75, wowDepthScale: 0.7, wowRateScale: 1.3, flutterDepthScale: 0.7),
    ]

    static let maxReversibility = 0.985

    struct Bias { let drive, reversibility, highShelfDB: Double }
    static let bias: [Bias] = [
        Bias(drive: 1.00, reversibility: 0.00, highShelfDB: 0.0),
        Bias(drive: 0.85, reversibility: 0.03, highShelfDB: -1.5),
        Bias(drive: 0.75, reversibility: 0.05, highShelfDB: -3.0),
    ]

    struct Color { let tubeDrive, tubeAsymmetry, tubeHardness, extraHighLossDB, extraCompression: Double }
    static let colors: [Color] = [
        Color(tubeDrive: 0.6, tubeAsymmetry: 0.10, tubeHardness: 0.0, extraHighLossDB: 0.0, extraCompression: 1.00),
        Color(tubeDrive: 1.0, tubeAsymmetry: 0.35, tubeHardness: 0.0, extraHighLossDB: -0.8, extraCompression: 1.05),
        Color(tubeDrive: 1.0, tubeAsymmetry: 0.25, tubeHardness: 0.2, extraHighLossDB: -2.5, extraCompression: 1.25),
        Color(tubeDrive: 1.8, tubeAsymmetry: 0.30, tubeHardness: 0.6, extraHighLossDB: -0.5, extraCompression: 1.15),
    ]

    /// The two inner head tracks (deviations at 15 ips, doubled at 7.5 ips).
    struct Track { let highLossScale, bumpOffsetDB, saturationScale, azimuthMicroseconds, hissOffsetDB: Double }
    static let tracks: [Track] = [
        Track(highLossScale: 1.00, bumpOffsetDB: 0.0, saturationScale: 1.00, azimuthMicroseconds: 0.0, hissOffsetDB: 0.0),
        Track(highLossScale: 0.96, bumpOffsetDB: 0.3, saturationScale: 1.04, azimuthMicroseconds: 4.0, hissOffsetDB: 0.5),
    ]

    /// Which track each output side plays: Track 2 + 3 is Track 2 left, Track 3 right.
    static func track(setting: Int, channel: Int) -> Int {
        switch setting {
        case J37Switch.tracks2: return 0
        case J37Switch.tracks3: return 1
        default: return channel == 0 ? 0 : 1
        }
    }
    static func trackDeviationScale(_ speed: Int) -> Double { speed == J37Switch.speed7_5 ? 2.0 : 1.0 }

    static let wowMaxDeviation = 0.03, flutterMaxDeviation = 0.015
    static let wowNominalHz = 0.6, flutterNominalHz = 11.0
    static let flutterMaxAmplitudeDB = 1.5

    static func depthToDeviation(_ percent: Double, _ maximum: Double) -> Double { maximum * min(max(percent / 100, 0), 1) }
    static func rateToHz(_ control: Double, _ nominal: Double) -> Double { nominal * pow(2.0, 2.0 * control / 50) }
    static func wowRateHz(_ control: Double, _ speed: Int) -> Double { rateToHz(control, wowNominalHz) * speeds[speed].wowRateScale }
    static func flutterRateHz(_ control: Double) -> Double { rateToHz(control, flutterNominalHz) }

    /// Delay FDBK and LEVEL percents are power.
    static func powerPercentToGain(_ percent: Double) -> Double { (max(percent, 0) / 100).squareRoot() }

    static let nominalHissDBFS = -70.0
    static let saturationTapeDriveDB = 20.0
    static let saturationCurve = 0.42
    static func saturationAmount(_ control: Double) -> Double { pow(min(max(control / 30, 0), 1), saturationCurve) }

    static let stereoOffsetMaxSeconds = 0.0005, stereoOffsetMaxPhase = 0.25
}

// MARK: Tape, valve, hiss

struct J37HysteresisParameters { var coercivity = 1.23, interDomain = 0.026, reversibility = 0.17 }

/// Magnetic hysteresis (the classic domain-wall model, normalised), one midpoint step per sample.
struct J37Hysteresis {
    private var m = 0.0, hPrevious = 0.0, direction = 1.0

    mutating func reset() { m = 0; hPrevious = 0; direction = 1 }

    @inline(__always) mutating func process(_ h: Double, _ p: J37HysteresisParameters) -> Double {
        let dh = h - hPrevious
        if dh > 0 { direction = 1 } else if dh < 0 { direction = -1 }
        let k1 = slope(hPrevious, m, p) * dh
        let k2 = slope(hPrevious + 0.5 * dh, m + 0.5 * k1, p) * dh
        var next = m + k2
        if !next.isFinite { next = 0 }
        next = min(max(next, -1.2), 1.2)
        m = next
        hPrevious = h
        return m
    }

    /// The Langevin curve and its slope (series forms near zero, where coth cancels).
    /// The slope uses coth² − 1 = 1 / sinh², so one tanh serves both.
    @inline(__always) private func slope(_ h: Double, _ m: Double, _ p: J37HysteresisParameters) -> Double {
        let q = h + p.interDomain * m
        let anhysteretic: Double, dL: Double
        if abs(q) < 1e-3 {
            anhysteretic = q / 3.0 - q * q * q / 45.0
            dL = 1.0 / 3.0 - q * q / 15.0
        } else {
            let coth = 1.0 / tanh(q)
            anhysteretic = coth - 1.0 / q
            dL = 1.0 / (q * q) - (coth * coth - 1.0)
        }
        let pull = anhysteretic - m
        let c = p.reversibility
        let dM = pull * direction > 0 ? 1.0 : 0.0
        var denominator = (1.0 - c) * direction * p.coercivity - p.interDomain * pull
        if abs(denominator) < 1e-3 { denominator = denominator < 0 ? -1e-3 : 1e-3 }
        let irreversible = (1.0 - c) * dM * pull / denominator
        let numerator = irreversible + c * dL
        var outer = 1.0 - c * p.interDomain * dL
        if outer < 1e-3 { outer = 1e-3 }
        return numerator / outer
    }
}

/// The valve record amplifier: asymmetric soft clip, unity small-signal gain.
enum J37Tube {
    @inline(__always) static func process(_ x: Double, _ drive: Double, _ asymmetry: Double, _ hardness: Double) -> Double {
        let t0 = tanh(asymmetry)
        return process(x, drive, asymmetry, hardness, t0: t0, slope0: 1.0 - t0 * t0)
    }
    /// The same with tanh(asymmetry) and its slope worked out once (they change only with the voicing).
    @inline(__always) static func process(_ x: Double, _ drive: Double, _ asymmetry: Double, _ hardness: Double,
                                          t0: Double, slope0: Double) -> Double {
        if drive < 1e-4 { return x }
        let soft = (tanh(drive * x + asymmetry) - t0) / slope0
        let hard = soft - hardness * 0.15 * soft * soft * soft
        return hard / drive
    }
}

/// xorshift32, uniform in [-1, 1).
struct J37Random {
    var state: UInt32 = 0x9E3779B9
    mutating func seed(_ s: UInt32) { state = s != 0 ? s : 0x9E3779B9 }
    @inline(__always) mutating func bipolar() -> Double {
        state ^= state << 13; state ^= state >> 17; state ^= state << 5
        return Double(state) * (2.0 / 4294967296.0) - 1.0
    }
}

/// A smooth random curve in [-1, 1]: a raised-cosine move to a new random value every 1/hz s.
/// The cosine turns by a fixed step each sample (worked out once per rate) and is set exactly at
/// the start of every move, so it costs no cosine per sample.
struct J37RandomCurve {
    var random = J37Random()
    var phase = 0.0, from = 0.0, to = 0.0, value = 0.0
    private var cosine = 1.0, sine = 0.0              // cos and sin of π × phase
    private var stepHz = -1.0, stepCos = 1.0, stepSin = 0.0

    mutating func reset(_ seed: UInt32) {
        random.seed(seed); phase = 0; from = 0; to = 0; value = 0
        cosine = 1; sine = 0; stepHz = -1
    }

    @inline(__always) mutating func step(_ hz: Double, _ sampleRate: Double) {
        let increment = hz / sampleRate
        phase += increment
        if phase >= 1 {
            phase -= phase.rounded(.down); from = to; to = random.bipolar()
            cosine = cos(J37Math.pi * phase); sine = sin(J37Math.pi * phase)
        } else {
            if hz != stepHz { stepHz = hz; stepCos = cos(J37Math.pi * increment); stepSin = sin(J37Math.pi * increment) }
            let c = cosine * stepCos - sine * stepSin
            sine = sine * stepCos + cosine * stepSin
            cosine = c
        }
        value = from + (to - from) * 0.5 * (1.0 - cosine)
    }
}

/// Tape hiss (band-limited per speed) plus modulation noise that rises with the signal.
struct J37Hiss {
    private var random = J37Random()
    private var highPass = J37Biquad(), lowPass = J37Biquad()
    private var envelope = 0.0, envelopeCoefficient = 0.0

    mutating func seed(_ s: UInt32) { random.seed(s) }
    mutating func reset() { highPass.reset(); lowPass.reset(); envelope = 0 }
    mutating func update(_ highPassHz: Double, _ lowPassHz: Double, _ sampleRate: Double) {
        highPass.c = .design(.highpass, highPassHz, 0.7071, 0, sampleRate)
        lowPass.c = .design(.lowpass, lowPassHz, 0.7071, 0, sampleRate)
        envelopeCoefficient = J37Smoother.coefficient(seconds: 0.005, rate: sampleRate)
    }
    @inline(__always) mutating func process(_ signal: Double, _ hissGain: Double, _ normaliser: Double) -> Double {
        let band = lowPass.process(highPass.process(random.bipolar()))
        envelope = abs(signal) + (envelope - abs(signal)) * envelopeCoefficient
        return band * normaliser * (hissGain + 0.016 * envelope)
    }
}

/// The playback head: DC block, low cut, head bump, gap loss, bias and colour shelves.
struct J37Head {
    struct Settings {
        var lowCutHz = 28.0, bumpHz = 65.0, bumpDB = 1.8, bumpQ = 1.0, highLossHz = 18000.0
        var highLossAmount = 1.0, modern = 0.0, biasShelfDB = 0.0, colorShelfDB = 0.0
    }
    private var dcBlock = J37Biquad(), lowCut = J37Biquad(), bump = J37Biquad(), highLoss = J37Biquad()
    private var biasShelf = J37Biquad(), colorShelf = J37Biquad()
    private var lowCutAmount = 1.0, highLossAmount = 1.0

    mutating func reset() {
        dcBlock.reset(); lowCut.reset(); bump.reset(); highLoss.reset(); biasShelf.reset(); colorShelf.reset()
    }
    mutating func update(_ s: Settings, _ sampleRate: Double) {
        dcBlock.c = .design(.highpass, 5.0, 0.7071, 0, sampleRate)
        lowCut.c = .design(.highpass, s.lowCutHz, 0.7071, 0, sampleRate)
        bump.c = .design(.peak, s.bumpHz, s.bumpQ, s.bumpDB, sampleRate)
        highLoss.c = .design(.lowpass, s.highLossHz > 0 ? s.highLossHz : sampleRate * 0.45, 0.7071, 0, sampleRate)
        biasShelf.c = .design(.highShelf, 10000, 0.7071, s.biasShelfDB, sampleRate)
        colorShelf.c = .design(.highShelf, 6000, 0.7071, s.colorShelfDB, sampleRate)
        lowCutAmount = 1.0 - s.modern
        highLossAmount = s.highLossAmount * (1.0 - s.modern)
    }
    @inline(__always) mutating func process(_ x: Double) -> Double {
        let dcFree = dcBlock.process(x)
        let cut = lowCut.process(dcFree)
        var y = dcFree + lowCutAmount * (cut - dcFree)
        y = bump.process(y)
        let lost = highLoss.process(y)
        y += highLossAmount * (lost - y)
        y = biasShelf.process(y)
        return colorShelf.process(y)
    }
}

// MARK: Transport (wow, flutter, offsets) at play speed

struct J37Transport {
    struct Settings {
        var ips = 15.0
        var wowHz = 0.6, wowDeviation = 0.001
        var flutterHz = 11.0, flutterDeviation = 0.0002
        var flutterAmplitudeFraction = 0.0
        var stereoOffset = 0.0
        var azimuthSeconds = (0.0, 0.0)
    }

    static let interpolationLagSamples = 1
    // Wow: capstan, the two reels and slow drift; flutter: capstan, roller, random, scrape.
    static let wowCapstanShare = 0.6
    static let wowSupplyReelShare = 0.15, wowSupplyReelRatio = 0.37
    static let wowTakeUpReelShare = 0.10, wowTakeUpReelRatio = 0.23
    static let wowDriftShare = 0.15, wowDriftRatio = 0.8
    static let flutterCapstanShare = 0.45
    static let flutterRollerShare = 0.25, flutterRollerRatio = 2.7
    static let flutterRandomShare = 0.2, flutterRandomRatio = 2.0
    static let flutterScrapeShare = 0.1, flutterScrapeHz = 3000.0
    static let wowPeakCalibration = 1.23, flutterPeakCalibration = 1.35
    static let wowLagSpan = 2 * (wowCapstanShare + wowSupplyReelShare / wowSupplyReelRatio
                                 + wowTakeUpReelShare / wowTakeUpReelRatio + 2 * wowDriftShare / wowDriftRatio)
    static let wowLagBudgetSeconds = 0.22
    static let headroomSeconds = 0.25
    static let offsetGlideSeconds = 0.05, depthGlideSeconds = 0.05, depthPitchSlew = 0.03
    static let wowLagMean = wowLagSpan / 2
    static let flutterLagMean = flutterCapstanShare + flutterRollerShare / flutterRollerRatio + 2 * flutterRandomShare / flutterRandomRatio

    private let sampleRate: Double
    private let size: Int
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private var write = 0
    private var settings = Settings()
    private var wowPhase = 0.0, supplyReelPhase = 0.0, takeUpReelPhase = 0.0, flutterPhase = 0.0, rollerPhase = 0.0
    /// The five wobbles as turning phasors (sin, cos of 2π × phase), stepped by a fixed rotation
    /// per sample and set exactly from their phases every `resyncFrames`, so no sine per sample.
    private var osc = [J37Phasor](repeating: J37Phasor(), count: 5)
    private var oscHz = (-1.0, -1.0)
    private var offsetPhasor = (sin: 0.0, cos: 1.0), offsetPhase = 0.0
    private var resync = 0
    private static let resyncFrames = 1024
    private var wowDrift = J37RandomCurve(), flutterRandom = J37RandomCurve(), scrape = J37RandomCurve()
    private var offset = (0.0, 0.0), targetOffset = (0.0, 0.0)
    private let offsetCoefficient: Double, depthCoefficient: Double
    private var wowAmplitude = 0.0, flutterAmplitude = 0.0
    private var snapDepthsNext = false

    init(sampleRate rate: Double) {
        sampleRate = rate
        size = Int(Self.headroomSeconds * rate) + 8
        left = .allocate(capacity: size); right = .allocate(capacity: size)
        left.initialize(repeating: 0, count: size); right.initialize(repeating: 0, count: size)
        offsetCoefficient = J37Smoother.coefficient(seconds: Self.offsetGlideSeconds, rate: rate)
        depthCoefficient = J37Smoother.coefficient(seconds: Self.depthGlideSeconds, rate: rate)
        reset()
    }
    func free() { left.deallocate(); right.deallocate() }

    mutating func reset() {
        left.update(repeating: 0, count: size); right.update(repeating: 0, count: size)
        write = 0
        wowPhase = 0; supplyReelPhase = 0; takeUpReelPhase = 0; flutterPhase = 0; rollerPhase = 0
        wowDrift.reset(0xA5A5F00D); flutterRandom.reset(0x5EED1234); scrape.reset(0x0BADCAFE)
        offset = (0, 0); targetOffset = (0, 0)
        wowAmplitude = 0; flutterAmplitude = 0
        oscHz = (-1, -1)
        resync = 0
        syncPhasors()
    }

    private var phases: [Double] { [wowPhase, supplyReelPhase, takeUpReelPhase, flutterPhase, rollerPhase] }

    /// Sets every phasor exactly from its phase.
    private mutating func syncPhasors() {
        let ph = phases
        for i in 0..<5 { osc[i].s = sin(2 * J37Math.pi * ph[i]); osc[i].c = cos(2 * J37Math.pi * ph[i]) }
    }

    mutating func snapDepths() { snapDepthsNext = true }

    mutating func setSettings(_ s: Settings) {
        settings = s
        if s.wowHz != oscHz.0 || s.flutterHz != oscHz.1 {
            oscHz = (s.wowHz, s.flutterHz)
            let rates = [s.wowHz, s.wowHz * Self.wowSupplyReelRatio, s.wowHz * Self.wowTakeUpReelRatio,
                         s.flutterHz, s.flutterHz * Self.flutterRollerRatio]
            for i in 0..<5 { osc[i].setStep(2 * J37Math.pi * rates[i] / sampleRate) }
        }
        let phase = s.stereoOffset * J37Voice.stereoOffsetMaxPhase
        if phase != offsetPhase {
            offsetPhase = phase
            offsetPhasor = (sin(2 * J37Math.pi * phase), cos(2 * J37Math.pi * phase))
        }
        targetOffset = (s.azimuthSeconds.0 * sampleRate,
                        (s.stereoOffset * J37Voice.stereoOffsetMaxSeconds + s.azimuthSeconds.1) * sampleRate)
    }

    @inline(__always) private func turned(_ phase: Double, _ hz: Double) -> Double {
        let p = phase + hz / sampleRate
        return p - p.rounded(.down)
    }

    /// Moves the tape one sample; call once per frame after `process`.
    @inline(__always) mutating func advance() {
        wowPhase = turned(wowPhase, settings.wowHz)
        supplyReelPhase = turned(supplyReelPhase, settings.wowHz * Self.wowSupplyReelRatio)
        takeUpReelPhase = turned(takeUpReelPhase, settings.wowHz * Self.wowTakeUpReelRatio)
        flutterPhase = turned(flutterPhase, settings.flutterHz)
        rollerPhase = turned(rollerPhase, settings.flutterHz * Self.flutterRollerRatio)
        resync += 1
        if resync >= Self.resyncFrames { resync = 0; syncPhasors() } else { for i in 0..<5 { osc[i].turn() } }
        wowDrift.step(settings.wowHz * Self.wowDriftRatio, sampleRate)
        flutterRandom.step(settings.flutterHz * Self.flutterRandomRatio, sampleRate)
        scrape.step(Self.flutterScrapeHz, sampleRate)
        let wowTarget = min(Self.wowPeakCalibration * settings.wowDeviation * sampleRate / (2 * J37Math.pi * settings.wowHz),
                            Self.wowLagBudgetSeconds * sampleRate / Self.wowLagSpan)
        let flutterTarget = Self.flutterPeakCalibration * settings.flutterDeviation * sampleRate / (2 * J37Math.pi * settings.flutterHz)
        if snapDepthsNext {
            wowAmplitude = wowTarget; flutterAmplitude = flutterTarget
        } else {
            let wl = Self.depthPitchSlew / Self.wowLagMean, fl = Self.depthPitchSlew / Self.flutterLagMean
            wowAmplitude += min(max((wowTarget - wowAmplitude) * (1 - depthCoefficient), -wl), wl)
            flutterAmplitude += min(max((flutterTarget - flutterAmplitude) * (1 - depthCoefficient), -fl), fl)
        }
        snapDepthsNext = false
        offset.0 = targetOffset.0 + (offset.0 - targetOffset.0) * offsetCoefficient
        offset.1 = targetOffset.1 + (offset.1 - targetOffset.1) * offsetCoefficient
        write = write + 1 == size ? 0 : write + 1
    }

    /// The five wobble sines (capstan, two reels, flutter capstan, roller), right side moved by
    /// ST Offset's phase when it is set.
    @inline(__always) private func sines(offset: Bool) -> (Double, Double, Double, Double, Double) {
        @inline(__always) func at(_ i: Int) -> Double {
            offset ? osc[i].s * offsetPhasor.cos + osc[i].c * offsetPhasor.sin : osc[i].s
        }
        return (at(0), at(1), at(2), at(3), at(4))
    }

    /// One side's play-head read, given its sines.
    @inline(__always) private func read(_ buffer: UnsafeMutablePointer<Float>, _ s: (Double, Double, Double, Double, Double), _ off: Double) -> Float {
        let scrapeAmplitude = 2 * Self.flutterScrapeShare * flutterAmplitude * settings.flutterHz / Self.flutterScrapeHz
        let wowLag = wowAmplitude * (Self.wowCapstanShare * (1.0 + s.0)
            + Self.wowSupplyReelShare / Self.wowSupplyReelRatio * (1.0 + s.1)
            + Self.wowTakeUpReelShare / Self.wowTakeUpReelRatio * (1.0 + s.2)
            + 2 * Self.wowDriftShare / Self.wowDriftRatio * (1.0 + wowDrift.value))
        let flutterSines = Self.flutterCapstanShare * s.3 + Self.flutterRollerShare * s.4
        let flutterLag = flutterAmplitude * (Self.flutterCapstanShare * (1.0 + s.3)
            + Self.flutterRollerShare / Self.flutterRollerRatio * (1.0 + s.4)
            + 2 * Self.flutterRandomShare / Self.flutterRandomRatio * (1.0 + flutterRandom.value))
            + scrapeAmplitude * (1.0 + scrape.value)
        let lag = Double(Self.interpolationLagSamples) + wowLag + flutterLag + off
        let y = Double(j37ReadHermite(buffer, size, write, lag))
        let flutterShape = flutterSines + Self.flutterRandomShare * flutterRandom.value + Self.flutterScrapeShare * scrape.value
        let am = 1.0 + settings.flutterAmplitudeFraction * flutterShape
        return Float(y * am)
    }

    /// Writes this frame's input and returns what the play heads read (right is 0 for mono).
    /// Both sides share one set of sines unless ST Offset moves the right side's phase.
    @inline(__always) mutating func process(_ inL: Float, _ inR: Float, channels: Int) -> (Float, Float) {
        left[write] = inL
        let s0 = sines(offset: false)
        let outL = read(left, s0, offset.0)
        guard channels == 2 else { return (outL, 0) }
        right[write] = inR
        let s1 = offsetPhase == 0 ? s0 : sines(offset: true)
        return (outL, read(right, s1, offset.1))
    }
}

/// A sine and cosine turning by a fixed angle each sample.
struct J37Phasor {
    var s = 0.0, c = 1.0
    private var ds = 0.0, dc = 1.0
    mutating func setStep(_ angle: Double) { ds = sin(angle); dc = cos(angle) }
    @inline(__always) mutating func turn() {
        let ns = s * dc + c * ds
        c = c * dc - s * ds
        s = ns
    }
}

// MARK: Tape echo

struct J37Delay {
    struct Settings {
        var mode = J37Switch.delaySlap
        var timeSeconds = (0.184, 0.184)
        var feedback = 0.3
        var modDepth = 0.0, modHz = 0.3
        var highPassHz = 0.0, lowPassHz = 0.0     // 0 = that filter off
    }

    static let maxSeconds = 2.0
    static let timeGlideSeconds = 0.08
    static let maxModulationSeconds = 0.005
    static let loopWobbleShare = 0.6
    static let repeatSaturation = 0.8
    static let slapLowCutHz = 150.0, slapHighCutHz = 4500.0, slapSaturation = 2.0, slapReferenceHz = 1000.0
    static let pingPongInputGain = 1.4142135623730951

    private let sampleRate: Double
    private let size: Int
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    private var highPass = (J37Biquad(), J37Biquad()), lowPass = (J37Biquad(), J37Biquad())
    private var slapLowCut = (J37Biquad(), J37Biquad()), slapHighCut = (J37Biquad(), J37Biquad())
    private let slapGain: Double
    private var time = (-1.0, -1.0)
    private let glideCoefficient: Double
    private var phase = 0.0
    private var write = 0
    private var settings = Settings()

    init(sampleRate rate: Double) {
        sampleRate = rate
        size = Int((Self.maxSeconds + Self.maxModulationSeconds * 2) * rate) + 8
        left = .allocate(capacity: size); right = .allocate(capacity: size)
        left.initialize(repeating: 0, count: size); right.initialize(repeating: 0, count: size)
        glideCoefficient = J37Smoother.coefficient(seconds: Self.timeGlideSeconds, rate: rate)
        let low = J37BiquadCoefficients.design(.highpass, Self.slapLowCutHz, 0.7071, 0, rate)
        let high = J37BiquadCoefficients.design(.lowpass, Self.slapHighCutHz, 0.7071, 0, rate)
        slapGain = 1.0 / (low.magnitude(at: Self.slapReferenceHz, sampleRate: rate) * high.magnitude(at: Self.slapReferenceHz, sampleRate: rate))
        slapLowCut.0.c = low; slapLowCut.1.c = low; slapHighCut.0.c = high; slapHighCut.1.c = high
        reset()
    }
    func free() { left.deallocate(); right.deallocate() }

    mutating func reset() {
        left.update(repeating: 0, count: size); right.update(repeating: 0, count: size)
        highPass.0.reset(); highPass.1.reset(); lowPass.0.reset(); lowPass.1.reset()
        slapLowCut.0.reset(); slapLowCut.1.reset(); slapHighCut.0.reset(); slapHighCut.1.reset()
        time = (-1, -1)
        write = 0; phase = 0
    }

    mutating func setSettings(_ s: Settings) {
        settings = s
        let hp = s.highPassHz > 0 ? J37BiquadCoefficients.design(.highpass, s.highPassHz, 0.7071, 0, sampleRate) : J37BiquadCoefficients()
        let lp = s.lowPassHz > 0 ? J37BiquadCoefficients.design(.lowpass, s.lowPassHz, 0.7071, 0, sampleRate) : J37BiquadCoefficients()
        highPass.0.c = hp; highPass.1.c = hp; lowPass.0.c = lp; lowPass.1.c = lp
        if time.0 < 0 { time.0 = s.timeSeconds.0 * sampleRate }
        if time.1 < 0 { time.1 = s.timeSeconds.1 * sampleRate }
    }

    /// One frame: `in` is what enters the loop (already gated by Delay on / off); returns the echoes.
    @inline(__always) mutating func process(_ inL: Double, _ inR: Double, channels: Int) -> (Double, Double) {
        phase += settings.modHz / sampleRate
        phase -= phase.rounded(.down)
        let mode = settings.mode
        let e0 = echo(0, mode)
        let e1 = channels == 2 ? echo(1, mode) : 0
        let fb = mode == J37Switch.delaySlap ? 0.0 : settings.feedback
        if channels == 2 && mode == J37Switch.delayPingPong {
            let mono = Self.pingPongInputGain * 0.5 * (inL + inR)
            left[write] = Float(mono + fb * e1)
            right[write] = Float(fb * e0)
        } else {
            left[write] = Float(inL + fb * e0)
            if channels == 2 { right[write] = Float(inR + fb * e1) }
        }
        write = write + 1 == size ? 0 : write + 1
        return (e0, e1)
    }

    @inline(__always) private mutating func echo(_ c: Int, _ mode: Int) -> Double {
        let target = (c == 0 ? settings.timeSeconds.0 : settings.timeSeconds.1) * sampleRate
        var t = c == 0 ? time.0 : time.1
        t = target + (t - target) * glideCoefficient
        if c == 0 { time.0 = t } else { time.1 = t }
        let swing = min(0.5 * t, Self.maxModulationSeconds * sampleRate)
        var depth = settings.modDepth
        if mode == J37Switch.delayLoop { depth = max(depth, Self.loopWobbleShare) }
        let angle = 2 * J37Math.pi * (phase + (c == 1 ? 0.25 : 0.0))
        let lag = max(2.0, t + depth * swing * sin(angle))
        let y = Double(j37ReadHermite(c == 0 ? left : right, size, write, lag))
        let toned: Double
        if c == 0 { toned = lowPass.0.process(highPass.0.process(y)) } else { toned = lowPass.1.process(highPass.1.process(y)) }
        if mode == J37Switch.delaySlap {
            let band = c == 0 ? slapHighCut.0.process(slapLowCut.0.process(toned)) : slapHighCut.1.process(slapLowCut.1.process(toned))
            return tanh(Self.slapSaturation * slapGain * band) / Self.slapSaturation
        }
        return tanh(Self.repeatSaturation * toned) / Self.repeatSaturation
    }
}

// MARK: Calibration tables (constant: measured once, shared by every engine)

/// The tape model's small-signal gain per formula and bias, and how much the valve and the tape
/// compress a sine at each level (the drive compensation makes that up). Rate-independent.
final class J37Calibration {
    static let shared = J37Calibration()

    static let points = 61
    static let minPeak = 1e-3, maxPeak = 1e3
    /// tapeGain[formula * 3 + bias]
    let tapeGain: [Double]
    /// tube[colour * points + i]
    let tube: [Double]
    /// tape[(formula * 3 + bias) * points + i]
    let tape: [Double]

    static func parameters(formula f: Int, bias b: Int) -> J37HysteresisParameters {
        J37HysteresisParameters(coercivity: J37Voice.formulas[f].coercivity, interDomain: J37Voice.formulas[f].interDomain,
                                reversibility: min(J37Voice.maxReversibility, J37Voice.formulas[f].reversibility + J37Voice.bias[b].reversibility))
    }

    private init() {
        let pi = J37Math.pi
        var gains = [Double](repeating: 1, count: 9)
        for f in 0..<3 {
            for b in 0..<3 {
                let p = Self.parameters(formula: f, bias: b)
                var model = J37Hysteresis()
                var xy = 0.0, xx = 0.0
                let per = 256, cycles = 8
                for n in 0..<(per * cycles) {
                    let h = 0.01 * sin(2 * pi * Double(n) / Double(per))
                    let m = model.process(h, p)
                    if n >= per * (cycles / 2) { xy += h * m; xx += h * h }
                }
                gains[f * 3 + b] = xx > 0 ? xy / xx : 1.0
            }
        }
        tapeGain = gains

        func amplitude(_ s: Double, _ c: Double, _ n: Int) -> Double { n > 0 ? 2.0 * (s * s + c * c).squareRoot() / Double(n) : 0 }
        var tubeTable = [Double](repeating: 1, count: 4 * Self.points)
        var tapeTable = [Double](repeating: 1, count: 9 * Self.points)
        let per = 256, cycles = 6, settle = 2
        for i in 0..<Self.points {
            let peak = Self.minPeak * pow(Self.maxPeak / Self.minPeak, Double(i) / Double(Self.points - 1))
            for c in 0..<4 {
                var s = 0.0, k = 0.0
                for n in 0..<per {
                    let a = 2 * pi * Double(n) / Double(per)
                    let y = J37Tube.process(peak * sin(a), 1.0, J37Voice.colors[c].tubeAsymmetry, J37Voice.colors[c].tubeHardness)
                    s += y * sin(a); k += y * cos(a)
                }
                tubeTable[c * Self.points + i] = amplitude(s, k, per) / peak
            }
            for f in 0..<3 {
                for b in 0..<3 {
                    let p = Self.parameters(formula: f, bias: b)
                    var model = J37Hysteresis()
                    var s = 0.0, k = 0.0, count = 0
                    for n in 0..<(per * cycles) {
                        let a = 2 * pi * Double(n) / Double(per)
                        let m = model.process(peak * sin(a), p)
                        if n >= per * settle { s += m * sin(a); k += m * cos(a); count += 1 }
                    }
                    tapeTable[(f * 3 + b) * Self.points + i] = amplitude(s, k, count) / (peak * gains[f * 3 + b])
                }
            }
        }
        tube = tubeTable
        tape = tapeTable
    }

    /// Linear read of a table row at a peak level (log-spaced grid).
    func lookup(_ table: [Double], row: Int, _ x: Double) -> Double {
        let n = Self.points
        let position = log(max(x, Self.minPeak) / Self.minPeak) / log(Self.maxPeak / Self.minPeak) * Double(n - 1)
        if position >= Double(n - 1) { return table[row * n + n - 1] }
        let i = Int(position)
        let t = position - Double(i)
        return table[row * n + i] + t * (table[row * n + i + 1] - table[row * n + i])
    }
}

// MARK: The engine

/// The owner's handle: settings in, audio through. `prepare` (off the audio thread) builds the
/// working state for a sample rate; `process` runs on one thread at a time.
final class J37TapeEngine {
    /// Latency in samples for an oversampling setting: the half-band filters plus the transport's read lag.
    static func latency(oversampling: Int) -> Int {
        let filters: Int
        switch oversampling {
        case J37Switch.oversampling2x: filters = J37HalfBand.delay
        case J37Switch.oversampling4x: filters = J37HalfBand.delay + J37HalfBand.delay / 2
        default: filters = 0
        }
        return filters + J37Transport.interpolationLagSamples
    }

    /// What the owner wants, by address (read by the next block).
    let targets = UnsafeMutablePointer<Float>.allocate(capacity: J37P.count)
    /// Host bypass: crossfades to the dry signal; echo repeats ring out.
    var bypassed = false
    /// Tempo for SYNC (20…999 BPM, else 120).
    var tempoBPM = 120.0

    private var core: UnsafeMutablePointer<J37Core>?

    init() {
        for i in 0..<J37P.count { targets[i] = J37Params.defaults[i] }
        _ = J37Calibration.shared
    }

    deinit {
        if let core { core.pointee.free(); core.deinitialize(count: 1); core.deallocate() }
        targets.deallocate()
    }

    /// Sets one parameter (clamped).
    func set(_ address: Int, _ value: Float) {
        guard address >= 0, address < J37P.count else { return }
        targets[address] = J37Params.clamp(address, value)
    }

    var prepared: Bool { core != nil }
    var sampleRate: Double { core?.pointee.sampleRate ?? 0 }
    /// Samples the processed signal (and the dry path with it) runs behind the input.
    var latencySamples: Int { core?.pointee.latencySamples ?? 0 }

    /// Off the audio thread: builds every buffer for this rate and 1 or 2 channels, starting clean.
    func prepare(sampleRate rate: Double, channels: Int) {
        if let core { core.pointee.free(); core.deinitialize(count: 1); core.deallocate() }
        let c = UnsafeMutablePointer<J37Core>.allocate(capacity: 1)
        c.initialize(to: J37Core(sampleRate: rate > 0 ? rate : 48000, channels: channels, targets: targets,
                                 bypassed: bypassed, tempo: tempoBPM))
        core = c
    }

    /// Clears the audio state (filters, tape, echo); the settings stay.
    func reset() {
        guard let core else { return }
        core.pointee.bypassed = bypassed
        core.pointee.tempoBPM = tempoBPM
        core.pointee.reset()
    }

    /// Seconds of echo tail after the input stops (0 with the delay off).
    var tailSeconds: Double {
        guard targets[J37P.delayOn] >= 0.5 else { return 0 }
        let feedback = J37Voice.powerPercentToGain(Double(targets[J37P.delayFeedback]))
        let repeats = feedback > 0.001 ? 60 / -J37Math.gainToDb(feedback) : 1
        return min(J37Core.maxTailSeconds, J37Delay.maxSeconds * (repeats + 1))
    }

    /// `frames` of stereo (mono: pass the same pointer twice) through the machine. Output may be
    /// the input (in place).
    @inline(__always)
    func process(inL: UnsafePointer<Float>, inR: UnsafePointer<Float>, outL: UnsafeMutablePointer<Float>,
                 outR: UnsafeMutablePointer<Float>, frames: Int) {
        guard let core, frames > 0 else { return }
        core.pointee.bypassed = bypassed
        core.pointee.tempoBPM = tempoBPM
        core.pointee.process(inL: inL, inR: inR, outL: outL, outR: outR, frames: frames)
    }
}

/// Everything the engine changes while it runs, as one value behind one pointer, so the audio
/// thread mutates it with no exclusivity checks.
struct J37Core {
    static let controlInterval = 32
    static let glideSeconds = 0.005
    static let voicingGlideSeconds = 0.01
    static let switchFadeSeconds = 0.01
    static let oversamplingFadeSeconds = 0.005
    static let speedGlideSeconds = 0.25
    static let maxTubeDrive = 4.0
    static let referenceToneHz = 1000.0
    static let defaultTempo = 120.0
    static let maxTailSeconds = 30.0
    static let delayNoteFractions: [Double] = [1.0 / 96, 1.0 / 64, 1.0 / 48, 1.0 / 32, 1.0 / 24, 1.0 / 16, 1.0 / 12,
                                               1.0 / 8, 1.0 / 6, 1.0 / 4, 1.0 / 3, 1.0 / 2, 1.0]
    static let wowNoteBeats: [Double] = [0.25, 0.5, 1, 2, 4, 8, 16]
    static let flutterNoteBeats: [Double] = [1.0 / 16, 1.0 / 12, 1.0 / 8, 1.0 / 6, 1.0 / 4, 1.0 / 3, 1.0 / 2]

    /// Voicing fields (everything a switch changes, glided together).
    enum V {
        static let tubeDrive = 0, tubeAsymmetry = 1, tubeHardness = 2
        static let tapeScale = 3, coercivity = 4, interDomain = 5, reversibility = 6, tapeGain = 7
        static let emphasisHz = 8, emphasisDB = 9
        static let lowCutHz = 10, bumpHz = 11, bumpDB = 12, bumpQ = 13, highLossHz = 14, highLossAmount = 15
        static let biasShelfDB = 16, colorShelfDB = 17
        static let hissHighPassHz = 18, hissLowPassHz = 19, hissDB = 20, hissNormaliser = 21
        static let azimuthSeconds = 22
        static let preLowDB = 23, preHighDB = 24, postLowDB = 25, postHighDB = 26
        static let modern = 27
        static let count = 28
    }

    struct Channel {
        var preLow = J37Biquad(), preHigh = J37Biquad(), postLow = J37Biquad(), postHigh = J37Biquad()
        var emphasis = J37Biquad(), deemphasis = J37Biquad()
        var tape = J37Hysteresis()
        var tapeParameters = J37HysteresisParameters()
        var head = J37Head()
        var hiss = J37Hiss()
        var tubeT0 = 0.0, tubeSlope0 = 1.0
        var up2x = J37HalfBand.make(), down2x = J37HalfBand.make(), up4x = J37HalfBand.make(), down4x = J37HalfBand.make()
        var dryDelay: J37IntegerDelay
        var hissGain = 0.0

        init(maxLatency: Int, seed: UInt32) {
            dryDelay = J37IntegerDelay(maxDelay: maxLatency)
            hiss.seed(seed)
        }
        func free() { up2x.free(); down2x.free(); up4x.free(); down4x.free(); dryDelay.free() }
        mutating func resetFilters() { up2x.reset(); down2x.reset(); up4x.reset(); down4x.reset() }
    }

    let sampleRate: Double
    let channels: Int
    var bypassed: Bool
    var tempoBPM: Double
    private let targets: UnsafeMutablePointer<Float>
    private let p = UnsafeMutablePointer<Float>.allocate(capacity: J37P.count)
    /// The settings the last full control tick worked from (a tick with nothing new is skipped).
    private let lastP = UnsafeMutablePointer<Float>.allocate(capacity: J37P.count)
    private var lastBypassed = false, lastTempo = 0.0
    private var settled = false
    private let voicing = UnsafeMutablePointer<Double>.allocate(capacity: 2 * V.count)
    private let target = UnsafeMutablePointer<Double>.allocate(capacity: 2 * V.count)
    private let channel: UnsafeMutablePointer<Channel>
    private var transport: J37Transport
    private var delay: J37Delay
    private let calibration = J37Calibration.shared

    private var oversampling = J37Switch.oversamplingOff
    private var pendingOversampling = -1
    private var controlCountdown = 0
    private let controlCoefficient: Double, speedCoefficient: Double
    private var oversamplingSettle = 0
    private var speedIndex = -1, speedGlideTicks = 0
    private(set) var latencySamples = 0

    private var inputGain = J37Smoother(), driveGain = J37Smoother(), compensationGain = J37Smoother()
    private var outputGain = J37Smoother(), mix = J37Smoother(), recordArm = J37Smoother()
    private var delayLevel = J37Smoother(), routingMain = J37Smoother(), flutterAmplitude = J37Smoother()
    private var noiseOn = J37Ramp(), delayInput = J37Ramp(), bypass = J37Ramp(), oversamplingFade = J37Ramp()
    private var formulaIndex = 0, biasIndex = 0, colorIndex = 0
    private var hissNormaliser = (1.0, 1.0, 1.0)

    init(sampleRate rate: Double, channels count: Int, targets: UnsafeMutablePointer<Float>, bypassed: Bool, tempo: Double) {
        sampleRate = rate
        channels = count >= 2 ? 2 : 1
        self.targets = targets
        self.bypassed = bypassed
        tempoBPM = tempo
        controlCoefficient = J37Smoother.coefficient(seconds: Self.voicingGlideSeconds, rate: rate / Double(Self.controlInterval))
        speedCoefficient = J37Smoother.coefficient(seconds: Self.speedGlideSeconds, rate: rate / Double(Self.controlInterval))
        let maxLatency = J37TapeEngine.latency(oversampling: J37Switch.oversampling4x)
        channel = .allocate(capacity: 2)
        channel.initialize(to: Channel(maxLatency: maxLatency, seed: 0x1234567))
        (channel + 1).initialize(to: Channel(maxLatency: maxLatency, seed: 0x1234567 &+ 7919))
        voicing.initialize(repeating: 0, count: 2 * V.count)
        target.initialize(repeating: 0, count: 2 * V.count)
        transport = J37Transport(sampleRate: rate)
        delay = J37Delay(sampleRate: rate)
        hissNormaliser = Self.hissNormalisers(rate)
        let glide = J37Smoother.coefficient(seconds: Self.glideSeconds, rate: rate)
        inputGain.coefficient = glide; driveGain.coefficient = glide; compensationGain.coefficient = glide
        outputGain.coefficient = glide; mix.coefficient = glide; recordArm.coefficient = glide
        delayLevel.coefficient = glide; routingMain.coefficient = glide; flutterAmplitude.coefficient = glide
        let fade = 1.0 / (Self.switchFadeSeconds * rate)
        noiseOn.step = fade; delayInput.step = fade; bypass.step = fade
        oversamplingFade.step = 1.0 / (Self.oversamplingFadeSeconds * rate)
        for i in 0..<J37P.count { p[i] = targets[i]; lastP[i] = .nan }
        oversampling = index(J37P.oversampling)
        latencySamples = J37TapeEngine.latency(oversampling: oversampling)
        reset()
    }

    func free() {
        for c in 0..<2 { channel[c].free() }
        channel.deinitialize(count: 2); channel.deallocate()
        p.deallocate(); lastP.deallocate(); voicing.deallocate(); target.deallocate()
        transport.free(); delay.free()
    }

    mutating func reset() {
        for c in 0..<2 {
            channel[c].preLow.reset(); channel[c].preHigh.reset(); channel[c].postLow.reset(); channel[c].postHigh.reset()
            channel[c].emphasis.reset(); channel[c].deemphasis.reset()
            channel[c].tape.reset(); channel[c].head.reset(); channel[c].hiss.reset()
            channel[c].resetFilters()
            channel[c].dryDelay.reset()
        }
        transport.reset()
        delay.reset()
        controlTick(snap: true)
        controlCountdown = Self.controlInterval
    }

    /// The RMS of each speed's hiss filter at this rate, so Noise Level is the true RMS.
    private static func hissNormalisers(_ rate: Double) -> (Double, Double, Double) {
        var out = [1.0, 1.0, 1.0]
        let samples = 1 << 16
        for s in 0..<3 {
            var hiss = J37Hiss()
            hiss.seed(0xC0FFEE)
            hiss.update(J37Voice.speeds[s].hissHighPassHz, J37Voice.speeds[s].hissLowPassHz, rate)
            var energy = 0.0
            let settle = samples / 8
            for n in 0..<(samples + settle) {
                let v = hiss.process(0, 1, 1)
                if n >= settle { energy += v * v }
            }
            let rms = (energy / Double(samples)).squareRoot()
            out[s] = rms > 0 ? 1.0 / rms : 1.0
        }
        return (out[0], out[1], out[2])
    }

    @inline(__always) private func index(_ a: Int) -> Int { Int(p[a] + 0.5) }
    @inline(__always) private func on(_ a: Int) -> Bool { p[a] >= 0.5 }
    private var tempo: Double { tempoBPM >= 20 && tempoBPM <= 999 ? tempoBPM : Self.defaultTempo }
    private func syncedSeconds(_ beats: Double) -> Double { beats * 60.0 / tempo }
    private var oversamplingFactor: Int {
        oversampling == J37Switch.oversampling4x ? 4 : oversampling == J37Switch.oversampling2x ? 2 : 1
    }

    private func targetVoicing(_ c: Int, into v: UnsafeMutablePointer<Double>) {
        let formula = index(J37P.formula), speed = index(J37P.tapeSpeed), biasI = index(J37P.bias), color = index(J37P.tapeColor)
        let track = J37Voice.track(setting: index(J37P.tracks), channel: c)
        let F = J37Voice.formulas[formula], S = J37Voice.speeds[speed], B = J37Voice.bias[biasI]
        let C = J37Voice.colors[color], T = J37Voice.tracks[track]
        let spread = J37Voice.trackDeviationScale(speed)
        func deviate(_ scale: Double) -> Double { 1.0 + (scale - 1.0) * spread }
        let saturation = J37Voice.saturationAmount(Double(p[J37P.saturation]))
        v[V.tubeDrive] = saturation * Self.maxTubeDrive * C.tubeDrive
        v[V.tubeAsymmetry] = C.tubeAsymmetry
        v[V.tubeHardness] = C.tubeHardness
        v[V.tapeScale] = F.inputScale * B.drive * C.extraCompression * S.distortionScale * deviate(T.saturationScale)
            * J37Math.dbToGain(saturation * J37Voice.saturationTapeDriveDB)
        v[V.coercivity] = F.coercivity
        v[V.interDomain] = F.interDomain
        v[V.reversibility] = min(J37Voice.maxReversibility, F.reversibility + B.reversibility)
        v[V.tapeGain] = calibration.tapeGain[formula * 3 + biasI]
        v[V.emphasisHz] = S.emphasisHz
        v[V.emphasisDB] = S.emphasisDB + F.midEmphasisDB
        v[V.lowCutHz] = S.lowCutHz
        v[V.bumpHz] = S.bumpHz
        v[V.bumpDB] = S.bumpDB + T.bumpOffsetDB * spread
        v[V.bumpQ] = S.bumpQ
        v[V.highLossHz] = S.highLossHz > 0 ? S.highLossHz * deviate(T.highLossScale) : sampleRate * 0.45
        v[V.highLossAmount] = S.highLossHz > 0 ? 1.0 : 0.0
        v[V.biasShelfDB] = B.highShelfDB
        v[V.colorShelfDB] = C.extraHighLossDB
        v[V.hissHighPassHz] = S.hissHighPassHz
        v[V.hissLowPassHz] = S.hissLowPassHz
        v[V.hissDB] = J37Voice.nominalHissDBFS + Double(p[J37P.noiseLevel]) + S.hissOffsetDB + T.hissOffsetDB
        v[V.hissNormaliser] = speed == 0 ? hissNormaliser.0 : speed == 1 ? hissNormaliser.1 : hissNormaliser.2
        v[V.azimuthSeconds] = T.azimuthMicroseconds * 1e-6 * spread
        v[V.preLowDB] = Double(p[J37P.preEQLow])
        v[V.preHighDB] = Double(p[J37P.preEQHigh])
        v[V.postLowDB] = Double(p[J37P.postEQLow])
        v[V.postHighDB] = Double(p[J37P.postEQHigh])
        v[V.modern] = on(J37P.modernMode) ? 1.0 : 0.0
    }

    private func applyVoicing(_ c: Int) {
        let v = voicing + c * V.count
        let ch = channel + c
        ch.pointee.preLow.c = .design(.lowShelf, 100, 0.7071, v[V.preLowDB], sampleRate)
        ch.pointee.preHigh.c = .design(.highShelf, 8000, 0.7071, v[V.preHighDB], sampleRate)
        ch.pointee.postLow.c = .design(.lowShelf, 100, 0.7071, v[V.postLowDB], sampleRate)
        ch.pointee.postHigh.c = .design(.highShelf, 8000, 0.7071, v[V.postHighDB], sampleRate)
        let highRate = sampleRate * Double(oversamplingFactor)
        ch.pointee.emphasis.c = .design(.highShelf, v[V.emphasisHz], 0.7071, v[V.emphasisDB], highRate)
        ch.pointee.deemphasis.c = .design(.highShelf, v[V.emphasisHz], 0.7071, -v[V.emphasisDB], highRate)
        ch.pointee.tapeParameters = J37HysteresisParameters(coercivity: v[V.coercivity], interDomain: v[V.interDomain], reversibility: v[V.reversibility])
        var h = J37Head.Settings()
        h.lowCutHz = v[V.lowCutHz]; h.bumpHz = v[V.bumpHz]; h.bumpDB = v[V.bumpDB]; h.bumpQ = v[V.bumpQ]
        h.highLossHz = v[V.highLossHz]; h.highLossAmount = v[V.highLossAmount]; h.modern = v[V.modern]
        h.biasShelfDB = v[V.biasShelfDB]; h.colorShelfDB = v[V.colorShelfDB]
        ch.pointee.head.update(h, sampleRate)
        ch.pointee.hiss.update(v[V.hissHighPassHz], v[V.hissLowPassHz], sampleRate)
        ch.pointee.tubeT0 = tanh(v[V.tubeAsymmetry])
        ch.pointee.tubeSlope0 = 1.0 - ch.pointee.tubeT0 * ch.pointee.tubeT0
    }

    /// The level loss of the valve and tape on a sine at `peak` (the drive compensation makes it up).
    private func compressionDB(_ peak: Double) -> Double {
        let v = target
        let tube = v[V.tubeDrive] < 1e-4 ? 1.0 : calibration.lookup(calibration.tube, row: colorIndex, peak * v[V.tubeDrive])
        let emphasis = channel[0].emphasis.c.magnitude(at: Self.referenceToneHz, sampleRate: sampleRate * Double(oversamplingFactor))
        let tapePeak = peak * tube * emphasis * v[V.tapeScale]
        let tape = calibration.lookup(calibration.tape, row: formulaIndex * 3 + biasIndex, tapePeak)
        let gain = tube * (1.0 + recordArm.target * (tape - 1.0))
        return 20.0 * log10(max(gain, 1e-6))
    }

    /// True when this tick would work out exactly what the last one did: no setting, bypass or
    /// tempo changed, the voicing has landed, and nothing is still moving (oversampling switch,
    /// speed glide, flutter level). Skipping it then leaves the sound bit for bit the same.
    private func nothingNew() -> Bool {
        guard settled, bypassed == lastBypassed, tempoBPM == lastTempo, pendingOversampling < 0, oversamplingSettle <= 0,
              speedGlideTicks == 0, flutterAmplitude.value == flutterAmplitude.target else { return false }
        for i in 0..<J37P.count where p[i] != lastP[i] { return false }
        return true
    }

    private mutating func controlTick(snap: Bool) {
        for i in 0..<J37P.count { p[i] = targets[i] }
        if !snap && nothingNew() { return }

        // Oversampling: fade out, switch, fade back in.
        let wanted = index(J37P.oversampling)
        if snap {
            oversampling = wanted
            latencySamples = J37TapeEngine.latency(oversampling: oversampling)
            oversamplingFade.snap(1)
            oversamplingSettle = 0
            speedGlideTicks = 0
        } else if wanted != oversampling {
            pendingOversampling = wanted
            oversamplingFade.target = 0
        }
        if pendingOversampling >= 0 && oversamplingFade.value <= 0 {
            oversampling = pendingOversampling
            pendingOversampling = -1
            latencySamples = J37TapeEngine.latency(oversampling: oversampling)
            for c in 0..<2 {
                channel[c].resetFilters()
                channel[c].emphasis.reset(); channel[c].deemphasis.reset(); channel[c].tape.reset()
            }
            oversamplingSettle = J37HalfBand.taps
        }
        if oversamplingSettle > 0 {
            oversamplingSettle -= Self.controlInterval
            if oversamplingSettle <= 0 { oversamplingFade.target = 1 }
        }

        // A speed change glides slowly, for about five of its time constants.
        let speed = index(J37P.tapeSpeed)
        if speed != speedIndex {
            if speedIndex >= 0 { speedGlideTicks = Int(5 * Self.speedGlideSeconds * sampleRate / Double(Self.controlInterval)) }
            speedIndex = speed
        }
        let glide = speedGlideTicks > 0 ? speedCoefficient : controlCoefficient
        if speedGlideTicks > 0 { speedGlideTicks -= 1 }

        var landed = true
        for c in 0..<channels {
            let t = target + c * V.count, v = voicing + c * V.count
            targetVoicing(c, into: t)
            for i in 0..<V.count {
                v[i] = snap ? t[i] : t[i] + (v[i] - t[i]) * glide
                if v[i] != t[i] { landed = false }
            }
            applyVoicing(c)
            channel[c].hissGain = J37Math.dbToGain(v[V.hissDB])
        }

        // Per-sample gains.
        let inputDB = Double(p[J37P.input]), driveDB = Double(p[J37P.drive])
        formulaIndex = index(J37P.formula)
        biasIndex = index(J37P.bias)
        colorIndex = index(J37P.tapeColor)
        recordArm.target = on(J37P.recordArm) ? 1 : 0
        var compensationDB = 0.0
        if on(J37P.driveCompensation) {
            let referencePeak = J37Math.dbToGain(Double(p[J37P.vuCalibration]) + inputDB + driveDB)
            compensationDB -= driveDB + compressionDB(referencePeak)
        }
        inputGain.target = J37Math.dbToGain(inputDB)
        driveGain.target = J37Math.dbToGain(driveDB)
        compensationGain.target = J37Math.dbToGain(compensationDB)
        outputGain.target = J37Math.dbToGain(Double(p[J37P.output]))
        mix.target = Double(p[J37P.mix]) / 100.0
        let levelOff = J37Params.all[J37P.delayLevel].minValue
        delayLevel.target = p[J37P.delayLevel] <= levelOff ? 0 : J37Math.dbToGain(Double(p[J37P.delayLevel]))
        routingMain.target = index(J37P.delayRouting) == J37Switch.routingSendReturn ? 0 : 1
        noiseOn.target = on(J37P.noiseOn) ? 1 : 0
        bypass.target = bypassed ? 1 : 0
        delayInput.target = on(J37P.delayOn) && !bypassed ? 1 : 0

        // Transport.
        let S = J37Voice.speeds[speed]
        var t = J37Transport.Settings()
        t.ips = S.ips
        t.wowHz = on(J37P.wowSync) ? 1.0 / syncedSeconds(Self.wowNoteBeats[index(J37P.wowDivision)])
                                   : J37Voice.wowRateHz(Double(p[J37P.wowRate]), speed)
        t.flutterHz = on(J37P.flutterSync) ? 1.0 / syncedSeconds(Self.flutterNoteBeats[index(J37P.flutterDivision)])
                                           : J37Voice.flutterRateHz(Double(p[J37P.flutterRate]))
        t.wowDeviation = J37Voice.depthToDeviation(Double(p[J37P.wowDepth]), J37Voice.wowMaxDeviation) * S.wowDepthScale
        let flutter = J37Voice.depthToDeviation(Double(p[J37P.flutterDepth]), J37Voice.flutterMaxDeviation)
        t.flutterDeviation = flutter * S.flutterDepthScale
        flutterAmplitude.target = J37Math.dbToGain(J37Voice.flutterMaxAmplitudeDB * flutter / J37Voice.flutterMaxDeviation) - 1.0
        t.flutterAmplitudeFraction = snap ? flutterAmplitude.target : flutterAmplitude.value
        t.stereoOffset = Double(p[J37P.stereoOffset]) / 100.0
        t.azimuthSeconds = (voicing[V.azimuthSeconds], voicing[(channels > 1 ? V.count : 0) + V.azimuthSeconds])
        transport.setSettings(t)

        // Echo: each side plays its own time (LINK gangs the controls, keeping their offset).
        var d = J37Delay.Settings()
        d.mode = index(J37P.delayMode)
        let sync = on(J37P.delaySync)
        let secondsL = sync ? syncedSeconds(Self.delayNoteFractions[index(J37P.delayDivisionL)] * 4) : Double(p[J37P.delayTimeL]) / 1000.0
        let secondsR = sync ? syncedSeconds(Self.delayNoteFractions[index(J37P.delayDivisionR)] * 4) : Double(p[J37P.delayTimeR]) / 1000.0
        d.timeSeconds = (min(secondsL, J37Delay.maxSeconds), min(secondsR, J37Delay.maxSeconds))
        d.feedback = J37Voice.powerPercentToGain(Double(p[J37P.delayFeedback]))
        d.modDepth = Double(p[J37P.delayModDepth]) / 100.0
        d.modHz = Double(p[J37P.delayModRate])
        let table = J37Params.all
        d.highPassHz = p[J37P.delayHighPass] <= table[J37P.delayHighPass].minValue ? 0 : Double(p[J37P.delayHighPass])
        d.lowPassHz = p[J37P.delayLowPass] >= table[J37P.delayLowPass].maxValue ? 0 : Double(p[J37P.delayLowPass])
        delay.setSettings(d)

        if snap {
            inputGain.snap(inputGain.target); driveGain.snap(driveGain.target); compensationGain.snap(compensationGain.target)
            outputGain.snap(outputGain.target); mix.snap(mix.target); recordArm.snap(recordArm.target)
            delayLevel.snap(delayLevel.target); routingMain.snap(routingMain.target); flutterAmplitude.snap(flutterAmplitude.target)
            noiseOn.snap(noiseOn.target); delayInput.snap(delayInput.target); bypass.snap(bypass.target)
            transport.snapDepths()
        }
        for i in 0..<J37P.count { lastP[i] = p[i] }
        lastBypassed = bypassed
        lastTempo = tempoBPM
        settled = landed
    }

    @inline(__always) private func nonlinear(_ ch: UnsafeMutablePointer<Channel>, _ v: UnsafeMutablePointer<Double>, _ x: Double, _ record: Double) -> Double {
        let tube = J37Tube.process(x, v[V.tubeDrive], v[V.tubeAsymmetry], v[V.tubeHardness],
                                   t0: ch.pointee.tubeT0, slope0: ch.pointee.tubeSlope0)
        if record <= 0 { return tube }
        let emphasised = ch.pointee.emphasis.process(tube)
        let scale = v[V.tapeScale]
        let m = ch.pointee.tape.process(emphasised * scale, ch.pointee.tapeParameters)
        let tape = ch.pointee.deemphasis.process(m / (v[V.tapeGain] * scale))
        return tube + record * (tape - tube)
    }

    @inline(__always) private func record(_ c: Int, _ x: Double, _ amount: Double) -> Double {
        let ch = channel + c, v = voicing + c * V.count
        switch oversampling {
        case J37Switch.oversampling2x:
            let (a, b) = ch.pointee.up2x.upsample(Float(x))
            let ya = nonlinear(ch, v, Double(a), amount)
            let yb = nonlinear(ch, v, Double(b), amount)
            return Double(ch.pointee.down2x.downsample(Float(ya), Float(yb)))
        case J37Switch.oversampling4x:
            let (a, b) = ch.pointee.up2x.upsample(Float(x))
            let (a0, a1) = ch.pointee.up4x.upsample(a)
            let (b0, b1) = ch.pointee.up4x.upsample(b)
            let ya0 = Float(nonlinear(ch, v, Double(a0), amount)), ya1 = Float(nonlinear(ch, v, Double(a1), amount))
            let pa = ch.pointee.down4x.downsample(ya0, ya1)
            let yb0 = Float(nonlinear(ch, v, Double(b0), amount)), yb1 = Float(nonlinear(ch, v, Double(b1), amount))
            let pb = ch.pointee.down4x.downsample(yb0, yb1)
            return Double(ch.pointee.down2x.downsample(pa, pb))
        default:
            return nonlinear(ch, v, x, amount)
        }
    }

    @inline(__always) private mutating func playChannel(_ c: Int, _ x: Double, gIn: Double, gDrive: Double, compensation: Double,
                                                         recordAmount: Double, noise: Double, latency: Int) -> (dry: Double, wet: Double) {
        let ch = channel + c
        let dry = Double(ch.pointee.dryDelay.process(Float(x), latency))
        let s = ch.pointee.preHigh.process(ch.pointee.preLow.process(x * gIn)) * gDrive
        let recorded = record(c, s, recordAmount)
        var played = recordAmount > 0 ? recorded + recordAmount * (ch.pointee.head.process(recorded) - recorded) : recorded
        played *= compensation
        if noise > 0 { played += noise * ch.pointee.hiss.process(played, ch.pointee.hissGain, voicing[c * V.count + V.hissNormaliser]) }
        return (dry, played)
    }

    mutating func process(inL: UnsafePointer<Float>, inR: UnsafePointer<Float>, outL: UnsafeMutablePointer<Float>,
                          outR: UnsafeMutablePointer<Float>, frames: Int) {
        let stereo = channels == 2
        for i in 0..<frames {
            controlCountdown -= 1
            if controlCountdown <= 0 { controlTick(snap: false); controlCountdown = Self.controlInterval }

            let gIn = inputGain.next(), gDrive = driveGain.next()
            let compensation = compensationGain.next(), gOut = outputGain.next()
            let wetMix = mix.next(), recordAmount = recordArm.next()
            let echoLevel = delayLevel.next(), mainLevel = routingMain.next()
            _ = flutterAmplitude.next()
            let noise = noiseOn.next(), echoSend = delayInput.next()
            let bypassAmount = bypass.next(), fade = oversamplingFade.next()
            let latency = latencySamples
            let xL = Double(inL[i]), xR = Double(inR[i])

            let l = playChannel(0, xL, gIn: gIn, gDrive: gDrive, compensation: compensation, recordAmount: recordAmount, noise: noise, latency: latency)
            let r = stereo ? playChannel(1, xR, gIn: gIn, gDrive: gDrive, compensation: compensation, recordAmount: recordAmount, noise: noise, latency: latency)
                           : (dry: 0.0, wet: 0.0)

            let (tapeL, tapeR) = transport.process(Float(l.wet), Float(r.wet), channels: channels)
            let postL = channel[0].postHigh.process(channel[0].postLow.process(Double(tapeL)))
            let mainL = l.dry + wetMix * (postL - l.dry)
            var mainR = 0.0
            if stereo {
                let postR = channel[1].postHigh.process(channel[1].postLow.process(Double(tapeR)))
                mainR = r.dry + wetMix * (postR - r.dry)
            }
            transport.advance()
            let echo = delay.process(mainL * echoSend, mainR * echoSend, channels: channels)

            let eL = echo.0 * echoLevel
            let processedL = (mainL * mainLevel + eL) * gOut
            outL[i] = Float((processedL + bypassAmount * ((l.dry + eL) - processedL)) * fade)
            if stereo {
                let eR = echo.1 * echoLevel
                let processedR = (mainR * mainLevel + eR) * gOut
                outR[i] = Float((processedR + bypassAmount * ((r.dry + eR) - processedR)) * fade)
            } else {
                outR[i] = outL[i]
            }
        }
    }
}
