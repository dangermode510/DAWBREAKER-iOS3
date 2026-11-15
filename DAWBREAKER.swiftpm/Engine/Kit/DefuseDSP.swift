// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DEFUSE: whole-spectrum resonance suppressor (stock Audio FX)
//
// Harsh rings, whistles and boxy build-ups are narrow peaks that stick out of the sound's own
// spectral shape. DEFUSE finds them anywhere in the spectrum, as they happen, and pulls only
// them down; the shape around them, and the moments with no ring, are left alone.
//
// How it runs (audio thread): a short-time Fourier transform, N = 1024 at 44.1 / 48 kHz (2048
// at 88.2 / 96, 4096 above: the same ~47 Hz bins at every rate), Hann windows in and out, hops
// of N / 4. L and R ride one complex FFT. For each channel it processes (STEREO: one detector on
// both sides, the same cut on both; L / R and MID / SIDE: each side its own; MID ONLY, SIDE
// ONLY), every hop:
//   1. Each bin's level in dB (0 dB = a full-scale sine).
//   2. The surrounding level: the mean power of the bins around it, over a window of constant
//      width in octaves (SHARPNESS: 3 octaves at 0 %, 1/6 octave at 100 %; never under 6 bins
//      each side), leaving out the bin's own
//      main lobe (±2 bins), so a peak never raises its own reference. A power mean (not a mean
//      of dB) sits near the tops of a harmonic stack, so even harmonics don't count as peaks;
//      one harmonic louder than its neighbours does. Run twice: the second time each bin
//      counts at most 2 dB over the first result, so one loud ring doesn't hide another.
//   3. How far the bin sticks out over that, less SELECTIVITY's threshold (1.5 dB at 0 % up to
//      13.5 dB at 100 %, soft 4 dB knee), times DEPTH / 8 is the cut it wants (DEPTH 8 dB brings
//      the peak level with its surroundings; more digs it under them), never more than DEPTH.
//      Weighted by FOCUS (the range LOW … HIGH, fading out over half an octave each side) and
//      LOW / HIGH WEIGHT (the cut scaled from one at the bottom of the range to the other at
//      the top). Bins under −80 dB are never cut.
//   4. The cut follows ATTACK (growing) and RELEASE (giving back) at the hop rate, is evened
//      over three bins, and is applied as gain on the bin (MIX through MixLaw scales it).
//      DELTA plays what is taken out instead: the input times (1 − gain).
// Then one inverse FFT and overlap-add. Latency = N (the slot delays the dry path by it and
// the app compensates).
//
// The face reads the cut on 56 log bands (meters 0…55) and the deepest cut (meter 56).
// Allocation happens in `prepare` (main thread). Nothing in `process` allocates.

enum Defuse {
    static let modes = ["STEREO", "L / R", "MID / SIDE", "MID ONLY", "SIDE ONLY"]
    static let params: [KitParam] = [
        .knob("defuse.depth", "DEPTH", 0, 20, 6, .decibels),
        .knob("defuse.sharp", "SHARPNESS", 0, 100, 50, .percent),
        .knob("defuse.select", "SELECTIVITY", 0, 100, 40, .percent),
        .time("defuse.attack", "ATTACK", 100, 5),
        .time("defuse.release", "RELEASE", 500, 60),
        .knob("defuse.low", "FOCUS LOW", 50, 2000, 50, .hertz, log: true),
        .knob("defuse.high", "FOCUS HIGH", 1000, 20000, 20000, .hertz, log: true),
        .knob("defuse.lowweight", "LOW WEIGHT", 0, 200, 100, .percent),
        .knob("defuse.highweight", "HIGH WEIGHT", 0, 200, 100, .percent),
        .steps("defuse.mode", "CHANNELS", modes, 0),
        .toggle("defuse.delta", "DELTA"),
        .knob("defuse.mix", "MIX", 0, 100, 100, .percent)
    ]
    static let ix = KitIndex(params)
    static let depth = ix["defuse.depth"], sharp = ix["defuse.sharp"], select = ix["defuse.select"]
    static let attack = ix["defuse.attack"], release = ix["defuse.release"]
    static let low = ix["defuse.low"], high = ix["defuse.high"]
    static let lowWeight = ix["defuse.lowweight"], highWeight = ix["defuse.highweight"]
    static let mode = ix["defuse.mode"], delta = ix["defuse.delta"], mix = ix["defuse.mix"]

