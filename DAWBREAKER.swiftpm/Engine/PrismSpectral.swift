// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PRISM EQ: SPECTRAL dynamics
//
// A dynamic band normally moves as a whole: one detector, one gain. With SPECTRAL on, the band's
// range is split into FFT bins and every bin follows its own level: a resonance that rings out
// only at 3.1 kHz is pulled down at 3.1 kHz while the rest of the band stays put.
//
// How it runs (audio thread, after the static EQ): a short-time Fourier transform, N = 1024 at
// 44.1 / 48 kHz (2048 at 88.2 / 96, 4096 above) at RESOLUTION MEDIUM, half that at LOW and twice
// at HIGH (MAX runs as HIGH), Hann windows in and out, hops of N / 4. Left and
// right ride one complex FFT (L real, R imaginary). For each spectral band, in band order:
//   1. Each bin's level (as a sine's amplitude: |X| · 4 / N) on the band's placement (stereo =
//      the louder side, L, R, mid, side), from the band's own input or the sidechain (KEY EXT).
//      SPECTRAL TILT adds 3 dB per octave around 1 kHz; DENSITY under 100 % lets each bin take
//      the loudest level near it, so a peak triggers a wider range.
//   2. A per-bin envelope with the band's ATTACK and RELEASE (at the hop rate). TRIGGERING FREE
//      fades the level under the band's low cut and over its high cut (12 dB/oct).
//   3. Over the threshold (soft knee; AUTO = 6 dB over the band's average bin level), the bin
//      moves at 2:1 up to the band's RANGE, weighted by where the bin
//      sits in the band: weight = the band's own shape at RANGE dB, divided by RANGE (1 at the
//      centre, falling to 0 outside), so the movement has the band's shape.
// Optional RESONANCE mode: compare each bin with surrounding power, excluding its Hann main
// lobe, then suppress only prominent peaks above the user's threshold. The selected band's
// shape and range bound the cut; density controls the reference width and selectivity.
// Then one inverse FFT and overlap-add. Latency = N (it adds to LINEAR PHASE's when both run).
//
// Allocation happens in `init` (main thread, made by the mailbox the first time a band turns
// SPECTRAL on). Nothing in `process` allocates.

enum PrismSpectral {
    /// RESOLUTION 0 LOW, 1 MEDIUM, 2 HIGH (3 MAX runs as HIGH).
    static func fftSize(sampleRate: Double, resolution: Int = 1) -> Int {
        let base = sampleRate <= 50_000 ? 1024 : sampleRate <= 100_000 ? 2048 : 4096
        switch min(max(resolution, 0), 2) {
        case 0: return base / 2
        case 2: return base * 2
        default: return base
        }
    }
    static func latency(sampleRate: Double, resolution: Int = 1) -> Int { fftSize(sampleRate: sampleRate, resolution: resolution) }
    /// The most bins any rate and resolution needs (readback buffer size).
    static let maxBins = 8192 / 2 + 1
    /// SPECTRAL TILT's slope, dB per octave around 1 kHz.
    static let tiltPerOctave = 3.0
    static let overlap = 4

    /// Density narrows the local reference window and increases the required prominence.
    /// DENSITY → how many bins either side a bin listens to in ordinary spectral mode:
    /// 100 % = 0 (every bin alone), 50 % = 2, 0 % = 4.
    @inline(__always) static func densityRadius(_ density: Double) -> Int {
        Int(((100 - min(max(density, 0), 100)) * 0.04).rounded())
    }
    static func resonanceRatio(_ density: Double) -> Double {
        pow(2, 0.75 - 0.625 * min(max(density, 0), 100) / 100)
    }
    @inline(__always) static func resonanceTarget(levelPower: Float, referencePower: Float, threshold: Float,
                                                  span: Float, density: Float) -> Float {
        guard levelPower > 1e-8, span > 0 else { return 0 }
        let level = 10 * log10f(max(levelPower, 1e-14))
        guard level > threshold else { return 0 }
        let prominence = 10 * log10f(max(levelPower, 1e-14) / max(referencePower, 1e-14))
        let excess = min(level - threshold, prominence - (3 + 0.05 * density))
        // 2 dB soft knee; no reduction of flat or subthreshold content.
        guard excess > 0 else { return 0 }
        let knee = min(excess / 2, 1)
        return min(span, excess * knee * 0.5)
    }
}

