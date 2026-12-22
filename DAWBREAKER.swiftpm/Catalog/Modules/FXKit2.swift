// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - More building blocks for the new lineup (filters, phasers, delays, reverbs)
//
// All allocation happens in prepare; the per-sample paths are plain arithmetic. Filter
// coefficients that need a tan() are refreshed every `controlEvery` samples rather than every
// sample (the modulation is far slower than that), which keeps CPU low.

let controlEvery = 8

/// Zero-delay-feedback state-variable filter (trapezoidal). Stable at any cutoff / Q, smooth
/// under modulation: LP / BP / HP / notch from the same two states.
struct SVF {
    private var ic1: Float = 0, ic2: Float = 0
    private var a1: Float = 1, a2: Float = 0, a3: Float = 0
    private(set) var k: Float = 1.4
    mutating func reset() { ic1 = 0; ic2 = 0 }
    mutating func set(cutoff: Float, q: Float, sampleRate: Float) {
        let g = tanf(Float.pi * clampF(cutoff, 10, sampleRate * 0.45) / sampleRate)
        k = 1 / max(q, 0.05)
        a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2
    }
    /// (low, band, high)
    @inline(__always) mutating func process(_ v0: Float) -> (Float, Float, Float) {
        let v3 = v0 - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        return (v2, v1, v0 - k * v1 - v2)
    }
}

/// A transistor-ladder low-pass (four one-pole stages with tanh feedback) whose output can be
/// taken after 1, 2, 3 or 4 stages (6 / 12 / 18 / 24 dB per octave).
struct Ladder {
    private var s: (Float, Float, Float, Float) = (0, 0, 0, 0)
    private var g: Float = 0.1
    mutating func reset() { s = (0, 0, 0, 0) }
    mutating func set(cutoff: Float, sampleRate: Float) {
        let wc = 2 * Float.pi * clampF(cutoff, 10, sampleRate * 0.42) / sampleRate
        g = 0.9892 * wc - 0.4342 * wc * wc + 0.1381 * wc * wc * wc - 0.0202 * wc * wc * wc * wc
    }
    /// `res` 0…1 (self-oscillates near 1), `poles` 1…4.
    @inline(__always) mutating func process(_ x: Float, res: Float, poles: Int, drive: Float) -> Float {
        let fb = res * 4.0 * (1.0029 + 0.0526 * g - 0.926 * g * g + 0.0218 * g * g * g)
        let u = Shaper.tanhFast((x - fb * s.3) * drive)
        s.0 += g * (u - s.0)
        s.1 += g * (s.0 - s.1)
        s.2 += g * (s.1 - s.2)
        s.3 += g * (s.2 - s.3)
        let out: Float
        switch poles { case 1: out = s.0; case 2: out = s.1; case 3: out = s.2; default: out = s.3 }
        // Gain lost to resonance, made up (the classic ladder gets thinner as it rings).
        return out * (1 + res * 1.2) / max(drive, 1)
    }
    /// The output after `poles` stages from the current state (call after `process`).
    @inline(__always) func tap(_ poles: Int, res: Float, drive: Float) -> Float {
        let out: Float
        switch poles { case 1: out = s.0; case 2: out = s.1; case 3: out = s.2; default: out = s.3 }
        return out * (1 + res * 1.2) / max(drive, 1)
    }
}

