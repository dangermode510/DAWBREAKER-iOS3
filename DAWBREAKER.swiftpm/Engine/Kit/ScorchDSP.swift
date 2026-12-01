// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SCORCH: multiband saturation (stock Audio FX, DISTORTION)
//
// Four bands (three crossovers, 24 dB/oct, summing back flat; the lower bands pass allpasses with
// the phase of the higher crossovers so the four stay aligned), each driven into its own curve:
//   TAPE   tanh: smooth, odd harmonics, rounds the peaks;
//   TUBE   tanh with a bias (+0.35): the two halves bend differently, so even harmonics (the 2nd
//          strongest) join the odd ones;
//   CLIP   a hard ceiling: flat tops, bright and buzzy once pushed;
//   FOLD   a sine curve: past its top the wave folds back down, so pushing adds new, higher
//          overtones instead of only flattening.
// DRIVE (0–24 dB) pushes the band into its curve; the band's level is set back so a sine peaking
// at −12 dBFS keeps its peak at any DRIVE (quieter parts come up, louder ones are held: the sound
// gets denser, not just louder). LEVEL trims each band after (±12 dB); SOLO plays only the lit
// bands; MIX against the dry on the shared early-in mix curve (dry held back in step with the wet); OUTPUT.
//
// Anti-aliasing: each curve runs with first-order antiderivative anti-aliasing (its integral,
// differenced): the new harmonics that would fold back under Nyquist fall by well over 10 dB.
// That method dulls the top of what it passes (cos(πf/fs)) and sits half a sample back, so the
// input first gets a fixed pre-emphasis that rises the same way (a 7-tap FIR: together flat
// within 0.15 dB to 16 kHz) and the wet a half-sample allpass: 4 samples of latency, reported,
// with the dry held back the same 4 so MIX blends in step (the allpass spreads a hard-clipped
// wave's sharp edges a little: a near-square peaks about 1 dB over the level kept). What the curves add to the straight
// line passes a 2 Hz DC blocker (TUBE's even harmonics carry DC).
// Meters: 0…3 each band's added harmonics (bent part ÷ band, %, ~300 ms), 4…7 each band's peak
// level after it (dBFS). No allocation in `process`.

enum Scorch {
    static let typeID = "danger.scorch"
    static let bandCount = 4
    static let names = ["LOW", "LOW MID", "HIGH MID", "HIGH"]
    static let types = ["TAPE", "TUBE", "CLIP", "FOLD"]
    static let params: [KitParam] = {
        var p: [KitParam] = [
            .knob("scorch.x1", "CROSSOVER 1", 40, 1000, 120, .hertz, log: true),
            .knob("scorch.x2", "CROSSOVER 2", 200, 6000, 1000, .hertz, log: true),
            .knob("scorch.x3", "CROSSOVER 3", 1000, 16000, 6000, .hertz, log: true)
        ]
        let drives: [Double] = [6, 4, 3, 2], kinds = [1, 0, 0, 0]
        for b in 1...bandCount {
            p.append(.knob("scorch.drive\(b)", "DRIVE", 0, 24, drives[b - 1], .decibels))
            p.append(.steps("scorch.type\(b)", "TYPE", types, kinds[b - 1]))
            p.append(.knob("scorch.level\(b)", "LEVEL", -12, 12, 0, .decibels))
            p.append(.toggle("scorch.solo\(b)", "SOLO"))
        }
        p.append(.knob("scorch.mix", "MIX", 0, 100, 100, .percent))
        p.append(.knob("scorch.output", "OUTPUT", -12, 12, 0, .decibels))
        return p
    }()
    static let ix = KitIndex(params)
    static let x1 = ix["scorch.x1"], x2 = ix["scorch.x2"], x3 = ix["scorch.x3"], mix = ix["scorch.mix"], output = ix["scorch.output"]
    static func drive(_ b: Int) -> Int { ix["scorch.drive\(b + 1)"] }
    static func type(_ b: Int) -> Int { ix["scorch.type\(b + 1)"] }
    static func level(_ b: Int) -> Int { ix["scorch.level\(b + 1)"] }
    static func solo(_ b: Int) -> Int { ix["scorch.solo\(b + 1)"] }
    enum Meter { static let harmonics = 0, level = 4 }

