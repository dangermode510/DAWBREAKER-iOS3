// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Live pitch correction: the parts TUNE (500-series) and PITCHLINE (stock Audio FX) share
//
//   PitchTracker     YIN, finds the sung pitch every 256 half-rate samples.
//   PitchCorrector   the decisions: which note of the key the voice is nearest, how far to pull
//                    it (AMOUNT, FLEX TUNE), how fast (SPEED, HUMANIZE), around a slow pitch centre
//                    (KEEP VIBRATO), with a reference offset (DETUNE), notes left alone, and a
//                    fixed TRANSPOSE on top.
//   PeriodShifter    the low-latency shifter (about 0.5 ms): a pitch-synchronous delay line.
//
// Foundation only: tools/kit/check.sh, tools/cpu/check.sh and tools/latency/check.sh compile it.

/// A processor that follows the song's key (SONG KEY on): the engine writes the project's
/// scale mask on every graph apply (main thread, whole-word write).
protocol SongKeyFollower: AnyObject {
    var songMask: UInt16 { get set }
}

/// What a correction decides, once per 256-sample hop, from a tracker it feeds. Allocation-free.
struct PitchCorrector {
    private(set) var tracker = PitchTracker()
    /// Pitch classes a sung note is pulled to (bit i = pitch class i).
    var mask: UInt16 = 0xFFF
    /// Pitch classes left alone: a voice nearest one of these is not corrected (bit i = class i).
    var bypass: UInt16 = 0
    /// 0…1: how much of the distance to the note is corrected.
    var amount: Float = 1
    /// 0…1: KEEP VIBRATO. 0 pulls every wobble to the note; 1 corrects only the slow pitch
    /// centre, so vibrato and scoops ride on top of the corrected note.
    var keepVibrato: Float = 0
    /// Reference offset in semitones (DETUNE ±50 cents = ±0.5): the note grid moves by it.
    var detune: Float = 0
    /// Added after the correction, in semitones (TRANSPOSE).
    var transpose: Float = 0
    /// 0…1: HUMANIZE. Held notes are corrected more slowly the longer they last (up to five
    /// times SPEED after a quarter of a second), so short notes snap and long ones breathe.
    var humanize: Float = 0
    /// 0…1: FLEX TUNE. 0 corrects every distance; higher only corrects a voice already close to
    /// the note (inside a window from 50 cents down to 5), fading out over the same width again,
    /// so deliberate bends and scoops are left as sung.
    var flex: Float = 0
    /// Per-hop glide toward the target (0 = hard tune, the note snaps at once).
    private(set) var coef: Float = 0
    private var centreCoef: Float = 0
    private var hop = 0
    private var speedHops: Double = 0
    /// Decisions the same note has been held for (HUMANIZE).
    private var held = 0
    private var centre: Float = 0
    private var voiced = false
    private var sampleRate: Double = 48000
    /// The correction now (semitones, without TRANSPOSE).
    private(set) var correction: Float = 0
    /// The sung pitch at the last decision as a MIDI number with cents (0 = none).
    private(set) var sung: Float = 0
    /// The note it is pulled to (−1 = none: unvoiced, or a bypassed note).
    private(set) var target = -1
    /// The sung period in samples (0 = none found).
    private(set) var period: Float = 0
    static let hopSize = 256

