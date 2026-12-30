// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - OPTICAL: tube optical compressor (DSP)
//
// A stock Audio FX (Dynamics), separate from OPTO. The signal path, in order:
//
//   input transformer → optical gain-reduction element → push-pull tube amplifier with the GAIN
//   control in front of it → output transformer
//
// and, beside it, the control circuit: a full-wave detector after the input transformer, the
// THRESHOLD / RATIO law, the three timing circuits (FIXED, FIX/MAN, MANUAL) and the light that
// drives the optical element. The control voltage the timing circuits make is what the BUS SELECT
// link shares between units (Engine/Kit/OpticalLink.swift): never audio.
//
// Calibration (documented convention, not a claim that a converter is wired this way): 0 VU =
// +4 dBu = −18 dBFS RMS, so 0 dBFS RMS = +22 dBu (CompLevel). THRESHOLD, the meter and every
// figure below use it.
//
// What the published figures fix, and how this model meets them (tools/optical/check.sh measures
// each one):
//   • THRESHOLD +20 … −40 dBu, defined as the input level giving 1 dB of gain reduction: the
//     static law is built so a steady 1 kHz sine at the threshold is reduced by 1.0 dB.
//   • RATIO 2:1 … 10:1, continuous: above the knee the output rises 1/RATIO dB per input dB.
//   • GAIN off … +30 dB after the element, so it never moves the threshold.
//   • FIXED attack 1 ms, release 50 ms; MANUAL attack 0.5 … 300 ms, release 0.05 … 10 s.
//   • FIX/MAN: the fixed circuit's fast attack and fast release, with the manual circuit charging
//     beside it at the ATTACK time; whichever asks for more reduction wins. A peak shorter than
//     the ATTACK time lets go in the fixed 50 ms down to what the manual circuit gathered, which
//     then lets go at the RELEASE time; a peak longer than the ATTACK time (or ATTACK fully fast)
//     recovers as MANUAL. More ATTACK = the fast part lasts longer before the slow part takes over.
//   • Linked units: the one asking for the most reduction controls them all; each unit's own RATIO
//     turns the shared control voltage into its reduction (as the hardware's bus carries it, which
//     is why the slaves' RATIO should match and their timing has no effect).
//   • Frequency response 5 Hz … 25 kHz (+0.5 / −3 dB); THD at 40 Hz under 0.15 % at 0 and +10 dBu;
//     1 % THD at +21 dBu in (input transformer) and +26 dBu out (amplifier and output transformer).
//
// Modelling choices where nothing is published (stated, not measured from a unit): the detector
// is feed-forward from the input transformer's secondary; the knee is a smooth 2.5 dB curve; the
// optical element adds 0.2 ms rise and 2 … 8 ms of its own fall, the fall lengthening after long,
// deep compression (the cell's light memory); the amplifier's second harmonic is a third of its
// third (a push-pull pair's small imbalance); the −85 dBu hiss floor is left out (below a 24-bit
// converter, and it would keep a silent slot awake).
//
// Oversampling: the amplifier runs at twice the rate (Oversampler2x, linear phase). Measured by
// tools/optical/check.sh with a 9 kHz tone at +20 dBu out: its folded harmonics sit at −54 dB
// without it and under −80 dB with it. That costs Oversampler2x.latency (23 samples, 0.5 ms at
// 48 kHz), reported to the host for delay compensation; the dry path through IN/OUT and POWER is
// delayed by the same amount so switching never moves the sound in time or combs. The
// transformers stay at the base rate: their cores only bite at low frequencies, where the
// harmonics land far below Nyquist.

enum Optical {
    static let typeID = "danger.optical"