final class PrismSpectralStage {
    let sampleRate: Double
    let n: Int
    let hop: Int
    let bins: Int
    private let fft: PrismFFT
    private let window: UnsafeMutablePointer<Float>
    private let frameL: UnsafeMutablePointer<Float>, frameR: UnsafeMutablePointer<Float>
    private let frameKL: UnsafeMutablePointer<Float>, frameKR: UnsafeMutablePointer<Float>
    private let inL: UnsafeMutablePointer<Float>, inR: UnsafeMutablePointer<Float>
    private let inKL: UnsafeMutablePointer<Float>, inKR: UnsafeMutablePointer<Float>
    private let outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>
    private let accL: UnsafeMutablePointer<Float>, accR: UnsafeMutablePointer<Float>
    private let zRe: UnsafeMutablePointer<Float>, zIm: UnsafeMutablePointer<Float>
    private let xl: UnsafeMutablePointer<Float>, xlI: UnsafeMutablePointer<Float>
    private let xr: UnsafeMutablePointer<Float>, xrI: UnsafeMutablePointer<Float>
    private let kl: UnsafeMutablePointer<Float>, klI: UnsafeMutablePointer<Float>
    private let kr: UnsafeMutablePointer<Float>, krI: UnsafeMutablePointer<Float>
    /// Per band: the weight of every bin, the bins it covers, and every bin's envelope.
    private let weight: UnsafeMutablePointer<Float>          // bands × bins
    private let env: UnsafeMutablePointer<Float>             // bands × bins
    private let lo: UnsafeMutablePointer<Int>, hi: UnsafeMutablePointer<Int>
    /// The settings each band's weights were made for.
    private let weighed: UnsafeMutablePointer<PrismBand>
    private var weighedOptions = PrismDesignOptions.plain
    private let moved: UnsafeMutablePointer<Float>           // bands: the largest movement this hop (dB, signed)
    // One reusable scratch set, not one FFT or spectrum per band. No render allocations.
    private let resonancePower: UnsafeMutablePointer<Float>
    private let resonanceWant: UnsafeMutablePointer<Float>
    private let resonanceSums: UnsafeMutablePointer<Double>
    private let resonanceReference: UnsafeMutablePointer<Float>
    /// The total movement per bin (dB), for the face.
    let curvePointer: UnsafeMutablePointer<Float>
    private let scratch: UnsafeMutablePointer<PrismSection>
    /// SPECTRAL TILT per bin, as an amplitude factor (and its square for powers).
    private let tilt: UnsafeMutablePointer<Float>
    private let tilt2: UnsafeMutablePointer<Float>
    /// AUTO THRESHOLD: each band's slow average bin level (dB).
    private let autoLevel: UnsafeMutablePointer<Float>
    /// What each band's detector heard in the last hop: its loudest bin inside the band (dB, the
    /// level its THRESHOLD is set against), for the face's meter.
    private let heard: UnsafeMutablePointer<Float>
    private var fill = 0
    private var keyThisHop = false

