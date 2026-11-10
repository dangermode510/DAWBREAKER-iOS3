// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Building blocks for the second-generation rack modules (the new faces)
//
// FXModule adds three things to ModuleBase that every new module needs:
//   • the panel's BYPASS key, crossfaded per sample (never a hard switch);
//   • a readout for the face (needle / LCD / overload lamp), published with the telemetry;
//   • scratch buffers allocated in prepare, never on the audio thread.
// Everything here is allocation-free once prepared.

class FXModule: ModuleBase {
    /// Index of the panel's BYPASS toggle in the descriptor, if it has one.
    var bypassIndex: Int? { nil }
    /// Published with the telemetry (ModuleTelemetry.readout).
    var readoutValue: Float = 0

    private var dryL: UnsafeMutablePointer<Float>?
    private var dryR: UnsafeMutablePointer<Float>?
    private var dryCapacity = 0
    /// 0 = effect in, 1 = bypassed; glides per sample.
    private var bypassMix: Float = 0
    private var bypassStep: Float = 0.001

    deinit { dryL?.deallocate(); dryR?.deallocate() }

    final override func setup() {
        let cap = max(maximumFrames, 4096)
        if cap != dryCapacity {
            dryL?.deallocate(); dryR?.deallocate()
            dryL = .allocate(capacity: cap); dryR = .allocate(capacity: cap)
            dryL!.initialize(repeating: 0, count: cap); dryR!.initialize(repeating: 0, count: cap)
            dryCapacity = cap
        }
        bypassStep = Float(1 / (0.025 * sampleRate))   // 25 ms crossfade
        prepareFX()
    }

    /// Allocate and size everything (main thread).
    func prepareFX() {}
    /// Audio thread: process the block in place (the effect, fully wet).
    func renderFX(_ b: StereoBlock) {}

    final override func render(_ b: StereoBlock) {
        let target: Float = bypassIndex.map { on($0) ? 1 : 0 } ?? 0
        if target >= 1 && bypassMix >= 1 { gainReductionDB = 0; readoutValue = 0; return }
        let n = min(b.frames, dryCapacity)
        let fading = bypassMix != target || target > 0
        if fading, let dl = dryL, let dr = dryR {
            dl.update(from: b.left, count: n); dr.update(from: b.right, count: n)
        }
        renderFX(b)
        guard fading, let dl = dryL, let dr = dryR else { return }
        var m = bypassMix
        for i in 0..<n {
            m = m < target ? min(target, m + bypassStep) : max(target, m - bypassStep)
            b.left[i] += (dl[i] - b.left[i]) * m
            b.right[i] += (dr[i] - b.right[i]) * m
        }
        bypassMix = m
        if m >= 1 { gainReductionDB = 0 }
    }

    override func publishTelemetry(into slot: inout ModuleTelemetry) {
        super.publishTelemetry(into: &slot)
        slot.readout = readoutValue
    }
}

// MARK: Per-sample glide (gains that must never step at the 64-frame block edge)

struct Glide {
    var value: Float
    var target: Float
    init(_ v: Float = 0) { value = v; target = v }
    /// ~5 ms at 48 kHz.
    @inline(__always) mutating func next(_ k: Float = 0.004) -> Float { value += (target - value) * k; return value }
    mutating func snap() { value = target }
}

// MARK: 2× oversampling (linear-phase half-band FIR, 47 taps, −81 dB stopband)
//
// Used round every waveshaper that makes harmonics, so the drive doesn't alias into a fizz.
// Latency: 23 samples at the base rate (reported by the module so Dry/Wet stays aligned).