    mutating func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        tracker.prepare(sampleRate: sampleRate)
        // The pitch centre: a one-pole over about 150 ms of decisions (slower than vibrato's
        // 4–7 Hz, faster than a note change).
        centreCoef = Float(exp(-Double(PitchCorrector.hopSize) / (0.15 * sampleRate)))
        reset()
    }

    mutating func reset() {
        tracker.reset(); hop = 0; correction = 0; sung = 0; target = -1; period = 0; centre = 0; voiced = false; held = 0
    }

    /// SPEED in milliseconds (0 = hard tune).
    mutating func setSpeed(milliseconds: Double) {
        speedHops = milliseconds / 1000 * sampleRate / Double(PitchCorrector.hopSize)
        coef = PitchCorrector.glide(speedHops)
    }

    /// The pitches the voice is looked for in (a voice range), in Hz.
    mutating func setRange(low: Float, high: Float) { tracker.setRange(low: low, high: high) }

    @inline(__always) private static func glide(_ hops: Double) -> Float { hops < 0.5 ? 0 : Float(exp(-1 / hops)) }

    /// The shift to play now, in semitones (correction + TRANSPOSE).
    var shift: Float { correction + transpose }
    var hz: Float { tracker.hz }

    /// One mono sample in. Returns true when a decision was made (the shift may have moved).
    @inline(__always) mutating func push(_ mono: Float) -> Bool {
        tracker.push(mono)
        hop += 1
        guard hop >= PitchCorrector.hopSize else { return false }
        hop = 0
        decide()
        return true
    }

    private mutating func decide() {
        var goal: Float = 0
        if tracker.hz > 0 && tracker.confidence > 0.5 {
            let midi = 69 + 12 * log2f(tracker.hz / 440)
            if !voiced { centre = midi; voiced = true }
            centre = midi + centreCoef * (centre - midi)
            sung = midi
            period = Float(sampleRate) / tracker.hz
            // Vibrato kept: the note is chosen, and the distance measured, from the slow centre.
            let heard = midi + keepVibrato * (centre - midi) - detune
            let nearest = MusicScale.snap(max(0, min(127, Int(heard.rounded()))), mask: mask)
            if bypass & (1 << UInt16(nearest % 12)) != 0 {
                target = -1; held = 0
            } else {
                if nearest == target { held += 1 } else { held = 0 }
                target = nearest
                let distance = Float(nearest) - heard
                var weight = amount
                if flex > 0 {
                    // FLEX TUNE: full correction inside the window, none at twice its width.
                    let window = 0.5 - 0.45 * flex
                    let off = abs(distance)
                    if off > window { weight *= max(0, 1 - (off - window) / window) }
                }
                goal = distance * weight
            }
        } else {
            voiced = false; sung = 0; target = -1; period = 0; held = 0
        }
        var c = coef
        if humanize > 0 && held > 0 && speedHops > 0 {
            // HUMANIZE: the glide stretches as the note is held (a quarter of a second to full).
            let heldSeconds = Double(held * PitchCorrector.hopSize) / sampleRate
            c = PitchCorrector.glide(speedHops * (1 + 4 * Double(humanize) * min(1, heldSeconds / 0.25)))
        }
        correction = goal + c * (correction - goal)
    }
}

/// Allocation-free monophonic pitch tracker. Feed samples; read `hz` (0 = unvoiced).
///
/// YIN in two passes, every 256 half-rate samples (about 10.7 ms at 48 kHz):
///   1. coarse: the cumulative-mean-normalised difference at quarter rate (12 kHz) over lags for
///      40 Hz (a bass's low E, 41.2 Hz) to 1,200 Hz picks the period and the confidence;
///   2. fine: the plain difference d(τ) at half rate (24 kHz) around twice that lag, its minimum,
///      and a parabola through it and its neighbours for the fraction of a sample.
/// The fine pass is what sets the frequency, so it reads to a fraction of a cent; the coarse
/// pass does the searching at a quarter of the cost of a half-rate search.
struct PitchTracker {
    private var ring: [Float] = []
    private var ringPos = 0
    private var window: [Float] = []
    private var quarter: [Float] = []
    private var diff: [Float] = []
    private var fill = 0
    private var hop = 0
    private var half: Float = 0
    private var haveHalf = false
    private var halfRate: Double = 24000
    private(set) var hz: Float = 0
    private(set) var confidence: Float = 0
    /// Half-rate samples analysed (the coarse pass reads half as many).
    static let windowSize = 1280
    /// Quarter-rate integration window and the widest lags: 1,200 Hz … 40 Hz at 12 kHz.
    static let coarseN = 320
    static let minLag = 10, maxLag = 300
    /// The lags searched (a voice range narrows them: fewer octave mistakes, less work).
    private var lowLag = PitchTracker.minLag, highLag = PitchTracker.maxLag
    private var rangeHz: (low: Float, high: Float) = (40, 1200)
    /// Half-rate integration window for the fine pass.
    static let fineN = 640