    /// The pre-emphasis before the bands: a symmetric 7-tap FIR rising like 1 / cos(πf/fs), so
    /// that the anti-aliasing's own dulling (a quiet band's response is cos(πf/fs)) is undone:
    /// together flat within 0.15 dB to 16 kHz, −3.2 dB at 20 kHz (at 48 kHz). Centre tap first;
    /// DC gain exactly 1.
    static let emphasis: (Float, Float, Float, Float) = {
        let c = [1.70429, -0.46791, 0.1445, -0.03046]
        let dc = c[0] + 2 * (c[1] + c[2] + c[3])
        return (Float(c[0] / dc), Float(c[1] / dc), Float(c[2] / dc), Float(c[3] / dc))
    }()
    /// Samples late: 3 (the pre-emphasis) + ½ (the anti-aliasing) + ½ (an allpass on the wet).
    static let latency = 4

    /// The crossovers as they play: in order, at least a third of an octave apart.
    static func crossovers(_ a: Double, _ b: Double, _ c: Double) -> (Double, Double, Double) {
        let gap = pow(2, 1.0 / 3)
        let f2 = max(b, a * gap)
        return (a, f2, min(max(c, f2 * gap), 20_000))
    }

    // MARK: The curves (f(0) = 0, slope 1 at 0) and their integrals F (F(0) = 0)

    static let bias = 0.35
    private static let biasTanh = tanh(bias), biasSlope = 1 - tanh(bias) * tanh(bias)
    private static let biasLogCosh = logCosh(bias)

    /// log(cosh u) without overflow.
    @inline(__always) static func logCosh(_ u: Double) -> Double {
        let a = abs(u)
        // Past 9 the correction is under 2e-8: skipped (most of a driven band's samples).
        return a > 9 ? a - 0.6931471805599453 : a + log1p(exp(-2 * a)) - 0.6931471805599453
    }
    @inline(__always) static func curve(_ type: Int, _ u: Double) -> Double {
        switch type {
        case 1: return (tanh(u + bias) - biasTanh) / biasSlope
        case 2: return min(max(u, -1), 1)
        case 3: return sin(u)
        default: return tanh(u)
        }
    }
    @inline(__always) static func integral(_ type: Int, _ u: Double) -> Double {
        switch type {
        case 1: return (logCosh(u + bias) - biasLogCosh - biasTanh * u) / biasSlope
        case 2: return abs(u) <= 1 ? 0.5 * u * u : abs(u) - 0.5
        case 3: return 1 - cos(u)
        default: return logCosh(u)
        }
    }

    /// The level that comes back after DRIVE `g` (linear) on a curve: a sine peaking at −12 dBFS
    /// keeps its peak. Worked out over one cycle of that sine (64 points): the curve's swing each
    /// way from its own mean (TUBE's halves differ and its DC is taken away after), the larger.
    /// Main or audio thread; the processor only calls it when DRIVE or TYPE moved.
    static func makeUp(_ type: Int, drive g: Double) -> Double {
        let a = 0.25
        var hi = -Double.infinity, lo = Double.infinity, sum = 0.0
        for k in 0..<64 {
            let y = curve(type, g * a * sin(2 * Double.pi * (Double(k) + 0.5) / 64))
            hi = max(hi, y); lo = min(lo, y); sum += y
        }
        // FOLD can turn over before the sine's top: its swing is still the curve's own top.
        let mean = sum / 64, swing = max(hi - mean, mean - lo)
        return swing > 1e-9 ? a / swing : 1 / g
    }
}

