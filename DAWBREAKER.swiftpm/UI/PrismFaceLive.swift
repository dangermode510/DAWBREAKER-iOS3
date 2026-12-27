// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import UIKit

// MARK: - What PRISM EQ's face draws from the engine
//
// About thirty times a second the open face reads, from the processor itself: the analyzer's
// input and output spectra on the face's grid (Model/NativeFacePrism.swift, `PrismFace.grid`) in
// dBFS, tilted and falling back as the patch's analyzer settings say; every dynamic band's
// movement; the output's peak and its held peak for the meter. Its shared sidechain
// menu is used by PULSE and WIRETAP; PRISM EQ's settings and instance overview have
// direct controls (UI/PrismFaceControls.swift).

@MainActor
final class PrismFaceLive {
    private var fft: KitFFT?
    private var hann: [Float] = []
    private var pre: [Float] = [], preR: [Float] = [], post: [Float] = [], postR: [Float] = []
    private var shown: PrismFaceReading?
    private var lastRead = 0.0
    private var heldAt = 0.0
    private var lastMovementRevision: UInt64 = 0
    private var lastMovementAt = 0.0

    /// The analyzer window for the patch's RESOLUTION (Low … Max).
    static func window(resolution: Int) -> Int { [2048, 4096, 8192, 8192][min(max(resolution, 0), 3)] }

