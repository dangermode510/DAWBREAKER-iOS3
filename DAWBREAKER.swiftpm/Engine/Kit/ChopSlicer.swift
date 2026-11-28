// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - KARATE SAMPLER: auto-chop and the coloured waveform
//
// Pure functions (main thread or a background queue, never the audio thread):
//   onsets      where sounds start (spectral-flux-like energy rise on the first difference, so
//               bright attacks count most), each with its strength;
//   FIND        up to FIND chops at the strongest starts, at least a phrase apart (one bar at the
//               sound's tempo, two seconds without one), each running to the next chop (never
//               more than two phrases);
//   RANDOM      FIND chops at random starts (snapped to an onset when there is one near), each
//               1, 2 or 4 beats long, in time order;
//   SLICER      SLICES equal slices of SLICE LENGTH from the selected pad's start (the sound's
//               start when it has none); without a tempo the rest of the sound in SLICES parts;
//   colours     the waveform overview: per column its peak and a hue from where its energy
//               sits, lows red, mids green / yellow, highs blue.
// Chops are (start, end) fractions of the sound; `Chop.place` writes them onto the pads.

struct ChopCut: Equatable {
    var start: Double
    var end: Double
}

/// Where sounds start: frame and strength (a positive energy rise, in log units).
struct ChopOnset: Equatable {
    var frame: Int
    var strength: Float
}

enum ChopSlicer {
    static let hop = 512

    /// Onsets in a mono signal, sorted by frame.
    static func onsets(_ x: [Float], sampleRate: Double) -> [ChopOnset] {
        onsets(count: x.count, sampleRate: sampleRate) { x[$0] }
    }

    /// Compute the same decimated signal one sample at a time. The prefix, when supplied, is
    /// the mono audio already prepared for key and tempo detection.
    static func stereoOnsets(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int,
                             sampleRate: Double, factor: Int, prefix: [Float] = []) -> [ChopOnset] {
        let count = min(frames, Int(sampleRate * 600)) / factor
        let scale = 0.5 / Float(factor)
        let detected = onsets(count: count, sampleRate: sampleRate / Double(factor)) { i in
            if i < prefix.count { return prefix[i] }
            var sum: Float = 0
            let base = i * factor
            for k in 0..<factor { sum += left[base + k] + right[base + k] }
            return sum * scale
        }
        return detected.map { ChopOnset(frame: $0.frame * factor, strength: $0.strength) }
    }

    private static func onsets(count: Int, sampleRate: Double, sample: (Int) -> Float) -> [ChopOnset] {
        let n = count / hop
        guard n > 4 else { return [] }
        var e = [Float](repeating: 0, count: n)
        var prev: Float = 0
        for t in 0..<n {
            var sum: Float = 0
            let base = t * hop
            for i in base..<(base + hop) {
                let value = sample(i)
                let d = value - prev
                prev = value
                sum += d * d + 0.1 * value * value
            }
            e[t] = logf(sum / Float(hop) + 1e-9)
        }
        // Rise over the mean of the three frames before.
        var rise = [Float](repeating: 0, count: n)
        for t in 3..<n { rise[t] = max(0, e[t] - (e[t - 1] + e[t - 2] + e[t - 3]) / 3) }
        // Adaptive threshold: the local mean of the rise + a margin.
        let gap = max(1, Int(0.05 * sampleRate) / hop)
        let reach = max(4, Int(0.5 * sampleRate) / hop)
        var out: [ChopOnset] = []
        var last = -gap
        var windowSum: Float = 0
        var windowCount = 0
        var lo = 0, hi = 0
        for t in 0..<n {
            while hi < min(n, t + reach) { windowSum += rise[hi]; windowCount += 1; hi += 1 }
            while lo < max(0, t - reach) { windowSum -= rise[lo]; windowCount -= 1; lo += 1 }
            let mean = windowSum / Float(max(windowCount, 1))
            let r = rise[t]
            guard r > 0.6, r > mean * 1.5 + 0.2 else { continue }
            let isPeak = (t == 0 || r >= rise[t - 1]) && (t + 1 >= n || r >= rise[t + 1])
            guard isPeak else { continue }
            if t - last < gap {
                if let p = out.last, r > p.strength { out[out.count - 1] = ChopOnset(frame: t * hop, strength: r); last = t }
                continue
            }
            out.append(ChopOnset(frame: t * hop, strength: r))
            last = t
        }
        return out
    }

    /// One phrase: a bar at the tempo, two seconds without one.
    static func phraseFrames(bpm: Double, sampleRate: Double) -> Int {
        bpm > 0 ? Int(4 * 60 / bpm * sampleRate) : Int(2 * sampleRate)
    }