    static let params: [KitParam] = [
        .knob("optical.gain", "GAIN", -30, 30, 0, .decibels),
        .knob("optical.ratio", "RATIO", 2, 10, 4, log: true),
        .knob("optical.threshold", "THRESHOLD", -40, thresholdOff, 0, .decibels),
        .knob("optical.attack", "ATTACK", 0.5, 300, 10, .milliseconds, log: true),
        .knob("optical.release", "RELEASE", 50, 10_000, 300, .milliseconds, log: true),
        .steps("optical.timing", "ATTACK/RELEASE SELECT", ["FIXED", "FIX/MAN", "MANUAL"], 2),
        .steps("optical.meter", "METER", ["INPUT", "COMPRESSION", "OUTPUT"], 1, auto: false),
        .toggle("optical.in", "IN", on: true),
        .steps("optical.bus", "SIDECHAIN BUS SELECT", ["OFF", "1", "2"], 0, auto: false),
        .toggle("optical.power", "POWER", on: true, auto: false)
    ]
    static let ix = KitIndex(params)
    static let gain = ix["optical.gain"], ratio = ix["optical.ratio"], threshold = ix["optical.threshold"]
    static let attack = ix["optical.attack"], release = ix["optical.release"], timing = ix["optical.timing"]
    static let meter = ix["optical.meter"], active = ix["optical.in"], bus = ix["optical.bus"], power = ix["optical.power"]

    enum Timing: Int { case fixed = 0, fixMan = 1, manual = 2 }
    enum MeterSource: Int { case input = 0, compression = 1, output = 2 }

    // MARK: Laws (the face's readouts and tools/optical use these same functions)

    /// THRESHOLD: dBu; at the counter-clockwise end the knob clicks OFF (stored as `thresholdOff`).
    static let thresholdOff: Double = 21
    static func thresholdIsOff(_ v: Double) -> Bool { v > 20.5 }
    static func thresholdDBu(_ v: Double) -> Double { min(max(v, -40), 20) }

    /// GAIN: dB of make-up after the element; the bottom of the travel (below −10, the lowest
    /// printed mark) fades to silence in amplitude, so the end of the knob is OFF.
    static func gainLinear(_ v: Double) -> Double {
        if v <= -30 { return 0 }
        if v >= -10 { return pow(10, v / 20) }
        return pow(10, -10.0 / 20) * (v + 30) / 20
    }
    static func gainText(_ v: Double) -> String {
        let g = gainLinear(v)
        if g <= 0 { return "OFF" }
        let db = 20 * log10(g)
        return String(format: "%@%.1f dB", db > 0.05 ? "+" : "", abs(db) < 0.05 ? 0 : db)
    }
    static func thresholdText(_ v: Double) -> String {
        thresholdIsOff(v) ? "OFF" : String(format: "%@%.1f dBu", thresholdDBu(v) > 0.05 ? "+" : "", thresholdDBu(v))
    }

    /// The reduction slope for a ratio: dB of reduction per dB over the knee.
    @inline(__always) static func slope(_ ratio: Double) -> Double { 1 - 1 / min(max(ratio, 2), 10) }
    /// Knee width (dB) of the smooth static curve.
    static let knee: Double = 2.5
    /// The knee's offset so that a level exactly at the threshold is reduced by 1 dB:
    /// slope · knee · ln(1 + e^(c / knee)) = 1.
    static func kneeOffset(_ ratio: Double) -> Double {
        let k = knee, s = slope(ratio)
        return k * log(exp(1 / (s * k)) - 1)
    }

    // Timing circuits (seconds). A time is how long the reduction takes to cover 90 % of a change
    // in dB (10 dB of reduction recovers to 1 dB): the manual's own release check, 10 dB on the
    // meter back to 0 VU in about 10 s at full RELEASE. Each RC's time constant is that ÷ ln 10.
    static let fixedAttack = 0.001, fixedRelease = 0.050
    @inline(__always) static func timeConstant(_ seconds: Double) -> Double { seconds / 2.302_585_092_994_046 }
    /// The detector's ripple filter: instant charge, 6 ms discharge (linear), ahead of the timing.
    static let rippleSeconds = 0.006
    // The optical element.
    static let cellRise = 0.000_2, cellFall = 0.002, cellMemoryStretch = 3.0
    static let memoryCharge = 2.0, memoryDrain = 6.0
    /// The bypass relay's crossfade (IN/OUT and POWER), click-free.
    static let switchSeconds = 0.010

    // Transformers and amplifier (fitted to the published THD and response figures above).
    static let inputCore: Float = 0.281, outputCore: Float = 0.027
    static let coreCorner = 20.0
    static let couplingCorner = 3.11, topCorner = 25_000.0
    static let tubeSwing: Float = 6.6
    static let tubeEven: Float = 0.012

