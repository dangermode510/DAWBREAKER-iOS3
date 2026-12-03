// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// IMAGER's WIDTH SPECTRUM: how wide the sound is at each frequency. Main thread only (the audio
/// thread's one job is the StereoFieldRing it already writes while the face watches).
///
/// Fed the output's newest L / R pairs, it keeps the last `size` as mid ((L + R) / 2) and side
/// ((L − R) / 2), windows them and runs one complex FFT with the mid as the real part and the side
/// as the imaginary; the two spectra come apart again from the bin and its mirror. Mid and side
/// energy are summed into `bandCount` log-spaced bands from 20 Hz to 20 kHz and smoothed over time.
///
/// `width[b]` is the side's share of the band's energy: 0 = mono, 0.5 = as much side as mid (two
/// unrelated channels, or one channel alone), 1 = side only (left and right in opposite phase).
/// `level[b]` is the band's level in dB (a full-scale sine near 0).
final class FinisherWidthSpectrum {
    static let size = 4096, bandCount = 96
    static let lowHz = 20.0, highHz = 20_000.0

    private let fft = KitFFT(size: FinisherWidthSpectrum.size)
    private var mid = [Float](repeating: 0, count: FinisherWidthSpectrum.size)
    private var side = [Float](repeating: 0, count: FinisherWidthSpectrum.size)
    /// The oldest sample (the next one written).
    private var head = 0
    private var re = [Float](repeating: 0, count: FinisherWidthSpectrum.size)
    private var im = [Float](repeating: 0, count: FinisherWidthSpectrum.size)
    private let window: [Float] = (0..<FinisherWidthSpectrum.size).map {
        Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(FinisherWidthSpectrum.size)))
    }
    /// Each band's bins (first, last), for the current sample rate.
    private var bins: [(Int, Int)] = []
    private var rate = 0.0
    private var midEnergy = [Float](repeating: 0, count: FinisherWidthSpectrum.bandCount)
    private var sideEnergy = [Float](repeating: 0, count: FinisherWidthSpectrum.bandCount)
    private(set) var width = [Float](repeating: 0, count: FinisherWidthSpectrum.bandCount)
    private(set) var level = [Float](repeating: -120, count: FinisherWidthSpectrum.bandCount)

    /// The lower edge of band `b` in Hz (`bandCount` gives the top).
    static func edgeHz(_ b: Int) -> Double {
        lowHz * pow(highHz / lowHz, Double(b) / Double(bandCount))
    }

    /// The centre of band `b` in Hz.
    static func centreHz(_ b: Int) -> Double {
        lowHz * pow(highHz / lowHz, (Double(b) + 0.5) / Double(bandCount))
    }

    /// `pairs` interleaved L, R.
    func feed(_ pairs: UnsafePointer<Float>, count: Int) {
        let n = FinisherWidthSpectrum.size
        // Only the newest `size` pairs can matter.
        let skip = max(0, count - n)
        for i in skip..<count {
            let l = pairs[2 * i], r = pairs[2 * i + 1]
            mid[head] = (l + r) * 0.5
            side[head] = (l - r) * 0.5
            head = head + 1 == n ? 0 : head + 1
        }
    }

    /// Clears the history and the readings (a new song position, or the view reopened).
    func clear() {
        for i in mid.indices { mid[i] = 0; side[i] = 0 }
        for b in 0..<FinisherWidthSpectrum.bandCount { midEnergy[b] = 0; sideEnergy[b] = 0; width[b] = 0; level[b] = -120 }
    }

    /// One look: the newest `size` samples into `width` and `level`, smoothed for `seconds` since
    /// the last (rises in about 60 ms, falls in about 300 ms).
    func analyse(sampleRate: Double, seconds: Double) {
        let n = FinisherWidthSpectrum.size, bands = FinisherWidthSpectrum.bandCount
        if sampleRate != rate { rate = sampleRate; bins = FinisherWidthSpectrum.bins(sampleRate: sampleRate) }
        for i in 0..<n {
            let j = (head + i) & (n - 1)
            re[i] = mid[j] * window[i]; im[i] = side[j] * window[i]
        }
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { m in fft.transform(r.baseAddress!, m.baseAddress!, inverse: false) }
        }
        let rise = Float(1 - exp(-seconds / 0.06)), fall = Float(1 - exp(-seconds / 0.3))
        // A full-scale sine in the mid gives |M| = n / 4 at its bin (the window's gain is 1/2).
        let norm = 1 / Float(n * n / 16)
        for b in 0..<bands {
            let (first, last) = bins[b]
            var em: Float = 0, es: Float = 0
            for k in first...last {
                // M = (Z[k] + conj Z[n − k]) / 2, S = (Z[k] − conj Z[n − k]) / 2j.
                let ar = re[k], ai = im[k], br = re[(n - k) & (n - 1)], bi = -im[(n - k) & (n - 1)]
                let mr = ar + br, mi = ai + bi, sr = ar - br, si = ai - bi
                em += (mr * mr + mi * mi) * 0.25
                es += (sr * sr + si * si) * 0.25
            }
            em *= norm; es *= norm
            midEnergy[b] += (em > midEnergy[b] ? rise : fall) * (em - midEnergy[b])
            sideEnergy[b] += (es > sideEnergy[b] ? rise : fall) * (es - sideEnergy[b])
            let total = midEnergy[b] + sideEnergy[b]
            width[b] = total > 1e-12 ? min(1, max(0, sideEnergy[b] / total)) : 0
            level[b] = total > 1e-12 ? 10 * log10(total) : -120
        }
    }

    /// Each band's FFT bins at `sampleRate`: every bin whose centre lies in the band, or the one
    /// nearest the band's centre where the band is narrower than a bin.
    static func bins(sampleRate: Double) -> [(Int, Int)] {
        let binHz = sampleRate / Double(size), top = size / 2 - 1
        return (0..<bandCount).map { b in
            let lo = edgeHz(b), hi = edgeHz(b + 1)
            let first = min(top, max(1, Int((lo / binHz).rounded(.up))))
            let last = min(top, max(1, Int((hi / binHz).rounded(.up)) - 1))
            if last >= first { return (first, last) }
            let near = min(top, max(1, Int((centreHz(b) / binHz).rounded())))
            return (near, near)
        }
    }
}
