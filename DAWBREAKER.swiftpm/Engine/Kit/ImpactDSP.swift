// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - IMPACT: three-band transient shaper (stock Audio FX)
//
// The sound is split at LOW X and HIGH X into LOW, MID and HIGH with fourth-order crossovers
// whose bands add back to a flat whole (the LOW band passes the HIGH X crossover's all-pass, so
// every band carries the same phase: no notch, no bump, where they meet). In each band:
//   ATTACK   lifts (+) or softens (−) the start of each hit, up to ±18 dB: how far a fast level
//            (0.5 ms rise) stands over a slower one (15 ms rise).
//   SUSTAIN  lifts or pulls down what rings after the hit, up to ±18 dB: how far a held level
//            (falling over LENGTH) stands over the fast one.
// Both sides are measured together, so the image stays put. PUNCH adds weight to the LOW band's
// hits (up to +9 dB more ATTACK there) and tightens its ring (up to −9 dB more SUSTAIN pulled).
// Each band's level is its peak held for a little over one ripple of its lowest note, so a steady
// tone reads as steady: neither control moves it.
// SATURATE blends in a driven copy (DRIVE into SUPER SAMPLER's TUBE curve, level matched for
// small signals; what the curve adds passes a DC block): parallel saturation, on the shaped sound. AUTO GAIN (on) keeps the long-term
// level where the input's was (±12 dB, over about a second and a half). MIX against the dry
// (no latency, so MIX is phase-true except for the crossover's all-pass), OUTPUT ±dB.
// Nothing allocates in `process`.

