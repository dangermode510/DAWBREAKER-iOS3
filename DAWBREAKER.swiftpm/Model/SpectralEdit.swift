// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Spectral editing (Editors/SpectralEditorView.swift draws it, Model/Session+SpectralEdit.swift applies it)
//
// An audio clip's sound as a picture: time across, frequency up (on a log scale, 30 Hz to the
// top of the file), brightness = level. A box drawn on it picks a stretch of time and a band of
// frequencies: a cough, a squeak, a siren, a hum under one word. Then:
//   Cut           the box goes silent (−120 dB), everything around it stays
//   −12 / −6 dB   the box gets quieter
//   +6 dB         the box gets louder
//   Keep Only     inside the box's time, everything outside its frequencies goes silent
// The box's edges are soft (10 ms in time, a sixth of an octave in frequency) so nothing clicks
// or rings. Each channel runs through a short-time Fourier transform (2048 points, hop 512,
// square-root Hann both ways: the frames add back to the original exactly), each bin is scaled
// by the box's weight there, and the frames are added back. Only the box's time (plus one frame
// each side, where the weight is 1) is rebuilt; every other sample is copied as it was.
// The result is a new audio file; the clip plays it in place of the old one (one undo step).
//
// Pure: no Session, no SwiftUI. Uses RealFFT (Engine/FFTConvolver.swift). Checked on Linux by
// tools/spectraledit/check.sh.

/// A box on the spectrogram: file seconds and Hz.
struct SpectralSelection: Equatable {
    var startSeconds: Double
    var endSeconds: Double
    var lowHz: Double
    var highHz: Double

    /// The same box with its corners in order and inside the file and the audible range.
    func clamped(seconds: Double, nyquist: Double) -> SpectralSelection {
        let a = max(0, min(seconds, min(startSeconds, endSeconds))), b = max(0, min(seconds, max(startSeconds, endSeconds)))
        let lo = max(SpectralAxis.lowestHz, min(nyquist, min(lowHz, highHz))), hi = max(SpectralAxis.lowestHz, min(nyquist, max(lowHz, highHz)))
        return SpectralSelection(startSeconds: a, endSeconds: b, lowHz: lo, highHz: hi)
    }

    var isEmpty: Bool { endSeconds - startSeconds < 0.001 || highHz / max(lowHz, 1e-9) < 1.001 }
}

enum SpectralAction: Equatable, Hashable {
    /// The box's level changes by this many dB (−120 = Cut).
    case gain(dB: Double)
    /// Inside the box's time, everything outside its frequencies goes silent.
    case keepOnly

    static let cut = SpectralAction.gain(dB: -120)
    /// The editor's keys, in order.
    static let keys: [SpectralAction] = [.cut, .gain(dB: -12), .gain(dB: -6), .gain(dB: 6), .keepOnly]

    var label: String {
        switch self {
        case .keepOnly: return "KEEP ONLY"
        case .gain(let db) where db <= -120: return "CUT"
        case .gain(let db): return db > 0 ? "+\(Int(db.rounded())) dB" : "\(Int(db.rounded())) dB"
        }
    }

    /// The gain a bin gets from its time weight `t` and frequency weight `f` (each 0…1).
    func gain(time t: Double, freq f: Double) -> Double {
        switch self {
        case .gain(let db):
            let g = db <= -120 ? 0 : pow(10, db / 20)
            return 1 + (g - 1) * t * f
        case .keepOnly:
            return 1 - t * (1 - f)
        }
    }
}

/// The spectrogram's frequency axis: log from `lowestHz` to the file's top.
struct SpectralAxis: Equatable {
    static let lowestHz = 30.0
    var highHz: Double

    /// 0 at the bottom (lowestHz), 1 at the top.
    func position(ofHz hz: Double) -> Double {
        let hi = max(highHz, Self.lowestHz * 2)
        return max(0, min(1, log(max(hz, Self.lowestHz) / Self.lowestHz) / log(hi / Self.lowestHz)))
    }

    func hz(atPosition p: Double) -> Double {
        let hi = max(highHz, Self.lowestHz * 2)
        return Self.lowestHz * pow(hi / Self.lowestHz, max(0, min(1, p)))
    }

    /// "120 Hz", "2.4 kHz".
    static func label(_ hz: Double) -> String {
        hz >= 1000 ? String(format: hz >= 10_000 ? "%.0f kHz" : "%.1f kHz", hz / 1000) : "\(Int(hz.rounded())) Hz"
    }
}

enum SpectralEdit {
    static let size = 2048
    static let hop = 512
    /// The box's soft edges.
    static let timeFadeSeconds = 0.01
    static let freqFadeOctaves = 1.0 / 6

    /// 0…1: how far `x` is inside [a, b] with raised-cosine edges `fade` wide outside it.
    static func softInside(_ x: Double, _ a: Double, _ b: Double, fade: Double) -> Double {
        if x >= a && x <= b { return 1 }
        let d = x < a ? a - x : x - b
        guard fade > 0, d < fade else { return 0 }
        return 0.5 + 0.5 * cos(Double.pi * d / fade)
    }

    /// The box's weight in time at file second `s`.
    static func timeWeight(_ s: Double, _ box: SpectralSelection) -> Double {
        softInside(s, box.startSeconds, box.endSeconds, fade: timeFadeSeconds)
    }

    /// The box's weight in frequency at `hz` (measured in octaves, so the edge is as soft low as high).
    static func freqWeight(_ hz: Double, _ box: SpectralSelection) -> Double {
        guard hz > 0 else { return box.lowHz <= SpectralAxis.lowestHz ? 1 : 0 }
        return softInside(log2(hz), log2(box.lowHz), log2(box.highHz), fade: freqFadeOctaves)
    }

