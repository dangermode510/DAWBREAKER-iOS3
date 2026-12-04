// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Accelerate

// MARK: - Audio → MIDI (Extract Notes, Extract Drums)
//
// Signal processing, no trained model. Background queue only; `progress` is called from
// that queue with 0 … 1.
//
//   Notes  Polyphonic, iterative estimate-and-cancel (after Klapuri): each 186 ms frame
//          (FFT 4096 at ~22 kHz, hop 11.6 ms) is log-compressed; every candidate C2…C7 sums
//          its first eight harmonic peaks (weights 0.84^h), the best one is taken, its
//          harmonics are cancelled by their spectrally-smoothed amplitude, and again up to six
//          notes. A candidate whose fundamental is missing is skipped (no octave-below ghosts).
//          Frames are joined into notes (gaps ≤ 2 frames, ≥ 110 ms, ≥ 30 % of the loudest).
//          Known limit: a note an octave or a fifth above a louder note can hide in its harmonics.
//   Drums  Spectral-flux onsets (FFT 1024, hop 5.8 ms, adaptive median threshold); each hit's
//          first 17 ms is split into low (< 150 Hz), mid (150 Hz – 3 kHz) and high (> 5 kHz)
//          energy: low → kick (+ hat if highs ride on it), mid → snare, else hi-hat, open when
//          the highs still ring 150 ms later. GM notes 36 / 38 / 42 / 46.
//
// Tuned on synthetic chords, melodies and drum patterns (numpy prototype, same numbers).

enum AudioToMIDI {

    struct Note: Equatable {
        var pitch: Int
        var start: Double       // seconds from the start of the analysed audio
        var end: Double
        var velocity: Int
    }

    static let kick = 36, snare = 38, closedHat = 42, openHat = 46

    // MARK: Notes