/// A chain of first-order allpasses all swept together (a phaser's stages).
struct PhaserStages {
    private var x1: (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    private var y1: (Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float, Float) = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    private var a: Float = 0
    mutating func reset() {
        x1 = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0); y1 = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }
    mutating func set(frequency: Float, sampleRate: Float) {
        let t = tanf(Float.pi * clampF(frequency, 20, sampleRate * 0.45) / sampleRate)
        a = (t - 1) / (t + 1)
    }
    @inline(__always) private static func ap(_ x: Float, _ a: Float, _ xp: inout Float, _ yp: inout Float) -> Float {
        let y = a * x + xp - a * yp
        xp = x; yp = y
        return y
    }
    /// Runs `count` stages (1…12).
    @inline(__always) mutating func process(_ x: Float, count: Int) -> Float {
        var v = x
        let a = self.a
        if count > 0 { v = PhaserStages.ap(v, a, &x1.0, &y1.0) }
        if count > 1 { v = PhaserStages.ap(v, a, &x1.1, &y1.1) }
        if count > 2 { v = PhaserStages.ap(v, a, &x1.2, &y1.2) }
        if count > 3 { v = PhaserStages.ap(v, a, &x1.3, &y1.3) }
        if count > 4 { v = PhaserStages.ap(v, a, &x1.4, &y1.4) }
        if count > 5 { v = PhaserStages.ap(v, a, &x1.5, &y1.5) }
        if count > 6 { v = PhaserStages.ap(v, a, &x1.6, &y1.6) }
        if count > 7 { v = PhaserStages.ap(v, a, &x1.7, &y1.7) }
        if count > 8 { v = PhaserStages.ap(v, a, &x1.8, &y1.8) }
        if count > 9 { v = PhaserStages.ap(v, a, &x1.9, &y1.9) }
        if count > 10 { v = PhaserStages.ap(v, a, &x1.10, &y1.10) }
        if count > 11 { v = PhaserStages.ap(v, a, &x1.11, &y1.11) }
        return v
    }
}

/// Fast LFO shapes, phase 0…1 → −1…1. Square and saw have softened edges (no clicks).
enum LFOShape {
    @inline(__always) static func sine(_ p: Double) -> Float { sinf(Float(p - floor(p)) * 2 * .pi) }
    @inline(__always) static func triangle(_ p: Double) -> Float {
        let ph = Float(p - floor(p)); return ph < 0.5 ? ph * 4 - 1 : 3 - ph * 4
    }
    @inline(__always) static func square(_ p: Double) -> Float { Shaper.tanhFast(sine(p) * 10) }
    @inline(__always) static func saw(_ p: Double) -> Float {
        let ph = Float(p - floor(p))
        // Ramp up, with a 3 % fall instead of a vertical edge.
        return ph < 0.97 ? ph / 0.97 * 2 - 1 : 1 - (ph - 0.97) / 0.03 * 2
    }
    /// 0 sine, 1 triangle, 2 square, 3 saw.
    @inline(__always) static func value(_ p: Double, _ shape: Int) -> Float {
        switch shape { case 1: return triangle(p); case 2: return square(p); case 3: return saw(p); default: return sine(p) }
    }
}

/// Tempo note lengths in beats for the synced RATE / TIME knobs.
enum NoteValues {
    static let names = ["1/1", "1/2", "1/4", "1/8", "1/16", "1/32", "1/64"]
    static let beats: [Double] = [4, 2, 1, 0.5, 0.25, 0.125, 0.0625]
    /// Seconds for a note value at the host tempo.
    @inline(__always) static func seconds(_ i: Int) -> Double { beats[min(max(i, 0), beats.count - 1)] * 60 / ModuleClock.tempo }
}

// MARK: Feedback-delay-network reverb (8 lines, Householder mixing)
//
// The engine behind every room, hall, plate-like and gated reverb in the lineup. Lengths are
// mutually prime-ish and scale with SIZE (gliding, so moving SIZE never clicks); each line has
// its own decay gain from RT60, a two-band decay (LOW DECAY multiplies the RT60 below ~300 Hz,
// DAMPING / HIGH CUT pull the top down), and two lines are gently modulated so the tail
// doesn't ring metallic. Input: pre-delay → four diffusers (DIFFUSION) → the network.