    /// FIND: up to `count` chops at the strongest starts.
    static func find(_ onsets: [ChopOnset], frames: Int, sampleRate: Double, bpm: Double, count: Int) -> [ChopCut] {
        guard frames > 1, count > 0 else { return [] }
        let phrase = max(1, min(phraseFrames(bpm: bpm, sampleRate: sampleRate), frames / count))
        var picked: [Int] = []
        for o in onsets.sorted(by: { $0.strength > $1.strength }) {
            guard picked.count < count else { break }
            if picked.allSatisfy({ abs($0 - o.frame) >= phrase }) { picked.append(o.frame) }
        }
        // Too few onsets (a pad, a drone): a half-phrase grid fills the gaps.
        let step = max(1, phrase / 2)
        var f = 0
        while picked.count < count && f < frames - 1 {
            if picked.allSatisfy({ abs($0 - f) >= phrase }) { picked.append(f) }
            f += step
        }
        picked.sort()
        let longest = phraseFrames(bpm: bpm, sampleRate: sampleRate) * 2
        return picked.enumerated().map { i, s in
            let next = i + 1 < picked.count ? picked[i + 1] : frames
            let e = min(next, s + longest, frames)
            return ChopCut(start: Double(s) / Double(frames), end: Double(max(e, s + 1)) / Double(frames))
        }
    }

    /// Keep the onsets found by FIND. If spacing left holes, subdivide the largest remaining
    /// regions until every playable pad has a distinct start. Manual FIND retains its spacing.
    static func importBank(_ onsets: [ChopOnset], frames: Int, sampleRate: Double, bpm: Double) -> [ChopCut] {
        let count = min(Chop.bankSize, frames / 4)
        guard count > 0 else { return [] }
        let found = find(onsets, frames: frames, sampleRate: sampleRate, bpm: bpm, count: count)
        if found.count == count && found.allSatisfy({ ($0.end - $0.start) * Double(frames) >= 3.5 }) { return found }
        var starts = [0]
        for cut in found {
            let start = Int((cut.start * Double(frames)).rounded())
            if start - starts[starts.count - 1] >= 4, frames - start >= 4, starts.count < count { starts.append(start) }
        }
        starts.append(frames)
        while starts.count - 1 < count {
            var largest = 0
            for i in 1..<(starts.count - 1) where starts[i + 1] - starts[i] > starts[largest + 1] - starts[largest] { largest = i }
            let length = starts[largest + 1] - starts[largest]
            if length < 8 {
                // Very short source: evenly spaced frame boundaries guarantee four frames per pad.
                starts = (0...count).map { $0 * frames / count }
                break
            }
            starts.insert(starts[largest] + length / 2, at: largest + 1)
        }
        return zip(starts, starts.dropFirst()).map { ChopCut(start: Double($0.0) / Double(frames), end: Double($0.1) / Double(frames)) }
    }

    /// RANDOM: `count` chops at random starts, deterministic for a seed.
    static func random(_ onsets: [ChopOnset], frames: Int, sampleRate: Double, bpm: Double, count: Int, seed: UInt64) -> [ChopCut] {
        guard frames > 1, count > 0 else { return [] }
        var rng = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
        func next() -> UInt64 { rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17; return rng }
        let beat = bpm > 0 ? 60 / bpm * sampleRate : 0.5 * sampleRate
        var cuts: [ChopCut] = []
        for _ in 0..<count {
            var s = Int(next() % UInt64(frames))
            // Snap to the nearest onset within a beat.
            if let o = onsets.min(by: { abs($0.frame - s) < abs($1.frame - s) }), Double(abs(o.frame - s)) < beat { s = o.frame }
            let beats = [1.0, 2.0, 4.0][Int(next() % 3)]
            let e = min(frames, s + max(Int(beats * beat), 2))
            guard e > s + 1 else { continue }
            cuts.append(ChopCut(start: Double(s) / Double(frames), end: Double(e) / Double(frames)))
        }
        return cuts.sorted { $0.start < $1.start }
    }

    /// SLICER: `count` slices of `beats` from `from` (a fraction).
    static func slicer(from: Double, frames: Int, sampleRate: Double, bpm: Double, count: Int, beats: Double) -> [ChopCut] {
        guard frames > 1, count > 0 else { return [] }
        let start = min(max(from, 0), 1)
        let length: Double
        if bpm > 0 {
            length = beats * 60 / bpm * sampleRate / Double(frames)
        } else {
            length = (1 - start) / Double(count)
        }
        guard length > 0 else { return [] }
        var cuts: [ChopCut] = []
        for i in 0..<count {
            let s = start + Double(i) * length
            guard s < 1 else { break }
            cuts.append(ChopCut(start: s, end: min(1, s + length)))
        }
        return cuts
    }

    // MARK: Colours

    /// The coloured overview: per column the loudest |sample| and a hue (0 red … 1 blue).
    struct Overview: Equatable {
        var peaks: [Float] = []
        var hues: [Float] = []
        var isEmpty: Bool { peaks.isEmpty }
    }

