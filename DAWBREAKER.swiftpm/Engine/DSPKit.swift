// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

// MARK: - DSP building blocks shared by the stock 500-series modules
//
// Small, allocation-free structs the audio thread can use freely. Every module in
// Catalog/Modules is built from these, so a fix here is a fix everywhere.

// MARK: DAWBiquad (RBJ cookbook)

struct DAWBiquad {
    enum Kind { case lowpass, highpass, bandpass, notch, peak, lowShelf, highShelf, allpass }
    private(set) var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    /// Direct form I: the last two inputs and outputs. A knob that glides re-sets the
    /// coefficients every slice; this form's state is the signal itself, so it holds no energy
    /// that belongs to the old coefficients and a moving EQ makes no clicks (the transposed form
    /// it replaced, 2026-11-14, ticked at −50 dBFS on a −18 dBFS tone while a shelf glided).
    private var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0

    mutating func reset() { x1 = 0; x2 = 0; y1 = 0; y2 = 0 }

    /// `gainDB` matters for peak and shelves only.
    mutating func set(_ kind: Kind, frequency: Double, q: Double, gainDB: Double = 0, sampleRate: Double) {
        let f = max(10, min(frequency, sampleRate * 0.45))
        let w0 = 2 * Double.pi * f / sampleRate
        let cw = cos(w0), sw = sin(w0)
        let Q = max(q, 0.05)
        let alpha = sw / (2 * Q)
        let A = pow(10, gainDB / 40)
        var b0d = 1.0, b1d = 0.0, b2d = 0.0, a0d = 1.0, a1d = 0.0, a2d = 0.0
        switch kind {
        case .lowpass:
            b0d = (1 - cw) / 2; b1d = 1 - cw; b2d = (1 - cw) / 2
            a0d = 1 + alpha; a1d = -2 * cw; a2d = 1 - alpha
        case .highpass:
            b0d = (1 + cw) / 2; b1d = -(1 + cw); b2d = (1 + cw) / 2
            a0d = 1 + alpha; a1d = -2 * cw; a2d = 1 - alpha
        case .bandpass:
            b0d = alpha; b1d = 0; b2d = -alpha
            a0d = 1 + alpha; a1d = -2 * cw; a2d = 1 - alpha
        case .notch:
            b0d = 1; b1d = -2 * cw; b2d = 1
            a0d = 1 + alpha; a1d = -2 * cw; a2d = 1 - alpha
        case .allpass:
            b0d = 1 - alpha; b1d = -2 * cw; b2d = 1 + alpha
            a0d = 1 + alpha; a1d = -2 * cw; a2d = 1 - alpha
        case .peak:
            b0d = 1 + alpha * A; b1d = -2 * cw; b2d = 1 - alpha * A
            a0d = 1 + alpha / A; a1d = -2 * cw; a2d = 1 - alpha / A
        case .lowShelf:
            let s = 2 * sqrt(A) * alpha
            b0d = A * ((A + 1) - (A - 1) * cw + s); b1d = 2 * A * ((A - 1) - (A + 1) * cw); b2d = A * ((A + 1) - (A - 1) * cw - s)
            a0d = (A + 1) + (A - 1) * cw + s; a1d = -2 * ((A - 1) + (A + 1) * cw); a2d = (A + 1) + (A - 1) * cw - s
        case .highShelf:
            let s = 2 * sqrt(A) * alpha
            b0d = A * ((A + 1) + (A - 1) * cw + s); b1d = -2 * A * ((A - 1) + (A + 1) * cw); b2d = A * ((A + 1) + (A - 1) * cw - s)
            a0d = (A + 1) - (A - 1) * cw + s; a1d = 2 * ((A - 1) - (A + 1) * cw); a2d = (A + 1) - (A - 1) * cw - s
        }
        b0 = Float(b0d / a0d); b1 = Float(b1d / a0d); b2 = Float(b2d / a0d)
        a1 = Float(a1d / a0d); a2 = Float(a2d / a0d)
    }

    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }

    /// The filter as the native core's `daw_biquad` (copied in and out once per chunk).
    var native: daw_biquad {
        get { daw_biquad(b0: b0, b1: b1, b2: b2, a1: a1, a2: a2, x1: x1, x2: x2, y1: y1, y2: y2) }
        set { x1 = newValue.x1; x2 = newValue.x2; y1 = newValue.y1; y2 = newValue.y2 }
    }
}