    static func extractNotes(_ x: [Float], sampleRate: Double, maxPolyphony: Int = 6,
                             progress: (Double) -> Void = { _ in }) -> [Note] {
        let n = 4096, hop = 256, half = n / 2
        let lowest = 36, highest = 96, harmonics = 8
        guard x.count > hop * 8, sampleRate > 0 else { return [] }

        // Bin range (± half a semitone) of each harmonic of each candidate.
        var ranges: [[(Int, Int)]] = []
        for m in lowest...highest {
            let f0 = 440 * pow(2, Double(m - 69) / 12)
            var r: [(Int, Int)] = []
            for h in 1...harmonics {
                let f = f0 * Double(h)
                guard f < sampleRate / 2 * 0.95 else { break }
                let a = Int(floor(f * pow(2, -0.5 / 12) * Double(n) / sampleRate))
                let b = Int(ceil(f * pow(2, 0.5 / 12) * Double(n) / sampleRate))
                r.append((max(1, a), min(half - 1, b)))
            }
            ranges.append(r)
        }
        var weights = [Double](repeating: 1, count: harmonics)
        for h in 1..<harmonics { weights[h] = weights[h - 1] * 0.84 }

        // Half a window of silence each side, so frame i is centred on i × hop.
        var padded = [Float](repeating: 0, count: half)
        padded.append(contentsOf: x)
        padded.append(contentsOf: [Float](repeating: 0, count: half))

        let fft = RealFFT(size: n)
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var work = [Double](repeating: 0, count: half)
        let frameCount = (padded.count - n) / hop + 1
        var active: [[(Int, Double)]] = []
        active.reserveCapacity(frameCount)

        func peak(_ r: (Int, Int)) -> Double {
            var p = 0.0
            for k in r.0...r.1 where work[k] > p { p = work[k] }
            return p
        }

        for f in 0..<frameCount {
            if f % 64 == 0 { progress(0.9 * Double(f) / Double(frameCount)) }
            padded.withUnsafeBufferPointer { xp in
                vDSP_vmul(xp.baseAddress! + f * hop, 1, window, 1, &frame, 1, vDSP_Length(n))
            }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    frame.withUnsafeBufferPointer { fp in fft.forward(fp.baseAddress!, realp: rp.baseAddress!, imagp: ip.baseAddress!) }
                }
            }
            // Same scale as the prototype: amplitude ≈ |X| · 2 / N (vDSP's forward is 2× the DFT).
            var loudest = 0.0
            for k in 0..<half {
                let amp = Double(sqrtf(re[k] * re[k] + im[k] * im[k])) * 2 / Double(n)
                if amp > loudest { loudest = amp }
                work[k] = log1p(100 * amp)
            }
            var notes: [(Int, Double)] = []
            guard loudest >= 0.002 else { active.append(notes); continue }
            var first = 0.0
            var ps = [Double](repeating: 0, count: harmonics)
            for _ in 0..<maxPolyphony {
                var best = -1, bestScore = 0.0
                for (i, r) in ranges.enumerated() where !notes.contains(where: { $0.0 == i }) {
                    guard !r.isEmpty else { continue }
                    var top = 0.0
                    for h in 0..<r.count { ps[h] = peak(r[h]); if h < 4 && ps[h] > top { top = ps[h] } }
                    guard ps[0] >= 0.4 * top else { continue }      // fundamental must be there
                    var s = 0.0
                    for h in 0..<r.count { s += weights[h] * ps[h] }
                    if s > bestScore { bestScore = s; best = i }
                }
                guard best >= 0 else { break }
                if first == 0 { first = bestScore }
                guard bestScore >= 0.35 * first, bestScore >= 0.6 else { break }
                notes.append((best, bestScore))
                // Cancel its harmonics by their smoothed amplitude (min of the neighbours).
                let r = ranges[best]
                for h in 0..<r.count { ps[h] = peak(r[h]) }
                for h in 0..<r.count {
                    let lo = max(0, h - 1), hi = min(r.count - 1, h + 1)
                    var sm = ps[lo]
                    for j in lo...hi where ps[j] < sm { sm = ps[j] }
                    for k in r[h].0...r[h].1 { work[k] = max(0, work[k] - sm) }
                }
            }
            active.append(notes)
        }

        // Frames → notes.
        let secondsPerFrame = Double(hop) / sampleRate
        let minFrames = Int(0.11 / secondsPerFrame), gap = 2
        var open: [Int: (start: Int, last: Int, peak: Double)] = [:]
        var found: [(Int, Int, Int, Double)] = []
        for f in 0...(active.count + gap) {
            let now = f < active.count ? active[f] : []
            for (i, o) in open {
                if let hit = now.first(where: { $0.0 == i }) {
                    open[i] = (o.start, f, max(o.peak, hit.1))
                } else if f - o.last > gap {
                    if o.last - o.start + 1 >= minFrames { found.append((i, o.start, o.last + 1, o.peak)) }
                    open[i] = nil
                }
            }
            for (i, s) in now where open[i] == nil { open[i] = (f, f, s) }
        }
        let loudestNote = found.map { $0.3 }.max() ?? 0
        progress(1)
        return found.filter { $0.3 >= 0.3 * loudestNote }
            .map { Note(pitch: lowest + $0.0, start: Double($0.1) * secondsPerFrame, end: Double($0.2) * secondsPerFrame,
                        velocity: max(30, min(127, Int(40 + 87 * $0.3 / max(loudestNote, 1e-9))))) }
            .sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
    }

    // MARK: Drums

    static func extractDrums(_ x: [Float], sampleRate: Double, progress: (Double) -> Void = { _ in }) -> [Note] {
        let n = 1024, hop = 128, half = n / 2
        guard x.count > n, sampleRate > 0 else { return [] }
        var padded = [Float](repeating: 0, count: half)
        padded.append(contentsOf: x)
        padded.append(contentsOf: [Float](repeating: 0, count: n))
        let fft = RealFFT(size: n)
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        let frameCount = (padded.count - n) / hop + 1
        // Per frame: flux, and power in the three bands (the classifier only needs those).
        var flux = [Double](repeating: 0, count: frameCount)
        var low = [Double](repeating: 0, count: frameCount), mid = low, high = low, all = low
        var prev = [Double](repeating: 0, count: half)
        let binHz = sampleRate / Double(n)
        for f in 0..<frameCount {
            if f % 256 == 0 { progress(0.8 * Double(f) / Double(frameCount)) }
            padded.withUnsafeBufferPointer { xp in
                vDSP_vmul(xp.baseAddress! + f * hop, 1, window, 1, &frame, 1, vDSP_Length(n))
            }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    frame.withUnsafeBufferPointer { fp in fft.forward(fp.baseAddress!, realp: rp.baseAddress!, imagp: ip.baseAddress!) }
                }
            }
            var fl = 0.0, l = 0.0, m = 0.0, h = 0.0, a = 0.0
            for k in 0..<half {
                let mag = Double(sqrtf(re[k] * re[k] + im[k] * im[k])) / 2      // = |DFT|
                let lm = log1p(1000 * mag)
                let rise = lm - prev[k]
                if rise > 0 { fl += rise }
                prev[k] = lm
                let p = mag * mag, hz = Double(k) * binHz
                a += p
                if hz < 150 { l += p } else if hz < 3000 { m += p } else if hz >= 5000 { h += p }
            }
            flux[f] = fl; low[f] = l; mid[f] = m; high[f] = h; all[f] = a
        }

        let frameRate = sampleRate / Double(hop)
        let reach = Int(frameRate * 0.15)
        let globalPeak = flux.max() ?? 0
        guard globalPeak > 0 else { return [] }
        var onsets: [Int] = []
        onsets.reserveCapacity(Int(Double(x.count) / sampleRate * 8))
        var lastOnset = -Int.max / 2
        let timeOffset = 0.35 * Double(n) / sampleRate
        let sustainLag = Int(frameRate * 0.15)
        for i in 0..<(frameCount - 1) {
            let a = max(0, i - reach), b = min(frameCount, i + reach)
            var neighbourhood = Array(flux[a..<b])
            neighbourhood.sort()
            let median = neighbourhood[neighbourhood.count / 2]
            let threshold = 1.3 * median + 0.08 * globalPeak
            guard flux[i] > threshold, i == 0 || flux[i] >= flux[i - 1], flux[i] >= flux[i + 1],
                  Double(i - lastOnset) > frameRate * 0.04 else { continue }
            lastOnset = i
            onsets.append(i)
        }

        // Classify after finding all peaks. A kick's low-frequency tail can create a small
        // spectral-flux maximum 40–50 ms before a snare; classifying it immediately reports a
        // false kick. When that weak low-only candidate sits directly before a much stronger
        // mid-band onset, the pair is one snare attack and we keep the stronger event.
        func shares(at i: Int) -> (low: Double, mid: Double, high: Double, highEnergy: Double) {
            // The first ~17 ms of the hit (frames i+1 … i+3), band power summed.
            var l = 0.0, m = 0.0, h = 0.0, total = 1e-12
            for k in 1...3 where i + k < frameCount { l += low[i + k]; m += mid[i + k]; h += high[i + k]; total += all[i + k] }
            return (l / total, m / total, h / total, h)
        }

        var hits: [Note] = []
        var lastKick = -Double.greatestFiniteMagnitude
        let evidence = onsets.map { i -> DrumOnsetEvidence in
            let share = shares(at: i)
            return DrumOnsetEvidence(frame: i, strength: flux[i], lowShare: share.low,
                                     midShare: share.mid, highShare: share.high, highEnergy: share.highEnergy)
        }
        let accepted = DrumOnsetClassifier.suppressWeakKickPrecursors(evidence, framesPerSecond: frameRate)
        for onset in accepted {
            let i = onset.frame
            let lowShare = onset.lowShare, midShare = onset.midShare, highShare = onset.highShare
            let ring = high[min(frameCount - 1, i + sustainLag)] / (onset.highEnergy / 3 + 1e-12)   // highs left 150 ms later
            let t = Double(i) / frameRate + timeOffset
            let velocity = max(30, min(127, Int(40 + 87 * flux[i] / globalPeak)))
            func add(_ pitch: Int) { hits.append(Note(pitch: pitch, start: t, end: t + 0.1, velocity: velocity)) }
            if lowShare > 0.45 {
                if midShare < 0.05 && t - lastKick < 0.3 { continue }     // a kick's own pitch drop
                add(kick); lastKick = t
                if highShare > 0.08 { add(ring > 0.15 ? openHat : closedHat) }
            } else if midShare >= 0.2 {
                add(snare)
            } else {
                add(ring > 0.15 ? openHat : closedHat)
            }
        }
        progress(1)
        return hits
    }
}