final class Oversampler2x {
    static let taps: [Float] = [-0.000197701, -0.000000214, 0.000576433, 0.000000423, -0.001351457, -0.000001060, 0.002728362, 0.000001703,
                                -0.004987051, -0.000002803, 0.008498243, 0.000003939, -0.013787095, -0.000005387, 0.021711843, 0.000006689,
                                -0.033978732, -0.000008032, 0.054943908, 0.000008893, -0.100656701, -0.000009560, 0.316457153, 0.500009742,
                                0.316457153, -0.000009560, -0.100656701, 0.000008893, 0.054943908, -0.000008032, -0.033978732, 0.000006689,
                                0.021711843, -0.000005387, -0.013787095, 0.000003939, 0.008498243, -0.000002803, -0.004987051, 0.000001703,
                                0.002728362, -0.000001060, -0.001351457, 0.000000423, 0.000576433, -0.000000214, -0.000197701]
    static let latency = 23
    private static let n = 47
    /// Polyphase upsampling: the zero-stuffed input only meets every other tap, so the first
    /// output of a pair runs the 24 even taps and the second the 23 odd ones, on a ring of
    /// base-rate samples. The same filter as running all 47 over the zero-stuffed signal.
    private static let m = 24
    private let h: UnsafeMutablePointer<Float>      // all 47 taps (downsampling)
    private let even: UnsafeMutablePointer<Float>   // h[0], h[2] … h[46]
    private let odd: UnsafeMutablePointer<Float>    // 0, h[1], h[3] … h[45] (lined up with the ring)
    private let up: UnsafeMutablePointer<Float>     // base-rate ring, stored twice so a window never wraps
    private let down: UnsafeMutablePointer<Float>   // 2x-rate ring, stored twice
    private var upIdx = 0, downIdx = 0
    /// The block calls' 2x buffer (`chunk` base-rate frames at a time).
    private static let chunk = 256
    private let work: UnsafeMutablePointer<Float>

    init() {
        let n = Oversampler2x.n, m = Oversampler2x.m
        h = .allocate(capacity: n); h.initialize(from: Oversampler2x.taps, count: n)
        even = .allocate(capacity: m); odd = .allocate(capacity: m)
        for i in 0..<m { even[i] = Oversampler2x.taps[2 * i]; odd[i] = i == 0 ? 0 : Oversampler2x.taps[2 * i - 1] }
        up = .allocate(capacity: 2 * m); up.initialize(repeating: 0, count: 2 * m)
        down = .allocate(capacity: 2 * n); down.initialize(repeating: 0, count: 2 * n)
        work = .allocate(capacity: 2 * Oversampler2x.chunk); work.initialize(repeating: 0, count: 2 * Oversampler2x.chunk)
    }
    deinit { h.deallocate(); even.deallocate(); odd.deallocate(); up.deallocate(); down.deallocate(); work.deallocate() }

    func reset() { up.update(repeating: 0, count: 2 * Oversampler2x.m); down.update(repeating: 0, count: 2 * Oversampler2x.n); upIdx = 0; downIdx = 0 }

    /// Σ c[k]·w[k] over `count` taps, four running sums (they pipeline; one sum waits on itself).
    @inline(__always) private static func dot(_ c: UnsafeMutablePointer<Float>, _ w: UnsafeMutablePointer<Float>, _ count: Int) -> Float {
        var s0: Float = 0, s1: Float = 0, s2: Float = 0, s3: Float = 0
        var k = 0
        while k + 4 <= count {
            s0 += c[k] * w[k]; s1 += c[k + 1] * w[k + 1]; s2 += c[k + 2] * w[k + 2]; s3 += c[k + 3] * w[k + 3]
            k += 4
        }
        while k < count { s0 += c[k] * w[k]; k += 1 }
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
        return (Oversampler2x.dot(even, w, Oversampler2x.m), Oversampler2x.dot(odd, w, Oversampler2x.m))
    }
    /// Two 2x-rate samples in, one base-rate sample out.
    @inline(__always) func downsample(_ a: Float, _ b: Float) -> Float {
        // Filter at the first of the pair: an exact 23-sample latency (the second only fills the ring).
        pushDown(a)
        let y = Oversampler2x.dot(h, down + downIdx, Oversampler2x.n)
        pushDown(b)
        return y
    }

