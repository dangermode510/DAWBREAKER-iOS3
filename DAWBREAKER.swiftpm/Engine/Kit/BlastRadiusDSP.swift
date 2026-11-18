// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - BLAST RADIUS: multiband stereo imager (stock Audio FX, IMAGING)
//
// The stereo width set per band: keep the low end in the middle, open the mids, spread the top.
//
// How it runs (audio thread): each side is split into four bands by three crossovers (24 dB/oct,
// the bands summing back flat; the lower bands pass allpasses with the phase of the higher
// crossovers so all four stay aligned, as in QUADPRESS). Per band the mid (L + R) / 2 and the
// side (L − R) / 2 are taken; WIDTH scales the side (0 % mono, 100 % untouched, 200 % twice
// as wide) and GAIN the band (±12 dB). SOLO plays only the soloed bands. Then the bands are added
// back, OUTPUT. All four bands at 100 % and 0 dB = the input through four allpasses (same
// spectrum, same level). Per band the correlation (+1 mono … 0 unrelated … −1 opposed) and the
// level after the width are measured for the face.
// Meters: 0…3 each band's correlation, 4…7 each band's level (dBFS), 8…11 each band's width
// as heard (side ÷ mid level, 0…2).

enum BlastRadius {
    static let bandCount = 4
    static let names = ["LOW", "LOW MID", "HIGH MID", "HIGH"]
    static let params: [KitParam] = {
        var p: [KitParam] = [
            .knob("blast.x1", "CROSSOVER 1", 40, 1000, 150, .hertz, log: true),
            .knob("blast.x2", "CROSSOVER 2", 200, 6000, 1200, .hertz, log: true),
            .knob("blast.x3", "CROSSOVER 3", 1000, 16000, 6000, .hertz, log: true)
        ]
        let widths: [Double] = [0, 100, 120, 140]
        for b in 1...bandCount {
            p.append(.knob("blast.width\(b)", "WIDTH", 0, 200, widths[b - 1], .percent))
            p.append(.knob("blast.gain\(b)", "GAIN", -12, 12, 0, .decibels))
            p.append(.toggle("blast.solo\(b)", "SOLO"))
        }
        p.append(.knob("blast.output", "OUTPUT", -12, 12, 0, .decibels))
        return p
    }()
    static let ix = KitIndex(params)
    static let x1 = ix["blast.x1"], x2 = ix["blast.x2"], x3 = ix["blast.x3"], output = ix["blast.output"]
    static func width(_ b: Int) -> Int { ix["blast.width\(b + 1)"] }
    static func gain(_ b: Int) -> Int { ix["blast.gain\(b + 1)"] }
    static func solo(_ b: Int) -> Int { ix["blast.solo\(b + 1)"] }
    enum Meter { static let correlation = 0, level = 4, heardWidth = 8 }

    /// The crossovers as they play: in order, at least a third of an octave apart (as QUADPRESS).
    static func crossovers(_ a: Double, _ b: Double, _ c: Double) -> (Double, Double, Double) {
        let gap = pow(2, 1.0 / 3)
        let f2 = max(b, a * gap)
        return (a, f2, min(max(c, f2 * gap), 20_000))
    }
}

final class BlastRadiusDSP: KitEffectDSP {
    private var rate = 48_000.0
    private let xo = KitStore(repeating: KitCrossover(), count: 6)
    private let ap = KitStore(repeating: KitCrossoverAllpass(), count: 6)
    private let widthRamp = KitStore(repeating: GainRamp(), count: 4), gainRamp = KitStore(repeating: GainRamp(), count: 4)
    private var outRamp = GainRamp()
    private let watch = KitWatch([BlastRadius.x1, BlastRadius.x2, BlastRadius.x3])
    // Per band, smoothed over ~300 ms for the face: Σ L·R, Σ L², Σ R², Σ M², Σ S², peak.
    private let lr = KitStore(repeating: Float(0), count: 4), ll = KitStore(repeating: Float(0), count: 4)
    private let rr = KitStore(repeating: Float(0), count: 4), mm = KitStore(repeating: Float(0), count: 4)
    private let ss = KitStore(repeating: Float(0), count: 4), pk = KitStore(repeating: Float(0), count: 4)
    var latencySamples: Int { 0 }

    deinit { xo.free(); ap.free(); widthRamp.free(); gainRamp.free(); watch.free(); lr.free(); ll.free(); rr.free(); mm.free(); ss.free(); pk.free() }