    mutating func prepare(sampleRate: Double) {
        halfRate = sampleRate / 2
        ring = [Float](repeating: 0, count: PitchTracker.windowSize)
        window = [Float](repeating: 0, count: PitchTracker.windowSize)
        quarter = [Float](repeating: 0, count: PitchTracker.windowSize / 2)
        diff = [Float](repeating: 0, count: PitchTracker.maxLag + 2)
        fill = 0; hop = 0; ringPos = 0; hz = 0; confidence = 0; haveHalf = false
        setRange(low: rangeHz.low, high: rangeHz.high)
    }

    /// The pitches looked for, in Hz (a voice range). Clamped to the widest, 40 … 1,200 Hz at 48 kHz.
    mutating func setRange(low: Float, high: Float) {
        rangeHz = (low, high)
        let quarterRate = Float(halfRate / 2)
        lowLag = max(PitchTracker.minLag, min(PitchTracker.maxLag - 1, Int((quarterRate / max(high, 1)).rounded(.down))))
        highLag = max(lowLag + 1, min(PitchTracker.maxLag, Int((quarterRate / max(low, 1)).rounded(.up))))
    }

    mutating func reset() { fill = 0; hop = 0; hz = 0; confidence = 0; haveHalf = false }

    /// One sample in at full rate (pairs are averaged to half rate).
    @inline(__always) mutating func push(_ x: Float) {
        if !haveHalf { half = x; haveHalf = true; return }
        haveHalf = false
        let size = PitchTracker.windowSize
        ring[ringPos] = (half + x) * 0.5
        ringPos += 1; if ringPos >= size { ringPos = 0 }
        if fill < size { fill += 1 }
        hop += 1
        if hop >= 256 && fill == size {
            hop = 0
            // Unroll the ring into the linear window once per hop.
            for i in 0..<size { var k = ringPos + i; if k >= size { k -= size }; window[i] = ring[k] }
            analyse()
        }
    }

    private mutating func analyse() {
        let qn = PitchTracker.coarseN, minLag = lowLag, maxLag = highLag
        for j in 0..<(PitchTracker.windowSize / 2) { quarter[j] = (window[2 * j] + window[2 * j + 1]) * 0.5 }
        var energy: Float = 0
        for i in 0..<qn { energy += quarter[i] * quarter[i] }
        guard energy > 1e-5 * Float(qn) else { hz = 0; confidence = 0; return }
        // Coarse: YIN's cumulative mean normalised difference.
        var running: Float = 0
        diff[0] = 1
        var bestLag = 0
        var bestValue: Float = 1
        quarter.withUnsafeBufferPointer { q in
            for tau in 1...maxLag {
                var d: Float = 0
                for i in 0..<qn { let e = q[i] - q[i + tau]; d += e * e }
                running += d
                let cmnd = running > 0 ? d * Float(tau) / running : 1
                diff[tau] = cmnd
                if tau >= minLag && cmnd < 0.15 && bestLag == 0 {
                    // First dip under the threshold: walk to its minimum.
                    bestLag = tau; bestValue = cmnd
                } else if bestLag != 0 && tau == bestLag + 1 && cmnd < bestValue {
                    bestLag = tau; bestValue = cmnd
                }
            }
        }
        if bestLag == 0 {
            for tau in minLag...maxLag where diff[tau] < bestValue { bestValue = diff[tau]; bestLag = tau }
            guard bestValue < 0.4 else { hz = 0; confidence = 0; return }
        }
        // Fine: the plain difference at half rate around twice the coarse lag (±3 samples, wider
        // when the minimum sits on an edge), then a parabola through the minimum and its neighbours.
        let fn = PitchTracker.fineN, top = PitchTracker.windowSize - fn - 1
        func fine(_ tau: Int) -> Float {
            window.withUnsafeBufferPointer { w in
                var d: Float = 0
                for i in 0..<fn { let e = w[i] - w[i + tau]; d += e * e }
                return d
            }
        }
        var lo = max(2, 2 * bestLag - 3), hi = min(top, 2 * bestLag + 3)
        var best = lo, bestD = fine(lo)
        var t = lo + 1
        while t <= hi {
            let d = fine(t)
            if d < bestD { bestD = d; best = t }
            if t == hi && best == hi && hi < min(top, 2 * bestLag + 8) { hi += 1 }   // still falling: follow it
            t += 1
        }
        while best == lo && lo > 2 && lo > 2 * bestLag - 8 {
            lo -= 1
            let d = fine(lo)
            if d < bestD { bestD = d; best = lo } else { break }
        }
        var lag = Float(best)
        if best > 2 && best < top {
            let a = fine(best - 1), b = bestD, c = fine(best + 1)
            let denom = a - 2 * b + c
            if abs(denom) > 1e-12 { lag += max(-0.5, min(0.5, 0.5 * (a - c) / denom)) }
        }
        hz = Float(halfRate) / lag
        confidence = 1 - bestValue
    }
}

