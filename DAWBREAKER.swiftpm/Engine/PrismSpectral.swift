// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PRISM EQ: SPECTRAL dynamics
//
// A dynamic band normally moves as a whole: one detector, one gain. With SPECTRAL on, the band's
// range is split into FFT bins and every bin follows its own level: a resonance that rings out
// only at 3.1 kHz is pulled down at 3.1 kHz while the rest of the band stays put.
//
// How it runs (audio thread, after the static EQ): a short-time Fourier transform, N = 1024 at
// 44.1 / 48 kHz (2048 at 88.2 / 96, 4096 above), Hann windows in and out, hops of N / 4. Left and
// right ride one complex FFT (L real, R imaginary). For each spectral band, in band order:
//   1. Each bin's level (as a sine's amplitude: |X| · 4 / N) on the band's placement (stereo =
//      the louder side, L, R, mid, side), from the band's own input or the sidechain (KEY EXT).
//   2. A per-bin envelope with the EQ's ATTACK and RELEASE (at the hop rate).
//   3. Over the threshold, the bin moves at 2:1 up to the band's RANGE, weighted by where the bin
//      sits in the band: weight = the band's own shape at RANGE dB, divided by RANGE (1 at the
//      centre, falling to 0 outside), so the movement has the band's shape.
// Then one inverse FFT and overlap-add. Latency = N (it adds to LINEAR PHASE's when both run).
//
// Allocation happens in `init` (main thread, made by the mailbox the first time a band turns
// SPECTRAL on). Nothing in `process` allocates.

enum PrismSpectral {
    static func fftSize(sampleRate: Double) -> Int { sampleRate <= 50_000 ? 1024 : sampleRate <= 100_000 ? 2048 : 4096 }
    static func latency(sampleRate: Double) -> Int { fftSize(sampleRate: sampleRate) }
    /// The most bins any rate needs (readback buffer size).
    static let maxBins = 4096 / 2 + 1
    static let overlap = 4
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
    /// The total movement per bin (dB), for the face.
    let curvePointer: UnsafeMutablePointer<Float>
    private let scratch: UnsafeMutablePointer<PrismSection>
    private var fill = 0
    private var keyThisHop = false

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        n = PrismSpectral.fftSize(sampleRate: sampleRate)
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
        curvePointer = buf(bins)
        scratch = .allocate(capacity: PrismEQMath.maxSections); scratch.initialize(repeating: .identity, count: PrismEQMath.maxSections)
    }

    deinit {
        for p in [window, frameL, frameR, frameKL, frameKR, inL, inR, inKL, inKR, outL, outR, accL, accR, zRe, zIm,
                  xl, xlI, xr, xrI, kl, klI, kr, krI, weight, env, moved, curvePointer] { p.deallocate() }
        lo.deallocate(); hi.deallocate()
        weighed.deinitialize(count: PrismPatch.bandCount); weighed.deallocate()
        scratch.deallocate()
    }

    /// Bytes this stage holds (the memory check).
    var memoryBytes: Int { (n * 9 + hop * 6 + bins * 9 + PrismPatch.bandCount * (bins * 2 + 1)) * 4 }

    func reset() {
        for p in [frameL, frameR, frameKL, frameKR, accL, accR] { p.update(repeating: 0, count: n) }
        for p in [inL, inR, inKL, inKR, outL, outR] { p.update(repeating: 0, count: hop) }
        env.update(repeating: 0, count: PrismPatch.bandCount * bins)
        moved.update(repeating: 0, count: PrismPatch.bandCount)
        curvePointer.update(repeating: 0, count: bins)
        fill = 0
        keyThisHop = false
    }

    /// The largest movement band `b` made in the last hop (dB, signed).
    @inline(__always) func movement(band b: Int) -> Float { moved[b] }

    /// Audio thread. Runs `frames` samples through the stage (delayed by `n`).
    func process(_ L: UnsafeMutablePointer<Float>, _ R: UnsafeMutablePointer<Float>, keyL: UnsafePointer<Float>?, keyR: UnsafePointer<Float>?,
                 frames: Int, bands: UnsafePointer<PrismBand>, options: PrismDesignOptions, attackMs: Double, releaseMs: Double) {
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
                runHop(bands: bands, options: options, attackMs: attackMs, releaseMs: releaseMs)
                fill = 0
                keyThisHop = false
            }
        }
    }

    /// The bins a band covers and how much each moves (its shape at RANGE dB over RANGE).
    private func weigh(_ b: Int, _ band: PrismBand, options: PrismDesignOptions) {
        let base = b * bins
        let range = band.dynamicRange
        lo[b] = 0; hi[b] = -1
        guard abs(range) > 0.01 else { return }
        let count = PrismEQMath.design(shape: band.shape, frequency: band.frequency, gainDB: range, q: band.q, slope: band.slope,
                                       sampleRate: sampleRate, into: scratch, options: options)
        var first = -1, last = -1
        for k in 0..<bins {
            let t = PrismEQMath.prewarp(Double(k) * sampleRate / Double(n), sampleRate)
            var dB = 0.0
            for s in 0..<count { dB += scratch[s].magnitudeDB(tanW: t) }
            let w = Float(min(max(dB / range, 0), 1))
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

    private func runHop(bands: UnsafePointer<PrismBand>, options: PrismDesignOptions, attackMs: Double, releaseMs: Double) {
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
        let att = Float(exp(-hopSeconds / max(attackMs * 0.001, hopSeconds * 0.25)))
        let rel = Float(exp(-hopSeconds / max(releaseMs * 0.001, hopSeconds * 0.25)))
        let toAmp = 4 / Float(n)
        curvePointer.update(repeating: 0, count: bins)
        for b in 0..<PrismPatch.bandCount {
            let band = bands[b]
            guard band.spectralDynamic else {
                if moved[b] != 0 { moved[b] = 0; (env + b * bins).update(repeating: 0, count: bins) }
                continue
            }
            let w = weighed[b]
            if w.frequency != band.frequency || w.q != band.q || w.shape != band.shape || w.slope != band.slope
                || w.dynamicRange != band.dynamicRange || !w.used {
                weigh(b, band, options: options)
                weighed[b] = band
            }
            guard hi[b] >= lo[b] else { moved[b] = 0; continue }
            let ext = band.externalKey
            let silentKey = ext && !keyed
            let sR = ext ? kl : xl, sI = ext ? klI : xlI, tR = ext ? kr : xr, tI = ext ? krI : xrI
            let thr = Float(band.threshold)
            let thrAmp = Float(pow(10, band.threshold / 20))
            let span = Float(abs(band.dynamicRange))
            let sign: Float = band.dynamicRange < 0 ? -1 : 1
            let base = b * bins
            var most: Float = 0
            for k in lo[b]...hi[b] {
                let level: Float
                if silentKey {
                    level = 0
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
                }
                var e = env[base + k]
                e = level > e ? level + att * (e - level) : level + rel * (e - level)
                env[base + k] = e
                guard e > thrAmp else { continue }
                let move = min((20 * log10f(e) - thr) * 0.5, span) * sign * weight[base + k]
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