enum Impact {
    static let typeID = "danger.impact"
    static let bands = ["LOW", "MID", "HIGH"]
    static let params: [KitParam] = [
        .knob("im.xlow", "LOW X", 40, 1000, 150, .hertz, log: true),
        .knob("im.xhigh", "HIGH X", 1000, 12_000, 3000, .hertz, log: true),
        .knob("im.lowAtk", "LOW ATTACK", -100, 100, 0, .percent),
        .knob("im.lowSus", "LOW SUSTAIN", -100, 100, 0, .percent),
        .knob("im.midAtk", "MID ATTACK", -100, 100, 0, .percent),
        .knob("im.midSus", "MID SUSTAIN", -100, 100, 0, .percent),
        .knob("im.highAtk", "HIGH ATTACK", -100, 100, 0, .percent),
        .knob("im.highSus", "HIGH SUSTAIN", -100, 100, 0, .percent),
        .knob("im.length", "LENGTH", 50, 1000, 300, .milliseconds, log: true),
        .knob("im.punch", "PUNCH", 0, 100, 0, .percent),
        .knob("im.sat", "SATURATE", 0, 100, 0, .percent),
        .knob("im.drive", "DRIVE", 0, 24, 9, .decibels),
        .toggle("im.auto", "AUTO GAIN", on: true),
        .knob("im.mix", "MIX", 0, 100, 100, .percent),
        .knob("im.output", "OUTPUT", -24, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let xLow = ix["im.xlow"], xHigh = ix["im.xhigh"], length = ix["im.length"], punch = ix["im.punch"]
    static let attack = [ix["im.lowAtk"], ix["im.midAtk"], ix["im.highAtk"]]
    static let sustain = [ix["im.lowSus"], ix["im.midSus"], ix["im.highSus"]]
    static let sat = ix["im.sat"], drive = ix["im.drive"], auto = ix["im.auto"], mix = ix["im.mix"], output = ix["im.output"]

    /// The most either control moves a band (dB).
    static let range: Float = 18
    /// HIGH X never closer than an octave above LOW X.
    static func crossovers(low: Double, high: Double) -> (Double, Double) {
        let lo = min(max(low, 40), 1000)
        return (lo, max(high, lo * 2))
    }

    /// What the face reads: each band's gain change now (dB), AUTO GAIN's correction (dB).
    enum Meter { static let bands = 0, auto = 3 }
}

/// One band's detector and gain (both sides measured together).
private struct ImpactBand {
    /// The band's peak, held for a little over one ripple of its lowest note (so a steady tone
    /// reads as a steady level), then let down quickly to the signal.
    var peak: Float = 0, count: Int32 = 0
    var fast: Float = 0, slow: Float = 0, held: Float = 0
    var gainDB: Float = 0
    mutating func reset() { peak = 0; count = 0; fast = 0; slow = 0; held = 0; gainDB = 0 }
}

final class ImpactDSP: KitEffectDSP {
    var latencySamples: Int { 0 }

    private var sampleRate = 48_000.0
    // Per side: LOW X low pass ×2, high pass ×2; HIGH X low pass ×2, high pass ×2; HIGH X all-pass on LOW.
    private var sections: UnsafeMutablePointer<SVFSection> = .allocate(capacity: 18)
    private var bands: UnsafeMutablePointer<ImpactBand> = .allocate(capacity: 3)
    private var madeX = (-1.0, -1.0)
    private var fastRise: Float = 0, fastFall: Float = 0, slowRise: Float = 0, heldFall: Float = 0, madeLength = -1.0
    private var peakFall: Float = 0
    /// Each band's peak hold (samples): 0.55 of a period of its lowest note (40 Hz, LOW X, HIGH X).
    private var holds: (Int32, Int32, Int32) = (0, 0, 0)
    private var inPower: Float = 0, outPower: Float = 0, autoDB: Float = 0, powerCoef: Float = 0
    // Fixed sample-clock updates, independent of render callback sizes.
    private static let autoStride = 128
    private var autoCount = 0
    private var autoGain: Float = 1, autoCoef: Float = 0
    private var mixRamp = GainRamp(), outRamp = GainRamp()
    /// SATURATE's added part through a DC block per side (the TUBE curve leans to one side).
    private var satIn: (Float, Float) = (0, 0), satOut: (Float, Float) = (0, 0)

    init() {
        sections.initialize(repeating: SVFSection(), count: 18)
        bands.initialize(repeating: ImpactBand(), count: 3)
    }
    deinit { sections.deallocate(); bands.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        func coef(_ s: Double) -> Float { Float(1 - exp(-1 / (s * sampleRate))) }
        fastRise = coef(0.0005); fastFall = coef(0.03); slowRise = coef(0.015)
        powerCoef = coef(1.5); peakFall = coef(0.002)
        autoCoef = Float(1 - exp(-Double(Self.autoStride) / (0.3 * sampleRate)))
        madeX = (-1, -1); madeLength = -1
        reset()
    }

    func reset() {
        for k in 0..<18 { sections[k].reset() }
        for b in 0..<3 { bands[b].reset() }
        inPower = 0; outPower = 0; autoDB = 0
        autoCount = 0; autoGain = 1
        satIn = (0, 0); satOut = (0, 0)
        mixRamp = GainRamp(); outRamp = GainRamp()
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        for b in 0..<3 { out[Impact.Meter.bands + b] = bands[b].gainDB }
        out[Impact.Meter.auto] = autoDB
    }

    private func makeCrossovers(_ x: (Double, Double)) {
        madeX = x
        let (lo, hi) = Impact.crossovers(low: x.0, high: x.1)
        holds = (Int32(0.55 / 40 * sampleRate), Int32(0.55 / lo * sampleRate), Int32(0.55 / hi * sampleRate))
        let q = 0.707_106_78
        for side in 0..<2 {
            let o = side * 9
            for k in 0..<4 { sections[o + k].set(cutoff: lo, q: q, sampleRate: sampleRate) }
            for k in 4..<9 { sections[o + k].set(cutoff: hi, q: q, sampleRate: sampleRate) }
        }
    }

    /// One side through the crossovers: (LOW, MID, HIGH).
    @inline(__always) private func split(_ x: Float, side: Int) -> (Float, Float, Float) {
        let s = sections + side * 9
        var low = s[1].low(s[0].low(x))
        let rest = s[3].high(s[2].high(x))
        let mid = s[5].low(s[4].low(rest))
        let high = s[7].high(s[6].high(rest))
        low = low - 2 * s[8].band(low)                   // the HIGH X all-pass: x − 2·k·v1
        return (low, mid, high)
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let frames = block.frames
        let x = (v[Impact.xLow], v[Impact.xHigh])
        if x != madeX { makeCrossovers(x) }
        if v[Impact.length] != madeLength {
            madeLength = v[Impact.length]
            heldFall = Float(1 - exp(-1 / (madeLength * 0.001 * sampleRate)))
        }
        let punch = Float(v[Impact.punch] / 100)
        let atk = (Float(v[Impact.attack[0]] / 100) + punch * 0.5, Float(v[Impact.attack[1]] / 100), Float(v[Impact.attack[2]] / 100))
        let sus = (Float(v[Impact.sustain[0]] / 100) - punch * 0.5, Float(v[Impact.sustain[1]] / 100), Float(v[Impact.sustain[2]] / 100))
        let satAmt = Float(v[Impact.sat] / 100)
        let driveGain = Float(pow(10, v[Impact.drive] / 20))
        let autoOn = v.on(Impact.auto)
        mixRamp.set(MixLaw.wet(Float(v[Impact.mix] / 100)))
        outRamp.set(Float(pow(10, v[Impact.output] / 20)))
        mixRamp.begin(frames: frames); outRamp.begin(frames: frames)
        let toLin: Float = 0.115_129_25          // ln(10) / 20
        let range = Impact.range
        if !autoOn { autoDB = 0; autoGain = 1; autoCount = 0 }

        for i in 0..<frames {
            let inL = block.left[i], inR = block.right[i]
            let l = split(inL, side: 0), r = split(inR, side: 1)
            var outL: Float = 0, outR: Float = 0
            for b in 0..<3 {
                let bl = b == 0 ? l.0 : b == 1 ? l.1 : l.2
                let br = b == 0 ? r.0 : b == 1 ? r.1 : r.2
                let a = max(abs(bl), abs(br))
                var band = bands[b]
                if a > band.peak { band.peak = a; band.count = b == 0 ? holds.0 : b == 1 ? holds.1 : holds.2 }
                else if band.count > 0 { band.count -= 1 } else { band.peak += (a - band.peak) * peakFall }
                let pk = band.peak
                band.fast += (pk - band.fast) * (pk > band.fast ? fastRise : fastFall)
                band.slow += (pk - band.slow) * (pk > band.slow ? slowRise : fastFall)
                band.held += (pk - band.held) * (pk > band.held ? fastRise : heldFall)
                // How far the hit stands over the slow level, and the ring over the fast one (dB).
                let hit = max(0, 20 * log10f((band.fast + 1e-9) / (band.slow + 1e-9)))
                // A new hit starts the ring over: the last one's tail must not lift this one's start.
                if hit > 1 && band.held > band.fast { band.held = band.fast }
                let ring = max(0, 20 * log10f((band.held + 1e-9) / (band.fast + 1e-9)))
                let aAmt = b == 0 ? atk.0 : b == 1 ? atk.1 : atk.2
                let sAmt = b == 0 ? sus.0 : b == 1 ? sus.1 : sus.2
                let db = min(max(aAmt * min(hit * 1.5, range) + sAmt * min(ring * 3, range), -range), range)
                band.gainDB = db
                bands[b] = band
                let g = expf(db * toLin)
                outL += bl * g; outR += br * g
            }
            if satAmt > 0 {
                let sl = SuperSampler.shape(outL * driveGain, mode: 2) / driveGain
                let sr = SuperSampler.shape(outR * driveGain, mode: 2) / driveGain
                let dl = sl - outL, dr = sr - outR
                satOut = (dl - satIn.0 + 0.9995 * satOut.0, dr - satIn.1 + 0.9995 * satOut.1); satIn = (dl, dr)
                outL += satOut.0 * satAmt; outR += satOut.1 * satAmt
            }
            inPower += (inL * inL + inR * inR - inPower) * powerCoef
            outPower += (outL * outL + outR * outR - outPower) * powerCoef
            let wet = mixRamp.next(), o = outRamp.next()
            block.left[i] = (inL * (1 - wet) + outL * autoGain * wet) * o
            block.right[i] = (inR * (1 - wet) + outR * autoGain * wet) * o
            if autoOn {
                autoCount += 1
                if autoCount == Self.autoStride {
                    autoCount = 0
                    if inPower > 1e-9 && outPower > 1e-9 {
                        let want = min(max(10 * log10f(inPower / outPower), -12), 12)
                        autoDB += (want - autoDB) * autoCoef
                        autoGain = expf(autoDB * toLin)
                    }
                }
            }
        }
    }
}
