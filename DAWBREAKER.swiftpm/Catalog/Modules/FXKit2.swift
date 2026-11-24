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
    // Everything lives in raw buffers allocated in prepare: the per-sample loop touches no
    // arrays of objects (no reference counting, no bounds checks on the audio thread).
    private var mem: UnsafeMutablePointer<Float>?
    private var memCount = 0
    // Line and diffuser positions in raw memory too (arrays cost a uniqueness check per write):
    // per line start, cap, wr (3 × 8), then per diffuser dStart, dLen, dIdx (3 × 4).
    private let pos: UnsafeMutablePointer<Int>
    private var start: UnsafeMutablePointer<Int> { pos }
    private var cap: UnsafeMutablePointer<Int> { pos + 8 }
    private var wr: UnsafeMutablePointer<Int> { pos + 16 }
    private var dStart: UnsafeMutablePointer<Int> { pos + 24 }
    private var dLen: UnsafeMutablePointer<Int> { pos + 28 }
    private var dIdx: UnsafeMutablePointer<Int> { pos + 32 }
    private var dFb: (Float, Float, Float, Float) = (0.43, 0.43, 0.36, 0.36)
    private let pre = DelayLine()
    private var st: UnsafeMutablePointer<Float>   // per line: lp, low, gHi, gLo, o, baseLen (6 × 8)
    private var fs: Float = 48000
    private var modPhase: Float = 0
    private var lowCoef: Float = 0.04
    // Settings (set from the module's update; glided where they move the sound).
    var size = Glide(1)          // 0.1 … 3 × the base lengths
    var preDelay = Glide(0)      // samples
    var dampCoef: Float = 0.3    // one-pole low-pass in the loop: 0 = open … 0.95 = dark
    var modDepth: Float = 0      // samples
    var modRate: Float = 0.5     // Hz
    var freeze = false
    private var rt60: Float = 2, lowMult: Float = 1

    init() {
        st = .allocate(capacity: 48); st.initialize(repeating: 0, count: 48)
        pos = .allocate(capacity: 36); pos.initialize(repeating: 0, count: 36)
        for i in 0..<8 { pos[8 + i] = 1 }
        for i in 0..<4 { pos[28 + i] = 1 }
    }
    deinit { mem?.deallocate(); st.deallocate(); pos.deallocate() }

    func prepare(sampleRate: Double, maxSize: Double = 3) {
        fs = Float(sampleRate)
        var total = 0
        for i in 0..<8 { start[i] = total; cap[i] = Int(FDNReverb.baseMs[i] / 1000 * maxSize * sampleRate) + 8; wr[i] = 0; total += cap[i] }
        for i in 0..<4 { dStart[i] = total; dLen[i] = max(1, Int(FDNReverb.diffMs[i] / 1000 * sampleRate)); dIdx[i] = 0; total += dLen[i] }
        mem?.deallocate()
        mem = .allocate(capacity: total); memCount = total
        mem!.initialize(repeating: 0, count: total)
        for i in 0..<8 { st[40 + i] = Float(FDNReverb.baseMs[i] / 1000) * fs }
        pre.prepare(maxSeconds: 0.6, sampleRate: sampleRate)
        lowCoef = Float(1 - exp(-2 * Double.pi * 300 / sampleRate))
        setDecay(rt60: 2, lowMultiplier: 1)
        setDiffusion(0.6)
    }
    func reset() {
        mem?.update(repeating: 0, count: memCount); pre.reset()
        for k in 0..<8 { st[k] = 0; st[8 + k] = 0; st[32 + k] = 0 }
    }
    func setDiffusion(_ d: Float) { let c = clampF(d, 0, 1); dFb = (c * 0.72, c * 0.72, c * 0.6, c * 0.6) }
    /// RT60 in seconds for the mids; `lowMultiplier` scales it below ~300 Hz.
    func setDecay(rt60 t: Float, lowMultiplier m: Float) { rt60 = max(t, 0.05); lowMult = max(m, 0.1); refreshGains(scale: size.value) }
    private func refreshGains(scale: Float) {
        for i in 0..<8 {
            let lenS = Float(FDNReverb.baseMs[i] / 1000) * scale
            st[16 + i] = powf(10, -3 * lenS / rt60)
            st[24 + i] = powf(10, -3 * lenS / (rt60 * lowMult))
        }
    }
    @inline(__always) private func diffuse(_ x: Float, _ k: Int, _ fb: Float, _ m: UnsafeMutablePointer<Float>) -> Float {
        let at = dStart[k] + dIdx[k]
        let b = m[at]
        m[at] = x + b * fb
        dIdx[k] += 1; if dIdx[k] >= dLen[k] { dIdx[k] = 0 }
        return -x + b
    }

    /// One stereo sample in → (wetL, wetR).
    @inline(__always) func process(_ inL: Float, _ inR: Float) -> (Float, Float) {
        guard let m = mem else { return (0, 0) }
        let sz = size.next(0.0004)
        let pd = preDelay.next(0.0008)
        pre.push((inL + inR) * 0.5)
        var x = pd >= 1 ? pre.read(pd) : (inL + inR) * 0.5
        if freeze { x = 0 }
        x = diffuse(x, 0, dFb.0, m); x = diffuse(x, 1, dFb.1, m); x = diffuse(x, 2, dFb.2, m); x = diffuse(x, 3, dFb.3, m)
        modPhase += modRate / fs
        if modPhase >= 1 { modPhase -= 1 }
        let md = modDepth > 0 ? sinf(modPhase * 2 * .pi) * modDepth : 0
        var sum: Float = 0
        let damp = dampCoef, lc = lowCoef, frz = freeze
        for i in 0..<8 {
            // Read the line (linear interpolation) at its current length.
            var d = st[40 + i] * sz + (i == 1 ? md : (i == 5 ? -md : 0))
            d = min(max(d, 1), Float(cap[i] - 2))
            let di = Int(d), f = d - Float(di)
            var i0 = wr[i] - di; if i0 < 0 { i0 += cap[i] }
            var i1 = i0 - 1; if i1 < 0 { i1 += cap[i] }
            let v = m[start[i] + i0] + (m[start[i] + i1] - m[start[i] + i0]) * f
            // Two-band decay: lows and highs lose energy at their own rates; damping darkens.
            st[8 + i] += lc * (v - st[8 + i])
            let lo = st[8 + i]
            let shaped = frz ? v : (lo * st[24 + i] + (v - lo) * st[16 + i])
            let y = frz ? shaped : shaped + damp * (st[i] - shaped)
            st[i] = y; st[32 + i] = y
            sum += y
        }
        let h = sum * 0.25          // Householder: o − (2/N)·Σo
        let inject: Float = x * 0.35
        for i in 0..<8 {
            m[start[i] + wr[i]] = st[32 + i] - h + (i & 1 == 0 ? inject : -inject)
            wr[i] += 1; if wr[i] >= cap[i] { wr[i] = 0 }
        }
        let o = st + 32
        let l = o[0] - o[2] + o[4] - o[6] + 0.5 * (o[1] - o[7])
        let r = o[1] - o[3] + o[5] - o[7] + 0.5 * (o[2] - o[4])
        return (l * 0.5, r * 0.5)
    }
    /// Recompute the per-line gains for the current size (call per block while SIZE glides).
    func blockUpdate() { refreshGains(scale: size.value) }
}

