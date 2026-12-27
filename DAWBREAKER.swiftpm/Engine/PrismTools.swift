// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PRISM EQ tools (main thread, never the audio thread)
//
// The maths behind the face's EQ MATCH, SKETCH, GRAB, piano display and collision marks:
// fitting bands to a target curve, learning a target from two spectra, finding spectrum peaks,
// note names and the places two spectra fight. Pure Swift so tools/prism tests it on Linux.

/// One band the fitter proposes.
struct PrismFitBand: Equatable {
    var shape: PrismShape
    var frequency: Double
    var gain: Double
    var q: Double

    var band: PrismBand {
        var b = PrismBand()
        b.used = true; b.shape = shape; b.frequency = frequency; b.gain = gain; b.q = q
        b.sanitize()
        return b
    }
}

/// Fits bells and shelves to a target curve: greedy (largest leftover first), each new band
/// refined on its own, then all of them together.
enum PrismFit {
    /// The points a fit measures: 96, evenly per octave from 20 Hz to 20 kHz.
    static let frequencies: [Double] = (0..<96).map { 20 * pow(1000, Double($0) / 95) }
    /// Fits are designed at 96 kHz, close to the analog curve across the audio band.
    static let sampleRate = 96_000.0
    static let maxGain = 24.0

    static func curve(_ b: PrismFitBand) -> [Double] {
        PrismEQMath.curve(b.band, gainDB: b.gain, frequencies: frequencies, sampleRate: sampleRate)
    }

    /// Mean squared error of `sum` against `target`.
    static func error(_ target: [Double], _ sum: [Double]) -> Double {
        var e = 0.0
        for k in 0..<target.count { let d = target[k] - sum[k]; e += d * d }
        return e / Double(max(target.count, 1))
    }

    /// Up to `maxBands` bands that draw `target` (dB at `frequencies`). Stops early when the
    /// curve is within `tolerance` dB RMS or another band would barely help.
    static func fit(_ target: [Double], maxBands: Int, allowShelves: Bool = true, tolerance: Double = 0.15) -> [PrismFitBand] {
        guard target.count == frequencies.count, maxBands > 0 else { return [] }
        var bands: [PrismFitBand] = []
        var curves: [[Double]] = []
        var sum = [Double](repeating: 0, count: target.count)
        var err = error(target, sum)
        while bands.count < maxBands, err.squareRoot() > tolerance {
            let residual = zip(target, sum).map { $0 - $1 }
            var best: (PrismFitBand, [Double], Double)?
            for var c in candidates(residual, allowShelves: allowShelves) {
                c = refine(c, target: target, others: sum, steps: 14)
                let cc = curve(c)
                let e = error(target, zip(sum, cc).map { $0 + $1 })
                if e < (best?.2 ?? .infinity) { best = (c, cc, e) }
            }
            guard let (b, cc, e) = best, e < err * 0.97 else { break }
            bands.append(b); curves.append(cc)
            for k in 0..<sum.count { sum[k] += cc[k] }
            err = e
            if bands.count % 4 == 0 { err = refineAll(&bands, &curves, &sum, target: target, passes: 1) }
        }
        if bands.count > 1 { err = refineAll(&bands, &curves, &sum, target: target, passes: 2) }
        // Bands that ended up doing nothing are dropped.
        return bands.filter { abs($0.gain) >= 0.1 }
    }