    static func overview(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double, columns: Int) -> Overview {
        guard frames > 0, columns > 0 else { return Overview() }
        let cols = min(columns, frames)
        var peaks = [Float](repeating: 0, count: cols)
        var hues = [Float](repeating: 0, count: cols)
        // One-pole splits: below ~250 Hz, above ~3 kHz, the rest in between.
        let aLow = Float(1 - exp(-2 * Double.pi * 250 / sampleRate))
        let aHigh = Float(1 - exp(-2 * Double.pi * 3000 / sampleRate))
        var lp1: Float = 0, lp2: Float = 0, lpH: Float = 0
        for c in 0..<cols {
            let a = c * frames / cols, b = max(a + 1, (c + 1) * frames / cols)
            var pk: Float = 0, eL: Float = 0, eM: Float = 0, eH: Float = 0
            for i in a..<min(b, frames) {
                let x = (left[i] + right[i]) * 0.5
                pk = max(pk, abs(left[i]), abs(right[i]))
                lp1 += aLow * (x - lp1)
                lp2 += aLow * (lp1 - lp2)
                lpH += aHigh * (x - lpH)
                let low = lp2, high = x - lpH, mid = lpH - lp2
                eL += low * low; eM += mid * mid; eH += high * high
            }
            peaks[c] = pk
            // Highs carry less energy for the same loudness: weight them up before placing the hue.
            let wl = eL, wm = eM * 2.5, wh = eH * 8
            let sum = wl + wm + wh
            hues[c] = sum > 1e-12 ? min(max((0.5 * wm + wh) / sum, 0), 1) : 0
        }
        return Overview(peaks: peaks, hues: hues)
    }

    /// A hue as the waveform's colour (red → yellow → green → cyan → blue).
    static func rgb(_ hue: Float) -> (Double, Double, Double) {
        let h = Double(min(max(hue, 0), 1)) * 240 / 60
        let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
        switch Int(h) {
        case 0: return (1, x, 0.1)
        case 1: return (x, 1, 0.1)
        case 2: return (0.1, 1, x)
        default: return (0.1, x, 1)
        }
    }
}

extension Chop {
    /// Writes chops onto pads 1, 2, … of every bank; the pads after them are emptied (their sound
    /// settings stay).
    static func place(_ cuts: [ChopCut], into values: inout [Double]) {
        for p in 0..<padCount {
            let c = p < cuts.count ? cuts[p] : ChopCut(start: 0, end: 0)
            values[padIndex(p, .start)] = min(max(c.start, 0), 1)
            values[padIndex(p, .end)] = min(max(c.end, 0), 1)
        }
    }

    /// Writes chops onto bank `bank`'s pads 1 … 16; its pads after them are emptied. The other
    /// banks stay as they are.
    static func place(_ cuts: [ChopCut], into values: inout [Double], bank: Int) {
        let pads = pads(ofBank: bank)
        for (k, p) in pads.enumerated() {
            let c = k < cuts.count ? cuts[k] : ChopCut(start: 0, end: 0)
            values[padIndex(p, .start)] = min(max(c.start, 0), 1)
            values[padIndex(p, .end)] = min(max(c.end, 0), 1)
        }
    }

    /// The shortest chop a moved cut leaves (a fraction of the sound).
    static let shortestChop = 0.0005

    /// ← / →: the selected pad's cut (its START) moves `step` (a fraction of the sound, negative
    /// = earlier). A pad of the same bank that ended exactly at the old cut follows it with its
    /// END, so the chops stay joined; the pad's own END stays, and the cut never passes it, the
    /// previous pad's START, or the sound's ends. False when nothing moved (no chop, at an end).
    @discardableResult
    static func moveCut(_ values: inout [Double], pad: Int, by step: Double) -> Bool {
        guard pad >= 0, pad < padCount, isSet(values, pad: pad), step.isFinite, step != 0 else { return false }
        let start = values[padIndex(pad, .start)], end = values[padIndex(pad, .end)]
        let joined = pads(ofBank: bank(ofPad: pad)).filter { p in
            p != pad && isSet(values, pad: p) && abs(values[padIndex(p, .end)] - start) < 1e-9
        }
        var lowest = 0.0
        for p in joined { lowest = max(lowest, values[padIndex(p, .start)] + shortestChop) }
        let moved = min(max(start + step, lowest), end - shortestChop)
        guard abs(moved - start) > 1e-12 else { return false }
        values[padIndex(pad, .start)] = moved
        for p in joined { values[padIndex(p, .end)] = moved }
        return true
    }

    /// One snap step as a fraction of the sound: `beats` at the sound's tempo (`bpm`, the song's
    /// when the sound has none), over a sound of `frames` at `sampleRate`.
    static func snapStep(beats: Double, bpm: Double, frames: Int, sampleRate: Double) -> Double {
        guard frames > 0, sampleRate > 0 else { return 0 }
        let b = beats.isFinite && beats > 0 ? beats : 0.25
        let tempo = bpm.isFinite && bpm > 0 ? bpm : 120
        return b * 60 / tempo * sampleRate / Double(frames)
    }

    /// The auxes OUT 2 … OUT 5 feed (aux IDs, "" = not routed): the state's extras `out2` … `out5`.
    static func auxRoutes(_ extras: KitExtras) -> [String] {
        (0..<auxOutputs).map { extras.strings["out\($0 + 2)"] ?? "" }
    }
}