/// The same filter on both channels of a stereo pair, side by side in one SIMD2 (one
/// instruction works both): `DAWBiquad`'s coefficients, a pair of direct-form-I states.
struct DAWBiquadPair {
    private var c = DAWBiquad()
    private var x1 = SIMD2<Float>.zero, x2 = SIMD2<Float>.zero, y1 = SIMD2<Float>.zero, y2 = SIMD2<Float>.zero
    mutating func reset() { x1 = .zero; x2 = .zero; y1 = .zero; y2 = .zero }
    mutating func set(_ kind: DAWBiquad.Kind, frequency: Double, q: Double, gainDB: Double = 0, sampleRate: Double) {
        c.set(kind, frequency: frequency, q: q, gainDB: gainDB, sampleRate: sampleRate)
    }
    @inline(__always) mutating func process(_ x: SIMD2<Float>) -> SIMD2<Float> {
        let y = c.b0 * x + c.b1 * x1 + c.b2 * x2 - c.a1 * y1 - c.a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

/// `DAWBiquadPair`'s filter as the native engines hold it inside their own state (the amps,
/// Native/Amps.cpp): `DAWBiquad`'s coefficients, then the pair of direct-form-I histories.
/// A mono `DAWBiquad` held in native-core memory (TAPE ECHO's heads): coefficients from `DAWBiquad.set`.
extension daw_biquad {
    /// Passes the signal through until `set`.
    init() { self.init(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0, x1: 0, x2: 0, y1: 0, y2: 0) }
    mutating func reset() { x1 = 0; x2 = 0; y1 = 0; y2 = 0 }
    mutating func set(_ kind: DAWBiquad.Kind, frequency: Double, q: Double, gainDB: Double = 0, sampleRate: Double) {
        var c = DAWBiquad()
        c.set(kind, frequency: frequency, q: q, gainDB: gainDB, sampleRate: sampleRate)
        b0 = c.b0; b1 = c.b1; b2 = c.b2; a1 = c.a1; a2 = c.a2
    }
}

extension DAWBiquadLanes {
    /// Passes the signal through until `set`.
    init() { self.init(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0, x1: .zero, x2: .zero, y1: .zero, y2: .zero) }
    mutating func reset() { x1 = .zero; x2 = .zero; y1 = .zero; y2 = .zero }
    mutating func set(_ kind: DAWBiquad.Kind, frequency: Double, q: Double, gainDB: Double = 0, sampleRate: Double) {
        var c = DAWBiquad()
        c.set(kind, frequency: frequency, q: q, gainDB: gainDB, sampleRate: sampleRate)
        b0 = c.b0; b1 = c.b1; b2 = c.b2; a1 = c.a1; a2 = c.a2
    }
}

/// A fixed chain of stereo biquads (one `DAWBiquadPair` each) that runs a block at a time in the
/// native core (Native/Filters.cpp: sample by sample through every section, bit-identical to
/// calling `process` on each in turn). The pairs live side by side in memory allocated once here.
final class DAWBiquadChain {
    private let pairs: UnsafeMutablePointer<DAWBiquadPair>
    let count: Int
    /// Every section on.
    let all: UInt

    init(count: Int) {
        precondition(count > 0 && count <= UInt.bitWidth)
        pairs = .allocate(capacity: count)
        pairs.initialize(repeating: DAWBiquadPair(), count: count)
        self.count = count
        all = count == UInt.bitWidth ? ~0 : (1 << UInt(count)) - 1
    }
    deinit { pairs.deinitialize(count: count); pairs.deallocate() }

    subscript(_ i: Int) -> DAWBiquadPair {
        unsafeAddress { UnsafePointer(pairs + i) }
        unsafeMutableAddress { pairs + i }
    }
    func reset() { for i in 0..<count { pairs[i].reset() } }

    /// Runs the sections whose bit is set in `mask` (bit 0 = section 0), in order, over `n`
    /// samples of both channels in place.
    @inline(__always) func run(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int, mask: UInt) {
        guard n > 0, mask != 0 else { return }
        daw_biquad_pair_cascade(pairs, mask, left, right, n)
    }
    @inline(__always) func run(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ n: Int) {
        run(left, right, n, mask: all)
    }
}

/// A stereo pair of the same filter.
struct DAWStereoBiquad {
    var l = DAWBiquad(), r = DAWBiquad()
    mutating func set(_ kind: DAWBiquad.Kind, frequency: Double, q: Double, gainDB: Double = 0, sampleRate: Double) {
        l.set(kind, frequency: frequency, q: q, gainDB: gainDB, sampleRate: sampleRate)
        r.set(kind, frequency: frequency, q: q, gainDB: gainDB, sampleRate: sampleRate)
    }
    mutating func reset() { l.reset(); r.reset() }
}

/// `DAWStereoBiquad` held in native-core memory.
extension daw_stereo_biquad {
    init() { self.init(l: daw_biquad(), r: daw_biquad()) }
    mutating func set(_ kind: DAWBiquad.Kind, frequency: Double, q: Double, gainDB: Double = 0, sampleRate: Double) {
        l.set(kind, frequency: frequency, q: q, gainDB: gainDB, sampleRate: sampleRate)
        r.set(kind, frequency: frequency, q: q, gainDB: gainDB, sampleRate: sampleRate)
    }
    mutating func reset() { l.reset(); r.reset() }
}

/// A `Glide` held in native-core memory (the native loops step it with the Glide's own rate).
extension DAWRamp {
    init(_ v: Float) { self.init(value: v, target: v) }
    mutating func snap() { value = target }
}

// MARK: One-pole

struct DAWOnePole {
    private var a: Float = 0
    private var z: Float = 0
    mutating func setLowpass(frequency: Double, sampleRate: Double) { a = Self.coefficient(frequency: frequency, sampleRate: sampleRate) }
    /// The pole for a low-pass at `frequency` (also used by stages that keep their own state).
    static func coefficient(frequency: Double, sampleRate: Double) -> Float { Float(exp(-2 * Double.pi * max(1, frequency) / sampleRate)) }
    mutating func reset() { z = 0 }
    @inline(__always) mutating func process(_ x: Float) -> Float { z = x + a * (z - x); return z }
    /// Highpass = input minus lowpass.
    @inline(__always) mutating func highpass(_ x: Float) -> Float { x - process(x) }
    /// The filter as the native core's `daw_onepole`.
    var native: daw_onepole {
        get { daw_onepole(a: a, z: z) }
        set { z = newValue.z }
    }
}

/// A `DAWOnePole` held in native-core memory.
extension daw_onepole {
    mutating func setLowpass(frequency: Double, sampleRate: Double) { a = DAWOnePole.coefficient(frequency: frequency, sampleRate: sampleRate) }
    mutating func reset() { z = 0 }
}

struct DCBlocker {
    /// The default feedback pole: a corner near 38 Hz at 48 kHz, the coupling-capacitor low cut
    /// the drive stages want ahead of and behind their clipping.
    static let pole: Float = 0.995
    /// The pole for a DC blocker with its corner at `hz` (also used by stages that keep their
    /// own state). Line-level stages that must pass the lows use `lineHz`.
    static func pole(hz: Double, sampleRate: Double) -> Float { Float(exp(-2 * Double.pi * hz / sampleRate)) }
    /// The corner of a line-level stage: removes DC, keeps everything from 20 Hz up within 0.1 dB.
    static let lineHz = 3.0
    private var x1: Float = 0, y1: Float = 0
    private var r: Float = DCBlocker.pole
    /// Moves the corner (default `pole`, ≈ 38 Hz at 48 kHz).
    mutating func set(cornerHz: Double, sampleRate: Double) { r = DCBlocker.pole(hz: cornerHz, sampleRate: sampleRate) }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = x - x1 + r * y1
        x1 = x; y1 = y
        return y
    }
    mutating func reset() { x1 = 0; y1 = 0 }
    /// The blocker as the native core's `daw_dcblock`.
    var native: daw_dcblock {
        get { daw_dcblock(x1: x1, y1: y1, r: r) }
        set { x1 = newValue.x1; y1 = newValue.y1 }
    }
}

/// Second-harmonic colour (x + c·x²) without the DC step the square leaves when the level
/// changes: the square's running mean (10 ms) is taken off, so the harmonic and its slow
/// envelope remain and a loud passage ending leaves no thump.
struct EvenHarmonic {
    private var meanSquare: Float = 0, k: Float = 0.002
    mutating func set(sampleRate: Double) { k = Float(1 - exp(-1 / (0.01 * sampleRate))) }
    mutating func reset() { meanSquare = 0 }
    @inline(__always) mutating func process(_ x: Float, amount c: Float) -> Float {
        let sq = x * x
        meanSquare += (sq - meanSquare) * k
        return x + c * (sq - meanSquare)
    }
}

/// A gain-control voltage in dB of reduction (positive), moving toward its target with the
/// unit's ATTACK time when the reduction grows and its RELEASE time when it shrinks. Time
/// constants live here, after the level detector, as on analog compressors whose timing
/// network sits on the control voltage: the labelled times are the 63 % times of the gain
/// change in dB.
struct GainSmoother {
    private var attackK: Float = 1, releaseK: Float = 1
    private(set) var reductionDB: Float = 0
    mutating func set(attack: Double, release: Double, sampleRate: Double) {
        attackK = Float(1 - exp(-1 / (max(attack, 0.00001) * sampleRate)))
        releaseK = Float(1 - exp(-1 / (max(release, 0.001) * sampleRate)))
    }
    mutating func reset() { reductionDB = 0 }
    /// One sample. `slowdown` ≥ 1 stretches the release (program dependence).
    @inline(__always) mutating func process(_ targetDB: Float, slowdown: Float = 1) -> Float {
        reductionDB += (targetDB - reductionDB) * (targetDB > reductionDB ? attackK : releaseK / slowdown)
        return reductionDB
    }
}

// MARK: Envelope follower (peak, with attack / release in seconds)

struct DAWEnvelopeFollower {
    private var attackCoef: Float = 0, releaseCoef: Float = 0
    private(set) var value: Float = 0
    mutating func set(attack: Double, release: Double, sampleRate: Double) {
        attackCoef = Float(exp(-1 / (max(attack, 0.00005) * sampleRate)))
        releaseCoef = Float(exp(-1 / (max(release, 0.001) * sampleRate)))
    }
    mutating func reset() { value = 0 }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        let a = abs(x)
        value = a > value ? a + attackCoef * (value - a) : a + releaseCoef * (value - a)
        return value
    }
    /// The mean square itself (no root): feed a squared level. A caller that wants decibels
    /// takes 10·log10 of it, which spares both square roots of `processSquared`.
    @inline(__always) mutating func processMeanSquare(_ a: Float) -> Float {
        value = a > value ? a + attackCoef * (value - a) : a + releaseCoef * (value - a)
        return max(value, 0)
    }
    /// RMS-ish: feed squared input, take the root.
    @inline(__always) mutating func processSquared(_ x: Float) -> Float {
        let a = x * x
        value = a > value ? a + attackCoef * (value - a) : a + releaseCoef * (value - a)
        return sqrtf(max(value, 0))
    }
}