    /// Both channels of a stereo pair through their 2x paths, a block at a time: `xa` / `xb`
    /// (any length) are upsampled `chunk` frames at a time, `body` runs the two 2x buffers
    /// (both channels in one loop: two independent chains side by side, which the processor
    /// overlaps), and the results are downsampled back in place. Sample for sample the same as
    /// `upsample` / `downsample`.
    static func oversampled(_ a: Oversampler2x, _ xa: UnsafeMutablePointer<Float>, _ b: Oversampler2x, _ xb: UnsafeMutablePointer<Float>,
                            _ count: Int, _ body: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int) -> Void) {
        var done = 0
        while done < count {
            let len = min(chunk, count - done)
            for i in 0..<len {
                (a.work[2 * i], a.work[2 * i + 1]) = a.upsample(xa[done + i])
                (b.work[2 * i], b.work[2 * i + 1]) = b.upsample(xb[done + i])
            }
            body(a.work, b.work, 2 * len)
            for i in 0..<len {
                xa[done + i] = a.downsample(a.work[2 * i], a.work[2 * i + 1])
                xb[done + i] = b.downsample(b.work[2 * i], b.work[2 * i + 1])
            }
            done += len
        }
    }
}

// MARK: Classic three-knob passive tone stack (TMB), solved exactly
//
// The bass / middle / treble network of the tweed-era American and British amps, as a
// third-order analog transfer function of its six parts (Yeh & Smith's solution), then the
// bilinear transform. So the knobs interact exactly as the circuit's do: the mid scoop at noon,
// bass and treble that load each other, everything down with all three at zero.

struct ToneStack {
    struct Parts { var r1, r2, r3, r4, c1, c2, c3: Double }
    /// Tweed / blackface American amp.
    static let american = Parts(r1: 250e3, r2: 1e6, r3: 25e3, r4: 56e3, c1: 250e-12, c2: 20e-9, c3: 20e-9)
    /// British lead head (smaller slope resistor, bigger treble cap: brighter, less scooped).
    static let british = Parts(r1: 220e3, r2: 1e6, r3: 22e3, r4: 33e3, c1: 470e-12, c2: 22e-9, c3: 22e-9)
    /// High-gain American rectifier head (fat, scooped).
    static let modern = Parts(r1: 250e3, r2: 1e6, r3: 25e3, r4: 47e3, c1: 500e-12, c2: 22e-9, c3: 22e-9)

    private var b0 = 1.0, b1 = 0.0, b2 = 0.0, b3 = 0.0, a1 = 0.0, a2 = 0.0, a3 = 0.0
    private var z1 = 0.0, z2 = 0.0, z3 = 0.0

    mutating func reset() { z1 = 0; z2 = 0; z3 = 0 }

