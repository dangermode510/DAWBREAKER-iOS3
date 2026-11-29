// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The vintage compressors' shared parts (SLOW BURN, FLASHPOINT, TRIPWIRE, MAIN CHARGE, RED LINE)
//
// Foundation only: the Linux checks compile it (tools/vintagecomp/check.sh). The five DSPs are in
// Engine/Kit/VintageCompDSP.swift, their faces in UI/VintageCompFaces.swift.
//
// Level calibration shared by all five: 0 VU = +4 dBu = −18 dBFS RMS (a sine whose RMS is
// −18 dBFS reads 0 on every VU meter in OUTPUT / INPUT mode), so 0 dBFS = +22 dBu.

enum CompLevel {
    /// dBFS RMS of +4 dBu: the 0 VU point.
    static let zeroVU: Float = -18
    /// dBFS = dBu − 22.
    static let dbuToDBFS: Float = -22
    @inline(__always) static func db(_ x: Float) -> Float { 20 * log10f(max(x, 1e-9)) }
    @inline(__always) static func lin(_ db: Float) -> Float { powf(10, db / 20) }
    /// Volts RMS → dBu (0 dBu = 0.7746 V).
    static func dbu(volts: Double) -> Double { 20 * log10(max(volts, 1e-9) / 0.774_596_7) }
    /// One-pole coefficient for a time constant (seconds) at a sample rate (0 time = 1).
    @inline(__always) static func coefficient(_ seconds: Double, _ rate: Double) -> Float {
        seconds <= 0 ? 1 : Float(1 - exp(-1 / (seconds * rate)))
    }
}

/// A moving-coil meter movement: second order, 99 % of a step in 300 ms with 1.5 % overshoot
/// (the VU standard: ζ = 0.8, ωn = 13.1 rad/s), resting on its pins. Driven by what the coil
/// sees: the full-wave rectified voltage for a level meter (the movement itself averages it), the
/// gain change for a gain-reduction meter. Stepped every `CompNeedle.slice` samples.
struct CompNeedle {
    static let damping: Float = 0.8
    static let natural: Float = 13.1
    static let slice = 16
    private(set) var position: Float
    private var velocity: Float = 0
    let low: Float
    let high: Float

    init(rest: Float, low: Float, high: Float) {
        position = rest
        self.low = low
        self.high = high
    }

    /// One step of `dt` seconds towards `drive`. A pin stops the needle with a small dead bounce.
    @inline(__always) mutating func step(_ drive: Float, dt: Float) {
        let w = CompNeedle.natural, z = CompNeedle.damping
        let a = w * w * (drive - position) - 2 * z * w * velocity
        velocity += a * dt
        position += velocity * dt
        if position < low { position = low; velocity = velocity < 0 ? -velocity * 0.15 : velocity }
        if position > high { position = high; velocity = velocity > 0 ? -velocity * 0.15 : velocity }
        if !position.isFinite { position = low; velocity = 0 }
    }

    mutating func rest(at value: Float) { position = value; velocity = 0 }
}

/// Feeds a `CompNeedle` from audio: averages the drive over each slice, then steps it.
struct CompMeter {
    var needle: CompNeedle
    private var sum: Float = 0
    private var count = 0
    private var dt: Float = Float(CompNeedle.slice) / 48_000

    init(rest: Float, low: Float, high: Float) { needle = CompNeedle(rest: rest, low: low, high: high) }

    mutating func prepare(sampleRate: Double) { dt = Float(Double(CompNeedle.slice) / sampleRate); sum = 0; count = 0 }

    @inline(__always) mutating func add(_ drive: Float) {
        sum += drive
        count += 1
        if count == CompNeedle.slice {
            needle.step(sum / Float(count), dt: dt)
            sum = 0
            count = 0
        }
    }
    /// Clear both the physical movement and any partially accumulated audio slice.
    mutating func reset(to rest: Float) { needle.rest(at: rest); sum = 0; count = 0 }
    var reading: Float { needle.position }
}

/// Converts a full-wave rectified sample to the VU drive: 1.0 = a sine at the reference RMS
/// (a VU movement reads the rectified average, 0.9003 × RMS for a sine).
enum CompVU {
    @inline(__always) static func drive(_ rectified: Float, referenceDBFS: Float) -> Float {
        rectified / (0.900_316 * CompLevel.lin(referenceDBFS))
    }
    /// The highest drive the movement reaches before its pin (a little past +3 VU).
    static let pin: Float = 1.5
}