// MARK: Delay line (fractional read, fixed capacity set in prepare)

/// A delay line's memory as the native core sees it (`DAWDelay`): the ring, its write position
/// and its length. `DelayLine` wraps one; the reverb rooms keep theirs inside their native state.
extension DAWDelay {
    init() { self.init(buffer: nil, write: 0, capacity: 0) }
    /// Sizes the ring for `maxSeconds` (main thread), silent.
    mutating func prepare(maxSeconds: Double, sampleRate: Double) { prepare(capacity: Int(maxSeconds * sampleRate) + 4) }
    /// Sizes the ring to `n` samples (main thread), silent.
    mutating func prepare(capacity n: Int) {
        let fresh = UnsafeMutablePointer<Float>.allocate(capacity: n)
        fresh.initialize(repeating: 0, count: n)
        let old = buffer
        buffer = fresh; capacity = n
        write = 0
        old?.deallocate()
    }
    func reset() { buffer?.update(repeating: 0, count: capacity) }
    /// Silent and back at the start (KitDelay.reset).
    mutating func clear() { reset(); write = 0 }
    /// DelayLine.push / read on this ring, for the few owners that still step it from Swift.
    @inline(__always) mutating func push(_ x: Float) {
        buffer.unsafelyUnwrapped[write] = x
        write += 1
        if write >= capacity { write = 0 }
    }
    @inline(__always) func read(_ delay: Float) -> Float {
        let d = max(1, min(delay, Float(capacity - 2)))
        let i = Int(d)
        let frac = d - Float(i)
        var i0 = write - i
        if i0 < 0 { i0 += capacity }
        var i1 = i0 - 1
        if i1 < 0 { i1 += capacity }
        let b = buffer.unsafelyUnwrapped
        return b[i0] + (b[i1] - b[i0]) * frac
    }
    mutating func free() { buffer?.deallocate(); buffer = nil; capacity = 0; write = 0 }
}

final class DelayLine {
    // Raw storage, sized in prepare: a Swift array here cost a uniqueness check and a bounds check
    // on every write and read, in every effect that delays (the samples are the same).
    private var buffer: UnsafeMutablePointer<Float>
    private var write = 0
    private(set) var capacity = 0

    init() { buffer = .allocate(capacity: 1); buffer.initialize(to: 0) }
    deinit { buffer.deallocate() }

    func prepare(maxSeconds: Double, sampleRate: Double) {
        var d = DAWDelay(buffer: buffer, write: 0, capacity: capacity)
        d.prepare(maxSeconds: maxSeconds, sampleRate: sampleRate)
        buffer = d.buffer!; capacity = d.capacity; write = 0
    }
    func reset() { buffer.update(repeating: 0, count: capacity) }

    @inline(__always) func push(_ x: Float) {
        buffer[write] = x
        write += 1
        if write >= capacity { write = 0 }
    }
    /// Read `delay` samples back (fractional, linear interpolation). Call before `push` for
    /// the current sample's delay, after for a one-sample-later read.
    @inline(__always) func read(_ delay: Float) -> Float {
        let d = max(1, min(delay, Float(capacity - 2)))
        let i = Int(d)
        let frac = d - Float(i)
        var i0 = write - i
        if i0 < 0 { i0 += capacity }
        var i1 = i0 - 1
        if i1 < 0 { i1 += capacity }
        return buffer[i0] + (buffer[i1] - buffer[i0]) * frac
    }
    /// Read `delay` samples back with 4-point Hermite interpolation: a read head that moves
    /// (a pitch shifter) keeps its top end and adds no flutter as the fraction sweeps, where
    /// linear interpolation dulls the highs by a varying amount and roughens the sound.
    @inline(__always) func readCubic(_ delay: Float) -> Float {
        let d = max(2, min(delay, Float(capacity - 3)))
        let i = Int(d)
        let t = d - Float(i)
        var i0 = write - i
        if i0 < 0 { i0 += capacity }
        var ip = i0 + 1; if ip >= capacity { ip -= capacity }
        var i1 = i0 - 1; if i1 < 0 { i1 += capacity }
        var i2 = i1 - 1; if i2 < 0 { i2 += capacity }
        let ym = buffer[ip], y0 = buffer[i0], y1 = buffer[i1], y2 = buffer[i2]
        let c1 = 0.5 * (y1 - ym)
        let c2 = ym - 2.5 * y0 + 2 * y1 - 0.5 * y2
        let c3 = 0.5 * (y2 - ym) + 1.5 * (y0 - y1)
        return ((c3 * t + c2) * t + c1) * t + y0
    }
    @inline(__always) func readInt(_ delay: Int) -> Float {
        var i0 = write - max(1, min(delay, capacity - 1))
        if i0 < 0 { i0 += capacity }
        return buffer[i0]
    }
}

/// Where a delay line is read for a time a knob sets (a pre-delay, an echo time): a new time is
/// reached by crossfading from the old read point to the new one over `fadeFrames` (5 ms at
/// 48 kHz), so a turned time knob is heard at once with no click and no tape-style pitch
/// sweep. While a fade runs, a further change waits for it to finish, then fades again.
typealias CrossfadeTap = DAWCrossfadeTap

extension DAWCrossfadeTap {
    static let fadeSeconds = 0.005
    init() { self.init(delay: 1, from: 1, target: 1, mix: 1, increment: 0, primed: false) }
    /// The step `set` gives a new fade (the native delays take it with their state).
    static func fadeStep(sampleRate: Double) -> Float { 1 / Float(max(1, CrossfadeTap.fadeSeconds * sampleRate)) }
    /// Sets the time to read at (samples); the first time given is taken at once.
    @inline(__always) mutating func set(_ samples: Float, sampleRate: Double) {
        target = max(1, samples)
        if !primed { delay = target; from = target; primed = true }
        if mix >= 1 && abs(target - delay) >= 0.5 {
            from = delay; delay = target; mix = 0
            increment = CrossfadeTap.fadeStep(sampleRate: sampleRate)
        }
    }
    /// Jumps to the time (reset).
    @inline(__always) mutating func snap() { delay = target; from = target; mix = 1 }
    @inline(__always) mutating func read(_ line: DelayLine, sampleRate: Double) -> Float {
        guard mix < 1 else { return line.read(delay) }
        let a = line.read(from), b = line.read(delay)
        let m = mix
        mix = min(1, mix + increment)
        if mix >= 1 && abs(target - delay) >= 0.5 { set(target, sampleRate: sampleRate) }
        return a + (b - a) * m
    }
}