    /// Knob positions 0…1. Bass is an audio-taper pot, mid and treble linear.
    mutating func set(_ p: Parts, bass: Double, mid: Double, treble: Double, sampleRate: Double) {
        let t = min(max(treble, 0), 1), m = min(max(mid, 0), 1)
        let l = pow(min(max(bass, 0), 1), 2.2)
        let R1 = p.r1, R2 = p.r2, R3 = p.r3, R4 = p.r4, C1 = p.c1, C2 = p.c2, C3 = p.c3
        let B1 = t * C1 * R1 + m * C3 * R3 + l * (C1 * R2 + C2 * R2) + (C1 * R3 + C2 * R3)
        var B2 = t * (C1 * C2 * R1 * R4 + C1 * C3 * R1 * R4) - m * m * (C1 * C3 * R3 * R3 + C2 * C3 * R3 * R3)
        B2 += m * (C1 * C3 * R1 * R3 + C1 * C3 * R3 * R3 + C2 * C3 * R3 * R3) + l * (C1 * C2 * R1 * R2 + C1 * C2 * R2 * R4 + C1 * C3 * R2 * R4)
        B2 += l * m * (C1 * C3 * R2 * R3 + C2 * C3 * R2 * R3) + (C1 * C2 * R1 * R3 + C1 * C2 * R3 * R4 + C1 * C3 * R3 * R4)
        let c123 = C1 * C2 * C3
        var B3 = l * m * c123 * (R1 * R2 * R3 + R2 * R3 * R4) - m * m * c123 * (R1 * R3 * R3 + R3 * R3 * R4)
        B3 += m * c123 * (R1 * R3 * R3 + R3 * R3 * R4) + t * c123 * R1 * R3 * R4 - t * m * c123 * R1 * R3 * R4 + t * l * c123 * R1 * R2 * R4
        let A0 = 1.0
        let A1 = (C1 * R1 + C1 * R3 + C2 * R3 + C2 * R4 + C3 * R4) + m * C3 * R3 + l * (C1 * R2 + C2 * R2)
        var A2 = m * (C1 * C3 * R1 * R3 - C2 * C3 * R3 * R4 + C1 * C3 * R3 * R3 + C2 * C3 * R3 * R3) + l * m * (C1 * C3 * R2 * R3 + C2 * C3 * R2 * R3)
        A2 += -m * m * (C1 * C3 * R3 * R3 + C2 * C3 * R3 * R3) + l * (C1 * C2 * R2 * R4 + C1 * C2 * R1 * R2 + C1 * C3 * R2 * R4 + C2 * C3 * R2 * R4)
        A2 += (C1 * C2 * R1 * R4 + C1 * C3 * R1 * R4 + C1 * C2 * R3 * R4 + C1 * C2 * R1 * R3 + C1 * C3 * R3 * R4 + C2 * C3 * R3 * R4)
        var A3 = l * m * c123 * (R1 * R2 * R3 + R2 * R3 * R4) - m * m * c123 * (R1 * R3 * R3 + R3 * R3 * R4)
        A3 += m * c123 * (R3 * R3 * R4 + R1 * R3 * R3 - R1 * R3 * R4) + l * c123 * R1 * R2 * R4 + c123 * R1 * R3 * R4
        let c = 2 * sampleRate, c2 = c * c, c3 = c2 * c
        let d0 = -A0 - A1 * c - A2 * c2 - A3 * c3
        let d1 = -3 * A0 - A1 * c + A2 * c2 + 3 * A3 * c3
        let d2 = -3 * A0 + A1 * c + A2 * c2 - 3 * A3 * c3
        let d3 = -A0 + A1 * c - A2 * c2 + A3 * c3
        let n0 = -B1 * c - B2 * c2 - B3 * c3
        let n1 = -B1 * c + B2 * c2 + 3 * B3 * c3
        let n2 = B1 * c + B2 * c2 - 3 * B3 * c3
        let n3 = B1 * c - B2 * c2 + B3 * c3
        b0 = n0 / d0; b1 = n1 / d0; b2 = n2 / d0; b3 = n3 / d0
        a1 = d1 / d0; a2 = d2 / d0; a3 = d3 / d0
    }

    @inline(__always) mutating func process(_ xf: Float) -> Float {
        let x = Double(xf)
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y + z3
        z3 = b3 * x - a3 * y
        return Float(y)
    }
}

// MARK: Triode and power-stage models

enum Tube {
    /// A 12AX7-style gain stage's transfer: soft grid-current limiting on the positive swing,
    /// a harder knee into cutoff on the negative one, so it makes even harmonics like the real
    /// stage. Output is normalised to about ±1.
    @inline(__always) static func triode(_ x: Float) -> Float {
        if x >= 0 { return Shaper.tanhFast(x) }            // grid conduction rounds the top
        return 1.4 * (expf(max(x, -12) / 1.4) - 1)          // into cutoff: a longer, firmer swing
    }
    /// Push-pull power stage: symmetric (odd harmonics), with a soft crossover-free knee.
    @inline(__always) static func pushPull(_ x: Float) -> Float { Shaper.tanhFast(x) }
}

/// One preamp triode: coupling-cap high-pass in, gain, the tube's curve, Miller low-pass out,
/// bias shifting with the signal (blocking distortion when driven hard).
struct TriodeStage {
    var hp = DAWOnePole()
    var lp = DAWOnePole()
    var dc = DCBlocker()
    var bias: Float = 0
    var gain: Float = 10
    mutating func set(gain g: Float, couplingHz: Double, millerHz: Double, sampleRate: Double) {
        gain = g
        hp.setLowpass(frequency: couplingHz, sampleRate: sampleRate)
        lp.setLowpass(frequency: millerHz, sampleRate: sampleRate)
    }
    mutating func reset() { hp.reset(); lp.reset(); dc.reset(); bias = 0 }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        let v = hp.highpass(x) * gain
        // Grid current charges the coupling cap on loud peaks: the bias walks negative.
        if v + bias > 0.6 { bias -= 0.00004 * (v + bias - 0.6) } else { bias *= 0.99995 }
        let y = Tube.triode(v + bias) - Tube.triode(bias)
        return dc.process(lp.process(y))
    }
}

