// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Offline previews for the instrument faces
//
// A face's waveform screen shows what plays. While nothing plays it shows what the patch WILL
// sound like: a fresh copy of the instrument's DSP plays one note with the face's values,
// offline, on a background queue (never the audio thread, never the engine's instance), and
// the face draws the result. A preview is made only when a value changes (the face throttles
// it), so an open face costs nothing while it sits still.
//
// Also the shapes the screens draw from samples, shared by live and preview pictures:
// `cycles` (a few periods from an upward zero crossing, so a held note stands still) and
// `envelope` (min / max columns, the shape of a whole note).

enum KitPreview {
    static let block = 256

    /// Mono samples of one note: `note` at `velocity`, held `hold` seconds, `seconds` long in all.
    /// `object` is handed to the DSP first (a sample or zone map for the sample instruments).
    static func render(_ make: () -> KitSynthDSP, values: [Double], note: Int, velocity: Int = 100,
                       seconds: Double, hold: Double, sampleRate: Double = 48_000, object: AnyObject? = nil) -> [Float] {
        let dsp = make()
        let clock = HostClockBox()
        clock.sampleRate = sampleRate
        dsp.prepare(sampleRate: sampleRate, maximumFrames: block, clock: clock)
        if let object { dsp.take(object) }
        let count = max(values.count, 1)
        let vals = UnsafeMutablePointer<Double>.allocate(capacity: count)
        vals.initialize(repeating: 0, count: count)
        for (i, x) in values.enumerated() { vals[i] = x }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block), r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { vals.deallocate(); l.deallocate(); r.deallocate() }
        let v = KitValues(base: UnsafePointer(vals))
        let total = max(0, Int(seconds * sampleRate))
        let off = max(0, Int(hold * sampleRate))
        var out = [Float]()
        out.reserveCapacity(total)
        dsp.midi(.noteOn(note: min(max(note, 0), 127), velocity: Float(min(max(velocity, 1), 127))), v)
        var n = 0
        while n < total {
            let frames = min(block, total - n)
            for i in 0..<frames { l[i] = 0; r[i] = 0 }
            if off >= n && off < n + frames {
                let split = off - n
                if split > 0 { dsp.render(l, r, from: 0, to: split, v) }
                dsp.midi(.noteOff(note: min(max(note, 0), 127)), v)
                dsp.render(l, r, from: split, to: frames, v)
            } else {
                dsp.render(l, r, from: 0, to: frames, v)
            }
            for i in 0..<frames {
                let s = (l[i] + r[i]) * 0.5
                out.append(s.isFinite ? s : 0)
            }
            n += frames
        }
        dsp.allNotesOff()
        return out
    }

    /// `count` samples from the first upward zero crossing at or after `from` (a held note stands
    /// still on the screen). Empty when there are not enough samples.
    static func cycles(_ x: [Float], from: Int, count: Int) -> [Float] {
        guard count > 0, x.count >= count + 2 else { return [] }
        let first = max(1, min(from, x.count - count - 1))
        var start = first
        let last = x.count - count
        var i = first
        while i < last {
            if x[i - 1] <= 0 && x[i] > 0 { start = i; break }
            i += 1
        }
        return Array(x[start..<(start + count)])
    }

    /// Min / max of `columns` equal slices of `x`, interleaved (min0, max0, min1, max1 …): the
    /// shape of a whole note at any width.
    static func envelope(_ x: [Float], columns: Int) -> [Float] {
        guard columns > 0, !x.isEmpty else { return [] }
        var out = [Float](repeating: 0, count: columns * 2)
        let per = Double(x.count) / Double(columns)
        for c in 0..<columns {
            let a = Int(Double(c) * per), b = max(a + 1, min(x.count, Int(Double(c + 1) * per)))
            guard a < x.count else { break }
            var lo: Float = 0, hi: Float = 0
            for i in a..<b { lo = min(lo, x[i]); hi = max(hi, x[i]) }
            out[c * 2] = lo
            out[c * 2 + 1] = hi
        }
        return out
    }

    /// Where a note starts in `x`: the first sample at least a third of the loudest one (0 when
    /// silent). Live strike pictures begin there.
    static func onset(_ x: [Float]) -> Int {
        var peak: Float = 0
        for s in x { peak = max(peak, abs(s)) }
        guard peak > 1e-4 else { return 0 }
        let gate = peak / 3
        for (i, s) in x.enumerated() where abs(s) >= gate { return i }
        return 0
    }

    /// The loudest absolute sample (screens scale to it, never below `floor`).
    static func peak(_ x: [Float], floor: Float = 0.05) -> Float {
        var p = floor
        for s in x { p = max(p, abs(s)) }
        return p
    }
}
