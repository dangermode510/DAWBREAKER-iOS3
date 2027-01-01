// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(DAWNative)
import DAWNative
#endif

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
    /// Opt in only on the latency-audited Tape Cassette. Legacy panels retain their behavior.
    var alignPanelBypassLatency: Bool { false }
    /// Published with the telemetry (ModuleTelemetry.readout).
    var readoutValue: Float = 0

    private var dryL: UnsafeMutablePointer<Float>?
    private var dryR: UnsafeMutablePointer<Float>?
    private var dryCapacity = 0
    /// 0 = effect in, 1 = bypassed; glides per sample.
    private var bypassMix: Float = 0
    private var bypassStep: Float = 0.001
    private var alignedDryL: SampleDelay?, alignedDryR: SampleDelay?
    private var alignedAsleep = false, warmBypassFrames = 0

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
        if alignPanelBypassLatency {
            alignedDryL = SampleDelay(delaySamples: latencySamples)
            alignedDryR = SampleDelay(delaySamples: latencySamples)
        } else {
            alignedDryL = nil; alignedDryR = nil
        }
        prepareFX()
    }

    /// Allocate and size everything (main thread).
    func prepareFX() {}
    /// Audio thread: process the block in place (the effect, fully wet).
    func renderFX(_ b: StereoBlock) {}
    /// An explicitly latency-aligned panel can sleep its wet kernel while fully bypassed.
    /// Its owner resets only wet state, never the dry delay, before fading the kernel back in.
    func resumeAlignedPanelFX() {}

    override func reset() {
        super.reset()
        guard alignPanelBypassLatency else { return }
        alignedDryL?.reset(); alignedDryR?.reset()
        alignedAsleep = false; warmBypassFrames = 0
        // A saved bypass starts as delayed dry instead of briefly sounding its effect.
        bypassMix = bypassIndex.map { on($0) ? 1 : 0 } ?? 0
    }

    private func renderLatencyAlignedPanel(_ b: StereoBlock, target: Float, delayL: SampleDelay, delayR: SampleDelay,
                                           dl: UnsafeMutablePointer<Float>, dr: UnsafeMutablePointer<Float>) {
        // Delay always advances so switching the panel on/off never reorders dry samples.
        let n = min(b.frames, dryCapacity)
        // While fully active, only the last ring-capacity samples can be needed by a
        // future bypass fade. For a long block these overwrite the entire ring, so
        // physical write position may differ but all relative read ages are identical.
        // For blocks smaller than the ring, advance normally. No full-block dry copy.
        if target == 0 && bypassMix == 0 && warmBypassFrames == 0 && !alignedAsleep {
            let keep = min(n, delayL.delay + 1)
            let offset = n - keep
            delayL.process(input: b.left + offset, output: dl, frames: keep)
            delayR.process(input: b.right + offset, output: dr, frames: keep)
            renderFX(b)
            return
        }
        delayL.process(input: b.left, output: dl, frames: n)
        delayR.process(input: b.right, output: dr, frames: n)
        if target >= 1 && bypassMix >= 1 {
            b.left.update(from: dl, count: n); b.right.update(from: dr, count: n)
            gainReductionDB = 0; readoutValue = 0; alignedAsleep = true; warmBypassFrames = 0
            return
        }
        if alignedAsleep {
            // The expensive wet kernel has slept, so its old samples would be stale.
            // Prime it at unity dry for one reported latency before the existing 25 ms fade.
            alignedAsleep = false; resumeAlignedPanelFX()
            warmBypassFrames = latencySamples
        }
        // During fade-out, stop processing at the exact sample where the ramp reaches dry.
        // Rendering an unused wet tail would advance tape modulation/noise by a number of
        // hidden samples determined by callback partitioning, then resume a different sound.
        var wetFrames = n
        if target >= 1 {
            var predicted = bypassMix
            wetFrames = 0
            while wetFrames < n && predicted < 1 {
                predicted = min(1, predicted + bypassStep)
                wetFrames += 1
            }
        }
        if wetFrames > 0 {
            renderFX(StereoBlock(left: b.left, right: b.right, frames: wetFrames))
        }
        if target == 0 && bypassMix == 0 && warmBypassFrames == 0 { return }
        var m = bypassMix
        for i in 0..<n {
            if warmBypassFrames > 0 {
                warmBypassFrames -= 1; m = 1
            } else {
                m = m < target ? min(target, m + bypassStep) : max(target, m - bypassStep)
            }
            // Exact delayed dry at the endpoint, not a subtract/add of the wet output.
            if m >= 1 { b.left[i] = dl[i]; b.right[i] = dr[i] }
            else if m > 0 {
                b.left[i] += (dl[i] - b.left[i]) * m
                b.right[i] += (dr[i] - b.right[i]) * m
            }
        }
        bypassMix = m
        if m >= 1 {
            gainReductionDB = 0
            // During a resume prime m is also 1, but target is wet. Do not sleep/reset
            // that state: small callbacks must advance the entire prime then fade.
            if target >= 1 {
                readoutValue = 0; alignedAsleep = true; warmBypassFrames = 0
            }
        }
    }

    final override func render(_ b: StereoBlock) {
        let target: Float = bypassIndex.map { on($0) ? 1 : 0 } ?? 0
        if let al = alignedDryL, let ar = alignedDryR, let dl = dryL, let dr = dryR {
            renderLatencyAlignedPanel(b, target: target, delayL: al, delayR: ar, dl: dl, dr: dr)
            return
        }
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
    /// About 0.7 ms at 48 kHz. The knob values that feed it already glide over 1.5 ms
    /// (ControlGlide), so this only rounds off the 16-frame steps of that glide; switch fades
    /// (EFFECT IN, EQ IN, MONO) pass their own, longer rate.
    @inline(__always) mutating func next(_ k: Float = 0.03) -> Float { value += (target - value) * k; return value }
    /// The rate for a switch's crossfade (about 5 ms at 48 kHz).
    static let switchRate: Float = 0.004
    /// The rate for a knob that moves a modulated delay (a chorus's centre, a wobble's depth,
    /// an FM swing): about 20 ms, so a turn bends the pitch instead of zipping it.
    static let delayRate: Float = 0.001
    /// The rate for a resonant filter's cutoff knob (about 3.5 ms at 48 kHz): a faster sweep
    /// throws the ringing at the old frequency out as a zap.
    static let sweepRate: Float = 0.006
    mutating func snap() { value = target }
    /// Still on its way (more than 0.01 % of the target off): a filter refreshes its
    /// coefficients every sample while its frequency glides, not every `controlEvery`.
    var settling: Bool { abs(target - value) > 1e-4 * max(abs(target), 1e-3) }
}