// MARK: Random numbers on the audio thread

/// A fast random generator for the audio thread (xorshift64*). `Float.random(in:)` without a
/// generator asks the system's secure generator every call, which takes a lock and now and then
/// a system call: too slow per sample and a source of clicks. Use `Float.random(in: r, using: &rng)`
/// with one of these per instance. Seeded from the system generator when made (main thread).
struct AudioRandom: RandomNumberGenerator {
    /// The generator's state (the native delays carry it with theirs).
    private(set) var state: UInt64
    /// Self-tests only: every new generator starts here, so a render repeats sample for sample.
    static var fixedSeed: UInt64? = nil
    init() { state = AudioRandom.fixedSeed ?? UInt64.random(in: 1...UInt64.max) }
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    @inline(__always) mutating func next() -> UInt64 {
        state ^= state >> 12; state ^= state << 25; state ^= state >> 27
        return state &* 0x2545_F491_4F6C_DD1D
    }
    /// -1 … 1 (24 bits), cheaper than `Float.random(in:using:)` for per-sample noise.
    @inline(__always) mutating func bipolar() -> Float {
        Float(Int32(truncatingIfNeeded: Int64(bitPattern: next()) >> 40)) * (1 / 8_388_608)
    }
    /// 0 … 1
    @inline(__always) mutating func unit() -> Float { bipolar() * 0.5 + 0.5 }
}

// MARK: LFO

struct LFO {
    enum Shape: Int { case sine, triangle, square, saw, random }
    var shape: Shape = .sine
    private var phase: Float = 0
    private var increment: Float = 0
    private var held: Float = 0
    private var rng = AudioRandom()
    mutating func set(rateHz: Double, sampleRate: Double) { increment = Float(rateHz / sampleRate) }
    mutating func reset(phase p: Float = 0) { phase = p }
    /// -1 … 1
    @inline(__always) mutating func next() -> Float {
        let p = phase
        phase += increment
        if phase >= 1 { phase -= 1; held = Float.random(in: -1...1, using: &rng) }
        switch shape {
        case .sine: return sinf(p * 2 * .pi)
        case .triangle: return p < 0.5 ? (p * 4 - 1) : (3 - p * 4)
        case .square: return p < 0.5 ? 1 : -1
        case .saw: return p * 2 - 1
        case .random: return held
        }
    }
    /// The value at the current phase plus an offset, without advancing (multi-voice use).
    @inline(__always) func peek(phaseOffset: Float) -> Float {
        var p = phase + phaseOffset
        if p >= 1 { p -= 1 }
        switch shape {
        case .sine: return sinf(p * 2 * .pi)
        case .triangle: return p < 0.5 ? (p * 4 - 1) : (3 - p * 4)
        case .square: return p < 0.5 ? 1 : -1
        case .saw: return p * 2 - 1
        case .random: return held
        }
    }
}

// MARK: Tempo sync

/// Note values for tempo-synced modulation (kit synth LFOs and envelopes): 4 bars
/// down to 1/64, with dotted (D) and triplet (T) values, and the sums every synced LFO shares:
/// a rate from the tempo and a phase locked to the song position.
enum TempoSync {
    /// Longest first, so the knob sweeps from slow to fast.
    static let names = ["4 BARS", "2 BARS", "1 BAR", "1/2D", "1/2", "1/4D", "1/2T", "1/4", "1/8D", "1/4T", "1/8", "1/16D",
                        "1/8T", "1/16", "1/32D", "1/16T", "1/32", "1/32T", "1/64"]
    /// Each name's length in quarter notes.
    static let lengths: [Double] = [16, 8, 4, 3, 2, 1.5, 4.0 / 3, 1, 0.75, 2.0 / 3, 0.5, 0.375,
                                    1.0 / 3, 0.25, 0.1875, 1.0 / 6, 0.125, 1.0 / 12, 0.0625]
    static func index(_ name: String) -> Int { names.firstIndex(of: name) ?? 7 }
    /// Quarter notes in `division` (clamped into the list).
    @inline(__always) static func beats(_ division: Int) -> Double { lengths[min(max(division, 0), lengths.count - 1)] }
    /// One cycle per `beats` quarter notes at `tempo` BPM, in Hz.
    @inline(__always) static func hz(tempo: Double, beats: Double) -> Double { max(tempo, 1) / 60 / max(beats, 1e-6) }
    @inline(__always) static func hz(tempo: Double, division: Int) -> Double { hz(tempo: tempo, beats: beats(division)) }
    /// A note value's length in seconds at `tempo` BPM.
    @inline(__always) static func seconds(tempo: Double, division: Int) -> Double { beats(division) * 60 / max(tempo, 1) }
    /// 0 ..< 1: where a cycle of `division` is at song position `beat` (quarter notes from the
    /// song start). Every cycle starts on a multiple of its length, so the wave lines up with the
    /// bars and starts over wherever Play or a locate puts the playhead.
    @inline(__always) static func phase(beat: Double, division: Int) -> Float {
        let c = beat / beats(division)
        return Float(c - c.rounded(.down))
    }
}

/// The song position a synced modulator reads, in quarter notes: the host's beat while the
/// song plays (so Play and every locate restart the wave in step), and its own count at the
/// same tempo while stopped (synced LFOs keep moving when you play the keys). Audio thread.
struct TempoSyncClock {
    /// Quarter notes at the first frame of this render block.
    private(set) var beat: Double = 0
    /// Quarter notes per frame.
    private(set) var perFrame: Double = 120.0 / 60 / 48_000
    private var nextBeat: Double = 0

    /// At the start of a block (frame 0): the host's tempo, transport and song position.
    mutating func startBlock(tempo: Double, playing: Bool, songBeat: Double, sampleRate: Double) {
        perFrame = max(tempo, 1) / 60 / max(sampleRate, 1)
        beat = playing ? songBeat : nextBeat
    }
    /// After frames `..< to` of the block were rendered.
    mutating func rendered(to: Int) { nextBeat = beat + Double(to) * perFrame }
    /// Quarter notes at frame `i` of the block.
    @inline(__always) func beat(at i: Int) -> Double { beat + Double(i) * perFrame }
}

// MARK: Waveshapers

