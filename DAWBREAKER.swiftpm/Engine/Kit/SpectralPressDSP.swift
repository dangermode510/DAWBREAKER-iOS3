// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SPECTRAL PRESS: a compressor for every frequency on its own (stock Audio FX, DYNAMICS)
//
// One short-time spectrum (frames of 1024 at 44.1 / 48 kHz, 2048 at 88.2 / 96 kHz, four to a
// frame, Hann). Every bin is a compressor of its own:
//   level      the bin's level as a sine would read (|X| · 4 / N), the loudest of it and its two
//              neighbours (a tone's whole main lobe moves together), followed with ATTACK and
//              RELEASE (at the hop rate, 5.3 ms at 48 kHz);
//   THRESHOLD  where it starts, tilted by TILT dB per octave about 1 kHz (−3: about the way music
//              falls, so a balanced mix is pressed evenly from low to high);
//   RATIO      DOWN: above the threshold, each dB over comes out 1/RATIO dB over (6 dB soft knee).
//              UP: below it, each dB under is lifted toward it the same way (upward compression),
//              never for what sits more than 40 dB under the threshold (the noise floor stays put);
//   RANGE      the most any bin moves (dB);
//   SMOOTHING  the gains averaged with neighbouring bins (up to ±8), for a gentler, rounder press;
//   FOCUS      only LOW … HIGH is pressed (a third of an octave fade outside);
//   STEREO     STEREO (both sides on the louder, one gain), L·R (each on its own), MID·SIDE.
// DELTA plays only what the press takes away (or adds); MIX against the dry (the shared early-in
// mix curve), worked in the spectrum, so DELTA and the result always sum to the input; OUTPUT.
// Latency one frame (21 ms at 48 kHz), reported. Nothing allocates in `process`.
// Meters (face): 0…19 input per band (dB, as a sine), 20…39 change per band (dB, power-weighted),
// 40 overall change now (dB).

enum SpectralPress {
    static let typeID = "danger.spectralpress"
    static let modes = ["DOWN", "UP"]
    static let stereoModes = ["STEREO", "L·R", "MID·SIDE"]
    static let displayBands = 20
    static let params: [KitParam] = [
        .knob("sp.threshold", "THRESHOLD", -80, 0, -30, .decibels),
        .knob("sp.tilt", "TILT", -6, 6, -3),
        .knob("sp.ratio", "RATIO", 1, 20, 3, log: true),
        .knob("sp.range", "RANGE", 0, 30, 12, .decibels),
        .steps("sp.mode", "DIRECTION", modes, 0),
        .knob("sp.attack", "ATTACK", 1, 200, 10, .milliseconds, log: true),
        .knob("sp.release", "RELEASE", 10, 2000, 150, .milliseconds, log: true),
        .knob("sp.smooth", "SMOOTHING", 0, 100, 30, .percent),
        .knob("sp.low", "FOCUS LOW", 20, 20_000, 20, .hertz, log: true),
        .knob("sp.high", "FOCUS HIGH", 20, 20_000, 20_000, .hertz, log: true),
        .steps("sp.stereo", "STEREO", stereoModes, 0),
        .toggle("sp.delta", "DELTA"),
        .knob("sp.mix", "MIX", 0, 100, 100, .percent),
        .knob("sp.output", "OUTPUT", -24, 24, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let threshold = ix["sp.threshold"], tilt = ix["sp.tilt"], ratio = ix["sp.ratio"], range = ix["sp.range"]
    static let mode = ix["sp.mode"], attack = ix["sp.attack"], release = ix["sp.release"], smooth = ix["sp.smooth"]
    static let low = ix["sp.low"], high = ix["sp.high"], stereo = ix["sp.stereo"], delta = ix["sp.delta"]
    static let mix = ix["sp.mix"], output = ix["sp.output"]
    enum Meter { static let input = 0, change = 20, overall = 40 }
    static let kneeDB: Float = 6
    /// UP never lifts what sits more than this far under the threshold.
    static let upFloorDB: Float = 40

    static func frameSize(sampleRate: Double) -> Int { 1024 * (sampleRate <= 50_000 ? 1 : sampleRate <= 100_000 ? 2 : 4) }
    static let overlap = 4
    /// The display bands: 20, evenly in octaves from 40 Hz to 16 kHz.
    static func band(of hz: Double) -> Int {
        guard hz >= 40, hz < 16_000 else { return -1 }
        return min(displayBands - 1, Int(log2(hz / 40) / log2(400) * Double(displayBands)))
    }
    /// The threshold at a frequency (dB, as a sine).
    @inline(__always) static func threshold(_ base: Double, tilt: Double, hz: Double) -> Double {
        base + tilt * log2(max(hz, 10) / 1000)
    }
    /// The static curve: the change (dB) for a level against the threshold (both dB).
    @inline(__always) static func change(level: Float, threshold t: Float, ratio: Float, range: Float, up: Bool) -> Float {
        let slope = 1 - 1 / max(ratio, 1), k = kneeDB
        if up {
            let under = t - level
            guard under > -k / 2, under < upFloorDB + k else { return 0 }
            let lift = under < k / 2 ? slope * (under + k / 2) * (under + k / 2) / (2 * k) : slope * under
            // Faded out over the last 6 dB above the floor.
            let fade = min(1, max(0, (upFloorDB + k - under) / k))
            return min(range, lift * fade)
        }
        let over = level - t
        guard over > -k / 2 else { return 0 }
        let cut = over < k / 2 ? slope * (over + k / 2) * (over + k / 2) / (2 * k) : slope * over
        return -min(range, cut)
    }
}

final class SpectralPressDSP: KitEffectDSP {
    private var sampleRate = 48_000.0
    private var n = 1024, hop = 256, bins = 513
    private var fft = KitFFT(size: 1024)
    private var window: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var prepared = false

    private enum Buf: Int, CaseIterable {
        // Frames (n).
        case frameL, frameR, inL, inR, outL, outR, accL, accR, zRe, zIm
        // Bins: the two sides' spectra, the two detectors' powers and levels, gains, weights.
        case aR, aI, bR, bI, pA, pB, levA, levB, gA, gB, spread, focus, thresh, inPower
    }
    private var buffers: [UnsafeMutablePointer<Float>] = []
    private func count(_ k: Buf) -> Int { k.rawValue < Buf.aR.rawValue ? n : bins }
    @inline(__always) private func b(_ k: Buf) -> UnsafeMutablePointer<Float> { buffers[k.rawValue] }
    private var band: UnsafeMutablePointer<Int32> = .allocate(capacity: 1)
    private let shown: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 41)
        p.initialize(repeating: 0, count: 41)
        return p
    }()
    private let counts: UnsafeMutablePointer<Float> = .allocate(capacity: SpectralPress.displayBands)
    private var fill = 0
    private var hopsSeen = 0
    /// What the threshold and focus were last worked out for (they are redrawn only when one moves).
    private var shapeKey = (Double.nan, Double.nan, Double.nan, Double.nan)
    private var mixRamp = GainRamp(), outRamp = GainRamp()

