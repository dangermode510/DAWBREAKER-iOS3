// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate

// MARK: - Stem separation (vocals, drums, bass, guitar, other instruments)
//
// Signal processing, no trained model, so it separates by what the sound IS rather than by
// having learned instruments:
//   drums   harmonic / percussive split (median filters: 9 frames across time keep sustained
//           partials, 9 bins across frequency keep broadband hits), soft Wiener masks;
//   bass    the harmonic part below 150 Hz (fading out by 250 Hz);
//   vocals  the harmonic part above that, panned to the centre (L ≈ R), 150 Hz – 8 kHz;
//   guitar  the harmonic part panned off centre in the guitar range (80 Hz – 5 kHz, where
//           guitars are usually double-tracked or panned); a guitar mixed dead centre lands
//           with the vocals, as it would in any filter-based splitter;
//   other   everything left (keys, pads, strings, the top end).
// The five masks add up to one in every bin, so the stems summed give back the original.
// The caller picks the outputs: each is one stem or a sum of stems (Instrumental = all but
// vocals), written to its own WAV.
// STFT 4096 / hop 2048 with √Hann windows (perfect reconstruction), streamed: a ring of nine
// frames and one hop per stem are in memory at a time, and each stem is written to its WAV as
// it is finished. Background queue only.

enum StemSeparator {
    /// The five stems, in mask order.
    enum Stem: Int, CaseIterable {
        case drums, bass, vocals, guitar, other
        /// Only the AI model (Engine/StemSeparatorAI.swift) separates piano; this splitter
        /// leaves it in OTHER (its mask here is always zero).
        case piano
        var name: String { ["DRUMS", "BASS", "VOCALS", "GUITAR", "OTHER", "PIANO"][rawValue] }
    }
    /// The stems this signal-processing splitter makes.
    static let names = Stem.allCases.filter { $0 != .piano }.map(\.name)
    static let fftSize = 4096
    static let hop = 2048
    static let reach = 4            // ± frames (time median) and ± bins (frequency median)