/// Early reflections: a multi-tap delay (L and R taps differ) scaled by room size.
final class EarlyReflections {
    private let line = DelayLine()
    private static let tapsL: [(Float, Float)] = [(4.3, 0.84), (9.7, 0.66), (15.1, 0.58), (21.9, 0.47), (29.3, 0.36), (37.9, 0.27)]
    private static let tapsR: [(Float, Float)] = [(5.9, 0.8), (11.3, 0.63), (17.6, 0.55), (24.2, 0.44), (32.8, 0.33), (41.5, 0.24)]
    private var fs: Float = 48000
    var size = Glide(1)
    func prepare(sampleRate: Double) { fs = Float(sampleRate); line.prepare(maxSeconds: 0.2, sampleRate: sampleRate) }
    func reset() { line.reset() }
    @inline(__always) func process(_ x: Float) -> (Float, Float) {
        let k = size.next(0.0004) * fs / 1000
        line.push(x)
        var l: Float = 0, r: Float = 0
        for t in EarlyReflections.tapsL { l += line.read(t.0 * k) * t.1 }
        for t in EarlyReflections.tapsR { r += line.read(t.0 * k) * t.1 }
        return (l * 0.45, r * 0.45)
    }
}

/// Plays a delay line backwards in overlapping windows (two heads, crossfaded), the core of
/// reverse delay and reverse reverb. Window length in samples; `fade` 0…0.5 of each window.
final class ReverseReader {
    private let line = DelayLine()
    // Two heads half a window apart; each keeps the length it started its window with, so a new
    // length only ever begins at a head's silent seam (no jump mid-window).
    private var posA: Float = 0, lenA: Float = 4800, posB: Float = 2400, lenB: Float = 4800
    var lengthTarget: Float = 4800
    var fade: Float = 0.25
    /// True for one sample at each window start (the lamp's blink).
    private(set) var restarted = false
    /// 0 … 1 through the current window.
    var progress: Float { posA / max(lenA, 1) }
    func prepare(maxSeconds: Double, sampleRate: Double) { line.prepare(maxSeconds: maxSeconds * 2 + 0.05, sampleRate: sampleRate) }
    func reset() { line.reset(); posA = 0; lenA = max(64, lengthTarget); lenB = lenA; posB = lenA * 0.5 }
    @inline(__always) private func w(_ p: Float, _ len: Float, _ f: Float) -> Float {
        let t = p / len
        return t < f ? t / f : (t > 1 - f ? (1 - t) / f : 1)
    }
    @inline(__always) func process(_ x: Float, frozen: Bool) -> Float {
        if !frozen { line.push(x) }
        restarted = false
        posA += 1
        if posA >= lenA { posA = 0; lenA = max(64, lengthTarget); restarted = true }
        posB += 1
        if posB >= lenB { posB = 0; lenB = max(64, lengthTarget) }
        // Each head reads from 2·pos back: backwards through the input at normal speed.
        let a = line.read(1 + 2 * posA), b = line.read(1 + 2 * posB)
        let f = max(0.02, fade)
        let wa = w(posA, lenA, f), wb = w(posB, lenB, f)
        return (a * wa + b * wb) / max(0.5, wa + wb)
    }
}