    static func fftSize(sampleRate: Double) -> Int { sampleRate <= 50_000 ? 1024 : sampleRate <= 100_000 ? 2048 : 4096 }
    static func latency(sampleRate: Double) -> Int { fftSize(sampleRate: sampleRate) }
    static let overlap = 4

    /// The face's bands: 56 on a log scale from 20 Hz to 20 kHz.
    static let displayBands = 56
    static func displayHz(_ b: Int) -> Double { 20 * pow(1000, (Double(b) + 0.5) / Double(displayBands)) }
    enum Meter {
        /// Meters 0 ..< 56: the cut per display band (dB, 0 or more).
        static let deepest = 56
    }

    /// SHARPNESS (%) → the width of the surrounding window, in octaves.
    static func windowOctaves(_ sharpness: Double) -> Double { 3 * pow(1.0 / 18, min(max(sharpness, 0), 100) / 100) }
    /// SELECTIVITY (%) → how far a bin must stick out before it is cut (dB).
    static func threshold(_ selectivity: Double) -> Double { 1.5 + 0.12 * min(max(selectivity, 0), 100) }
    /// DEPTH → the cut per dB of excess: DEPTH / 8 (3 dB cuts 3/8 of it, 8 dB brings the peak
    /// level with its surroundings, 20 dB cuts 2.5 times the excess: a ring becomes a dip).
    static func slope(_ depth: Double) -> Double { max(depth, 0) / 8 }
    /// The excess over the threshold with a soft knee (dB, 0 or more).
    @inline(__always) static func over(_ excess: Float, threshold: Float) -> Float {
        let x = excess - threshold, knee: Float = 4
        if x <= -knee / 2 { return 0 }
        if x >= knee / 2 { return x }
        let t = x + knee / 2
        return t * t / (2 * knee)
    }
    /// FOCUS and LOW / HIGH WEIGHT: how much of the cut a frequency gets.
    static func focusWeight(hz: Double, low: Double, high: Double, lowWeight: Double, highWeight: Double) -> Double {
        let lo = max(min(low, high), 1), hi = max(low, high)
        let o = log2(max(hz, 1))
        let oLo = log2(lo), oHi = log2(hi)
        var w: Double
        if o < oLo { w = fade((oLo - o) / 0.5) } else if o > oHi { w = fade((o - oHi) / 0.5) } else { w = 1 }
        let t = oHi > oLo ? min(max((o - oLo) / (oHi - oLo), 0), 1) : 0.5
        w *= (lowWeight + (highWeight - lowWeight) * t) / 100
        return w
    }
    private static func fade(_ x: Double) -> Double { x >= 1 ? 0 : 0.5 + 0.5 * cos(Double.pi * x) }
}

