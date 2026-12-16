// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Transient detection (slice markers)
//
// Finds the sharp jumps in level that start drum hits, plucks and syllables, the way warp-marker
// and slicer analysis does:
//
//   1. Spectra of the mono mix in short windows (23 ms, hop 5.8 ms), log-compressed.
//   2. The detection function: spectral flux, how much each bin rose against the window
//      before (positive part only: the derivative of the level, bin by bin, so a hi-hat counts
//      as much as a kick and a steady chord's beating counts for nothing).
//   3. Peak picking against an adaptive threshold (running median + a margin the
//      Sensitivity sets), never two markers closer than 45 ms.
//   4. Each marker is moved back to the sample where the attack actually starts (the first
//      quiet block before the hit's loudest sample), so a slice begins on its attack.
//
// Pure Swift (Foundation only), never on the audio thread; tools/flex/check.sh runs it on Linux.

enum TransientDetector {
    /// Sensitivity 0 … 1: 0 keeps only the hardest hits, 1 marks every small attack.
    static let defaultSensitivity = 0.5
    static let minimumGapSeconds = 0.045

    /// Sample positions (frames) of the attacks in `left` / `right`, sorted, the first one
    /// may be 0. `right` nil = mono.
    static func detect(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames: Int, sampleRate: Double,
                       sensitivity: Double = defaultSensitivity, cancelled: () -> Bool = { false }) -> [Int] {
        guard frames > 64, sampleRate > 0 else { return [] }
        let size = sampleRate > 50000 ? 2048 : 1024
        let hop = size / 4
        let count = frames / hop
        guard count > 4 else { return [] }

        var mono = [Float](repeating: 0, count: frames)
        // Retain stereo energy even for opposed or unrelated channels.
        if let right { for i in 0..<frames { mono[i] = max(abs(left[i]), abs(right[i])) } }
        else { for i in 0..<frames { mono[i] = left[i] } }
        var peak: Float = 0
        for x in mono { peak = max(peak, abs(x)) }
        guard peak > 1e-5 else { return [] }

        // Spectral flux: how much each bin's log magnitude rose since the last frame, summed.
        // A steady chord's beating moves no bin, so it never reads as a hit.
        let fft = StretchFFT(size: size)
        let bins = size / 2
        let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        var re = [Float](repeating: 0, count: size), im = re
        var prevMag = [Float](repeating: 0, count: bins), mag = prevMag
        let norm = 1 / (peak * Float(size) / 4)
        let gamma: Float = 1000
        let gate = Double(peak * peak) * 1e-5            // frames quieter than -50 dB of the loudest sample: no hits
        var onset = [Double](repeating: 0, count: count)
        let back = 1
        for j in 0..<count {
            let a = j * hop
            var energy = 0.0
            for i in 0..<size {
                let x = a + i < frames ? left[a + i] : 0
                let y = a + i < frames ? (right?[a + i] ?? 0) : 0
                re[i] = x * window[i]; im[i] = y * window[i]
                energy += Double(x * x + y * y)
            }
            fft.forward(&re, &im)
            var flux = 0.0
            for k in 1..<bins {
                // Unpack the two real FFTs; sum power, not phase, before measuring flux.
                let mirror = size - k
                let lr = 0.5 * (re[k] + re[mirror]), li = 0.5 * (im[k] - im[mirror])
                let rr = 0.5 * (im[k] + im[mirror]), ri = 0.5 * (re[mirror] - re[k])
                let magnitude = (lr * lr + li * li + rr * rr + ri * ri).squareRoot()
                let m = logf(1 + gamma * magnitude * norm)
                mag[k] = m
                let rise = m - prevMag[k]
                if rise > 0 { flux += Double(rise) }
            }
            swap(&mag, &prevMag)
            onset[j] = j > 0 && energy / Double(size) > gate ? flux / Double(bins) : 0
            if j % 512 == 0 && cancelled() { return [] }
        }
        // Scale-free: against the mean flux of the frames that have any.
        let active = onset.filter { $0 > 0 }
        guard !active.isEmpty, (active.max() ?? 0) > 0.001 else { return [] }
        let meanFlux = active.reduce(0, +) / Double(active.count)
        for j in 0..<count { onset[j] /= meanFlux }
        if cancelled() { return [] }

        // Adaptive threshold: running median over ±0.1 s plus a margin (in mean fluxes).
        let s = min(max(sensitivity, 0), 1)
        let margin = 3.0 - 2.4 * s
        let half = max(3, Int(0.1 * sampleRate) / hop)
        let minGap = max(1, Int(minimumGapSeconds * sampleRate) / hop)
        var picks: [Int] = []
        var scratch: [Double] = []
        scratch.reserveCapacity(2 * half + 1)
        for j in back..<count where onset[j] > margin {
            // Local maximum over ±2 windows.
            var isPeak = true
            for k in max(0, j - 2)...min(count - 1, j + 2) where k != j {
                if onset[k] > onset[j] || (onset[k] == onset[j] && k < j) { isPeak = false; break }
            }
            guard isPeak else { continue }
            scratch.removeAll(keepingCapacity: true)
            for k in max(0, j - half)...min(count - 1, j + half) { scratch.append(onset[k]) }
            scratch.sort()
            let median = scratch[scratch.count / 2]
            guard onset[j] > median + margin else { continue }
            if let last = picks.last, j - last < minGap {
                if onset[j] > onset[last] { picks[picks.count - 1] = j }      // the stronger of two close hits
                continue
            }
            picks.append(j)
        }
        if cancelled() { return [] }

        // Exact start: the loudest sample under the rise, then back to the last quiet block.
        var out: [Int] = []
        out.reserveCapacity(picks.count)
        let block = 16
        for j in picks {
            let lo = max(0, (j - back) * hop)
            let hi = min(frames, j * hop + size)
            guard hi > lo else { continue }
            var loud: Float = 0, at = lo
            for i in lo..<hi {
                let x = abs(mono[i])
                if x > loud { loud = x; at = i }
            }
            var b = at
            while b - block >= lo {
                var m: Float = 0
                for i in (b - block)..<b { m = max(m, abs(mono[i])) }
                if m < loud * 0.12 { break }
                b -= block
            }
            var start = b
            let preroll = Int(0.0005 * sampleRate)
            start = max(0, start - preroll)
            if let last = out.last, start - last < Int(minimumGapSeconds * sampleRate) / 2 { continue }
            out.append(start)
        }
        return out
    }

    /// Convenience for arrays (tests, analysis).
    static func detect(_ left: [Float], _ right: [Float]? = nil, sampleRate: Double, sensitivity: Double = defaultSensitivity) -> [Int] {
        left.withUnsafeBufferPointer { l in
            if let right {
                return right.withUnsafeBufferPointer { r in
                    detect(left: l.baseAddress!, right: r.baseAddress!, frames: min(l.count, r.count), sampleRate: sampleRate, sensitivity: sensitivity)
                }
            }
            return detect(left: l.baseAddress!, right: nil, frames: l.count, sampleRate: sampleRate, sensitivity: sensitivity)
        }
    }

    /// Sensitivity presets the region menu offers.
    enum Preset: String, CaseIterable {
        case low = "Low", medium = "Medium", high = "High"
        var sensitivity: Double {
            switch self { case .low: return 0.2; case .medium: return 0.5; case .high: return 0.85 }
        }
    }
}