    /// Where the next band could go: a bell on the biggest bump, and shelves at either end.
    private static func candidates(_ r: [Double], allowShelves: Bool) -> [PrismFitBand] {
        let n = r.count
        // Light smoothing so a single spiky point is not chosen over a broad bump.
        var s = r
        for k in 1..<(n - 1) { s[k] = 0.25 * r[k - 1] + 0.5 * r[k] + 0.25 * r[k + 1] }
        var m = 0
        for k in 0..<n where abs(s[k]) > abs(s[m]) { m = k }
        let peak = s[m]
        var lo = m, hi = m
        while lo > 0, s[lo - 1] * peak > 0, abs(s[lo - 1]) > abs(peak) * 0.5 { lo -= 1 }
        while hi < n - 1, s[hi + 1] * peak > 0, abs(s[hi + 1]) > abs(peak) * 0.5 { hi += 1 }
        let octaves = max(log2(frequencies[hi] / frequencies[lo]), 0.12)
        let w = pow(2, octaves)
        let q = min(max(w.squareRoot() / (w - 1), 0.2), 18)
        var out = [PrismFitBand(shape: .bell, frequency: frequencies[m], gain: clampGain(peak), q: q)]
        if allowShelves {
            let low = r[0..<6].reduce(0, +) / 6, high = r[(n - 6)..<n].reduce(0, +) / 6
            if abs(low) > 0.3 {
                var k = 0
                while k < n - 1, abs(r[k + 1]) > abs(low) * 0.5, r[k + 1] * low > 0 { k += 1 }
                out.append(PrismFitBand(shape: .lowShelf, frequency: frequencies[k], gain: clampGain(low), q: 0.707))
            }
            if abs(high) > 0.3 {
                var k = n - 1
                while k > 0, abs(r[k - 1]) > abs(high) * 0.5, r[k - 1] * high > 0 { k -= 1 }
                out.append(PrismFitBand(shape: .highShelf, frequency: frequencies[k], gain: clampGain(high), q: 0.707))
            }
        }
        return out
    }

    private static func clampGain(_ g: Double) -> Double { min(max(g, -maxGain), maxGain) }

    /// Pattern search on one band (log frequency, gain, log Q) against the others' sum.
    private static func refine(_ start: PrismFitBand, target: [Double], others: [Double], steps: Int) -> PrismFitBand {
        var b = start
        func cost(_ x: PrismFitBand) -> Double {
            let c = curve(x)
            var e = 0.0
            for k in 0..<target.count { let d = target[k] - others[k] - c[k]; e += d * d }
            return e
        }
        var best = cost(b)
        var stepF = 0.25, stepG = max(abs(b.gain) * 0.25, 0.5), stepQ = 0.35
        for _ in 0..<steps {
            var improved = false
            for p in 0..<3 {
                for dir in [1.0, -1.0] {
                    var t = b
                    switch p {
                    case 0: t.frequency = min(max(b.frequency * pow(2, dir * stepF), 20), 20_000)
                    case 1: t.gain = clampGain(b.gain + dir * stepG)
                    default:
                        let range: ClosedRange<Double> = b.shape == .bell ? 0.2...18 : 0.3...2
                        t.q = min(max(b.q * pow(2, dir * stepQ), range.lowerBound), range.upperBound)
                    }
                    let c = cost(t)
                    if c < best { best = c; b = t; improved = true; break }
                }
            }
            if !improved { stepF *= 0.5; stepG *= 0.5; stepQ *= 0.5 }
        }
        return b
    }

    /// Refines every band against the rest; returns the new error.
    private static func refineAll(_ bands: inout [PrismFitBand], _ curves: inout [[Double]], _ sum: inout [Double],
                                  target: [Double], passes: Int) -> Double {
        for _ in 0..<passes {
            for i in bands.indices {
                let others = zip(sum, curves[i]).map { $0 - $1 }
                let b = refine(bands[i], target: target, others: others, steps: 8)
                let c = curve(b)
                bands[i] = b; curves[i] = c
                for k in 0..<sum.count { sum[k] = others[k] + c[k] }
            }
        }
        return error(target, sum)
    }

    /// A curve sampled at `from` points read at the fit's points (log interpolation; 0 dB
    /// outside what was given).
    static func resample(_ values: [Double], from: [Double]) -> [Double] {
        guard values.count == from.count, values.count > 1 else { return [Double](repeating: 0, count: frequencies.count) }
        var j = 0
        return frequencies.map { f in
            if f <= from[0] { return values[0] }
            if f >= from[from.count - 1] { return values[values.count - 1] }
            while j < from.count - 2, from[j + 1] < f { j += 1 }
            let t = log(f / from[j]) / log(from[j + 1] / from[j])
            return values[j] + (values[j + 1] - values[j]) * t
        }
    }
}

/// EQ MATCH: listens to a reference (the sidechain or another PRISM) and this EQ's input,
/// averages both, and works out the curve that makes the input sound like the reference.
struct PrismMatchLearner {
    let frequencies: [Double]
    private(set) var reference: [Double]
    private(set) var current: [Double]
    private(set) var frames = 0