final class ScorchDSP: KitEffectDSP {
    private var rate = 48_000.0
    private let xo = KitStore(repeating: KitCrossover(), count: 6)
    private let ap = KitStore(repeating: KitCrossoverAllpass(), count: 6)
    private let watch = KitWatch([Scorch.x1, Scorch.x2, Scorch.x3])
    /// Per band and side (b * 2 + side): the last driven sample, for the antiderivative difference.
    private let last = KitStore(repeating: 0.0, count: 8), lastF = KitStore(repeating: 0.0, count: 8)
    private let lastType = KitStore(repeating: 0, count: 8)
    private let driveRamp = KitStore(repeating: GainRamp(), count: 4), makeUpRamp = KitStore(repeating: GainRamp(), count: 4)
    private let levelRamp = KitStore(repeating: GainRamp(), count: 4)
    /// Per band: the DRIVE and TYPE the make-up was last worked out for, and that make-up.
    private let madeFor = KitStore(repeating: (Float.nan, -1), count: 4), madeUp = KitStore(repeating: Float(1), count: 4)
    private var mixRamp = GainRamp(), outRamp = GainRamp()
    private var dcIn = (0.0, 0.0), dcOut = (0.0, 0.0), dcCoef = 0.0
    private let ringL = KitStore(repeating: Float(0), count: 7), ringR = KitStore(repeating: Float(0), count: 7)
    private let dryL = KitStore(repeating: Float(0), count: 8), dryR = KitStore(repeating: Float(0), count: 8)
    private var w7 = 0, w8 = 0
    /// The half-sample allpass on the wet (first-order, a = 1/3): its last in and out per side.
    private var apIn = (0.0, 0.0), apOut = (0.0, 0.0)
    // ~300 ms per band for the face: Σ bent², Σ band², peak.
    private let bent = KitStore(repeating: Float(0), count: 4), body = KitStore(repeating: Float(0), count: 4)
    private let peak = KitStore(repeating: Float(0), count: 4)
    var latencySamples: Int { Scorch.latency }

    deinit { xo.free(); ap.free(); watch.free(); last.free(); lastF.free(); lastType.free(); driveRamp.free(); makeUpRamp.free(); levelRamp.free(); madeFor.free(); madeUp.free(); bent.free(); body.free(); peak.free(); ringL.free(); ringR.free(); dryL.free(); dryR.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        rate = sampleRate
        dcCoef = exp(-2 * Double.pi * 2 / sampleRate)
        watch.forget()
        reset()
    }

    func reset() {
        for i in xo.indices { xo[i].reset(); ap[i].reset() }
        for i in last.indices { last[i] = 0; lastF[i] = 0; lastType[i] = -1 }
        for b in 0..<4 { driveRamp[b].snap(); makeUpRamp[b].snap(); levelRamp[b].snap(); bent[b] = 0; body[b] = 0; peak[b] = 0 }
        mixRamp.snap(); outRamp.snap()
        dcIn = (0, 0); dcOut = (0, 0); apIn = (0, 0); apOut = (0, 0)
        for i in 0..<7 { ringL[i] = 0; ringR[i] = 0 }
        for i in 0..<8 { dryL[i] = 0; dryR[i] = 0 }
        w7 = 0; w8 = 0
    }

    /// One band, one side: `x` driven by `g` into curve `type`, with first-order antiderivative
    /// anti-aliasing: (F(u) − F(u₋₁)) / (u − u₋₁). Returned as (the straight line through it, the
    /// midpoint (u + u₋₁) / 2, and how far the curve bends from it), before the make-up gain; both
    /// sit half a sample back. The integral at the last sample is kept, so each sample works out
    /// one integral (again if TYPE moved).
    @inline(__always) private func shape(_ x: Float, _ g: Float, _ type: Int, _ slot: Int) -> (Double, Double) {
        let u = Double(x * g), prev = last[slot]
        if lastType[slot] != type { lastType[slot] = type; lastF[slot] = Scorch.integral(type, prev) }
        let fu = Scorch.integral(type, u), d = u - prev, mid = 0.5 * (u + prev)
        let curved = abs(d) > 1e-5 ? (fu - lastF[slot]) / d : Scorch.curve(type, mid)
        last[slot] = u; lastF[slot] = fu
        return (mid, curved - mid)
    }