    func prepare(sampleRate: Double, maximumFrames: Int) { rate = sampleRate; watch.forget(); reset() }
    func reset() {
        for i in xo.indices { xo[i].reset(); ap[i].reset() }
        for b in 0..<4 { widthRamp[b].snap(); gainRamp[b].snap(); lr[b] = 0; ll[b] = 0; rr[b] = 0; mm[b] = 0; ss[b] = 0; pk[b] = 0 }
        outRamp.snap()
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        if watch.changed(v) {
            let (f1, f2, f3) = BlastRadius.crossovers(v[BlastRadius.x1], v[BlastRadius.x2], v[BlastRadius.x3])
            for c in 0..<2 {
                xo[c * 3].set(hz: f1, sampleRate: rate); xo[c * 3 + 1].set(hz: f2, sampleRate: rate); xo[c * 3 + 2].set(hz: f3, sampleRate: rate)
                ap[c * 3].set(hz: f2, sampleRate: rate); ap[c * 3 + 1].set(hz: f3, sampleRate: rate); ap[c * 3 + 2].set(hz: f3, sampleRate: rate)
            }
        }
        var anySolo = false
        var on: (Bool, Bool, Bool, Bool) = (true, true, true, true)
        for b in 0..<4 {
            widthRamp[b].set(v.f(BlastRadius.width(b)) / 100); widthRamp[b].begin(frames: n)
            gainRamp[b].set(KitMath.dbGain(v.f(BlastRadius.gain(b)))); gainRamp[b].begin(frames: n)
            if v.on(BlastRadius.solo(b)) { anySolo = true }
        }
        if anySolo {
            on = (v.on(BlastRadius.solo(0)), v.on(BlastRadius.solo(1)), v.on(BlastRadius.solo(2)), v.on(BlastRadius.solo(3)))
        }
        outRamp.set(KitMath.dbGain(v.f(BlastRadius.output))); outRamp.begin(frames: n)
        // Block sums per band (local, then folded into the smoothed meters).
        var sLR: (Float, Float, Float, Float) = (0, 0, 0, 0), sLL = sLR, sRR = sLR, sMM = sLR, sSS = sLR, sPk = sLR
        @inline(__always) func band(_ b: Int, _ l: Float, _ r: Float, _ y: inout (Float, Float),
                                    _ cLR: inout Float, _ cLL: inout Float, _ cRR: inout Float, _ cMM: inout Float, _ cSS: inout Float, _ cPk: inout Float, _ heard: Bool) {
            let wd = widthRamp[b].next(), g = gainRamp[b].next()
            let m = 0.5 * (l + r) * g, s = 0.5 * (l - r) * wd * g
            let ol = m + s, or = m - s
            if heard { y.0 += ol; y.1 += or }
            cLR += ol * or; cLL += ol * ol; cRR += or * or; cMM += m * m; cSS += s * s
            cPk = max(cPk, max(abs(ol), abs(or)))
        }
        for i in 0..<n {
            let inL = block.left[i], inR = block.right[i]
            let s1L = xo[0].split(inL), s2L = xo[1].split(s1L.high), s3L = xo[2].split(s2L.high)
            let s1R = xo[3].split(inR), s2R = xo[4].split(s1R.high), s3R = xo[5].split(s2R.high)
            let b0L = ap[1].process(ap[0].process(s1L.low)), b1L = ap[2].process(s2L.low)
            let b0R = ap[4].process(ap[3].process(s1R.low)), b1R = ap[5].process(s2R.low)
            var y: (Float, Float) = (0, 0)
            band(0, b0L, b0R, &y, &sLR.0, &sLL.0, &sRR.0, &sMM.0, &sSS.0, &sPk.0, on.0)
            band(1, b1L, b1R, &y, &sLR.1, &sLL.1, &sRR.1, &sMM.1, &sSS.1, &sPk.1, on.1)
            band(2, s3L.low, s3R.low, &y, &sLR.2, &sLL.2, &sRR.2, &sMM.2, &sSS.2, &sPk.2, on.2)
            band(3, s3L.high, s3R.high, &y, &sLR.3, &sLL.3, &sRR.3, &sMM.3, &sSS.3, &sPk.3, on.3)
            let out = outRamp.next()
            block.left[i] = y.0 * out
            block.right[i] = y.1 * out
        }
        // ~300 ms smoothing for the meters, whatever the block size.
        let k = 1 - expf(-Float(n) / (0.3 * Float(rate)))
        @inline(__always) func fold(_ b: Int, _ a: Float, _ c: Float, _ d: Float, _ e: Float, _ f: Float, _ p: Float) {
            lr[b] += k * (a - lr[b]); ll[b] += k * (c - ll[b]); rr[b] += k * (d - rr[b])
            mm[b] += k * (e - mm[b]); ss[b] += k * (f - ss[b])
            pk[b] = max(p, pk[b] * (1 - k))
        }
        fold(0, sLR.0, sLL.0, sRR.0, sMM.0, sSS.0, sPk.0)
        fold(1, sLR.1, sLL.1, sRR.1, sMM.1, sSS.1, sPk.1)
        fold(2, sLR.2, sLL.2, sRR.2, sMM.2, sSS.2, sPk.2)
        fold(3, sLR.3, sLL.3, sRR.3, sMM.3, sSS.3, sPk.3)
    }

    /// A band's correlation now (+1 mono … −1 opposed; 1 in silence).
    func correlation(_ b: Int) -> Float {
        let d = sqrtf(ll[b] * rr[b])
        return d > 1e-12 ? max(-1, min(1, lr[b] / d)) : 1
    }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        for b in 0..<4 {
            out[BlastRadius.Meter.correlation + b] = correlation(b)
            out[BlastRadius.Meter.level + b] = pk[b] > 1e-6 ? 20 * log10f(pk[b]) : -120
            out[BlastRadius.Meter.heardWidth + b] = mm[b] > 1e-12 ? min(2, sqrtf(ss[b] / mm[b])) : 0
        }
    }
}