    init(sampleRate: Double, resolution: Int = 1) {
        self.sampleRate = sampleRate
        n = PrismSpectral.fftSize(sampleRate: sampleRate, resolution: resolution)
        hop = n / PrismSpectral.overlap
        bins = n / 2 + 1
        fft = PrismFFT(size: n)
        func buf(_ c: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: c); p.initialize(repeating: 0, count: c); return p }
        window = buf(n)
        for j in 0..<n { window[j] = 0.5 - 0.5 * Float(cos(2 * Double.pi * Double(j) / Double(n))) }
        frameL = buf(n); frameR = buf(n); frameKL = buf(n); frameKR = buf(n)
        inL = buf(hop); inR = buf(hop); inKL = buf(hop); inKR = buf(hop); outL = buf(hop); outR = buf(hop)
        accL = buf(n); accR = buf(n); zRe = buf(n); zIm = buf(n)
        xl = buf(bins); xlI = buf(bins); xr = buf(bins); xrI = buf(bins)
        kl = buf(bins); klI = buf(bins); kr = buf(bins); krI = buf(bins)
        let b = PrismPatch.bandCount
        weight = buf(b * bins); env = buf(b * bins)
        lo = .allocate(capacity: b); lo.initialize(repeating: 0, count: b)
        hi = .allocate(capacity: b); hi.initialize(repeating: -1, count: b)
        weighed = .allocate(capacity: b); weighed.initialize(repeating: PrismBand(), count: b)
        moved = buf(b)
        resonancePower = buf(bins); resonanceWant = buf(bins); resonanceReference = buf(bins)
        resonanceSums = .allocate(capacity: bins + 1)
        resonanceSums.initialize(repeating: 0, count: bins + 1)
        curvePointer = buf(bins)
        tilt = buf(bins); tilt2 = buf(bins)
        autoLevel = buf(PrismPatch.bandCount); autoLevel.update(repeating: -60, count: PrismPatch.bandCount)
        heard = buf(PrismPatch.bandCount); heard.update(repeating: -120, count: PrismPatch.bandCount)
        for k in 0..<bins {
            let hz = max(Double(k) * sampleRate / Double(n), 20)
            let a = pow(10, PrismSpectral.tiltPerOctave * log2(hz / 1000) / 20)
            tilt[k] = Float(a); tilt2[k] = Float(a * a)
        }
        scratch = .allocate(capacity: PrismEQMath.maxSections); scratch.initialize(repeating: .identity, count: PrismEQMath.maxSections)
    }

    deinit {
        for p in [window, frameL, frameR, frameKL, frameKR, inL, inR, inKL, inKR, outL, outR, accL, accR, zRe, zIm,
                  xl, xlI, xr, xrI, kl, klI, kr, krI, weight, env, moved, curvePointer, tilt, tilt2, autoLevel, heard] { p.deallocate() }
        resonancePower.deallocate(); resonanceWant.deallocate(); resonanceReference.deallocate(); resonanceSums.deallocate()
        lo.deallocate(); hi.deallocate()
        weighed.deinitialize(count: PrismPatch.bandCount); weighed.deallocate()
        scratch.deallocate()
    }

    /// Bytes this stage holds (the memory check).
    var memoryBytes: Int { (n * 9 + hop * 6 + bins * 14 + PrismPatch.bandCount * (bins * 2 + 3)) * 4 + (bins + 1) * 8 }

    func reset() {
        for p in [frameL, frameR, frameKL, frameKR, accL, accR] { p.update(repeating: 0, count: n) }
        for p in [inL, inR, inKL, inKR, outL, outR] { p.update(repeating: 0, count: hop) }
        env.update(repeating: 0, count: PrismPatch.bandCount * bins)
        moved.update(repeating: 0, count: PrismPatch.bandCount)
        heard.update(repeating: -120, count: PrismPatch.bandCount)
        curvePointer.update(repeating: 0, count: bins)
        fill = 0
        keyThisHop = false
    }

    /// The largest movement band `b` made in the last hop (dB, signed).
    @inline(__always) func movement(band b: Int) -> Float { moved[b] }

    /// What band `b`'s detector heard in the last hop (dB; −120 = nothing).
    @inline(__always) func level(band b: Int) -> Float { heard[b] }

    /// Audio thread. Runs `frames` samples through the stage (delayed by `n`).
    func process(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, keyL: UnsafePointer<Float>?, keyR: UnsafePointer<Float>?,
                 frames: Int, bands: UnsafePointer<PrismBand>, options: PrismDesignOptions) {
        var i = 0
        while i < frames {
            let m = min(hop - fill, frames - i)
            (inL + fill).update(from: L + i, count: m)
            (inR + fill).update(from: R + i, count: m)
            if let keyL, let keyR {
                (inKL + fill).update(from: keyL + i, count: m)
                (inKR + fill).update(from: keyR + i, count: m)
                keyThisHop = true
            } else {
                (inKL + fill).update(repeating: 0, count: m)
                (inKR + fill).update(repeating: 0, count: m)
            }
            (L + i).update(from: outL + fill, count: m)
            (R + i).update(from: outR + fill, count: m)
            fill += m
            i += m
            if fill == hop {
                runHop(bands: bands, options: options)
                fill = 0
                keyThisHop = false
            }
        }
    }

    /// The bins a band covers and how much each moves (its shape at RANGE dB over RANGE, the
    /// deepest point within half a bin either side).
    private func weigh(_ b: Int, _ band: PrismBand, options: PrismDesignOptions) {
        let base = b * bins
        let range = band.resonance ? -abs(band.dynamicRange) : band.dynamicRange
        lo[b] = 0; hi[b] = -1
        guard abs(range) > 0.01 else { return }
        let count = PrismEQMath.design(shape: band.shape, frequency: band.frequency, gainDB: range, q: band.q, slope: band.slope,
                                       sampleRate: sampleRate, into: scratch, options: options)
        var first = -1, last = -1
        // A bin stands for every frequency within half a bin of it: it takes the band's deepest
        // point in that span, so a band between two bins (low down, where bins are far apart)
        // still moves by its full range at its centre.
        let binHz = sampleRate / Double(n), top = sampleRate * 0.499
        for k in 0..<bins {
            var most = 0.0
            for edge in [-0.5, 0, 0.5] {
                let hz = min(max((Double(k) + edge) * binHz, 1), top)
                let t = PrismEQMath.prewarp(hz, sampleRate)
                var dB = 0.0
                for s in 0..<count { dB += scratch[s].magnitudeDB(tanW: t) }
                most = max(most, dB / range)
            }
            let w = Float(min(max(most, 0), 1))
            weight[base + k] = w
            if w > 0.01 { if first < 0 { first = k }; last = k }
        }
        lo[b] = max(first, 0); hi[b] = last
    }

    private func split(_ re: UnsafeMutablePointer<Float>, _ im: UnsafeMutablePointer<Float>,
                       _ aR: UnsafeMutablePointer<Float>, _ aI: UnsafeMutablePointer<Float>,
                       _ bR: UnsafeMutablePointer<Float>, _ bI: UnsafeMutablePointer<Float>) {
        for k in 0..<bins {
            let j = (n - k) & (n - 1)
            let ar = re[k], ai = im[k], br = re[j], bi = -im[j]
            aR[k] = 0.5 * (ar + br); aI[k] = 0.5 * (ai + bi)
            bR[k] = 0.5 * (ai - bi); bI[k] = -0.5 * (ar - br)
        }
    }

    /// Detector amplitude power in the selected stereo placement. Linked stereo uses the
    /// louder side, matching ordinary spectral dynamics.
    @inline(__always) private func power(_ k: Int, _ placement: PrismPlacement,
                                         _ sR: UnsafeMutablePointer<Float>, _ sI: UnsafeMutablePointer<Float>,
                                         _ tR: UnsafeMutablePointer<Float>, _ tI: UnsafeMutablePointer<Float>) -> Float {
        switch placement {
        case .stereo: return max(sR[k] * sR[k] + sI[k] * sI[k], tR[k] * tR[k] + tI[k] * tI[k])
        case .left: return sR[k] * sR[k] + sI[k] * sI[k]
        case .right: return tR[k] * tR[k] + tI[k] * tI[k]
        case .mid, .side:
            let sign: Float = placement == .mid ? 1 : -1
            let re = 0.5 * (sR[k] + sign * tR[k]), im = 0.5 * (sI[k] + sign * tI[k])
            return re * re + im * im
        }
    }

    /// TRIGGERING FREE: how much of bin `k` the detector hears (12 dB/oct under the low cut and
    /// over the high cut), as an amplitude factor.
    @inline(__always) private func freeWeight(_ k: Int, _ band: PrismBand) -> Float {
        let hz = max(Double(k) * sampleRate / Double(n), 1)
        let low = min(1, (hz / band.triggerLow) * (hz / band.triggerLow))
        let high = min(1, (band.triggerHigh / hz) * (band.triggerHigh / hz))
        return Float(low * high)
    }

    /// DENSITY below 100 %: each bin takes the loudest level within `radius` bins of it (inside
    /// the band), so a peak triggers a wider range around itself. A tone keeps its true level.
    /// Leaves the amplitude level per bin in `resonanceReference` (`resonancePower` is scratch).
    private func prepareGroups(_ b: Int, _ band: PrismBand, radius: Int, silent: Bool, scale: Float,
                               _ sR: UnsafeMutablePointer<Float>, _ sI: UnsafeMutablePointer<Float>,
                               _ tR: UnsafeMutablePointer<Float>, _ tI: UnsafeMutablePointer<Float>) {
        let low = lo[b], high = hi[b]
        guard !silent else { (resonanceReference + low).update(repeating: 0, count: high - low + 1); return }
        let scale2 = scale * scale
        for k in low...high {
            let p = power(k, band.placement, sR, sI, tR, tI) * scale2
            let f = band.triggerFree ? freeWeight(k, band) : 1
            resonancePower[k] = (band.spectralTilt ? p * tilt2[k] : p) * f * f
        }
        for k in low...high {
            var most: Float = 0
            for j in max(low, k - radius)...min(high, k + radius) where resonancePower[j] > most { most = resonancePower[j] }
            resonanceReference[k] = most.squareRoot()
        }
    }

    private func prepareResonance(_ b: Int, _ band: PrismBand, silent: Bool, scale: Float,
                                  _ sR: UnsafeMutablePointer<Float>, _ sI: UnsafeMutablePointer<Float>,
                                  _ tR: UnsafeMutablePointer<Float>, _ tI: UnsafeMutablePointer<Float>) {
        let low = lo[b], high = hi[b], ratio = PrismSpectral.resonanceRatio(band.spectralDensity)
        resonanceWant.update(repeating: 0, count: bins)
        guard !silent else { return }
        // Read the unchanged detector spectrum for this band before applying any of its gains.
        // Only the target plus its surrounding context is needed.
        let start = max(0, min(Int(Double(low) / ratio), low - 6))
        let end = min(bins - 1, max(Int(ceil(Double(high) * ratio)), high + 6))
        let scale2 = scale * scale
        for k in start...end {
            let f = band.triggerFree ? freeWeight(k, band) : 1
            resonancePower[k] = power(k, band.placement, sR, sI, tR, tI) * scale2 * (band.spectralTilt ? tilt2[k] : 1) * f * f
        }
        // Two bounded prefix-sum passes: exclude the main lobe, then limit extreme
        // neighbours so a strong ring cannot hide the next ring.
        for pass in 0..<2 {
            resonanceSums[start] = 0
            for k in start...end {
                let p = pass == 0 ? resonancePower[k] : min(resonancePower[k], resonanceReference[k] * 1.584893)
                resonanceSums[k + 1] = resonanceSums[k] + Double(p)
            }
            // The clipped second pass only needs the target. The first pass also
            // estimates references for the context used to clip neighbouring peaks.
            let from = pass == 0 ? start : low, through = pass == 0 ? end : high
            for k in from...through {
                let l = max(start, min(Int(Double(k) / ratio), k - 6))
                let h = min(end, max(Int(ceil(Double(k) * ratio)), k + 6))
                let a = max(l, k - 2), z = min(h, k + 2)
                let count = h - l + 1 - max(0, z - a + 1)
                let total = resonanceSums[h + 1] - resonanceSums[l] - (resonanceSums[z + 1] - resonanceSums[a])
                resonanceReference[k] = count > 0 ? Float(max(total, 0) / Double(count)) + 1e-14 : resonancePower[k]
            }
        }
        let span = Float(abs(band.dynamicRange)), threshold = Float(band.threshold)
        let density = Float(band.spectralDensity), base = b * bins
        for k in low...high {
            // Fade the extreme tails of the band instead of suppressing the whole spectrum.
            let w = max(0, (weight[base + k] - 0.05) / 0.95)
            resonanceWant[k] = PrismSpectral.resonanceTarget(levelPower: resonancePower[k],
                referencePower: resonanceReference[k], threshold: threshold, span: span, density: density) * w
        }
    }

    private func runHop(bands: UnsafePointer<PrismBand>, options: PrismDesignOptions) {
        // Slide the frames and append this hop.
        let keep = n - hop
        @inline(__always) func slide(_ frame: UnsafeMutablePointer<Float>, _ input: UnsafeMutablePointer<Float>) {
            frame.update(from: frame + hop, count: keep)
            (frame + keep).update(from: input, count: hop)
        }
        slide(frameL, inL); slide(frameR, inR); slide(frameKL, inKL); slide(frameKR, inKR)
        for j in 0..<n { zRe[j] = frameL[j] * window[j]; zIm[j] = frameR[j] * window[j] }
        fft.forward(zRe, zIm)
        split(zRe, zIm, xl, xlI, xr, xrI)
        var keyed = false
        if keyThisHop {
            for b in 0..<PrismPatch.bandCount where bands[b].spectralDynamic && bands[b].externalKey { keyed = true; break }
            if keyed {
                for j in 0..<n { zRe[j] = frameKL[j] * window[j]; zIm[j] = frameKR[j] * window[j] }
                fft.forward(zRe, zIm)
                split(zRe, zIm, kl, klI, kr, krI)
            }
        }
        if options != weighedOptions {
            weighedOptions = options
            for b in 0..<PrismPatch.bandCount { weighed[b] = PrismBand() }
        }
        let hopSeconds = Double(hop) / sampleRate
        let toAmp = 4 / Float(n)
        curvePointer.update(repeating: 0, count: bins)
        for b in 0..<PrismPatch.bandCount {
            let band = bands[b]
            guard band.spectralDynamic else {
                if weighed[b].used || moved[b] != 0 {
                    moved[b] = 0; heard[b] = -120
                    (env + b * bins).update(repeating: 0, count: bins)
                    weighed[b] = PrismBand()
                }
                continue
            }
            let w = weighed[b]
            if w.resonance != band.resonance || w.placement != band.placement || w.externalKey != band.externalKey {
                (env + b * bins).update(repeating: 0, count: bins)
            }
            if w.frequency != band.frequency || w.q != band.q || w.shape != band.shape || w.slope != band.slope
                || w.dynamicRange != band.dynamicRange || w.resonance != band.resonance || !w.used {
                weigh(b, band, options: options)
            }
            weighed[b] = band
            guard hi[b] >= lo[b] else { moved[b] = 0; heard[b] = -120; continue }
            let ext = band.externalKey
            let silentKey = ext && !keyed
            let sR = ext ? kl : xl, sI = ext ? klI : xlI, tR = ext ? kr : xr, tI = ext ? krI : xrI
            // AUTO THRESHOLD: 6 dB over the band's average bin level (~2 s), so only what stands out moves.
            let thr = band.autoThreshold ? autoLevel[b] + 6 : Float(band.threshold)
            let knee = thr - PrismBand.knee / 2
            let kneeAmp = powf(10, knee / 20)
            var levelSum: Float = 0, levelCount: Float = 0
            let span = Float(abs(band.dynamicRange))
            let sign: Float = band.dynamicRange < 0 ? -1 : 1
            let base = b * bins
            var most: Float = 0, loudest: Float = 0
            // The band's own ATTACK / RELEASE, per hop.
            let att = Float(exp(-hopSeconds / max(band.attackMs * 0.001, hopSeconds * 0.25)))
            let rel = Float(exp(-hopSeconds / max(band.releaseMs * 0.001, hopSeconds * 0.25)))
            let group = band.resonance ? 0 : PrismSpectral.densityRadius(band.spectralDensity)
            if band.resonance {
                var heard = band
                heard.threshold = Double(thr)
                prepareResonance(b, heard, silent: silentKey, scale: toAmp, sR, sI, tR, tI)
            }
            else if group > 0 { prepareGroups(b, band, radius: group, silent: silentKey, scale: toAmp, sR, sI, tR, tI) }
            for k in lo[b]...hi[b] {
                let move: Float
                if band.resonance {
                    // Smooth the wanted cut in time; a little neighbouring-bin averaging
                    // holds the Hann lobe together without broad whole-band compression.
                    let a = resonanceWant[max(k - 1, 0)], c = resonanceWant[min(k + 1, bins - 1)]
                    let wanted = min(span, max(resonanceWant[k], 0.25 * a + 0.5 * resonanceWant[k] + 0.25 * c))
                    let previous = env[base + k]
                    let coefficient = wanted > previous ? att : rel
                    let cut = wanted + coefficient * (previous - wanted)
                    env[base + k] = cut
                    if !silentKey && weight[base + k] > 0.5 { loudest = max(loudest, resonancePower[k]) }
                    move = -min(span, cut)
                } else {
                var level: Float
                if silentKey {
                    level = 0
                } else if group > 0 {
                    level = resonanceReference[k]
                } else {
                    switch band.placement {
                    case .stereo:
                        let a = sR[k] * sR[k] + sI[k] * sI[k], c = tR[k] * tR[k] + tI[k] * tI[k]
                        level = max(a, c).squareRoot() * toAmp
                    case .left: level = (sR[k] * sR[k] + sI[k] * sI[k]).squareRoot() * toAmp
                    case .right: level = (tR[k] * tR[k] + tI[k] * tI[k]).squareRoot() * toAmp
                    case .mid, .side:
                        let mr = band.placement == .mid ? 0.5 * (sR[k] + tR[k]) : 0.5 * (sR[k] - tR[k])
                        let mi = band.placement == .mid ? 0.5 * (sI[k] + tI[k]) : 0.5 * (sI[k] - tI[k])
                        level = (mr * mr + mi * mi).squareRoot() * toAmp
                    }
                    if band.spectralTilt { level *= tilt[k] }
                    if band.triggerFree { level *= freeWeight(k, band) }
                }
                var e = env[base + k]
                e = level > e ? level + att * (e - level) : level + rel * (e - level)
                env[base + k] = e
                if weight[base + k] > 0.5 {
                    levelSum += 20 * log10f(max(e, 1e-6)); levelCount += 1
                    loudest = max(loudest, e * e)
                }
                guard e > kneeAmp else { continue }
                move = min(PrismBand.dynamicMove(over: 20 * log10f(e) - thr), span) * sign * weight[base + k]
                }
                if abs(move) < 0.001 { continue }
                if abs(move) > abs(most) { most = move }
                curvePointer[k] += move
                let g = expf(move * 0.115_129_25)          // 10^(dB / 20)
                switch band.placement {
                case .stereo:
                    xl[k] *= g; xlI[k] *= g; xr[k] *= g; xrI[k] *= g
                case .left:
                    xl[k] *= g; xlI[k] *= g
                case .right:
                    xr[k] *= g; xrI[k] *= g
                case .mid, .side:
                    let mR = 0.5 * (xl[k] + xr[k]), mI = 0.5 * (xlI[k] + xrI[k])
                    let dR = 0.5 * (xl[k] - xr[k]), dI = 0.5 * (xlI[k] - xrI[k])
                    if band.placement == .mid {
                        xl[k] = mR * g + dR; xlI[k] = mI * g + dI; xr[k] = mR * g - dR; xrI[k] = mI * g - dI
                    } else {
                        xl[k] = mR + dR * g; xlI[k] = mI + dI * g; xr[k] = mR - dR * g; xrI[k] = mI - dI * g
                    }
                }
            }
            moved[b] = most
            heard[b] = loudest > 1e-12 ? 10 * log10f(loudest) : -120
            if band.autoThreshold && levelCount > 0 {
                autoLevel[b] += (max(levelSum / levelCount, -90) - autoLevel[b]) * Float(1 - exp(-hopSeconds / 2))
            }
        }
        // Back to one complex spectrum (W = Y_L + i·Y_R and its mirror), one inverse FFT.
        let half = n / 2
        for k in 0..<bins { zRe[k] = xl[k] - xrI[k]; zIm[k] = xlI[k] + xr[k] }
        for k in 1..<half { zRe[n - k] = xl[k] + xrI[k]; zIm[n - k] = -xlI[k] + xr[k] }
        fft.inverse(zRe, zIm)
        // Hann in and out at 4× overlap sums to 1.5.
        let norm = 1 / (Float(n) * 1.5)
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