// 2× oversampling (Oversampler2x) lives in Engine/DSPKit.swift, shared with the stock kit.

// MARK: Classic three-knob passive tone stack (TMB), solved exactly
//
// The bass / middle / treble network of the tweed-era American and British amps, as a
// third-order analog transfer function of its six parts (Yeh & Smith's solution), then the
// bilinear transform. So the knobs interact exactly as the circuit's do: the mid scoop at noon,
// bass and treble that load each other, everything down with all three at zero.

/// The stack's coefficients and its state (both channels side by side, in Double: a third-order
/// section this low in frequency needs it) are `DAWToneStack`, which the amps' native engines run
/// (Native/Amps.cpp).
typealias ToneStack = DAWToneStack

extension DAWToneStack {
    struct Parts { var r1, r2, r3, r4, c1, c2, c3: Double }
    /// Tweed / blackface American amp.
    static let american = Parts(r1: 250e3, r2: 1e6, r3: 25e3, r4: 56e3, c1: 250e-12, c2: 20e-9, c3: 20e-9)
    /// British lead head (smaller slope resistor, bigger treble cap: brighter, less scooped).
    static let british = Parts(r1: 220e3, r2: 1e6, r3: 22e3, r4: 33e3, c1: 470e-12, c2: 22e-9, c3: 22e-9)
    /// High-gain American rectifier head (fat, scooped).
    static let modern = Parts(r1: 250e3, r2: 1e6, r3: 25e3, r4: 47e3, c1: 500e-12, c2: 22e-9, c3: 22e-9)

    init() { self.init(b0: 1, b1: 0, b2: 0, b3: 0, a1: 0, a2: 0, a3: 0, z1: .zero, z2: .zero, z3: .zero) }