/// Direct-form-I biquad (a moving coefficient never clicks).
struct CompBiquad {
    private var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    private var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0

    mutating func reset() { x1 = 0; x2 = 0; y1 = 0; y2 = 0 }
    mutating func flat() { b0 = 1; b1 = 0; b2 = 0; a1 = 0; a2 = 0 }

    @inline(__always) mutating func run(_ x: Float) -> Float {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y.isFinite && abs(y) > 1e-25 ? y : 0
        return y1
    }

    private mutating func set(_ c: (Double, Double, Double, Double, Double, Double)) {
        let a0 = c.3
        b0 = Float(c.0 / a0); b1 = Float(c.1 / a0); b2 = Float(c.2 / a0)
        a1 = Float(c.4 / a0); a2 = Float(c.5 / a0)
    }

    /// 12 dB/oct high-pass (Butterworth).
    mutating func highPass(_ hz: Double, _ rate: Double, q: Double = 0.707) {
        let w = 2 * Double.pi * min(hz, rate * 0.45) / rate, cw = cos(w), al = sin(w) / (2 * q)
        set(((1 + cw) / 2, -(1 + cw), (1 + cw) / 2, 1 + al, -2 * cw, 1 - al))
    }

    /// High shelf, shelf slope 1.
    mutating func highShelf(_ hz: Double, gainDB: Double, _ rate: Double) {
        let A = pow(10, gainDB / 40), w = 2 * Double.pi * min(hz, rate * 0.45) / rate
        let cw = cos(w), al = sin(w) / 2 * sqrt(2.0), s = 2 * sqrt(A) * al
        set((A * ((A + 1) + (A - 1) * cw + s), -2 * A * ((A - 1) + (A + 1) * cw), A * ((A + 1) + (A - 1) * cw - s),
             (A + 1) - (A - 1) * cw + s, 2 * ((A - 1) - (A + 1) * cw), (A + 1) - (A - 1) * cw - s))
    }
}

/// The analog stage's colour: a level-dependent second and third harmonic (the amplifier and
/// its transformer), a third that rises at low frequencies (the transformer core), and a DC
/// blocker for the second harmonic's offset. `drive` scales every term (a FET's distortion rises
/// with its gain reduction).
struct CompColor {
    var even: Float
    var odd: Float
    var core: Float
    private var lowL: Float = 0, lowR: Float = 0
    private var dcInL: Float = 0, dcOutL: Float = 0, dcInR: Float = 0, dcOutR: Float = 0
    private var lowA: Float = 0.013, dcA: Float = 0.9993

    init(even: Float, odd: Float, core: Float) {
        self.even = even
        self.odd = odd
        self.core = core
    }

    mutating func prepare(sampleRate: Double) {
        lowA = CompLevel.coefficient(1 / (2 * Double.pi * 90), sampleRate)
        dcA = Float(exp(-2 * Double.pi * 5 / sampleRate))
        reset()
    }
    mutating func reset() { lowL = 0; lowR = 0; dcInL = 0; dcOutL = 0; dcInR = 0; dcOutR = 0 }

    @inline(__always) mutating func run(_ l: Float, _ r: Float, drive: Float) -> (Float, Float) {
        lowL += lowA * (l - lowL)
        lowR += lowA * (r - lowR)
        let e = even * drive, o = odd * drive, c = core * drive
        var yl = l + e * l * l - o * l * l * l - c * lowL * lowL * lowL
        var yr = r + e * r * r - o * r * r * r - c * lowR * lowR * lowR
        // Past the stage's swing the shape would fold back: hold it (the stage clips softly).
        yl = max(-1.6, min(1.6, yl)); yr = max(-1.6, min(1.6, yr))
        let ol = yl - dcInL + dcA * dcOutL
        dcInL = yl; dcOutL = ol.isFinite ? ol : 0
        let orr = yr - dcInR + dcA * dcOutR
        dcInR = yr; dcOutR = orr.isFinite ? orr : 0
        return (dcOutL, dcOutR)
    }
}

/// A gain-computer knee: the gain change in dB for `over` dB above threshold with a quadratic
/// knee `width` dB wide and slope `slope` (1 − 1/ratio, or the loop gain of a feedback design).
@inline(__always) func compKnee(_ over: Float, slope: Float, width: Float) -> Float {
    if width <= 0 { return over > 0 ? over * slope : 0 }
    let h = width / 2
    if over <= -h { return 0 }
    if over >= h { return over * slope }
    let t = over + h
    return slope * t * t / (2 * width)
}