    var latencySamples: Int { SpectralPress.frameSize(sampleRate: sampleRate) }
    var gainReductionDB: Float { min(0, shown[SpectralPress.Meter.overall]) }

    deinit { release(); shown.deallocate(); band.deallocate(); counts.deallocate() }

    private func release() {
        guard prepared else { return }
        for p in buffers { p.deallocate() }
        buffers = []
        window.deallocate()
        prepared = false
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        release()
        self.sampleRate = sampleRate
        n = SpectralPress.frameSize(sampleRate: sampleRate); hop = n / SpectralPress.overlap; bins = n / 2 + 1
        fft = KitFFT(size: n)
        buffers = Buf.allCases.map { k in
            let c = count(k)
            let p = UnsafeMutablePointer<Float>.allocate(capacity: c)
            p.initialize(repeating: 0, count: c)
            return p
        }
        window = .allocate(capacity: n)
        for j in 0..<n { window[j] = 0.5 - 0.5 * Float(cos(2 * Double.pi * Double(j) / Double(n))) }
        band.deallocate(); band = .allocate(capacity: bins)
        for k in 0..<bins { band[k] = Int32(SpectralPress.band(of: Double(k) * sampleRate / Double(n))) }
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        // May run on the audio thread: walks the raw values (no `allCases`, which makes an array).
        for r in 0..<buffers.count {
            guard let k = Buf(rawValue: r) else { continue }
            buffers[r].update(repeating: 0, count: count(k))
        }
        b(.levA).update(repeating: -200, count: bins); b(.levB).update(repeating: -200, count: bins)
        shown.update(repeating: 0, count: 41)
        for d in 0..<SpectralPress.displayBands { shown[SpectralPress.Meter.input + d] = -120 }
        fill = 0; hopsSeen = 0
        shapeKey = (.nan, .nan, .nan, .nan)
        mixRamp.snap(); outRamp.snap()
    }

    func meter(_ out: UnsafeMutablePointer<Float>) { out.update(from: shown, count: 41) }