    /// The meter's printed scale: VU dB → needle angle (degrees clockwise from straight up about
    /// the movement's pivot), deflection linear in voltage with +3 VU at full scale. The dial card
    /// is drawn on these same angles (Resources/VintageComp/vcomp_optical_vu_*).
    static let meterSweep: (Float, Float) = (-48, 48)
    static func meterAngle(vu: Float) -> Float {
        let f = powf(10, vu / 20) / powf(10, 3.0 / 20)
        return meterSweep.0 + (meterSweep.1 - meterSweep.0) * f
    }
    static let dial = CompDial.vu([-20, -10, -7, -5, -3, -2, -1, 0, 1, 2, 3].map { ($0, meterAngle(vu: $0)) },
                                  rest: meterSweep.0, pin: meterSweep.1 + 3)
}

/// One transformer: 1st-order coupling high-pass, a core whose flux (the low-passed voltage)
/// saturates as a cubic (it bites at low frequency and high level, not on the top end), and a
/// 1st-order top roll-off.
struct OpticalTransformer {
    var core: Float
    private var hpA: Float = 0, hpX: Float = 0, hpY: Float = 0
    private var fluxA: Float = 0, flux: Float = 0
    private var lpA: Float = 1, lp: Float = 0
    private var fluxScale: Float = 1

    init(core: Float) { self.core = core }

    mutating func prepare(sampleRate fs: Double, coupling: Double, top: Double?) {
        hpA = Float(exp(-2 * Double.pi * coupling / fs))
        fluxA = CompLevel.coefficient(1 / (2 * Double.pi * Optical.coreCorner), fs)
        lpA = top.map { Float(OpticalTransformer.onePole(corner: $0, sampleRate: fs)) } ?? 1
        reset()
    }

    /// The one-pole low-pass `y += a (x − y)` whose loss matches an analog one-pole at `corner` Hz
    /// exactly at 20 kHz (or 0.4 × the rate, if lower): the top end then sits where the analog
    /// response does at every sample rate, even with the corner above Nyquist.
    static func onePole(corner: Double, sampleRate fs: Double) -> Double {
        let f = min(20_000, 0.4 * fs)
        let a2 = 1 / (1 + (f / corner) * (f / corner))       // the analog loss there, squared
        let c = cos(2 * Double.pi * f / fs)
        // (1 − b)² = a² (1 − 2bc + b²), solved for the pole b in (0, 1).
        let qa = 1 - a2, qb = 1 - a2 * c
        let b = (qb - (qb * qb - qa * qa).squareRoot()) / qa
        return 1 - b
    }
    mutating func reset() { hpX = 0; hpY = 0; flux = 0; lp = 0 }

    @inline(__always) mutating func run(_ x: Float) -> Float {
        // Coupling high-pass: y = a (y + x − x₋₁).
        let h = hpA * (hpY + x - hpX)
        hpX = x; hpY = abs(h) < 1e-20 ? 0 : h
        flux += fluxA * (hpY - flux)
        if abs(flux) < 1e-20 { flux = 0 }
        let f = flux
        // The magnetising current's drop, bounded so a wild input can't fold the curve back.
        let y = hpY - core * f * f * f / (1 + 0.25 * f * f)
        lp += lpA * (y - lp)
        if abs(lp) < 1e-20 { lp = 0 }
        return lp
    }
}

/// The push-pull tube stage: symmetric soft saturation (mostly odd harmonics) with a little even
/// order from the pair's imbalance, and a DC blocker for it.
struct OpticalTubeStage {
    private var dcX: Float = 0, dcY: Float = 0, dcA: Float = 0.9995

    mutating func prepare(sampleRate fs: Double) { dcA = Float(exp(-2 * Double.pi * 1 / fs)); reset() }
    mutating func reset() { dcX = 0; dcY = 0 }

    @inline(__always) mutating func run(_ x: Float) -> Float {
        let v = Optical.tubeSwing
        let u = x / v
        // tanh by a rational fit good to 1e-4 over |u| ≤ 3 (and bounded past it).
        let c = max(-3, min(3, u)), c2 = c * c
        let t = c * (27 + c2) / (27 + 9 * c2)
        let y = v * t + Optical.tubeEven * v * t * t
        let o = y - dcX + dcA * dcY
        dcX = y; dcY = o.isFinite && abs(o) > 1e-20 ? o : 0
        return dcY
    }
}

