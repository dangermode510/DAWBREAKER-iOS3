// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Chord detection (audio editor › Functions › Chords)
//
// The audio is cut into windows (one or two beats), each window's 12-bin chroma is matched
// against chord templates (major, minor, 7, maj7, m7, dim, sus4, sus2) on every root by
// cosine similarity, and equal neighbours are merged. 7th and sus chords must beat the
// plain triad clearly, so a triad with a passing note stays a triad. Pure functions on
// plain arrays: run them on a background queue, never on the audio thread.

enum ChordDetection {
    struct Quality { let suffix: String; let intervals: [Int]; let bias: Double }
    static let qualities: [Quality] = [
        Quality(suffix: "", intervals: [0, 4, 7], bias: 1.0),
        Quality(suffix: "m", intervals: [0, 3, 7], bias: 1.0),
        Quality(suffix: "7", intervals: [0, 4, 7, 10], bias: 0.965),
        Quality(suffix: "maj7", intervals: [0, 4, 7, 11], bias: 0.965),
        Quality(suffix: "m7", intervals: [0, 3, 7, 10], bias: 0.965),
        Quality(suffix: "dim", intervals: [0, 3, 6], bias: 0.95),
        Quality(suffix: "sus4", intervals: [0, 5, 7], bias: 0.95),
        Quality(suffix: "sus2", intervals: [0, 2, 7], bias: 0.95),
    ]

    /// The best chord for one chroma vector, or nil when it is silent or too unclear.
    static func chord(fromChroma c: [Double], minimumScore: Double = 0.55) -> (root: Int, quality: Int, score: Double)? {
        guard c.count == 12 else { return nil }
        let norm = sqrt(c.reduce(0) { $0 + $1 * $1 })
        guard norm > 1e-9 else { return nil }
        var best: (Int, Int, Double)? = nil
        for (qi, q) in qualities.enumerated() {
            let tNorm = sqrt(Double(q.intervals.count))
            for root in 0..<12 {
                var dot = 0.0
                for iv in q.intervals { dot += c[(root + iv) % 12] }
                let score = dot / (norm * tNorm) * q.bias
                if best == nil || score > best!.2 { best = (root, qi, score) }
            }
        }
        guard let b = best, b.2 >= minimumScore else { return nil }
        return (b.0, b.1, b.2)
    }

    static func name(root: Int, quality: Int) -> String {
        MusicalKey.noteNames[((root % 12) + 12) % 12] + qualities[max(0, min(qualities.count - 1, quality))].suffix
    }

    /// The chord tones as MIDI notes: the root in octave 3 plus the chord in octave 4.
    static func voicing(root: Int, quality: Int) -> [Int] {
        let r = ((root % 12) + 12) % 12
        let q = qualities[max(0, min(qualities.count - 1, quality))]
        return [48 + r] + q.intervals.map { 60 + r + $0 }
    }

    struct Segment: Equatable { var startFrame: Int; var endFrame: Int; var root: Int; var quality: Int }

    /// Chords through a mono signal, one decision per `windowFrames`; neighbours that agree merge.
    /// Silent or unclear windows are left out (no chord).
    static func detect(_ x: [Float], sampleRate: Double, windowFrames: Int) -> [Segment] {
        guard windowFrames > 0, sampleRate > 0 else { return [] }
        let minimum = 8192                                   // the chroma's FFT size
        var out: [Segment] = []
        var start = 0
        while start < x.count {
            let end = min(x.count, start + windowFrames)
            var slice = Array(x[start..<end])
            if slice.count < minimum { slice += [Float](repeating: 0, count: minimum - slice.count) }
            let c = AudioAnalysis.chroma(slice, sampleRate: sampleRate)
            if let ch = chord(fromChroma: c) {
                if var last = out.last, last.endFrame == start, last.root == ch.root, last.quality == ch.quality {
                    last.endFrame = end
                    out[out.count - 1] = last
                } else {
                    out.append(Segment(startFrame: start, endFrame: end, root: ch.root, quality: ch.quality))
                }
            }
            start = end
        }
        return out
    }
}