    init(frequencies: [Double]) {
        self.frequencies = frequencies
        reference = [Double](repeating: 0, count: frequencies.count)
        current = reference
    }

    /// One analyzer frame of each (dB per point). Silent frames are skipped.
    mutating func add(reference ref: [Float], current cur: [Float]) {
        guard ref.count == frequencies.count, cur.count == frequencies.count,
              (ref.max() ?? -200) > -80, (cur.max() ?? -200) > -80 else { return }
        for k in 0..<frequencies.count {
            reference[k] += pow(10, Double(ref[k]) / 10)
            current[k] += pow(10, Double(cur[k]) / 10)
        }
        frames += 1
    }

    mutating func reset() {
        reference = [Double](repeating: 0, count: frequencies.count)
        current = reference
        frames = 0
    }

    /// The match curve at PrismFit's points: smoothed over `smoothing` octaves, level-matched
    /// (only tone changes), scaled by `amount` (1 = full) and held within ±`limit` dB.
    func target(smoothing: Double, amount: Double, limit: Double = PrismFit.maxGain) -> [Double]? {
        guard frames > 0 else { return nil }
        let floor = pow(10, -100.0 / 10) * Double(frames)
        var diff = [Double](repeating: 0, count: frequencies.count)
        var valid = [Bool](repeating: false, count: frequencies.count)
        for k in 0..<frequencies.count where frequencies[k] >= 18 && frequencies[k] <= 22_000 {
            guard reference[k] > floor, current[k] > floor else { continue }
            diff[k] = 10 * log10(reference[k] / current[k]); valid[k] = true
        }
        // Smooth across `smoothing` octaves (a box in log frequency).
        let half = max(smoothing, 0.05) / 2
        var smooth = diff
        let logs = frequencies.map { log2($0) }
        for k in frequencies.indices where valid[k] {
            var s = 0.0, n = 0.0
            for j in frequencies.indices where valid[j] && abs(logs[j] - logs[k]) <= half { s += diff[j]; n += 1 }
            smooth[k] = n > 0 ? s / n : 0
        }
        let used = frequencies.indices.filter { valid[$0] }
        guard !used.isEmpty else { return nil }
        let mean = used.map { smooth[$0] }.reduce(0, +) / Double(used.count)
        // Points with nothing to compare hold the nearest valid value, so the edges stay calm.
        var filled = smooth
        for k in frequencies.indices where !valid[k] {
            let nearest = used.min { abs($0 - k) < abs($1 - k) } ?? k
            filled[k] = smooth[nearest]
        }
        let out = filled.map { min(max(($0 - mean) * amount, -limit), limit) }
        return PrismFit.resample(out, from: frequencies)
    }
}

/// One peak in a spectrum (SPECTRUM GRAB).
struct PrismPeak: Equatable {
    var index: Int
    var frequency: Double
    var level: Float
    /// How far the peak stands above what is around it (dB).
    var prominence: Float
    /// A bell Q that covers the peak's width.
    var q: Double
}

enum PrismPeaks {
    /// The most prominent peaks of `dB` (one value per `frequencies` point), loudest-standing first.
    static func find(_ dB: [Float], frequencies: [Double], maxCount: Int = 10, minProminence: Float = 6,
                     floor: Float = -84, maxFrequency: Double = 22_000) -> [PrismPeak] {
        let n = min(dB.count, frequencies.count)
        guard n > 4 else { return [] }
        var peaks: [PrismPeak] = []
        for k in 1..<(n - 1) where frequencies[k] <= maxFrequency && dB[k] > floor && dB[k] >= dB[k - 1] && dB[k] > dB[k + 1] {
            // Walk down each side to the lowest point before something higher, at most an octave.
            var leftMin = dB[k], rightMin = dB[k]
            var j = k - 1
            while j >= 0, dB[j] <= dB[k], frequencies[j] > frequencies[k] / 2 { leftMin = min(leftMin, dB[j]); j -= 1 }
            j = k + 1
            while j < n, dB[j] <= dB[k], frequencies[j] < frequencies[k] * 2 { rightMin = min(rightMin, dB[j]); j += 1 }
            let prominence = dB[k] - max(leftMin, rightMin)
            guard prominence >= minProminence else { continue }
            // Width at 3 dB down → Q.
            var lo = k, hi = k
            while lo > 0, dB[lo - 1] > dB[k] - 3 { lo -= 1 }
            while hi < n - 1, dB[hi + 1] > dB[k] - 3 { hi += 1 }
            let w = pow(2, max(log2(frequencies[hi] / frequencies[lo]), 0.05))
            let q = min(max(w.squareRoot() / (w - 1), 0.5), 18)
            // Parabolic interpolation for the centre.
            let a = Double(dB[k - 1]), b = Double(dB[k]), c = Double(dB[k + 1])
            let den = a - 2 * b + c
            let shift = den != 0 ? min(max(0.5 * (a - c) / den, -0.5), 0.5) : 0
            let f = frequencies[k] * pow(frequencies[k + 1] / frequencies[k], shift)
            peaks.append(PrismPeak(index: k, frequency: f, level: dB[k], prominence: prominence, q: q))
        }
        return Array(peaks.sorted { $0.prominence > $1.prominence }.prefix(maxCount))
    }
}