    /// The latest reading, measured at most thirty times a second.
    func reading(_ instance: PrismEQInstance) -> PrismFaceReading {
        let now = CACurrentMediaTime()
        if let shown, now - lastRead < 1.0 / 30 { return shown }
        let dt = min(max(now - lastRead, 0), 0.25)
        lastRead = now
        let processor = instance.processor, patch = instance.model.patch
        let n = Self.window(resolution: patch.analyzerResolution)
        if fft?.n != n {
            fft = KitFFT(size: n)
            hann = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n - 1))) }
            pre = [Float](repeating: 0, count: n); preR = pre; post = pre; postR = pre
        }
        var revision: UInt64 = 0, producedAt: UInt64 = 0
        pre.withUnsafeMutableBufferPointer { a in preR.withUnsafeMutableBufferPointer { b in
            post.withUnsafeMutableBufferPointer { c in postR.withUnsafeMutableBufferPointer { d in
                _ = processor.tap.copy(preL: a.baseAddress!, preR: b.baseAddress!, postL: c.baseAddress!, postR: d.baseAddress!, count: n, revision: &revision, publishedAt: &producedAt)
            }}
        }}
        let timestamp = DispatchTime.now().uptimeNanoseconds
        let spectrumFresh = revision > 0 && producedAt > 0 && timestamp >= producedAt && timestamp - producedAt < 250_000_000
        let rate = processor.tap.sampleRate
        let fall = Float(dt) * PrismPatch.analyzerFall[min(max(patch.analyzerSpeed, 0), PrismPatch.analyzerFall.count - 1)]
        let tilt = PrismPatch.analyzerTiltValues[min(max(patch.analyzerTilt, 0), PrismPatch.analyzerTiltValues.count - 1)]
        let blank = [Float](repeating: -120, count: PrismFace.points)
        func falling(_ fresh: [Float], _ old: [Float]?) -> [Float] {
            guard let old, old.count == fresh.count else { return fresh }
            return zip(fresh, old).map { max($0, $1 - fall) }
        }
        let rawPre = spectrumFresh ? spectrum(pre, preR, rate: rate) : blank
        let rawPost = spectrumFresh ? spectrum(post, postR, rate: rate) : blank
        func tilted(_ raw: [Float]) -> [Float] {
            raw.enumerated().map { i, v in v <= -120 ? -120 : max(-120, v + tilt * Float(log2(PrismFace.grid[i] / 1000))) }
        }
        let preDB = spectrumFresh && (patch.analyzer == 1 || patch.analyzer == 3) ? falling(tilted(rawPre), shown?.pre) : blank
        let postDB = spectrumFresh && patch.analyzer >= 2 ? falling(tilted(rawPost), shown?.post) : blank
        // The meter: the last 20 ms of the output, its peak held for a second and a half.
        var peak: Float = 0
        for x in post.suffix(min(n, Int(rate / 50))) { peak = max(peak, abs(x)) }
        for x in postR.suffix(min(n, Int(rate / 50))) { peak = max(peak, abs(x)) }
        let peakDB = spectrumFresh && peak > 1e-6 ? 20 * log10(Double(peak)) : -120
        var held = shown?.held ?? -120
        if !spectrumFresh || peakDB >= held || now - heldAt > 1.5 { held = peakDB; heldAt = now }
        let movement = processor.mailbox.readFaceMovement()
        if movement.revision != lastMovementRevision {
            lastMovementRevision = movement.revision
            lastMovementAt = now
        }
        // The processor publishes while playing, while ringing down, or with live input.
        // If the audio thread has stopped, do not keep showing its last active gain reduction.
        let fresh = now - lastMovementAt < 0.25
        let moves = movement.moves.enumerated().map { s, g in
            fresh && patch.bands[s].used && patch.bands[s].enabled && patch.bands[s].dynamic ? Double(g) : 0
        }
        let levels = fresh ? movement.levels.map(Double.init) : [Double](repeating: -120, count: PrismPatch.bandCount)
        let spectral = fresh && patch.usesSpectral
            ? Self.spectralOnGrid(movement.spectral, sampleRate: rate, frequencies: PrismFace.grid) : []
        let r = PrismFaceReading(pre: preDB, post: postDB, moves: moves, peak: peakDB, held: held,
                                 detectorLevels: levels, spectralMove: spectral, rawPre: rawPre, rawPost: rawPost, fresh: spectrumFresh, revision: revision)
        shown = r
        return r
    }

    /// A window of samples → dBFS on the face's grid (a full-scale sine reads 0 dB), tilted by
    /// `tilt` dB per octave about 1 kHz.
    private func spectrum(_ l: [Float], _ r: [Float], rate: Double) -> [Float] {
        guard let fft else { return [] }
        let left = Self.calibratedSpectrum(l, hann: hann, fft: fft, rate: rate, tilt: 0, frequencies: PrismFace.grid)
        if l == r { return left } // dual mono stays calibrated at the existing peak reference.
        let right = Self.calibratedSpectrum(r, hann: hann, fft: fft, rate: rate, tilt: 0, frequencies: PrismFace.grid)
        return Self.channelPowerAverage(left, right)
    }

    /// Window coherent gain: a bin-centred sine of peak amplitude one measures 0 dBFS
    /// before tilt. DC and Nyquist are single-sided (not a mirrored pair).
    nonisolated static func calibratedSpectrum(_ x: [Float], hann: [Float], fft: KitFFT, rate: Double,
                                   tilt: Float, frequencies: [Double]) -> [Float] {
        guard rate > 0, hann.count == fft.n, x.count == fft.n else { return [] }
        var win = x
        for i in win.indices { win[i] *= hann[i] }
        let sum = hann.reduce(0, +)
        guard sum > 0 else { return [] }
        let mags = fft.magnitudes(win), scale = 2 / sum
        let bins = mags.enumerated().map { i, m in
            20 * log10(max(m * scale * (i == 0 || i == fft.n / 2 ? 0.5 : 1), 1e-6))
        }
        let db = Self.onGrid(bins, binHz: rate / Double(fft.n), signed: false, frequencies: frequencies)
        // Tilt is a visual weighting, not a noise source: the numerical silence floor
        // must stay at −120 even with a bright tilt and the 120 dB view.
        return db.enumerated().map { i, v in
            v <= -120 ? -120 : max(-120, Float(v) + tilt * Float(log2(frequencies[i] / 1000)))
        }
    }

    /// Mean channel power, matching the convention of the multichannel EQ Match file reader.
    /// Opposite polarities are measured identically; a one-sided tone reads −3.01 dB.
    nonisolated static func channelPowerAverage(_ l: [Float], _ r: [Float]) -> [Float] {
        zip(l, r).map { a,b in Float(10 * log10(max((pow(10, Double(a) / 10) + pow(10, Double(b) / 10)) / 2, 1e-12))) }
    }

    /// Per-bin values (dB) onto a log grid: the loudest bin (or, `signed`, the largest move)
    /// within half a grid step each side; between bins where the grid is finer than the FFT.
    nonisolated static func onGrid(_ bins: [Float], binHz: Double, signed: Bool, frequencies: [Double]) -> [Double] {
        guard bins.count > 1, binHz > 0, let first = frequencies.first, let last = frequencies.last else { return [] }
        let top = bins.count - 1
        let half = 0.5 * log2(last / first) / Double(max(frequencies.count - 1, 1))
        return frequencies.map { f in
            guard f <= Double(top) * binHz else { return signed ? 0 : -120 }
            let a = f * exp2(-half) / binHz, b = f * exp2(half) / binHz
            let lo = Int(ceil(a)), hi = min(Int(floor(b)), top)
            var v: Float
            if lo <= hi {
                v = bins[lo]
                for k in lo...hi where signed ? abs(bins[k]) > abs(v) : bins[k] > v { v = bins[k] }
            } else {
                let x = min(f / binHz, Double(top)), k = min(Int(x), top - 1), t = Float(x - Double(k))
                v = bins[k] + (bins[k + 1] - bins[k]) * t
            }
            return (Double(v) * 10).rounded() / 10
        }
    }

    /// Spectral readback is the signed movement that the actual STFT applied per FFT bin.
    /// Use its bin count (not the independent analyzer resolution), and preserve the
    /// strongest narrow peak/cut in each log-frequency cell.
    static func spectralOnGrid(_ bins: [Float], sampleRate: Double, frequencies: [Double]) -> [Double] {
        guard bins.count > 1, sampleRate > 0 else { return [] }
        let binHz = sampleRate / (2 * Double(bins.count - 1))
        return onGrid(bins, binHz: binHz, signed: true, frequencies: frequencies)
    }

    // MARK: The options menu's lists

    /// Side Chain: None, the device inputs, the song's tracks and auxes; the slot's pick ticked.
    static func sideChainMenu(slot: UUID, session: Session) -> UIMenu {
        let pickedInput = session.sidechainInput(instance: slot), pickedSource = session.sidechainSource(instance: slot)
        var items: [UIMenuElement] = [UIAction(title: "None", state: pickedInput == nil && pickedSource == nil ? .on : .off) { [weak session] _ in
            session?.setSidechainSource(instance: slot, nil)
        }]
        items += InputChannels.allCases.map { input in
            UIAction(title: input.title, state: pickedInput == input ? .on : .off) { [weak session] _ in session?.setSidechainInput(instance: slot, input) }
        }
        items += session.sidechainChoices(instance: slot).map { t in
            UIAction(title: t.name, state: pickedSource == t.id ? .on : .off) { [weak session] _ in session?.setSidechainSource(instance: slot, t.id) }
        }
        return UIMenu(title: "Side Chain", image: UIImage(systemName: "arrow.triangle.branch"), children: items)
    }

}