enum Shaper {
    /// Fast tanh.
    @inline(__always) static func tanhFast(_ x: Float) -> Float {
        let x2 = x * x
        let a = x * (135135 + x2 * (17325 + x2 * (378 + x2)))
        let b = 135135 + x2 * (62370 + x2 * (3150 + x2 * 28))
        return max(-1, min(1, a / b))
    }
    /// `tanhFast` on both channels of a stereo pair at once.
    @inline(__always) static func tanhFast(_ x: SIMD2<Float>) -> SIMD2<Float> {
        typealias P = SIMD2<Float>
        // One step a line (SIMD expressions with literals type-check slowly when nested).
        let x2: P = x * x
        var a: P = x2 + P(repeating: 378)
        a = a * x2 + P(repeating: 17325)
        a = a * x2 + P(repeating: 135135)
        a = a * x
        var b: P = x2 * P(repeating: 28) + P(repeating: 3150)
        b = b * x2 + P(repeating: 62370)
        b = b * x2 + P(repeating: 135135)
        let q: P = a / b
        return pointwiseMax(pointwiseMin(q, P(repeating: 1)), P(repeating: -1))
    }
    /// e^x for x ≤ 0 on a stereo pair, within about 2e-7 of expf and branch-free: 2^(x·log2 e)
    /// split at the nearest whole number (the 1.5·2^23 add rounds it), a degree-6 polynomial
    /// for the rest (|f| ≤ ½), the whole part written straight into the exponent bits.
    /// Down to e^−87.
    @inline(__always) static func expNegative(_ x: SIMD2<Float>) -> SIMD2<Float> {
        let t = pointwiseMax(x, SIMD2(repeating: -87)) * 1.442_695_04
        let r = t + 12_582_912
        let whole = unsafeBitCast(r, to: SIMD2<Int32>.self) &- 0x4B40_0000
        let f = t - (r - 12_582_912)
        var p = 1.540_353_0e-4 * f + 1.333_355_8e-3
        p = p * f + 9.618_129_1e-3
        p = p * f + 5.550_410_9e-2
        p = p * f + 0.240_226_51
        p = p * f + 0.693_147_18
        p = p * f + 1
        return p * unsafeBitCast((whole &+ 127) &<< 23, to: SIMD2<Float>.self)
    }
    /// Tube-ish asymmetry: a touch of second harmonic.
    @inline(__always) static func tube(_ x: Float, bias: Float) -> Float {
        tanhFast(x + bias) - tanhFast(bias)
    }
    /// Tape: soft knee with a gentle cubic.
    @inline(__always) static func tape(_ x: Float) -> Float {
        let c = max(-1.5, min(1.5, x))
        return c - c * c * c / 6.75
    }
    /// Hard clip with a thin soft edge (fuzz).
    @inline(__always) static func fuzz(_ x: Float) -> Float {
        let c = max(-1, min(1, x))
        return c * (1.5 - 0.5 * c * c)
    }
}

// MARK: Reverb pieces (Schroeder / Dattorro-style)

/// The ring both reverb pieces share: written once per sample at `w` across the whole
/// capacity, read `len` samples back. `setLength` moves `len` one sample every
/// `LengthSlew.every` samples toward the new length (a short pitch bend in the tail while SIZE
/// turns) instead of jumping the read point, which clicked.
struct LengthSlew {
    static let every = 4
    var len = 1, target = 1, count = 0
    /// One sample on: steps `len` toward `target` when it is due.
    @inline(__always) mutating func tick() {
        guard len != target else { return }
        count += 1
        if count >= LengthSlew.every { count = 0; len += target > len ? 1 : -1 }
    }
}

final class CombFilter {
    private var buf = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private var cap = 1
    private var w = 0
    private var slew = LengthSlew()
    private var store: Float = 0
    var feedback: Float = 0.8
    var damp: Float = 0.2
    init() { buf.initialize(to: 0) }
    deinit { buf.deallocate() }
    /// `capacity` (≥ length) is allocated up front so `setLength` can grow the delay later
    /// without allocating (a reverb's SIZE control).
    func prepare(length: Int, capacity: Int = 0) {
        buf.deallocate()
        cap = max(1, length, capacity)
        buf = .allocate(capacity: cap)
        buf.initialize(repeating: 0, count: cap)
        slew = LengthSlew(len: max(1, length), target: max(1, length)); w = 0; store = 0
    }
    /// Audio-thread safe: never allocates. The delay slides there (see `LengthSlew`).
    func setLength(_ n: Int) { slew.target = min(max(1, n), cap) }
    func reset() { buf.update(repeating: 0, count: cap); store = 0; slew.len = slew.target }
    @inline(__always) func process(_ x: Float) -> Float {
        var r = w - slew.len; if r < 0 { r += cap }
        let out = buf[r]
        store = out * (1 - damp) + store * damp
        buf[w] = x + store * feedback
        w += 1
        if w >= cap { w = 0 }
        slew.tick()
        return out
    }
    /// `acc[i] += a(x[i]); acc[i] += b(x[i]); acc[i] += c(x[i]); acc[i] += d(x[i])`: four combs
    /// in one loop, the same samples as running each over the block in turn. Each comb's damping
    /// recursion waits on its own last sample; side by side the four wait at once.
    static func process(_ a: CombFilter, _ b: CombFilter, _ c: CombFilter, _ d: CombFilter,
                        _ x: UnsafePointer<Float>, addInto acc: UnsafeMutablePointer<Float>, _ n: Int) {
        let bufA = a.buf, capA = a.cap, fbA = a.feedback, dA = a.damp, d1A = 1 - a.damp
        let bufB = b.buf, capB = b.cap, fbB = b.feedback, dB = b.damp, d1B = 1 - b.damp
        let bufC = c.buf, capC = c.cap, fbC = c.feedback, dC = c.damp, d1C = 1 - c.damp
        let bufD = d.buf, capD = d.cap, fbD = d.feedback, dD = d.damp, d1D = 1 - d.damp
        var wA = a.w, stA = a.store, slA = a.slew
        var wB = b.w, stB = b.store, slB = b.slew
        var wC = c.w, stC = c.store, slC = c.slew
        var wD = d.w, stD = d.store, slD = d.slew
        for i in 0..<n {
            let xi = x[i]
            var rA = wA - slA.len; if rA < 0 { rA += capA }
            var rB = wB - slB.len; if rB < 0 { rB += capB }
            var rC = wC - slC.len; if rC < 0 { rC += capC }
            var rD = wD - slD.len; if rD < 0 { rD += capD }
            let oA = bufA[rA], oB = bufB[rB], oC = bufC[rC], oD = bufD[rD]
            stA = oA * d1A + stA * dA
            stB = oB * d1B + stB * dB
            stC = oC * d1C + stC * dC
            stD = oD * d1D + stD * dD
            bufA[wA] = xi + stA * fbA
            bufB[wB] = xi + stB * fbB
            bufC[wC] = xi + stC * fbC
            bufD[wD] = xi + stD * fbD
            wA += 1; if wA >= capA { wA = 0 }
            wB += 1; if wB >= capB { wB = 0 }
            wC += 1; if wC >= capC { wC = 0 }
            wD += 1; if wD >= capD { wD = 0 }
            slA.tick(); slB.tick(); slC.tick(); slD.tick()
            var sum = acc[i]
            sum += oA; sum += oB; sum += oC; sum += oD
            acc[i] = sum
        }
        a.w = wA; a.store = stA; a.slew = slA
        b.w = wB; b.store = stB; b.slew = slB
        c.w = wC; c.store = stC; c.slew = slC
        d.w = wD; d.store = stD; d.slew = slD
    }
}