/// The low-latency shifter (TUNE's LOW path, PITCHLINE always) (for singing through it live). A pitch-synchronous delay line:
/// one read head moves at the corrected speed, and when it has drifted a whole sung period
/// away from where it started it jumps back by exactly that period, cross-faded over a fraction
/// of a period. Because the jump is one period of the voice, the splice lands on the same point
/// of the waveform and is not heard as a grain. The head never sits more than one period behind
/// the input (half a period on average, 1–5 ms for most voices) and rests at `baseDelay`
/// (about 0.5 ms) when nothing is corrected, which is the delay it reports. No look-ahead, no
/// block of its own: it works sample by sample at any I/O buffer, 64 samples included.
struct PeriodShifter {
    let lineL = DelayLine(), lineR = DelayLine()
    private(set) var baseDelay: Int = 25
    private var delay: Float = 25
    private var ratio: Float = 1
    /// The read head being faded out after a jump (its delay), and how far the fade is.
    private var fromDelay: Float = 0
    private var fadeLeft = 0
    private var fadeLength = 1
    private var fallbackPeriod: Float = 240
    private var maxPeriod: Float = 1200
    private var quiet = 0
    private var sampleRate: Double = 48000

    mutating func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        lineL.prepare(maxSeconds: 0.06, sampleRate: sampleRate); lineR.prepare(maxSeconds: 0.06, sampleRate: sampleRate)
        baseDelay = Int(0.0005 * sampleRate) + 1
        fallbackPeriod = Float(0.005 * sampleRate)
        maxPeriod = Float(0.025 * sampleRate)
        reset()
    }
    mutating func reset() { lineL.reset(); lineR.reset(); delay = Float(baseDelay); fadeLeft = 0; ratio = 1; quiet = 0 }
    mutating func set(semitones: Float) { ratio = powf(2, semitones / 12) }

    /// One stereo sample. `period` is the sung period in samples (0 = none found).
    @inline(__always) mutating func process(_ l: Float, _ r: Float, period: Float) -> (Float, Float) {
        lineL.push(l); lineR.push(r)
        // Silence: the head goes home (nothing to hear, so no fade needed).
        if abs(l) + abs(r) < 1e-5 { quiet += 1 } else { quiet = 0 }
        if quiet > 256 && fadeLeft == 0 { delay = Float(baseDelay) }
        delay += 1 - ratio
        if fadeLeft > 0 { fromDelay += 1 - ratio }
        let base = Float(baseDelay)
        let p = period > 8 ? min(period, maxPeriod) : fallbackPeriod
        if fadeLeft == 0 && (delay < base || delay > base + p) {
            // Jump back by whole periods to the band [base, base + period].
            fromDelay = delay
            if delay < base { delay += p * (((base - delay) / p).rounded(.up)) }
            else { delay -= p * (((delay - base - p) / p).rounded(.up)) }
            delay = max(base, delay)
            fadeLength = max(16, Int(min(p * 0.5, Float(0.0015 * sampleRate))))
            fadeLeft = fadeLength
        }
        var outL = lineL.read(delay), outR = lineR.read(delay)
        if fadeLeft > 0 {
            let t = Float(fadeLeft) / Float(fadeLength)          // 1 → 0 across the fade
            let w = 0.5 - 0.5 * cosf(.pi * t)                     // the old head's weight
            let from = max(1, fromDelay)
            outL = outL * (1 - w) + lineL.read(from) * w
            outR = outR * (1 - w) + lineR.read(from) * w
            fadeLeft -= 1
        }
        return (outL, outR)
    }
}