    /// The span of samples that is rebuilt (the rest is copied): the box's time with its fades,
    /// one frame more each side, inside the file.
    static func span(_ box: SpectralSelection, frames: Int, sampleRate: Double) -> Range<Int> {
        let fade = Int((timeFadeSeconds * sampleRate).rounded(.up))
        let lo = max(0, Int((box.startSeconds * sampleRate).rounded(.down)) - fade - size)
        let hi = min(frames, Int((box.endSeconds * sampleRate).rounded(.up)) + fade + size)
        return lo..<max(lo, hi)
    }

    /// One channel with the box's action applied. `samples` may be any length.
    static func process(_ samples: [Float], sampleRate: Double, box raw: SpectralSelection, action: SpectralAction) -> [Float] {
        let n = samples.count
        guard n > 0, sampleRate > 0 else { return samples }
        let box = raw.clamped(seconds: Double(n) / sampleRate, nyquist: sampleRate / 2)
        guard !box.isEmpty else { return samples }
        let range = span(box, frames: n, sampleRate: sampleRate)
        guard !range.isEmpty else { return samples }
        let half = size / 2
        // Square-root periodic Hann: analysis × synthesis = Hann; Hann at a hop of a quarter adds to 2.
        let window = (0..<size).map { Float(sin(Double.pi * Double($0) / Double(size))) }
        let overlap: Float = 2
        // Each bin's frequency weight (the same in every frame).
        var freqW = [Double](repeating: 0, count: half + 1)
        for k in 0...half { freqW[k] = freqWeight(Double(k) * sampleRate / Double(size), box) }
        let fft = RealFFT(size: size)
        var frame = [Float](repeating: 0, count: size), out = [Float](repeating: 0, count: size)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var sum = [Float](repeating: 0, count: range.count + 2 * size)
        let base = range.lowerBound - size                 // sum[0] is sample `base`
        var start = range.lowerBound - size + hop          // the first frame reaching range.lowerBound
        while start < range.upperBound {
            for i in 0..<size {
                let f = start + i
                frame[i] = f >= 0 && f < n ? samples[f] * window[i] : 0
            }
            let t = timeWeight((Double(start) + Double(half)) / sampleRate, box)
            frame.withUnsafeBufferPointer { src in
                re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in
                    fft.forward(src.baseAddress!, realp: r.baseAddress!, imagp: m.baseAddress!)
                    // Packed: re[0] = DC, im[0] = Nyquist.
                    if t > 0 {
                        r[0] *= Float(action.gain(time: t, freq: freqW[0]))
                        m[0] *= Float(action.gain(time: t, freq: freqW[half]))
                        for k in 1..<half {
                            let g = Float(action.gain(time: t, freq: freqW[k]))
                            r[k] *= g; m[k] *= g
                        }
                    }
                    out.withUnsafeMutableBufferPointer { o in fft.inverse(realp: r.baseAddress!, imagp: m.baseAddress!, output: o.baseAddress!) }
                } }
            }
            for i in 0..<size {
                let j = start + i - base
                if j >= 0 && j < sum.count { sum[j] += out[i] * window[i] / overlap }
            }
            start += hop
        }
        var result = samples
        for s in range { result[s] = sum[s - base] }
        return result
    }

    /// Level pictures for the editor: `columns` × `rows` bytes (0 silent … 255 loud, 72 dB
    /// shown), column-major from the bottom row, of file frames [`from`, `to`) of `mono`.
    static func spectrogram(_ mono: UnsafePointer<Float>, frames n: Int, from: Int, to: Int, sampleRate: Double,
                            columns: Int, rows: Int) -> [UInt8] {
        guard columns > 0, rows > 0, n > 0, to > from, sampleRate > 0 else { return [] }
        let half = size / 2
        let axis = SpectralAxis(highHz: sampleRate / 2)
        let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        // Each row's bins: from its bottom edge to its top edge (at least one bin).
        var rowBins: [(Int, Int)] = []
        for y in 0..<rows {
            let lo = axis.hz(atPosition: Double(y) / Double(rows)), hi = axis.hz(atPosition: Double(y + 1) / Double(rows))
            let a = max(1, min(half - 1, Int((lo * Double(size) / sampleRate).rounded(.down))))
            let b = max(a, min(half - 1, Int((hi * Double(size) / sampleRate).rounded(.down))))
            rowBins.append((a, b))
        }
        let fft = RealFFT(size: size)
        var frame = [Float](repeating: 0, count: size)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        var out = [UInt8](repeating: 0, count: columns * rows)
        // Full scale: a 0 dBFS sine in a Hann window reads (size / 2 · 0.5 · 2)² with this packing.
        let ref = Float(size) * 0.5
        let floorDB: Float = -72
        for x in 0..<columns {
            let centre = from + Int((Double(x) + 0.5) / Double(columns) * Double(to - from))
            let s0 = centre - half
            for i in 0..<size {
                let f = s0 + i
                frame[i] = f >= 0 && f < n ? mono[f] * window[i] : 0
            }
            frame.withUnsafeBufferPointer { src in
                re.withUnsafeMutableBufferPointer { r in im.withUnsafeMutableBufferPointer { m in
                    fft.forward(src.baseAddress!, realp: r.baseAddress!, imagp: m.baseAddress!)
                    for k in 1..<half { power[k] = r[k] * r[k] + m[k] * m[k] }
                } }
            }
            for y in 0..<rows {
                let (a, b) = rowBins[y]
                var p: Float = 0
                for k in a...b { p = max(p, power[k]) }
                let db = 10 * log10(max(p, 1e-20)) - 20 * log10(ref)
                let v = max(0, min(1, (db - floorDB) / -floorDB))
                out[x * rows + y] = UInt8((v * 255).rounded())
            }
        }
        return out
    }
}