final class AllpassFilter {
    private var buf = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    private var cap = 1
    private var w = 0
    private var slew = LengthSlew()
    var feedback: Float = 0.5
    init() { buf.initialize(to: 0) }
    deinit { buf.deallocate() }
    func prepare(length: Int, capacity: Int = 0) {
        buf.deallocate()
        cap = max(1, length, capacity)
        buf = .allocate(capacity: cap)
        buf.initialize(repeating: 0, count: cap)
        slew = LengthSlew(len: max(1, length), target: max(1, length)); w = 0
    }
    /// Audio-thread safe: never allocates. The delay slides there (see `LengthSlew`).
    func setLength(_ n: Int) { slew.target = min(max(1, n), cap) }
    func reset() { buf.update(repeating: 0, count: cap); slew.len = slew.target }
    @inline(__always) private func readIndex() -> Int { let r = w - slew.len; return r < 0 ? r + cap : r }
    @inline(__always) func process(_ x: Float) -> Float {
        let b = buf[readIndex()]
        let out = -x + b
        buf[w] = x + b * feedback
        w += 1
        if w >= cap { w = 0 }
        slew.tick()
        return out
    }
    /// `process` over `n` samples in place.
    func process(inPlace x: UnsafeMutablePointer<Float>, _ n: Int) {
        let buf = self.buf, cap = self.cap, fb = feedback
        var w = self.w, slew = self.slew
        for i in 0..<n {
            var r = w - slew.len; if r < 0 { r += cap }
            let b = buf[r]
            let v = x[i]
            buf[w] = v + b * fb
            x[i] = -v + b
            w += 1
            if w >= cap { w = 0 }
            slew.tick()
        }
        self.w = w; self.slew = slew
    }

    /// A true (Schroeder lattice) allpass: flat magnitude, safe inside a feedback loop.
    /// (`process` is Freeverb's diffuser: gain peaks at (1 + g) / (1 - g).)
    @inline(__always) func processUnity(_ x: Float) -> Float {
        let b = buf[readIndex()]
        let wv = x + feedback * b
        let out = b - feedback * wv
        buf[w] = wv
        w += 1
        if w >= cap { w = 0 }
        slew.tick()
        return out
    }
}

/// A stereo Freeverb-style tank: 8 combs + 4 allpasses per side, right side offset.
final class ReverbTank {
    private let combsL = (0..<8).map { _ in CombFilter() }
    private let combsR = (0..<8).map { _ in CombFilter() }
    private let apL = (0..<4).map { _ in AllpassFilter() }
    private let apR = (0..<4).map { _ in AllpassFilter() }
    private static let combTunings = [1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617]
    private static let apTunings = [556, 441, 341, 225]
    private static let spread = 23
    /// Block work space (`blockLimit` frames).
    static let blockLimit = 256
    private let mono = UnsafeMutablePointer<Float>.allocate(capacity: ReverbTank.blockLimit)
    deinit { mono.deallocate() }

    private var baseScale = 1.0
    private var maxSize = 1.0
    /// `maxSize` (≥ 1) leaves room for `setSize` to make the room that much bigger.
    func prepare(sampleRate: Double, sizeScale: Double = 1, maxSize: Double = 1) {
        let scale = sampleRate / 44100 * sizeScale
        baseScale = scale
        self.maxSize = max(1, maxSize)
        let cap = self.maxSize
        for (i, c) in combsL.enumerated() { let n = Double(ReverbTank.combTunings[i]) * scale; c.prepare(length: Int(n), capacity: Int(n * cap) + 1) }
        for (i, c) in combsR.enumerated() { let n = Double(ReverbTank.combTunings[i] + ReverbTank.spread) * scale; c.prepare(length: Int(n), capacity: Int(n * cap) + 1) }
        for (i, a) in apL.enumerated() { let n = Double(ReverbTank.apTunings[i]) * scale; a.prepare(length: Int(n), capacity: Int(n * cap) + 1) }
        for (i, a) in apR.enumerated() { let n = Double(ReverbTank.apTunings[i] + ReverbTank.spread) * scale; a.prepare(length: Int(n), capacity: Int(n * cap) + 1) }
    }
    /// Room size as a multiple of the prepared size (0.25 … maxSize): every delay in the tank
    /// scales together, as the walls of a real room move. Audio-thread safe.
    func setSize(_ k: Double) {
        let s = baseScale * min(max(k, 0.25), maxSize)
        for (i, c) in combsL.enumerated() { c.setLength(Int(Double(ReverbTank.combTunings[i]) * s)) }
        for (i, c) in combsR.enumerated() { c.setLength(Int(Double(ReverbTank.combTunings[i] + ReverbTank.spread) * s)) }
        for (i, a) in apL.enumerated() { a.setLength(Int(Double(ReverbTank.apTunings[i]) * s)) }
        for (i, a) in apR.enumerated() { a.setLength(Int(Double(ReverbTank.apTunings[i] + ReverbTank.spread) * s)) }
    }
    /// Audio-thread safe: walks the lines in place (joining the arrays would allocate).
    func reset() {
        for c in combsL { c.reset() }
        for c in combsR { c.reset() }
        for a in apL { a.reset() }
        for a in apR { a.reset() }
    }
    /// Audio thread, every block: no new arrays (R RT AUDIT).
    func set(feedback: Float, damp: Float) {
        for c in combsL { c.feedback = feedback; c.damp = damp }
        for c in combsR { c.feedback = feedback; c.damp = damp }
    }
    @inline(__always) func process(_ inL: Float, _ inR: Float) -> (Float, Float) {
        let input = (inL + inR) * 0.015
        var l: Float = 0, r: Float = 0
        for c in combsL { l += c.process(input) }
        for c in combsR { r += c.process(input) }
        for a in apL { l = a.process(l) }
        for a in apR { r = a.process(r) }
        return (l, r)
    }
    /// `process` over a block: `outL/outR[i] = process(inL[i], inR[i])` (any `n`; the same
    /// results, one delay line at a time). The outputs may not alias the inputs.
    func process(_ inL: UnsafePointer<Float>, _ inR: UnsafePointer<Float>,
                 _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>, _ n: Int) {
        var done = 0
        while done < n {
            let m = min(ReverbTank.blockLimit, n - done)
            let x = mono, l = outL + done, r = outR + done
            for i in 0..<m { x[i] = (inL[done + i] + inR[done + i]) * 0.015; l[i] = 0; r[i] = 0 }
            CombFilter.process(combsL[0], combsL[1], combsL[2], combsL[3], x, addInto: l, m)
            CombFilter.process(combsL[4], combsL[5], combsL[6], combsL[7], x, addInto: l, m)
            CombFilter.process(combsR[0], combsR[1], combsR[2], combsR[3], x, addInto: r, m)
            CombFilter.process(combsR[4], combsR[5], combsR[6], combsR[7], x, addInto: r, m)
            for a in apL { a.process(inPlace: l, m) }
            for a in apR { a.process(inPlace: r, m) }
            done += m
        }
    }
}

// MARK: Helpers