// MARK: Allpass sections (unity in feedback: never the Freeverb kind)

/// First-order allpass, one coefficient. Stable for |a| < 1 and unity gain at every frequency.
struct Allpass1 {
    var a: Float = 0
    private var x1: Float = 0, y1: Float = 0
    mutating func reset() { x1 = 0; y1 = 0 }
    mutating func set(frequency: Double, sampleRate: Double) {
        let t = tan(Double.pi * min(frequency, sampleRate * 0.49) / sampleRate)
        a = Float((t - 1) / (t + 1))
    }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        let y = a * x + x1 - a * y1
        x1 = x; y1 = y
        return y
    }
}

// MARK: Bucket-brigade delay (analog chorus / ensemble chips)
//
// A modulated delay with the BBD's character: its clock-limited bandwidth (anti-alias and
// reconstruction filters), a touch of compander softness, and a little clock noise.

final class BBDLine {
    let line = DelayLine()
    var inLP = DAWBiquad(), outLP = DAWBiquad()
    func prepare(maxMs: Double, bandwidthHz: Double, sampleRate: Double) {
        line.prepare(maxSeconds: maxMs / 1000 + 0.01, sampleRate: sampleRate)
        inLP.set(.lowpass, frequency: bandwidthHz, q: 0.707, sampleRate: sampleRate)
        outLP.set(.lowpass, frequency: bandwidthHz, q: 0.707, sampleRate: sampleRate)
    }
    func reset() { line.reset(); inLP.reset(); outLP.reset() }
    /// Delay in samples (fractional).
    @inline(__always) func process(_ x: Float, delay: Float) -> Float {
        let v = Shaper.tanhFast(inLP.process(x) * 0.9) / 0.9
        line.push(v)
        return outLP.process(line.read(delay))
    }
}

// MARK: Linkwitz–Riley crossover (fourth order: the bands sum back flat)

struct LR4 {
    var lp1 = DAWBiquad(), lp2 = DAWBiquad(), hp1 = DAWBiquad(), hp2 = DAWBiquad()
    mutating func set(frequency: Double, sampleRate: Double) {
        lp1.set(.lowpass, frequency: frequency, q: 0.7071, sampleRate: sampleRate); lp2.set(.lowpass, frequency: frequency, q: 0.7071, sampleRate: sampleRate)
        hp1.set(.highpass, frequency: frequency, q: 0.7071, sampleRate: sampleRate); hp2.set(.highpass, frequency: frequency, q: 0.7071, sampleRate: sampleRate)
    }
    mutating func reset() { lp1.reset(); lp2.reset(); hp1.reset(); hp2.reset() }
    /// (low, high)
    @inline(__always) mutating func split(_ x: Float) -> (Float, Float) {
        (lp2.process(lp1.process(x)), hp2.process(hp1.process(x)))
    }
}

/// Phase-compensating allpass for a three-band split: run the low band through the high
/// crossover's allpass so all three bands line up when summed.
struct LR4Allpass {
    var lp = LR4()
    mutating func set(frequency: Double, sampleRate: Double) { lp.set(frequency: frequency, sampleRate: sampleRate) }
    mutating func reset() { lp.reset() }
    @inline(__always) mutating func process(_ x: Float) -> Float { let (l, h) = lp.split(x); return l + h }
}

// MARK: Small helpers

@inline(__always) func clampF(_ x: Float, _ lo: Float, _ hi: Float) -> Float { min(max(x, lo), hi) }

/// The rack's knob scale: 0…10 printed, read as 0…1.
@inline(__always) func tenths(_ x: Float) -> Float { clampF(x / 10, 0, 1) }

extension ParameterSpec {
    /// A 0…10 knob as printed on the hardware.
    static func dial(_ id: ParameterID, _ label: String, _ def: Double) -> ParameterSpec {
        ParameterSpec(id: id, label: label, minimum: 0, maximum: 10, defaultValue: def, unit: .none)
    }
    static func bypass(_ id: ParameterID) -> ParameterSpec { .toggle(id, label: "BYPASS") }
}