    /// Separates `count` frames of `left` / `right` into one WAV per output at `urls`; each
    /// output is the sum of the stems in it (`[[.vocals], [.drums, .bass, .guitar, .other]]` gives
    /// an acapella and an instrumental). Returns false if a file can't be written or `keepGoing`
    /// (asked every 32 frames) says stop.
    static func separate(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int, sampleRate: Double,
                         outputs: [[Stem]] = Stem.allCases.filter { $0 != .piano }.map { [$0] },
                         to urls: [URL], progress: (Double) -> Void = { _ in }, keepGoing: () -> Bool = { true }) -> Bool {
        let n = fftSize, half = n / 2, R = reach, span = 2 * R + 1
        guard count > 0, !outputs.isEmpty, urls.count == outputs.count else { return false }
        let writers = urls.compactMap { RecordingWriter(url: $0, sampleRate: sampleRate, startFrame: 0) }
        guard writers.count == outputs.count else { return false }
        defer { writers.forEach { $0.finish() } }

        let fft = RealFFT(size: n)
        let outputCount = outputs.count
        var window = [Float](repeating: 0, count: n)          // √Hann: analysis × synthesis = Hann, sums to 1 at hop n/2
        for i in 0..<n { window[i] = sqrtf(0.5 - 0.5 * cosf(2 * .pi * Float(i) / Float(n))) }

        // Masks that depend on frequency only.
        let binHz = sampleRate / Double(n)
        var lowMask = [Float](repeating: 0, count: half), voiceBand = [Float](repeating: 0, count: half)
        var guitarBand = [Float](repeating: 0, count: half)
        for k in 0..<half {
            let f = Double(k) * binHz
            lowMask[k] = f < 150 ? 1 : (f < 250 ? Float((250 - f) / 100) : 0)
            voiceBand[k] = f < 150 ? 0 : (f < 250 ? Float((f - 150) / 100) : (f < 8000 ? 1 : (f < 10000 ? Float((10000 - f) / 2000) : 0)))
            guitarBand[k] = f < 80 ? 0 : (f < 160 ? Float((f - 80) / 80) : (f < 5000 ? 1 : (f < 7000 ? Float((7000 - f) / 2000) : 0)))
        }

        // Frame t covers source samples [t·hop − (n − hop), t·hop + hop): the front is padded so
        // every output sample gets both of its overlapping frames.
        let pad = n - hop
        let frameCount = (count + pad) / hop + 1
        var ringL = [[Float]](repeating: [Float](repeating: 0, count: n), count: span)   // packed re | im
        var ringR = ringL
        var ringMag = [[Float]](repeating: [Float](repeating: 0, count: half), count: span)
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var out = [[Float]](repeating: [Float](repeating: 0, count: n), count: outputCount * 2)   // OLA: output·2 + channel
        var spec = [Float](repeating: 0, count: n), time = [Float](repeating: 0, count: n)
        var scratch = [Float](repeating: 0, count: span)
        var written = 0

        func median(_ values: inout [Float], _ m: Int) -> Float {
            // Insertion sort of ≤ 9 values.
            if m <= 1 { return m == 1 ? values[0] : 0 }
            for i in 1..<m {
                let v = values[i]; var j = i - 1
                while j >= 0 && values[j] > v { values[j + 1] = values[j]; j -= 1 }
                values[j + 1] = v
            }
            return values[m / 2]
        }

        func analyse(_ t: Int, slot: Int) {
            for (channel, src) in [left, right].enumerated() {
                let start = t * hop - pad
                for i in 0..<n {
                    let s = start + i
                    frame[i] = (s >= 0 && s < count) ? src[s] * window[i] : 0
                }
                re.withUnsafeMutableBufferPointer { rp in
                    im.withUnsafeMutableBufferPointer { ip in
                        frame.withUnsafeBufferPointer { fp in fft.forward(fp.baseAddress!, realp: rp.baseAddress!, imagp: ip.baseAddress!) }
                    }
                }
                for k in 0..<half {
                    if channel == 0 { ringL[slot][k] = re[k]; ringL[slot][half + k] = im[k] }
                    else { ringR[slot][k] = re[k]; ringR[slot][half + k] = im[k] }
                }
            }
            for k in 0..<half {
                // Bin 0 holds DC (re) and Nyquist (im); treat it as DC.
                let lm = k == 0 ? abs(ringL[slot][0]) : hypotf(ringL[slot][k], ringL[slot][half + k])
                let rm = k == 0 ? abs(ringR[slot][0]) : hypotf(ringR[slot][k], ringR[slot][half + k])
                ringMag[slot][k] = 0.5 * (lm + rm)
            }
        }

        /// Masks frame `t` (its spectra in `slot`), resynthesises the outputs and overlap-adds them.
        func synthesise(_ t: Int, slot: Int) {
            var masks = [[Float]](repeating: [Float](repeating: 0, count: half), count: Stem.allCases.count)
            let mag = ringMag[slot]
            for k in 0..<half {
                // Harmonic: median across time; percussive: median across frequency.
                var m = 0
                for d in 0..<span { scratch[m] = ringMag[(slot - R + d + span * 2) % span][k]; m += 1 }
                let harmonic = median(&scratch, m)
                m = 0
                for j in max(0, k - R)...min(half - 1, k + R) { scratch[m] = mag[j]; m += 1 }
                let percussive = median(&scratch, m)
                let h2 = harmonic * harmonic, p2 = percussive * percussive
                let drums = p2 / (h2 + p2 + 1e-12)
                let rest = 1 - drums
                let lm = hypotf(ringL[slot][k], k == 0 ? 0 : ringL[slot][half + k])
                let rm = hypotf(ringR[slot][k], k == 0 ? 0 : ringR[slot][half + k])
                let dl = ringL[slot][k] - ringR[slot][k], dr = k == 0 ? 0 : ringL[slot][half + k] - ringR[slot][half + k]
                let centre = max(0, 1 - hypotf(dl, dr) / (lm + rm + 1e-12))
                let bass = rest * lowMask[k]
                let upper = rest * (1 - lowMask[k])
                let vocals = upper * centre * centre * voiceBand[k]
                let guitar = upper * (1 - centre * centre) * guitarBand[k]
                masks[Stem.drums.rawValue][k] = drums; masks[Stem.bass.rawValue][k] = bass
                masks[Stem.vocals.rawValue][k] = vocals; masks[Stem.guitar.rawValue][k] = guitar
                masks[Stem.other.rawValue][k] = max(0, rest - bass - vocals - guitar)
            }
            var mask = [Float](repeating: 0, count: half)
            for (stem, parts) in outputs.enumerated() {
                for k in 0..<half {
                    var m: Float = 0
                    for part in parts { m += masks[part.rawValue][k] }
                    mask[k] = min(1, m)
                }
                for channel in 0..<2 {
                    let src = channel == 0 ? ringL[slot] : ringR[slot]
                    for k in 0..<half {
                        spec[k] = src[k] * mask[k]
                        spec[half + k] = src[half + k] * mask[k]
                    }
                    spec.withUnsafeMutableBufferPointer { sp in
                        time.withUnsafeMutableBufferPointer { tp in
                            fft.inverse(realp: sp.baseAddress!, imagp: sp.baseAddress! + half, output: tp.baseAddress!)
                        }
                    }
                    // RealFFT's forward + inverse is the identity; √Hann × √Hann at hop n/2 sums to 1.
                    let o = stem * 2 + channel
                    for i in 0..<n { out[o][i] += time[i] * window[i] }
                }
            }
            // The first hop of the accumulators is final: write the part inside the source.
            let firstSample = t * hop - pad
            let lo = max(0, -firstSample), hi = min(hop, count - firstSample)
            if hi > lo {
                for stem in 0..<outputCount {
                    out[stem * 2].withUnsafeBufferPointer { l in
                        out[stem * 2 + 1].withUnsafeBufferPointer { r in
                            writers[stem].append(l.baseAddress! + lo, r.baseAddress! + lo, count: hi - lo)
                        }
                    }
                }
                written = firstSample + hi
            }
            for o in 0..<(outputCount * 2) {
                out[o].withUnsafeMutableBufferPointer { b in
                    b.baseAddress!.update(from: b.baseAddress! + hop, count: n - hop)
                    (b.baseAddress! + (n - hop)).update(repeating: 0, count: hop)
                }
            }
        }

        // Frame t is analysed R frames before it is synthesised (the time median looks ahead).
        for t in 0..<(frameCount + R) {
            if t < frameCount { analyse(t, slot: t % span) }
            else { ringMag[t % span] = [Float](repeating: 0, count: half) }
            let ready = t - R
            if ready >= 0 && ready < frameCount {
                synthesise(ready, slot: ready % span)      // frames before 0 / after the end count as silence
            }
            if t % 32 == 0 {
                progress(Double(t) / Double(frameCount + R))
                guard keepGoing() else { return false }
            }
        }
        progress(1)
        return written > 0
    }
}