    /// The pre-emphasis (7 taps, symmetric: 3 samples late) on one side.
    @inline(__always) private func emphasis(_ x: Float, _ ring: KitStore<Float>, _ w: Int) -> Float {
        ring[w] = x
        @inline(__always) func at(_ k: Int) -> Float { ring[(w - k + 7) % 7] }
        let c = Scorch.emphasis
        return c.0 * at(3) + c.1 * (at(2) + at(4)) + c.2 * (at(1) + at(5)) + c.3 * (at(0) + at(6))
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        if watch.changed(v) {
            let (f1, f2, f3) = Scorch.crossovers(v[Scorch.x1], v[Scorch.x2], v[Scorch.x3])
            for c in 0..<2 {
                xo[c * 3].set(hz: f1, sampleRate: rate); xo[c * 3 + 1].set(hz: f2, sampleRate: rate); xo[c * 3 + 2].set(hz: f3, sampleRate: rate)
                ap[c * 3].set(hz: f2, sampleRate: rate); ap[c * 3 + 1].set(hz: f3, sampleRate: rate); ap[c * 3 + 2].set(hz: f3, sampleRate: rate)
            }
        }
        var types = (0, 0, 0, 0), heard = (true, true, true, true)
        var anySolo = false
        for b in 0..<4 {
            let t = min(max(v.int(Scorch.type(b)), 0), 3)
            switch b { case 0: types.0 = t; case 1: types.1 = t; case 2: types.2 = t; default: types.3 = t }
            let g = KitMath.dbGain(v.f(Scorch.drive(b)))
            driveRamp[b].set(g); driveRamp[b].begin(frames: n)
            if madeFor[b].0 != g || madeFor[b].1 != t { madeFor[b] = (g, t); madeUp[b] = Float(Scorch.makeUp(t, drive: Double(g))) }
            makeUpRamp[b].set(madeUp[b]); makeUpRamp[b].begin(frames: n)
            levelRamp[b].set(KitMath.dbGain(v.f(Scorch.level(b)))); levelRamp[b].begin(frames: n)
            if v.on(Scorch.solo(b)) { anySolo = true }
        }
        if anySolo { heard = (v.on(Scorch.solo(0)), v.on(Scorch.solo(1)), v.on(Scorch.solo(2)), v.on(Scorch.solo(3))) }
        mixRamp.set(MixLaw.wet(v.f(Scorch.mix) / 100)); mixRamp.begin(frames: n)
        outRamp.set(KitMath.dbGain(v.f(Scorch.output))); outRamp.begin(frames: n)

        var sBent: (Float, Float, Float, Float) = (0, 0, 0, 0), sBody = sBent, sPeak = sBent
        @inline(__always) func band(_ b: Int, _ type: Int, _ l: Float, _ r: Float, _ on: Bool,
                                    _ straight: inout (Double, Double), _ bentSum: inout (Double, Double),
                                    _ cBent: inout Float, _ cBody: inout Float, _ cPeak: inout Float) {
            let g = driveRamp[b].next(), m = makeUpRamp[b].next() * levelRamp[b].next()
            let (ul, bl) = shape(l, g, type, b * 2), (ur, br) = shape(r, g, type, b * 2 + 1)
            let k = Double(m)
            let ol = (ul + bl) * k, or = (ur + br) * k
            if on { straight.0 += ul * k; straight.1 += ur * k; bentSum.0 += bl * k; bentSum.1 += br * k }
            cBent += Float(bl * bl + br * br); cBody += Float(ul * ul + ur * ur)
            cPeak = max(cPeak, Float(max(abs(ol), abs(or))))
        }
        for i in 0..<n {
            let rawL = block.left[i], rawR = block.right[i]
            let inL = emphasis(rawL, ringL, w7), inR = emphasis(rawR, ringR, w7)
            w7 = w7 == 6 ? 0 : w7 + 1
            // The dry, as late as the wet.
            dryL[w8] = rawL; dryR[w8] = rawR
            let back = (w8 - Scorch.latency + 8) % 8
            let dl = dryL[back], dr = dryR[back]
            w8 = (w8 + 1) & 7
            let s1L = xo[0].split(inL), s2L = xo[1].split(s1L.high), s3L = xo[2].split(s2L.high)
            let s1R = xo[3].split(inR), s2R = xo[4].split(s1R.high), s3R = xo[5].split(s2R.high)
            let b0L = ap[1].process(ap[0].process(s1L.low)), b1L = ap[2].process(s2L.low)
            let b0R = ap[4].process(ap[3].process(s1R.low)), b1R = ap[5].process(s2R.low)
            var straight = (0.0, 0.0), bentSum = (0.0, 0.0)
            band(0, types.0, b0L, b0R, heard.0, &straight, &bentSum, &sBent.0, &sBody.0, &sPeak.0)
            band(1, types.1, b1L, b1R, heard.1, &straight, &bentSum, &sBent.1, &sBody.1, &sPeak.1)
            band(2, types.2, s3L.low, s3R.low, heard.2, &straight, &bentSum, &sBent.2, &sBody.2, &sPeak.2)
            band(3, types.3, s3L.high, s3R.high, heard.3, &straight, &bentSum, &sBent.3, &sBody.3, &sPeak.3)
            // The bent part loses its DC (2 Hz); the straight part is left as it is.
            let yl = bentSum.0 - dcIn.0 + dcCoef * dcOut.0, yr = bentSum.1 - dcIn.1 + dcCoef * dcOut.1
            dcIn = bentSum; dcOut = (abs(yl) < 1e-30 ? 0 : yl, abs(yr) < 1e-30 ? 0 : yr)
            // Half a sample more, so the wet lands a whole number of samples late (4).
            let xl = straight.0 + yl, xr = straight.1 + yr
            let al = (xl - apOut.0) / 3 + apIn.0, ar = (xr - apOut.1) / 3 + apIn.1
            apIn = (xl, xr); apOut = (abs(al) < 1e-30 ? 0 : al, abs(ar) < 1e-30 ? 0 : ar)
            let wetL = Float(al), wetR = Float(ar)
            let mx = mixRamp.next(), out = outRamp.next()
            block.left[i] = (dl + mx * (wetL - dl)) * out
            block.right[i] = (dr + mx * (wetR - dr)) * out
        }
        let k = 1 - expf(-Float(n) / (0.3 * Float(rate)))
        @inline(__always) func fold(_ b: Int, _ a: Float, _ c: Float, _ p: Float) {
            bent[b] += k * (a - bent[b]); body[b] += k * (c - body[b]); peak[b] = max(p, peak[b] * (1 - k))
        }
        fold(0, sBent.0, sBody.0, sPeak.0); fold(1, sBent.1, sBody.1, sPeak.1)
        fold(2, sBent.2, sBody.2, sPeak.2); fold(3, sBent.3, sBody.3, sPeak.3)
    }

    /// A band's added harmonics now: its bent part against its straight part (0…1).
    func harmonics(_ b: Int) -> Float { body[b] > 1e-12 ? min(1, sqrtf(bent[b] / body[b])) : 0 }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        for b in 0..<4 {
            out[Scorch.Meter.harmonics + b] = harmonics(b) * 100
            out[Scorch.Meter.level + b] = peak[b] > 1e-6 ? 20 * log10f(peak[b]) : -120
        }
    }
}