@inline(__always) func dbToLin(_ db: Float) -> Float { db <= -120 ? 0 : powf(10, db / 20) }
@inline(__always) func linToDb(_ x: Float) -> Float { x <= 1e-7 ? -140 : 20 * log10f(x) }
@inline(__always) func lerp(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

/// A gain set once per rendered slice and read per sample: across each slice it moves in a
/// straight line from where it was to the new value, so a level that glides (16-frame slices:
/// `ModuleBase.sliceFrames`, `KitMailbox.sliceFrames`) never steps and never clicks. The first
/// value it is given is taken at once (no fade-in when a module starts).
/// Usage: `ramp.set(g)` in update() (a stock plug-in: at the top of `process`), then
/// `ramp.begin(frames: b.frames)` and `ramp.next()` per sample; `snap()` in reset().
/// The native core reads and steps it in place (`DAWGainRamp`, Native/DSPBlocks.h).
typealias GainRamp = DAWGainRamp

extension DAWGainRamp {
    init() { self.init(1) }
    init(_ g: Float) { self.init(value: g, target: g, increment: 0, left: 0, primed: false) }
    @inline(__always) mutating func set(_ g: Float) {
        target = g
        if !primed { value = g; primed = true }
    }
    /// Jumps to the target (reset).
    @inline(__always) mutating func snap() { value = target; left = 0 }
    @inline(__always) mutating func begin(frames: Int) {
        if value == target || frames <= 0 { left = 0; value = target; return }
        left = frames
        increment = (target - value) / Float(frames)
    }
    @inline(__always) mutating func next() -> Float {
        guard left > 0 else { return value }
        left -= 1
        value = left == 0 ? target : value + increment
        return value
    }
}

// MARK: 2× oversampling (linear-phase half-band FIR, 47 taps, −81 dB stopband)
//
// Used round every waveshaper that makes harmonics, so the drive doesn't alias into a fizz.
// Latency: 23 samples at the base rate (reported by the module so Dry/Wet stays aligned).
//
// A half-band filter: every odd tap but the centre (½) is zero, and the taps are symmetric, so
// only the 12 distinct outer taps are stored and each multiplies a pair of samples. Upsampling
// costs 12 multiplies per base sample (the second output of a pair is the centre tap: the input
// from 11 samples back), downsampling 13.

final class Oversampler2x {
    /// h[0], h[2] … h[22]: the even taps up to the centre (h[24] … h[46] mirror them).
    static let outer: [Float] = [-0.000197701, 0.000576433, -0.001351457, 0.002728362, -0.004987051, 0.008498243,
                                 -0.013787095, 0.021711843, -0.033978732, 0.054943908, -0.100656701, 0.316457153]
    static let latency = 23
    private static let n = 47, m = 24, k = 12
    private let c: UnsafeMutablePointer<Float>      // `outer`
    private let up: UnsafeMutablePointer<Float>     // base-rate ring (×2), stored twice so a window never wraps
    private let down: UnsafeMutablePointer<Float>   // 2x-rate ring, stored twice
    private var upIdx = 0, downIdx = 0
    /// The block calls' 2x buffer (`chunk` base-rate frames at a time).
    static let chunk = 256
    private let work: UnsafeMutablePointer<Float>

    init() {
        let n = Oversampler2x.n, m = Oversampler2x.m
        c = .allocate(capacity: Oversampler2x.k); c.initialize(from: Oversampler2x.outer, count: Oversampler2x.k)
        up = .allocate(capacity: 2 * m); up.initialize(repeating: 0, count: 2 * m)
        down = .allocate(capacity: 2 * n); down.initialize(repeating: 0, count: 2 * n)
        work = .allocate(capacity: 2 * Oversampler2x.chunk); work.initialize(repeating: 0, count: 2 * Oversampler2x.chunk)
    }
    deinit { c.deallocate(); up.deallocate(); down.deallocate(); work.deallocate() }

    func reset() { up.update(repeating: 0, count: 2 * Oversampler2x.m); down.update(repeating: 0, count: 2 * Oversampler2x.n); upIdx = 0; downIdx = 0 }

    /// The memory lent to a native kernel that oversamples inside its own sample loop (SUPER
    /// SAMPLER): taps, rings and positions; setting it takes the positions back.
    var native: DAWOversampler {
        get { DAWOversampler(coef: c, up: up, down: down, upIndex: upIdx, downIndex: downIdx) }
        set { upIdx = newValue.upIndex; downIdx = newValue.downIndex }
    }

    /// Σ c[i]·(w[i·step] + w[last − i·step]) over the 12 outer taps, four running sums (they
    /// pipeline; one sum waits on itself).
    @inline(__always) private func folded(_ w: UnsafeMutablePointer<Float>, step: Int, last: Int) -> Float {
        var s0: Float = 0, s1: Float = 0, s2: Float = 0, s3: Float = 0
        var i = 0
        while i < Oversampler2x.k {
            s0 += c[i] * (w[i * step] + w[last - i * step])
            s1 += c[i + 1] * (w[(i + 1) * step] + w[last - (i + 1) * step])
            s2 += c[i + 2] * (w[(i + 2) * step] + w[last - (i + 2) * step])
            s3 += c[i + 3] * (w[(i + 3) * step] + w[last - (i + 3) * step])
            i += 4
        }
        return (s0 + s1) + (s2 + s3)
    }

    @inline(__always) private func pushUp(_ x: Float) -> UnsafeMutablePointer<Float> {
        let m = Oversampler2x.m
        up[upIdx] = x * 2; up[upIdx + m] = x * 2
        upIdx += 1; if upIdx >= m { upIdx = 0 }
        return up + upIdx                       // oldest … newest
    }
    @inline(__always) private func pushDown(_ y: Float) {
        let n = Oversampler2x.n
        down[downIdx] = y; down[downIdx + n] = y
        downIdx += 1; if downIdx >= n { downIdx = 0 }
    }

    /// One base-rate sample in, two 2x-rate samples out.
    @inline(__always) func upsample(_ x: Float) -> (Float, Float) {
        let w = pushUp(x)
        return (folded(w, step: 1, last: Oversampler2x.m - 1), w[Oversampler2x.k] * 0.5)
    }
    /// Two 2x-rate samples in, one base-rate sample out.
    @inline(__always) func downsample(_ a: Float, _ b: Float) -> Float {
        // Filter at the first of the pair: an exact 23-sample latency (the second only fills the ring).
        pushDown(a)
        let w = down + downIdx
        let y = folded(w, step: 2, last: Oversampler2x.n - 1) + w[Oversampler2x.latency] * 0.5
        pushDown(b)
        return y
    }

    /// `count` base-rate samples up to 2 × `count` at twice the rate, in one native call
    /// (Native/Oversampler2x.cpp): sample for sample `upsample`.
    func upsample(_ x: UnsafePointer<Float>, into out2x: UnsafeMutablePointer<Float>, _ count: Int) {
        daw_os2x_upsample(c, up, &upIdx, x, out2x, count)
    }
    /// 2 × `count` twice-rate samples back down to `count` (may be the same buffer: each output
    /// lands behind every input still to be read): sample for sample `downsample`.
    func downsample(_ in2x: UnsafePointer<Float>, into y: UnsafeMutablePointer<Float>, _ count: Int) {
        daw_os2x_downsample(c, down, &downIdx, in2x, y, count)
    }

    /// Both channels of a stereo pair through their 2x paths, a block at a time: `xa` / `xb`
    /// (any length) are upsampled `chunk` frames at a time, `body` runs the two 2x buffers
    /// (both channels in one loop: two independent chains side by side, which the processor
    /// overlaps), and the results are downsampled back in place. Sample for sample the same as
    /// `upsample` / `downsample`, which stay for the effects that oversample one sample at a time.
    static func oversampled(_ a: Oversampler2x, _ xa: UnsafeMutablePointer<Float>, _ b: Oversampler2x, _ xb: UnsafeMutablePointer<Float>,
                            _ count: Int, _ body: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) {
        var done = 0
        while done < count {
            let len = min(chunk, count - done)
            a.upsample(xa + done, into: a.work, len); b.upsample(xb + done, into: b.work, len)
            body(a.work, b.work, 2 * len)
            a.downsample(a.work, into: xa + done, len); b.downsample(b.work, into: xb + done, len)
            done += len
        }
    }
}

/// Per-frame values worked out ahead of a block kernel (a glide's or ramp's value at every
/// frame): `lanes` rows of `Oversampler2x.chunk` floats, allocated once by the owner.
final class ChunkLanes {
    private let base: UnsafeMutablePointer<Float>
    init(_ lanes: Int) {
        base = .allocate(capacity: lanes * Oversampler2x.chunk)
        base.initialize(repeating: 0, count: lanes * Oversampler2x.chunk)
    }
    deinit { base.deallocate() }
    @inline(__always) subscript(_ lane: Int) -> UnsafeMutablePointer<Float> { base + lane * Oversampler2x.chunk }
}

// MARK: Reverb return timing and sidechain. No allocations in the sample loop.
enum ReverbTiming {
    // Quarter-note beats. At the engine's 20 BPM lower bound the largest delay is 2.25 s.
    static let names = ["FREE", "1/64", "1/32T", "1/32", "1/16T", "1/16", "1/16D", "1/8T", "1/8", "1/8D"]
    static let beats: [Double] = [0, 0.0625, 1.0/12, 0.125, 1.0/6, 0.25, 0.375, 1.0/3, 0.5, 0.75]
    static let maxSeconds = 2.25
    @inline(__always) static func seconds(_ division: Int, tempo: Double, free: Double = 0) -> Double {
        guard division > 0, division < beats.count else { return free }
        return beats[division] * 60 / max(20, tempo.isFinite ? tempo : 120)
    }
}

/// Linked stereo input detector; 5 ms attack, release set in milliseconds. The depth is the
/// maximum attenuation in dB and the threshold is the level at which soft ducking starts.
/// It reaches full depth 6 dB above threshold. It never touches the dry path or the tank.
struct ReverbDucking {
    private(set) var envelope: Float = 0
    private var depth: Float = 0, threshold: Float = 1
    private var depthTarget: Float = 0, thresholdTarget: Float = 1
    private var depthStage: Float = 0, thresholdStage: Float = 1
    private var controlStep: Float = 1
    private var controlRate: Double = 0
    private var primed = false
    private var attack: Float = 0, release: Float = 0
    mutating func configure(depthDB: Float, thresholdDB: Float, releaseMS: Float, sampleRate: Double, smoothControls: Bool = false) {
        depthTarget = 1 - Float(pow(10, -Double(max(0, depthDB))/20))
        thresholdTarget = Float(pow(10, Double(thresholdDB)/20))
        // The module's 16-frame parameter glide otherwise steps the wet attenuation.
        // Two short sample-rate poles remove those edges, without slowing the sidechain
        // envelope itself or changing a settled setting's physical dB response.
        if smoothControls && sampleRate != controlRate {
            controlStep = Float(1 - exp(-1 / (0.0004 * sampleRate)))
            controlRate = sampleRate
        }
        if !primed || !smoothControls {
            depth = depthTarget; depthStage = depthTarget
            threshold = thresholdTarget; thresholdStage = thresholdTarget
            primed = true
        }
        attack = Float(exp(-1 / (0.005 * sampleRate)))
        release = Float(exp(-1 / (max(0.01, Double(releaseMS)/1000) * sampleRate)))
    }
    mutating func reset() { envelope = 0; primed = false }
    @inline(__always) private static func glide(_ value: Float, toward target: Float, step: Float) -> Float {
        let error = target - value
        let next = value + error * step
        return abs(error) < 1e-7 || next == value ? target : next
    }
    @inline(__always) mutating func gain(_ l: Float, _ r: Float) -> Float {
        if depth != depthTarget || depthStage != depthTarget {
            depthStage = Self.glide(depthStage, toward: depthTarget, step: controlStep)
            depth = Self.glide(depth, toward: depthStage, step: controlStep)
        }
        if threshold != thresholdTarget || thresholdStage != thresholdTarget {
            thresholdStage = Self.glide(thresholdStage, toward: thresholdTarget, step: controlStep)
            threshold = Self.glide(threshold, toward: thresholdStage, step: controlStep)
        }
        let a = max(abs(l), abs(r))
        envelope = a + (a > envelope ? attack : release) * (envelope - a)
        return depth == 0 ? 1 : 1 - depth * min(1, max(0, (envelope - threshold) / threshold))
    }
}

/// Newly added wet filters retain warm histories and fade to exact unity at the neutral stops.
/// Only the filters a module actually owns are run; the older damping/EQ paths are unchanged.
struct ReverbWetEQ {
    private var hp = DAWStereoBiquad(), lp = DAWStereoBiquad()
    private var lowAim: Float = 0, highAim: Float = 0, lowMix: Float = 0, highMix: Float = 0
    private var lowHz: Double = -1, highHz: Double = -1
    private var hasLow = false, hasHigh = false
    private var step: Float = 1
    mutating func configure(low: Double?, high: Double?, rate: Double) {
        hasLow = low != nil; hasHigh = high != nil
        step = Float(1 / max(1, 0.005 * rate))
        if let low {
            lowAim = low > 20 ? 1 : 0
            let hz = min(low, rate * 0.45)
            if hz != lowHz { hp.set(.highpass, frequency: hz, q: 0.71, sampleRate: rate); lowHz = hz }
        }
        if let high {
            // Above the usable Nyquist margin the filter is out, not suddenly a 0.45 Fs cut.
            let upper = min(20_000, rate * 0.45)
            highAim = Float(min(1, max(0, (upper - high) / max(upper * 0.05, 1))))
            let hz = min(high, upper)
            if hz != highHz { lp.set(.lowpass, frequency: hz, q: 0.71, sampleRate: rate); highHz = hz }
        }
    }
    mutating func reset() {
        hp.reset(); lp.reset(); lowHz = -1; highHz = -1; lowMix = 0; highMix = 0
    }
    @inline(__always) mutating func wet(_ l: Float, _ r: Float) -> (Float,Float) {
        var a = l, b = r
        if hasLow {
            let x = hp.l.process(a), y = hp.r.process(b)
            lowMix += max(-step, min(step, lowAim - lowMix))
            if lowMix > 0 { a += (x-a)*lowMix; b += (y-b)*lowMix }
        }
        if hasHigh {
            let x = lp.l.process(a), y = lp.r.process(b)
            highMix += max(-step, min(step, highAim - highMix))
            if highMix > 0 { a += (x-a)*highMix; b += (y-b)*highMix }
        }
        return (a,b)
    }
}