    mutating func reset() { z1 = .zero; z2 = .zero; z3 = .zero }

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
    // The stereo-pair form and the push-pull power stage (tanhFast) are in the amps' native
    // engines (Native/Amps.cpp, `triodeCurve`).
}

/// One preamp triode, both channels of a stereo pair side by side: coupling-cap high-pass in,
/// gain, the tube's curve, Miller low-pass out, bias shifting with the signal (blocking
/// distortion when driven hard), a DC blocker (DC only: the coupling cap sets the low cut).
/// Its state is `DAWTriode`, run by the amps' native engines (Native/Amps.cpp, `Triode`):
/// - `operatingPoint`: where the idle grid sits on the curve. 0: at the bend between grid
///   conduction and the long cutoff side (the guitar amps). Above 0: nearer conduction, so one
///   half-wave meets the rounded top long before the other reaches cutoff and the stage stays
///   second-harmonic as it is driven (a line preamp's operating point).
/// - `biasCurve`: `Tube.triode(bias + operatingPoint)`, followed along its slope as the bias
///   walks (a few 1e-5 a sample) and taken exactly every 64 samples (`exactIn`): within about
///   1e-7 of computing it each sample.
typealias TriodeStage = DAWTriode

extension DAWTriode {
    init() {
        self.init(hpPole: 0, lpPole: 0, gain: 10, dcPole: DCBlocker.pole, hp: .zero, lp: .zero, dcIn: .zero, dcOut: .zero,
                  bias: .zero, operatingPoint: .zero, biasCurve: .zero, exactIn: 0)
    }
    mutating func set(gain g: Float, couplingHz: Double, millerHz: Double, sampleRate: Double, operatingPoint op: Float = 0) {
        gain = g
        if operatingPoint.x != op { operatingPoint = SIMD2(repeating: op); exactIn = 0 }
        hpPole = DAWOnePole.coefficient(frequency: couplingHz, sampleRate: sampleRate)
        lpPole = DAWOnePole.coefficient(frequency: millerHz, sampleRate: sampleRate)
        dcPole = DCBlocker.pole(hz: DCBlocker.lineHz, sampleRate: sampleRate)
    }
    mutating func reset() { hp = .zero; lp = .zero; dcIn = .zero; dcOut = .zero; bias = .zero; biasCurve = .zero; exactIn = 0 }
}

// MARK: Allpass sections (unity in feedback: never the Freeverb kind)

/// First-order allpass, one coefficient. Stable for |a| < 1 and unity gain at every frequency.
/// SpringTank's dispersion; the native core runs it (Native/DSPBlocks.h).
extension daw_allpass1 {
    mutating func set(frequency: Double, sampleRate: Double) {
        let t = tan(Double.pi * min(frequency, sampleRate * 0.49) / sampleRate)
        a = Float((t - 1) / (t + 1))
    }
    mutating func reset() { x1 = 0; y1 = 0 }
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

/// A bucket-brigade line held in native-core memory (JAZZ AMP's chorus): BBDLine's filters and
/// line, run by Native/AmpRoom.cpp. Its owner frees the line.
extension DAWBBD {
    init() { self.init(line: DAWDelay(), inLP: daw_biquad(), outLP: daw_biquad()) }
    mutating func prepare(maxMs: Double, bandwidthHz: Double, sampleRate: Double) {
        line.prepare(maxSeconds: maxMs / 1000 + 0.01, sampleRate: sampleRate)
        inLP.set(.lowpass, frequency: bandwidthHz, q: 0.707, sampleRate: sampleRate)
        outLP.set(.lowpass, frequency: bandwidthHz, q: 0.707, sampleRate: sampleRate)
    }
    mutating func reset() { line.reset(); inLP.reset(); outLP.reset() }
    mutating func free() { line.free() }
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
    /// The four filters as the native core reads them (lp1, lp2, hp1, hp2), and back.
    func save(_ p: UnsafeMutablePointer<daw_biquad>) { p[0] = lp1.native; p[1] = lp2.native; p[2] = hp1.native; p[3] = hp2.native }
    mutating func load(_ p: UnsafeMutablePointer<daw_biquad>) { lp1.native = p[0]; lp2.native = p[1]; hp1.native = p[2]; hp2.native = p[3] }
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