    func process(_ block: StereoBlock, _ v: KitValues) {
        guard prepared else { return }
        let inL = b(.inL), inR = b(.inR), outL = b(.outL), outR = b(.outR)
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
            if fill == hop { runHop(v); fill = 0 }
        }
    }

    /// THRESHOLD + TILT per bin, and FOCUS's weight per bin (1 inside, a third of an octave fade).
    private func shape(_ v: KitValues) {
        let key = (v[SpectralPress.threshold], v[SpectralPress.tilt], v[SpectralPress.low], v[SpectralPress.high])
        guard key != shapeKey else { return }
        shapeKey = key
        let lo = min(key.2, key.3), hi = max(key.2, key.3), fadeOctaves = 1.0 / 3
        let thresh = b(.thresh), focus = b(.focus)
        for k in 0..<bins {
            let hz = max(Double(k) * sampleRate / Double(n), 1)
            thresh[k] = Float(SpectralPress.threshold(key.0, tilt: key.1, hz: hz))
            let below = log2(lo / hz), above = log2(hz / hi)
            let w = below > 0 ? max(0, 1 - below / fadeOctaves) : above > 0 ? max(0, 1 - above / fadeOctaves) : 1
            focus[k] = Float(w)
        }
    }

    private func runHop(_ v: KitValues) {
        let n = self.n, hop = self.hop, bins = self.bins, window = self.window
        let frameL = b(.frameL), frameR = b(.frameR), zRe = b(.zRe), zIm = b(.zIm)
        let aR = b(.aR), aI = b(.aI), bR = b(.bR), bI = b(.bI)
        let keep = n - hop
        frameL.update(from: frameL + hop, count: keep); (frameL + keep).update(from: b(.inL), count: hop)
        frameR.update(from: frameR + hop, count: keep); (frameR + keep).update(from: b(.inR), count: hop)
        for j in 0..<n { zRe[j] = frameL[j] * window[j]; zIm[j] = frameR[j] * window[j] }
        fft.transform(zRe, zIm, inverse: false)
        // Left (a) and right (b) from the one complex transform.
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let xr = zRe[k], xi = zIm[k], yr = zRe[j], yi = -zIm[j]
            aR[k] = 0.5 * (xr + yr); aI[k] = 0.5 * (xi + yi)
            bR[k] = 0.5 * (xi - yi); bI[k] = -0.5 * (xr - yr)
        }
        let stereoMode = v.int(SpectralPress.stereo)
        // MID·SIDE: a, b become mid and side.
        if stereoMode == 2 {
            for k in 0..<bins {
                let mr = 0.5 * (aR[k] + bR[k]), mi = 0.5 * (aI[k] + bI[k]), sr = 0.5 * (aR[k] - bR[k]), si = 0.5 * (aI[k] - bI[k])
                aR[k] = mr; aI[k] = mi; bR[k] = sr; bI[k] = si
            }
        }

        shape(v)
        let hopSeconds = Double(hop) / sampleRate
        let att = Float(exp(-hopSeconds / max(v[SpectralPress.attack] * 0.001, 1e-4)))
        let rel = Float(exp(-hopSeconds / max(v[SpectralPress.release] * 0.001, 1e-4)))
        let ratio = Float(v[SpectralPress.ratio]), range = Float(v[SpectralPress.range]), up = v.int(SpectralPress.mode) == 1
        let radius = Int((v[SpectralPress.smooth] / 100 * 8).rounded())
        let linked = stereoMode == 0
        let scale2 = (4 / Float(n)) * (4 / Float(n))
        let pA = b(.pA), pB = b(.pB), levA = b(.levA), levB = b(.levB), gA = b(.gA), gB = b(.gB)
        let thresh = b(.thresh), focus = b(.focus), spread = b(.spread), inPower = b(.inPower)
        let first = hopsSeen == 0
        hopsSeen += 1

        for k in 0..<bins {
            pA[k] = (aR[k] * aR[k] + aI[k] * aI[k]) * scale2
            pB[k] = (bR[k] * bR[k] + bI[k] * bI[k]) * scale2
            inPower[k] = pA[k] + pB[k]
        }
        // Detectors: the loudest of each bin and its neighbours, as dB, through ATTACK / RELEASE.
        @inline(__always) func follow(_ p: UnsafeMutablePointer<Float>, _ lev: UnsafeMutablePointer<Float>, _ k: Int) {
            var top = p[k]
            if k > 0 { top = max(top, p[k - 1]) }
            if k + 1 < bins { top = max(top, p[k + 1]) }
            let db = 10 * log10f(top + 1e-20)
            if first { lev[k] = db; return }
            let c = db > lev[k] ? att : rel
            lev[k] = db + c * (lev[k] - db)
        }
        if linked {
            // STEREO: one detector on the louder side of each bin.
            for k in 0..<bins { spread[k] = max(pA[k], pB[k]) }
            for k in 0..<bins { follow(spread, levA, k) }
        } else {
            for k in 0..<bins { follow(pA, levA, k); follow(pB, levB, k) }
        }
        // The change per bin (dB), FOCUS-weighted.
        for k in 0..<bins {
            gA[k] = SpectralPress.change(level: levA[k], threshold: thresh[k], ratio: ratio, range: range, up: up) * focus[k]
            gB[k] = linked ? gA[k] : SpectralPress.change(level: levB[k], threshold: thresh[k], ratio: ratio, range: range, up: up) * focus[k]
        }
        // SMOOTHING: a running average over ±radius bins (in dB).
        func smoothRun(_ g: UnsafeMutablePointer<Float>) {
            // The window k − radius … k + radius; the ends keep their own value.
            var sum: Float = 0
            for k in 0...(2 * radius) { sum += g[k] }
            for k in 0..<bins {
                if k > radius && k + radius < bins { sum += g[k + radius] - g[k - radius - 1] }
                spread[k] = k >= radius && k + radius < bins ? sum / Float(2 * radius + 1) : g[k]
            }
            g.update(from: spread, count: bins)
        }
        if radius > 0 && bins > 2 * radius + 1 {
            smoothRun(gA)
            if linked { gB.update(from: gA, count: bins) } else { smoothRun(gB) }
        }

        // MIX (in the spectrum: the same as blending in time), DELTA, then apply.
        mixRamp.set(MixLaw.wet(Float(v[SpectralPress.mix] / 100))); mixRamp.begin(frames: 1)
        let mx = mixRamp.next()
        let deltaOn = v.on(SpectralPress.delta)
        var before = 0.0, after = 0.0
        for k in 0..<bins {
            let ga = 1 + mx * (powf(10, gA[k] / 20) - 1), gb = linked ? ga : 1 + mx * (powf(10, gB[k] / 20) - 1)
            let ka = deltaOn ? 1 - ga : ga, kb = deltaOn ? 1 - gb : gb
            before += Double(pA[k] + pB[k]); after += Double(pA[k] * ga * ga + pB[k] * gb * gb)
            aR[k] *= ka; aI[k] *= ka; bR[k] *= kb; bI[k] *= kb
            gA[k] = ga; gB[k] = gb            // kept as linear gains for the meters below
        }
        if stereoMode == 2 {
            for k in 0..<bins {
                let lr = aR[k] + bR[k], li = aI[k] + bI[k], rr = aR[k] - bR[k], ri = aI[k] - bI[k]
                aR[k] = lr; aI[k] = li; bR[k] = rr; bI[k] = ri
            }
        }
        if bins > 1 { aI[0] = 0; aI[bins - 1] = 0; bI[0] = 0; bI[bins - 1] = 0 }

        // The face: per band the input and the change.
        for d in 0..<SpectralPress.displayBands { shown[SpectralPress.Meter.input + d] = 0; shown[SpectralPress.Meter.change + d] = 0; counts[d] = 0 }
        for k in 0..<bins {
            let d = Int(band[k]); guard d >= 0 else { continue }
            shown[SpectralPress.Meter.input + d] += inPower[k]
            shown[SpectralPress.Meter.change + d] += pA[k] * gA[k] * gA[k] + pB[k] * gB[k] * gB[k]
            counts[d] += 1
        }
        for d in 0..<SpectralPress.displayBands {
            let pin = shown[SpectralPress.Meter.input + d], kept = shown[SpectralPress.Meter.change + d], c = max(counts[d], 1)
            shown[SpectralPress.Meter.change + d] = pin > 1e-20 ? 10 * log10f(max(kept, 1e-30) / pin) : 0
            shown[SpectralPress.Meter.input + d] = 10 * log10f(pin / c + 1e-14)
        }
        shown[SpectralPress.Meter.overall] = before > 1e-20 ? Float(10 * log10(max(after, 1e-30) / before)) : 0

        let half = n / 2
        for k in 0..<bins { zRe[k] = aR[k] - bI[k]; zIm[k] = aI[k] + bR[k] }
        for k in 1..<half { zRe[n - k] = aR[k] + bI[k]; zIm[n - k] = -aI[k] + bR[k] }
        fft.transform(zRe, zIm, inverse: true)
        outRamp.set(Float(pow(10, v[SpectralPress.output] / 20))); outRamp.begin(frames: 1)
        let norm: Float = outRamp.next() / 1.5
        let accL = b(.accL), accR = b(.accR)
        for j in 0..<n {
            let w = window[j] * norm
            accL[j] += zRe[j] * w
            accR[j] += zIm[j] * w
        }
        b(.outL).update(from: accL, count: hop); b(.outR).update(from: accR, count: hop)
        accL.update(from: accL + hop, count: keep); accR.update(from: accR + hop, count: keep)
        (accL + keep).update(repeating: 0, count: hop); (accR + keep).update(repeating: 0, count: hop)
    }
}