final class DefuseDSP: KitEffectDSP {
    private var sampleRate = 48_000.0
    private var n = 1024, hop = 256, bins = 513
    private var fft = KitFFT(size: 1024)
    private var prepared = false
    private var window: UnsafeMutablePointer<Float>!
    private var frameL: UnsafeMutablePointer<Float>!, frameR: UnsafeMutablePointer<Float>!
    private var inL: UnsafeMutablePointer<Float>!, inR: UnsafeMutablePointer<Float>!
    private var outL: UnsafeMutablePointer<Float>!, outR: UnsafeMutablePointer<Float>!
    private var accL: UnsafeMutablePointer<Float>!, accR: UnsafeMutablePointer<Float>!
    private var zRe: UnsafeMutablePointer<Float>!, zIm: UnsafeMutablePointer<Float>!
    /// The two spectra the hop works on (L / R, or M / S), real and imaginary.
    private var aR: UnsafeMutablePointer<Float>!, aI: UnsafeMutablePointer<Float>!
    private var bR: UnsafeMutablePointer<Float>!, bI: UnsafeMutablePointer<Float>!
    private var power: UnsafeMutablePointer<Float>!, level: UnsafeMutablePointer<Float>!, env: UnsafeMutablePointer<Float>!
    private var sums: UnsafeMutablePointer<Double>!
    private var want: UnsafeMutablePointer<Float>!, even: UnsafeMutablePointer<Float>!
    private var cutA: UnsafeMutablePointer<Float>!, cutB: UnsafeMutablePointer<Float>!
    /// Per bin: the surrounding window's edges for the SHARPNESS it was made for.
    private var winLo: UnsafeMutablePointer<Int32>!, winHi: UnsafeMutablePointer<Int32>!
    private var madeSharp = -1.0
    /// Per bin: FOCUS × WEIGHT for the settings it was made for.
    private var weight: UnsafeMutablePointer<Float>!
    private var madeFocus = (-1.0, -1.0, -1.0, -1.0)
    /// Per bin: its display band.
    private var band: UnsafeMutablePointer<Int32>!
    private let shown: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: Defuse.displayBands)
        p.initialize(repeating: 0, count: Defuse.displayBands)
        return p
    }()
    private var deepest: Float = 0
    private var fill = 0
    private var lastMode = -1

    var latencySamples: Int { Defuse.latency(sampleRate: sampleRate) }

    deinit { free(); shown.deallocate() }

    private func free() {
        guard prepared else { return }
        for p in [window, frameL, frameR, inL, inR, outL, outR, accL, accR, zRe, zIm, aR, aI, bR, bI,
                  power, level, env, want, even, cutA, cutB, weight] { p?.deallocate() }
        sums.deallocate(); winLo.deallocate(); winHi.deallocate(); band.deallocate()
        prepared = false
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        free()
        self.sampleRate = sampleRate
        n = Defuse.fftSize(sampleRate: sampleRate)
        hop = n / Defuse.overlap
        bins = n / 2 + 1
        fft = KitFFT(size: n)
        func buf(_ c: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: c); p.initialize(repeating: 0, count: c); return p }
        window = buf(n)
        for j in 0..<n { window[j] = 0.5 - 0.5 * Float(cos(2 * Double.pi * Double(j) / Double(n))) }
        frameL = buf(n); frameR = buf(n); accL = buf(n); accR = buf(n); zRe = buf(n); zIm = buf(n)
        inL = buf(hop); inR = buf(hop); outL = buf(hop); outR = buf(hop)
        aR = buf(bins); aI = buf(bins); bR = buf(bins); bI = buf(bins)
        power = buf(bins); level = buf(bins); env = buf(bins); want = buf(bins); even = buf(bins); cutA = buf(bins); cutB = buf(bins)
        weight = buf(bins)
        sums = .allocate(capacity: bins + 1); sums.initialize(repeating: 0, count: bins + 1)
        winLo = .allocate(capacity: bins); winLo.initialize(repeating: 0, count: bins)
        winHi = .allocate(capacity: bins); winHi.initialize(repeating: 0, count: bins)
        band = .allocate(capacity: bins)
        for k in 0..<bins {
            let hz = Double(k) * sampleRate / Double(n)
            let b = hz < 20 ? -1 : Int((log(hz / 20) / log(1000) * Double(Defuse.displayBands)).rounded(.down))
            band[k] = Int32(b >= Defuse.displayBands ? -1 : b)
        }
        madeSharp = -1
        madeFocus = (-1, -1, -1, -1)
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        frameL.update(repeating: 0, count: n); frameR.update(repeating: 0, count: n)
        accL.update(repeating: 0, count: n); accR.update(repeating: 0, count: n)
        inL.update(repeating: 0, count: hop); inR.update(repeating: 0, count: hop)
        outL.update(repeating: 0, count: hop); outR.update(repeating: 0, count: hop)
        cutA.update(repeating: 0, count: bins); cutB.update(repeating: 0, count: bins)
        shown.update(repeating: 0, count: Defuse.displayBands)
        deepest = 0
        fill = 0
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out.update(from: shown, count: Defuse.displayBands)
        out[Defuse.Meter.deepest] = deepest
    }

    var gainReductionDB: Float { -deepest }

    /// The cut on the bin nearest `hz` right now (dB; the first channel processed). Checks only.
    func currentCut(hz: Double) -> Float {
        guard prepared else { return 0 }
        let k = min(max(Int((hz * Double(n) / sampleRate).rounded()), 0), bins - 1)
        return max(cutA[k], cutB[k])
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard prepared else { return }
        var i = 0
        let frames = block.frames
        while i < frames {
            let m = min(hop - fill, frames - i)
            (inL + fill).update(from: block.left + i, count: m)
            (inR + fill).update(from: block.right + i, count: m)
            (block.left + i).update(from: outL + fill, count: m)
            (block.right + i).update(from: outR + fill, count: m)
            fill += m
            i += m
            if fill == hop {
                runHop(v)
                fill = 0
            }
        }
    }

    // MARK: Hop

    private func makeWindows(_ sharpness: Double) {
        madeSharp = sharpness
        let r = pow(2, Defuse.windowOctaves(sharpness) / 2)
        for k in 0..<bins {
            // At least 6 bins (about 280 Hz) each side: low notes' harmonics are a few bins apart,
            // and a reference narrower than that would take every low harmonic for a ring.
            let lo = min(Int((Double(k) / r).rounded(.down)), k - 6)
            let hi = max(Int((Double(k) * r).rounded(.up)), k + 6)
            winLo[k] = Int32(max(lo, 1))
            winHi[k] = Int32(min(hi, bins - 1))
        }
    }

    private func makeWeights(_ f: (Double, Double, Double, Double)) {
        madeFocus = f
        for k in 0..<bins {
            let hz = Double(k) * sampleRate / Double(n)
            weight[k] = Float(Defuse.focusWeight(hz: hz, low: f.0, high: f.1, lowWeight: f.2, highWeight: f.3))
        }
    }

    /// The surrounding level of every bin (dB) into `env`: the mean power around it, its own
    /// main lobe left out; with `clip`, each bin's power counts at most 2 dB over `clip`.
    private func surround(clip: UnsafeMutablePointer<Float>?) {
        var s = 0.0
        sums[0] = 0
        if let clip {
            for k in 0..<bins { s += Double(min(power[k], clip[k] * 1.584_893)); sums[k + 1] = s }
        } else {
            for k in 0..<bins { s += Double(power[k]); sums[k + 1] = s }
        }
        for k in 0..<bins {
            let lo = Int(winLo[k]), hi = Int(winHi[k])
            let cLo = max(k - 2, lo), cHi = min(k + 2, hi)
            var total = sums[hi + 1] - sums[lo]
            var count = hi - lo + 1
            if cHi >= cLo { total -= sums[cHi + 1] - sums[cLo]; count -= cHi - cLo + 1 }
            env[k] = count > 0 ? Float(max(total, 0) / Double(count)) + 1e-14 : power[k]
        }
    }

    /// One channel: levels from the spectrum in (re, im) (with a second one: their mean
    /// power), the wanted cut, then the cut's motion.
    private func detect(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>,
                        _ re2: UnsafeMutablePointer<Float>?, _ im2: UnsafeMutablePointer<Float>?,
                        cut: UnsafeMutablePointer<Float>, threshold: Float, slope: Float, depth: Float, att: Float, rel: Float) {
        // 0 dB = a full-scale sine: |X| · 4 / N (Hann window).
        let scale = 4 / Float(n)
        let s2 = scale * scale
        for k in 0..<bins {
            var p = re[k] * re[k] + im[k] * im[k]
            if let re2, let im2 { p = 0.5 * (p + re2[k] * re2[k] + im2[k] * im2[k]) }
            power[k] = p * s2 + 1e-14
        }
        surround(clip: nil)
        level.update(from: env, count: bins)          // the first pass, as the clip line
        surround(clip: level)
        for k in 0..<bins {
            level[k] = 10 * log10f(power[k])
            env[k] = 10 * log10f(env[k])
        }
        for k in 0..<bins {
            var w: Float = 0
            if level[k] > -80 {
                let o = Defuse.over(level[k] - env[k], threshold: threshold)
                w = min(o * slope, depth) * weight[k]
            }
            want[k] = w
        }
        // Even over three bins (a peak's main lobe moves together), then attack / release.
        for k in 0..<bins {
            let a = want[max(k - 1, 0)], b = want[k], c = want[min(k + 1, bins - 1)]
            even[k] = max(b, 0.25 * a + 0.5 * b + 0.25 * c)
        }
        for k in 0..<bins {
            let target = even[k], now = cut[k]
            cut[k] = target > now ? target + att * (now - target) : target + rel * (now - target)
        }
    }

    private func runHop(_ v: KitValues) {
        let keep = n - hop
        frameL.update(from: frameL + hop, count: keep); (frameL + keep).update(from: inL, count: hop)
        frameR.update(from: frameR + hop, count: keep); (frameR + keep).update(from: inR, count: hop)
        for j in 0..<n { zRe[j] = frameL[j] * window[j]; zIm[j] = frameR[j] * window[j] }
        fft.transform(zRe, zIm, inverse: false)
        // Split the one complex spectrum into L (a) and R (b).
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let xr = zRe[k], xi = zIm[k], yr = zRe[j], yi = -zIm[j]
            aR[k] = 0.5 * (xr + yr); aI[k] = 0.5 * (xi + yi)
            bR[k] = 0.5 * (xi - yi); bI[k] = -0.5 * (xr - yr)
        }
        let mode = min(max(v.int(Defuse.mode), 0), Defuse.modes.count - 1)
        if mode != lastMode {
            // A new channel layout starts its cut from nothing (no stale cut on the other pair).
            cutA.update(repeating: 0, count: bins); cutB.update(repeating: 0, count: bins)
            lastMode = mode
        }
        let midSide = mode >= 2
        if midSide {
            for k in 0..<bins {
                let mr = 0.5 * (aR[k] + bR[k]), mi = 0.5 * (aI[k] + bI[k])
                let sr = 0.5 * (aR[k] - bR[k]), si = 0.5 * (aI[k] - bI[k])
                aR[k] = mr; aI[k] = mi; bR[k] = sr; bI[k] = si
            }
        }
        let sharpness = v[Defuse.sharp]
        if sharpness != madeSharp { makeWindows(sharpness) }
        let focus = (v[Defuse.low], v[Defuse.high], v[Defuse.lowWeight], v[Defuse.highWeight])
        if focus != madeFocus { makeWeights(focus) }
        let hopSeconds = Double(hop) / sampleRate
        let att = Float(exp(-hopSeconds / max(v[Defuse.attack] * 0.001, hopSeconds * 0.1)))
        let rel = Float(exp(-hopSeconds / max(v[Defuse.release] * 0.001, hopSeconds * 0.1)))
        let depth = Float(max(v[Defuse.depth], 0))
        let threshold = Float(Defuse.threshold(v[Defuse.select]))
        let slope = Float(Defuse.slope(v[Defuse.depth]))
        let doA = mode != 4, doB = mode == 1 || mode == 2 || mode == 4
        if mode == 0 {
            detect(aR, aI, bR, bI, cut: cutA, threshold: threshold, slope: slope, depth: depth, att: att, rel: rel)
        } else {
            if doA { detect(aR, aI, nil, nil, cut: cutA, threshold: threshold, slope: slope, depth: depth, att: att, rel: rel) }
            else { cutA.update(repeating: 0, count: bins) }
            if doB { detect(bR, bI, nil, nil, cut: cutB, threshold: threshold, slope: slope, depth: depth, att: att, rel: rel) }
            else { cutB.update(repeating: 0, count: bins) }
        }
        // Apply: gain per bin, MIX scales the cut, DELTA keeps what is taken out.
        let wet = MixLaw.wet(Float(v[Defuse.mix] / 100))
        let delta = v.on(Defuse.delta)
        let toGain: Float = -0.115_129_25          // −ln(10) / 20
        let cutB2 = mode == 0 ? cutA! : cutB!
        for k in 0..<bins {
            let gA = 1 - wet * (1 - expf(cutA[k] * toGain))
            let gB = 1 - wet * (1 - expf(cutB2[k] * toGain))
            let fA = delta ? 1 - gA : gA, fB = delta ? 1 - gB : gB
            aR[k] *= fA; aI[k] *= fA; bR[k] *= fB; bI[k] *= fB
        }
        if midSide {
            for k in 0..<bins {
                let lr = aR[k] + bR[k], li = aI[k] + bI[k]
                let rr = aR[k] - bR[k], ri = aI[k] - bI[k]
                aR[k] = lr; aI[k] = li; bR[k] = rr; bI[k] = ri
            }
        }
        // The face: the deepest cut per display band, held and given back at 30 dB/s.
        let back = Float(30 * hopSeconds)
        for b in 0..<Defuse.displayBands { shown[b] = max(shown[b] - back, 0) }
        var most: Float = 0
        for k in 0..<bins {
            let c = max(cutA[k], cutB2[k]) * wet
            if c > most { most = c }
            let b = Int(band[k])
            if b >= 0 && c > shown[b] { shown[b] = c }
        }
        deepest = max(most, deepest - back)
        // Back to one complex spectrum (W = L + i·R and its mirror), one inverse FFT.
        let half = n / 2
        for k in 0..<bins { zRe[k] = aR[k] - bI[k]; zIm[k] = aI[k] + bR[k] }
        for k in 1..<half { zRe[n - k] = aR[k] + bI[k]; zIm[n - k] = -aI[k] + bR[k] }
        fft.transform(zRe, zIm, inverse: true)
        // Hann in and out at 4× overlap sums to 1.5 (the inverse already divides by N).
        let norm: Float = 1 / 1.5
        for j in 0..<n {
            let w = window[j] * norm
            accL[j] += zRe[j] * w
            accR[j] += zIm[j] * w
        }
        outL.update(from: accL, count: hop); outR.update(from: accR, count: hop)
        accL.update(from: accL + hop, count: keep); accR.update(from: accR + hop, count: keep)
        (accL + keep).update(repeating: 0, count: hop); (accR + keep).update(repeating: 0, count: hop)
    }
}