final class FDNReverb {
    static let baseMs: [Double] = [29.7, 37.1, 41.1, 43.7, 53.3, 59.9, 67.1, 73.3]
    private static let diffMs: [Double] = [4.7, 3.6, 12.7, 9.3]
    /// Everything the sample loop touches, in raw memory allocated in prepare, run by the native
    /// core (Native/Reverb.cpp) with the early reflections (`ReverbBase`).
    var state: DAWFDN
    // Line and diffuser positions: per line start, cap, wr (3 × 8), then per diffuser dStart,
    // dLen, dIdx (3 × 4).
    private let pos: UnsafeMutablePointer<Int>
    private var start: UnsafeMutablePointer<Int> { pos }
    private var cap: UnsafeMutablePointer<Int> { pos + 8 }
    private var wr: UnsafeMutablePointer<Int> { pos + 16 }
    private var dStart: UnsafeMutablePointer<Int> { pos + 24 }
    private var dLen: UnsafeMutablePointer<Int> { pos + 28 }
    private var dIdx: UnsafeMutablePointer<Int> { pos + 32 }
    private let st: UnsafeMutablePointer<Float>   // per line: lp, low, gHi, gLo, o, baseLen (6 × 8)
    private var memCount = 0
    // Settings (set from the module's update; glided where they move the sound).
    /// 0.1 … 3 × the base lengths.
    var size: Glide {
        get { var g = Glide(state.size); g.target = state.sizeTarget; return g }
        set { state.size = newValue.value; state.sizeTarget = newValue.target }
    }
    /// Samples.
    var preDelay: Glide {
        get { var g = Glide(state.preDelay); g.target = state.preDelayTarget; return g }
        set { state.preDelay = newValue.value; state.preDelayTarget = newValue.target }
    }
    /// One-pole low-pass in the loop: 0 = open … 0.95 = dark.
    var dampCoef: Float { get { state.dampCoef } set { state.dampCoef = newValue } }
    /// Samples.
    var modDepth: Float { get { state.modDepth } set { state.modDepth = newValue } }
    /// Hz.
    var modRate: Float { get { state.modRate } set { state.modRate = newValue } }
    var freeze: Bool { get { state.freeze } set { state.freeze = newValue } }
    private var rt60: Float = 2, lowMult: Float = 1

    init() {
        st = .allocate(capacity: 48); st.initialize(repeating: 0, count: 48)
        pos = .allocate(capacity: 36); pos.initialize(repeating: 0, count: 36)
        for i in 0..<8 { pos[8 + i] = 1 }
        for i in 0..<4 { pos[28 + i] = 1 }
        state = DAWFDN(mem: nil, pos: pos, st: st, pre: DAWDelay(), diffusion: (0.43, 0.43, 0.36, 0.36), fs: 48000, modPhase: 0,
                       modRate: 0.5, modDepth: 0, dampCoef: 0.3, lowCoef: 0.04, size: 1, sizeTarget: 1, preDelay: 0, preDelayTarget: 0,
                       freeze: false)
    }
    deinit { state.mem?.deallocate(); state.pre.free(); st.deallocate(); pos.deallocate() }

    func prepare(sampleRate: Double, maxSize: Double = 3) {
        state.fs = Float(sampleRate)
        var total = 0
        for i in 0..<8 { start[i] = total; cap[i] = Int(FDNReverb.baseMs[i] / 1000 * maxSize * sampleRate) + 8; wr[i] = 0; total += cap[i] }
        for i in 0..<4 { dStart[i] = total; dLen[i] = max(1, Int(FDNReverb.diffMs[i] / 1000 * sampleRate)); dIdx[i] = 0; total += dLen[i] }
        state.mem?.deallocate()
        let mem = UnsafeMutablePointer<Float>.allocate(capacity: total)
        mem.initialize(repeating: 0, count: total)
        state.mem = mem; memCount = total
        for i in 0..<8 { st[40 + i] = Float(FDNReverb.baseMs[i] / 1000) * state.fs }
        state.pre.prepare(maxSeconds: 0.6, sampleRate: sampleRate)
        state.lowCoef = Float(1 - exp(-2 * Double.pi * 300 / sampleRate))
        setDecay(rt60: 2, lowMultiplier: 1)
        setDiffusion(0.6)
    }
    func reset() {
        state.mem?.update(repeating: 0, count: memCount); state.pre.reset()
        for k in 0..<8 { st[k] = 0; st[8 + k] = 0; st[32 + k] = 0 }
    }
    func setDiffusion(_ d: Float) { let c = clampF(d, 0, 1); state.diffusion = (c * 0.72, c * 0.72, c * 0.6, c * 0.6) }
    /// RT60 in seconds for the mids; `lowMultiplier` scales it below ~300 Hz.
    func setDecay(rt60 t: Float, lowMultiplier m: Float) { rt60 = max(t, 0.05); lowMult = max(m, 0.1); refreshGains(scale: state.size) }
    private func refreshGains(scale: Float) {
        for i in 0..<8 {
            let lenS = Float(FDNReverb.baseMs[i] / 1000) * scale
            st[16 + i] = powf(10, -3 * lenS / rt60)
            st[24 + i] = powf(10, -3 * lenS / (rt60 * lowMult))
        }
    }
    /// Recompute the per-line gains for the current size (call per block while SIZE glides).
    func blockUpdate() { refreshGains(scale: state.size) }
}