/// Notes for the piano display and the readouts.
enum PrismNotes {
    static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    static func midi(_ frequency: Double) -> Double { 69 + 12 * log2(max(frequency, 1) / 440) }
    static func frequency(midi: Double) -> Double { 440 * pow(2, (midi - 69) / 12) }
    static func isBlack(_ midi: Int) -> Bool { [1, 3, 6, 8, 10].contains(((midi % 12) + 12) % 12) }

    /// "A4", or "A4 +12¢" when it is off the note.
    static func name(_ frequency: Double) -> String {
        let m = midi(frequency)
        let note = Int(m.rounded())
        let cents = Int(((m - Double(note)) * 100).rounded())
        let base = names[((note % 12) + 12) % 12] + "\(note / 12 - 1)"
        return cents == 0 ? base : base + String(format: " %+d¢", cents)
    }

    /// The nearest note's frequency.
    static func snapped(_ frequency: Double) -> Double { self.frequency(midi: midi(frequency).rounded()) }
}

/// Where two spectra fight: both loud and close in level.
enum PrismCollision {
    /// Per point: true where `a` and `b` are both within `loudness` dB of their own peak and
    /// within `window` dB of each other.
    static func mask(_ a: [Float], _ b: [Float], loudness: Float = 30, window: Float = 6) -> [Bool] {
        let n = min(a.count, b.count)
        guard n > 0 else { return [] }
        let pa = a.prefix(n).filter { $0.isFinite }.max() ?? -120
        let pb = b.prefix(n).filter { $0.isFinite }.max() ?? -120
        guard pa > -80, pb > -80 else { return Array(repeating: false, count: n) }
        let ta = max(-80, pa - loudness), tb = max(-80, pb - loudness)
        return (0..<n).map { k in a[k].isFinite && b[k].isFinite && a[k] > ta && b[k] > tb && abs(a[k] - b[k]) <= window }
    }
}

/// EQ SKETCH: a line drawn across the display becomes a target curve.
enum PrismSketch {
    /// `points` are (frequency, dB) in drawing order. Read at PrismFit's points: straight lines
    /// between drawn points (in log frequency), 0 dB outside what was drawn.
    static func target(_ points: [(frequency: Double, gain: Double)]) -> [Double] {
        let sorted = points.filter { $0.frequency > 0 }.sorted { $0.frequency < $1.frequency }
        guard let first = sorted.first, let last = sorted.last, sorted.count > 1 else {
            return [Double](repeating: 0, count: PrismFit.frequencies.count)
        }
        var j = 0
        return PrismFit.frequencies.map { f -> Double in
            guard f >= first.frequency, f <= last.frequency else { return 0 }
            while j < sorted.count - 2, sorted[j + 1].frequency < f { j += 1 }
            let a = sorted[j], b = sorted[j + 1]
            let span = log(b.frequency / a.frequency)
            let t = span > 0 ? log(f / a.frequency) / span : 0
            return min(max(a.gain + (b.gain - a.gain) * t, -PrismFit.maxGain), PrismFit.maxGain)
        }
    }
}