/// The face's meter numbers: 0 the needle's angle (degrees from straight up about its pivot), 2 the
/// deepest reduction this block (dB), 5 the output peak (dBFS), 6 the power lamp (1 lit, 0 dark).
enum OpticalMeterSlot {
    static let needle = 0, reduction = 2, peak = 5, power = 6
}

final class OpticalDSP: KitEffectDSP, KitSidechainDSP {
    private var externalKey = ExternalDetectorKey()
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        externalKey.set(left: left, right: right, frames: frames)
    }
    private var rate = 48_000.0
    private var inL = OpticalTransformer(core: Optical.inputCore), inR = OpticalTransformer(core: Optical.inputCore)
    private var outL = OpticalTransformer(core: Optical.outputCore), outR = OpticalTransformer(core: Optical.outputCore)
    private var tubeL = OpticalTubeStage(), tubeR = OpticalTubeStage()
    private let overL = Oversampler2x(), overR = Oversampler2x()
    /// The dry path's delay, matching the amplifier's oversampling.
    private let dryL = UnsafeMutablePointer<Float>.allocate(capacity: OpticalDSP.dryLength)
    private let dryR = UnsafeMutablePointer<Float>.allocate(capacity: OpticalDSP.dryLength)
    private var dryAt = 0
    static let dryLength = 32
    private var started = false
    // Control circuit.
    private var ripple: Float = 0, rippleK: Float = 0
    private var fixedCV: Float = 0, manualCV: Float = 0
    private var aFixA: Float = 0, aFixR: Float = 0
    private var aManA: Float = 0, aManR: Float = 0
    private var setAttack = -1.0, setRelease = -1.0
    private var kneeFor = -1.0, kneeC: Float = 0
    // The optical element.
    private var cell: Float = 0, memory: Float = 0
    private var aRise: Float = 0, aMemUp: Float = 0, aMemDown: Float = 0
    // Output.
    private var makeup = GainRamp(1)
    private var mix: Float = 1, mixStep: Float = 0
    private var wasPowered = true
    // Meter.
    private var needle = CompMeter(rest: 1, low: 0, high: CompVU.pin)
    private var deepest: Float = 0, peak: Float = -120, lit: Float = 1
    private var lastSource = -1
    // Link.
    let link = OpticalLinkPort()

    // At maximum release, 10 seconds is a 90% recovery in dB; 30 seconds
    // leaves less than 0.06 dB even from the maximum 60 dB of reduction.
    // The sleep horizon must include that control tail, not only audible audio.
    var silentTailSeconds: Double { 30 }
    var latencySamples: Int { Oversampler2x.latency }

    init() {
        dryL.initialize(repeating: 0, count: Self.dryLength); dryR.initialize(repeating: 0, count: Self.dryLength)
    }
    deinit { dryL.deallocate(); dryR.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        inL.prepare(sampleRate: rate, coupling: Optical.couplingCorner, top: nil)
        inR.prepare(sampleRate: rate, coupling: Optical.couplingCorner, top: nil)
        outL.prepare(sampleRate: rate, coupling: Optical.couplingCorner, top: Optical.topCorner)
        outR.prepare(sampleRate: rate, coupling: Optical.couplingCorner, top: Optical.topCorner)
        tubeL.prepare(sampleRate: 2 * rate); tubeR.prepare(sampleRate: 2 * rate)
        rippleK = Float(exp(-1 / (Optical.rippleSeconds * rate)))
        aFixA = CompLevel.coefficient(Optical.timeConstant(Optical.fixedAttack), rate)
        aFixR = CompLevel.coefficient(Optical.timeConstant(Optical.fixedRelease), rate)
        aRise = CompLevel.coefficient(Optical.cellRise, rate)
        aMemUp = CompLevel.coefficient(Optical.memoryCharge, rate)
        aMemDown = CompLevel.coefficient(Optical.memoryDrain, rate)
        mixStep = Float(1 / (Optical.switchSeconds * rate))
        needle.prepare(sampleRate: rate)
        setAttack = -1; setRelease = -1; kneeFor = -1
        reset()
    }

    func reset() {
        resetCircuit()
        makeup.snap(); deepest = 0; peak = -120
        dryL.update(repeating: 0, count: Self.dryLength); dryR.update(repeating: 0, count: Self.dryLength); dryAt = 0
        started = false
        link.reset()
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        defer { externalKey.clear() }
        let n = block.frames
        let powered = v.on(Optical.power), engaged = powered && v.on(Optical.active)
        lit = powered ? 1 : 0
        if powered && !wasPowered { resetCircuit() }      // the tubes come up from cold, nothing remembered
        wasPowered = powered

        if v[Optical.attack] != setAttack {
            setAttack = v[Optical.attack]; aManA = CompLevel.coefficient(Optical.timeConstant(setAttack / 1000), rate)
        }
        if v[Optical.release] != setRelease {
            setRelease = v[Optical.release]; aManR = CompLevel.coefficient(Optical.timeConstant(setRelease / 1000), rate)
        }
        let ratioValue = v[Optical.ratio]
        if ratioValue != kneeFor { kneeFor = ratioValue; kneeC = Float(Optical.kneeOffset(ratioValue)) }
        let slope = Float(Optical.slope(ratioValue))
        let thresholdOn = !Optical.thresholdIsOff(v[Optical.threshold])
        let thresholdDBu = Float(Optical.thresholdDBu(v[Optical.threshold]))
        let timing = Optical.Timing(rawValue: min(max(v.int(Optical.timing), 0), 2)) ?? .manual
        let source = min(max(v.int(Optical.meter), 0), 2)
        if !started {
            // A new or reset unit starts where its switches already are: no fade, the needle at rest.
            started = true
            mix = powered && v.on(Optical.active) ? 1 : 0
            needle.reset(to: powered && source == Optical.MeterSource.compression.rawValue ? 1 : 0)
        }
        lastSource = source
        makeup.set(Float(Optical.gainLinear(v[Optical.gain])))
        makeup.begin(frames: n)
        // The cell lets go more slowly after long, deep work (its light memory): fall coefficient
        // ÷ (1 + stretch × memory), per sample.
        let aFallBase = CompLevel.coefficient(Optical.cellFall, rate), stretch = Float(Optical.cellMemoryStretch)
        let busIndex = powered ? min(max(v.int(Optical.bus), 0), 2) : 0
        link.begin(bus: engaged ? busIndex : 0)

        let k = Float(Optical.knee), kInv = 1 / k
        let levelOffset: Float = CompLevel.dbuToDBFS * -1 - 3.010_3     // peak → sine RMS, dBFS → dBu
        let vuDen = 0.900_316 * CompLevel.lin(CompLevel.zeroVU)
        let mixTarget: Float = engaged ? 1 : 0
        var blockDeepest: Float = 0, blockPeak: Float = 0
        let L = block.left, R = block.right
        // The loop runs on local copies of the per-sample state, written back after it: stored
        // `var`s of the class changed by a call once a sample each cost a run-time exclusivity
        // check. Same maths, sample for sample.
        var inL = self.inL, inR = self.inR, outL = self.outL, outR = self.outR, tubeL = self.tubeL, tubeR = self.tubeR
        var needle = self.needle, makeup = self.makeup
        var ripple = self.ripple, fixedCV = self.fixedCV, manualCV = self.manualCV
        var cell = self.cell, memory = self.memory, mix = self.mix, dryAt = self.dryAt
        for i in 0..<n {
            var xl = L[i], xr = R[i]
            if !xl.isFinite { xl = 0 }
            if !xr.isFinite { xr = 0 }
            let g = makeup.next()
            // The dry path, delayed to line up with the oversampled amplifier.
            let back = (dryAt + Self.dryLength - Oversampler2x.latency) & (Self.dryLength - 1)
            let dl = dryL[back], dr = dryR[back]
            dryL[dryAt] = xl; dryR[dryAt] = xr
            dryAt = (dryAt + 1) & (Self.dryLength - 1)
            if !powered && mix <= 0 {
                // Off: the hard-wire relay passes the input; the needle lies on its pin.
                L[i] = dl; R[i] = dr
                needle.add(0)
                blockPeak = max(blockPeak, max(abs(dl), abs(dr)))
                continue
            }
            // Input transformer.
            let tl = inL.run(xl), tr = inR.run(xr)
            // Detector: full wave, both sides together (the image never moves), ripple filter.
            let rect = externalKey.peak(i, tl, tr)
            ripple = rect > ripple ? rect : ripple * rippleK
            if ripple < 1e-12 { ripple = 0 }
            var cvTarget: Float = 0
            if thresholdOn && ripple > 1e-7 {
                let u = 20 * log10f(ripple) + levelOffset - thresholdDBu + kneeC
                let t = u * kInv
                cvTarget = t > 30 ? u : (t < -30 ? 0 : k * log1pf(expf(t)))
            }
            // Timing circuits: the fixed (1 ms / 50 ms) and the manual (ATTACK / RELEASE) charge
            // side by side, each a diode-steered RC in the control voltage.
            fixedCV += (cvTarget > fixedCV ? aFixA : aFixR) * (cvTarget - fixedCV)
            manualCV += (cvTarget > manualCV ? aManA : aManR) * (cvTarget - manualCV)
            if fixedCV < 1e-6 { fixedCV = 0 }
            if manualCV < 1e-6 { manualCV = 0 }
            let ownCV: Float
            switch timing {
            case .fixed: ownCV = fixedCV
            case .manual: ownCV = manualCV
            case .fixMan: ownCV = max(fixedCV, manualCV)
            }
            // The link: the unit asking for the most reduction controls the bus.
            let cv = link.combine(ownCV, frame: i)
            // The optical element: the light makes the cell conduct; its conductance against the
            // series arm sets the attenuation, 1 / (1 + s).
            let reductionDB = min(slope * cv, 60)
            let target = expf(reductionDB * 0.115_129_25) - 1
            cell += (target > cell ? aRise : aFallBase / (1 + stretch * memory)) * (target - cell)
            if cell < 1e-7 { cell = 0 }
            memory += (cell > 1 ? aMemUp : aMemDown) * ((cell > 1 ? 1 : 0) - memory)
            let gain = 1 / (1 + cell)
            // Amplifier (GAIN in front of it) and output transformer.
            let (al0, al1) = overL.upsample(tl * gain * g), (ar0, ar1) = overR.upsample(tr * gain * g)
            let a0 = tubeL.run(al0), a1 = tubeL.run(al1), b0 = tubeR.run(ar0), b1 = tubeR.run(ar1)
            let wl = outL.run(overL.downsample(a0, a1)), wr = outR.run(overR.downsample(b0, b1))
            // The IN/OUT relay (and POWER) crossfade, click-free.
            if mix != mixTarget { mix = mixTarget > mix ? min(mixTarget, mix + mixStep) : max(mixTarget, mix - mixStep) }
            let ol = dl + mix * (wl - dl), or = dr + mix * (wr - dr)
            L[i] = ol; R[i] = or
            blockPeak = max(blockPeak, max(abs(ol), abs(or)))
            let applied = 1 - mix * (1 - gain)
            blockDeepest = max(blockDeepest, -20 * log10f(max(applied, 1e-6)))
            if !powered { needle.add(0); continue }
            switch source {
            case 0: needle.add(0.5 * (abs(xl) + abs(xr)) / vuDen)
            case 2: needle.add(0.5 * (abs(ol) + abs(or)) / vuDen)
            default: needle.add(applied)
            }
        }
        self.inL = inL; self.inR = inR; self.outL = outL; self.outR = outR; self.tubeL = tubeL; self.tubeR = tubeR
        self.needle = needle; self.makeup = makeup
        self.ripple = ripple; self.fixedCV = fixedCV; self.manualCV = manualCV
        self.cell = cell; self.memory = memory; self.mix = mix; self.dryAt = dryAt
        if !powered && mix <= 0 { self.ripple = 0 }
        link.end()
        deepest = blockDeepest
        peak = CompLevel.db(blockPeak)
    }

    private func resetCircuit() {
        inL.reset(); inR.reset(); outL.reset(); outR.reset(); tubeL.reset(); tubeR.reset(); overL.reset(); overR.reset()
        ripple = 0; fixedCV = 0; manualCV = 0; cell = 0; memory = 0
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[OpticalMeterSlot.needle] = Optical.dial.angle(for: needle.reading)
        out[OpticalMeterSlot.reduction] = deepest
        out[OpticalMeterSlot.peak] = peak
        out[OpticalMeterSlot.power] = lit
    }
    var gainReductionDB: Float { -deepest }

    // Test and tools access (read only).
    var controlVoltage: Float { max(fixedCV, manualCV) }
    var cellGain: Float { 1 / (1 + cell) }
    var needleAngle: Float { Optical.dial.angle(for: needle.reading) }
    var needleReading: Float { needle.reading }
}