/// Early reflections: a multi-tap delay (L and R taps differ) scaled by room size. The taps and
/// the sample loop are in the native core (Native/Reverb.cpp), run with the tail (`ReverbBase`).
final class EarlyReflections {
    var state = DAWEarly(line: DAWDelay(), fs: 48000, size: 1, sizeTarget: 1)
    var size: Glide {
        get { var g = Glide(state.size); g.target = state.sizeTarget; return g }
        set { state.size = newValue.value; state.sizeTarget = newValue.target }
    }
    deinit { state.line.free() }
    func prepare(sampleRate: Double) { state.fs = Float(sampleRate); state.line.prepare(maxSeconds: 0.2, sampleRate: sampleRate) }
    func reset() { state.line.reset() }
}

/// Plays a delay line backwards in overlapping windows (two heads, crossfaded), the core of
/// reverse delay and reverse reverb. Window length in samples; `fade` 0…0.5 of each window.
typealias ReverseReader = DAWReverseHead

/// The heads' state is the native core's (REVERSE runs it there, Native/Delays.cpp); the reverbs
/// that reverse their wet sample by sample (DIGITAL REVERB, INVERSE) call `process`. The owner
/// frees the line.
extension DAWReverseHead {
    // Two heads half a window apart; each keeps the length it started its window with, so a new
    // length only ever begins at a head's silent seam (no jump mid-window).
    init() { self.init(line: DAWDelay(), posA: 0, lenA: 4800, posB: 2400, lenB: 4800, lengthTarget: 4800, fade: 0.25) }
    /// 0 … 1 through the current window.
    var progress: Float { posA / max(lenA, 1) }
    mutating func prepare(maxSeconds: Double, sampleRate: Double) { line.prepare(maxSeconds: maxSeconds * 2 + 0.05, sampleRate: sampleRate) }
    mutating func reset() { line.reset(); posA = 0; lenA = max(64, lengthTarget); lenB = lenA; posB = lenA * 0.5 }
    mutating func free() { line.free() }
    @inline(__always) private func w(_ p: Float, _ len: Float, _ f: Float) -> Float {
        let t = p / len
        return t < f ? t / f : (t > 1 - f ? (1 - t) / f : 1)
    }
    @inline(__always) mutating func process(_ x: Float, frozen: Bool) -> Float {
        if !frozen { line.push(x) }
        posA += 1
        if posA >= lenA { posA = 0; lenA = max(64, lengthTarget) }
        posB += 1
        if posB >= lenB { posB = 0; lenB = max(64, lengthTarget) }
        // Each head reads from 2·pos back: backwards through the input at normal speed.
        let a = line.read(1 + 2 * posA), b = line.read(1 + 2 * posB)
        let f = max(0.02, fade)
        let wa = w(posA, lenA, f), wb = w(posB, lenB, f)
        return (a * wa + b * wb) / max(0.5, wa + wb)
    }
}
