// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Live pitch correction: the parts TUNE (500-series) and PITCHLINE (stock Audio FX) share
//
//   PitchTracker     YIN on the newest samples, a reading every 5.3 ms, the same at every
//                    sample rate from 44.1 to 192 kHz.
//   PitchCorrector   the decisions: which note of the key the voice is nearest, how far to pull
//                    it (AMOUNT, FLEX TUNE), how fast (SPEED, HUMANIZE), around a slow pitch centre
//                    (KEEP VIBRATO), with a reference offset (DETUNE), notes left alone, and a
//                    fixed TRANSPOSE on top.
//   PeriodShifter    the low-latency shifter (about 0.5 ms): a pitch-synchronous delay line.
//   GrainShifter     two crossfaded grains: smoother on big moves, half a grain behind.
//   FormantLPC       keeps and moves the voice's formants around any shifter (no added delay).
//
// Foundation only: tools/kit/check.sh, tools/cpu/check.sh and tools/latency/check.sh compile it.

/// A processor that follows the song's key (SONG KEY on): the engine writes the project's
/// scale mask on every graph apply (main thread, whole-word write).
protocol SongKeyFollower: AnyObject {
    var songMask: UInt16 { get set }
}

/// What a correction decides, once per hop (256 samples at 48 kHz), from a tracker it feeds. Allocation-free.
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
    /// times SPEED plus 120 ms after a quarter of a second), so short notes snap and long ones
    /// breathe, on hard tune too.
    var humanize: Float = 0
    /// 0…1: FLEX TUNE. 0 corrects every distance; higher only corrects a voice already close to
    /// the note (inside a window from 50 cents down to 5, on a curve), fading out over the same width again,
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
    /// Input samples per decision: 256 at 48 kHz, the same 5.3 ms at every rate.
    private(set) var hopSize = 256

    mutating func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        hopSize = max(1, Int((sampleRate * 256 / 48_000).rounded()))
        tracker.prepare(sampleRate: sampleRate)
        // The pitch centre: a one-pole over about 150 ms of decisions (slower than vibrato's
        // 4–7 Hz, faster than a note change).
        centreCoef = Float(exp(-Double(hopSize) / (0.15 * sampleRate)))
        reset()
    }

    mutating func reset() {
        tracker.reset(); hop = 0; correction = 0; sung = 0; target = -1; period = 0; centre = 0; voiced = false; held = 0
    }

    /// SPEED in milliseconds (0 = hard tune).
    mutating func setSpeed(milliseconds: Double) {
        speedHops = milliseconds / 1000 * sampleRate / Double(hopSize)
        coef = PitchCorrector.glide(speedHops)
    }

    /// The pitches the voice is looked for in (a voice range), in Hz.
    mutating func setRange(low: Float, high: Float) { tracker.setRange(low: low, high: high) }

    /// Semitones past the half-way point between two notes before the target changes.
    static let hysteresis: Float = 0.12

    /// The note of the scale nearest a pitch (MIDI with cents), measured from the pitch itself
    /// (rounding first sent a voice 0.6 semitone under D, in C major, to C). Halfway: the lower.
    @inline(__always) static func nearest(_ p: Float, mask: UInt16) -> Int {
        let r = max(0, min(127, Int(p.rounded())))
        guard mask != 0, mask & 0xFFF != 0xFFF else { return r }
        var best = r, bestD = Float.greatestFiniteMagnitude
        for q in max(0, r - 7)...min(127, r + 7) where mask & (1 << UInt16(q % 12)) != 0 {
            let d = abs(Float(q) - p)
            if d < bestD { bestD = d; best = q }
        }
        return best
    }

    @inline(__always) private static func glide(_ hops: Double) -> Float { hops < 0.5 ? 0 : Float(exp(-1 / hops)) }

    /// The shift to play now, in semitones (correction + TRANSPOSE).
    var shift: Float { correction + transpose }
    var hz: Float { tracker.hz }

    /// One mono sample in. Returns true when a decision was made (the shift may have moved).
    @inline(__always) mutating func push(_ mono: Float) -> Bool {
        tracker.push(mono)
        hop += 1
        guard hop >= hopSize else { return false }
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
            var nearest = PitchCorrector.nearest(heard, mask: mask)
            // Hysteresis: a voice right between two notes stays on the one it was on until it is
            // 12 cents past the half-way point (no warble flipping between notes at the edge).
            if target >= 0, nearest != target, mask & (1 << UInt16(target % 12)) != 0,
               abs(heard - Float(target)) < abs(heard - Float(nearest)) + 2 * PitchCorrector.hysteresis {
                nearest = target
            }
            if bypass & (1 << UInt16(nearest % 12)) != 0 {
                target = -1; held = 0
            } else {
                if nearest == target { held += 1 } else { held = 0 }
                target = nearest
                let distance = Float(nearest) - heard
                var weight = amount
                if flex > 0 {
                    // FLEX TUNE: full correction inside the window, none at twice its width. The
                    // window narrows on a curve (50 cents at 0, 30 at 25 %, 16 at 50 %, 5 at 100 %)
                    // so the whole knob is heard, not only its top half.
                    let open = 1 - flex
                    let window = 0.05 + 0.45 * open * open
                    let off = abs(distance)
                    if off > window { weight *= max(0, 1 - (off - window) / window) }
                }
                goal = distance * weight
            }
        } else {
            voiced = false; sung = 0; target = -1; period = 0; held = 0
        }
        var c = coef
        if humanize > 0 && held > 0 {
            // HUMANIZE: short notes take SPEED, held notes ease off to a slower speed over a quarter
            // of a second (up to five times SPEED plus 120 ms), so a sustain keeps its natural
            // movement. It works on hard tune too: the note still snaps, the sustain relaxes.
            let heldSeconds = Double(held * hopSize) / sampleRate
            let ramp = Double(humanize) * min(1, heldSeconds / 0.25)
            // The added slowness grows with the square of the knob, so it builds evenly to the top.
            let relaxedHops = 0.12 * sampleRate / Double(hopSize)
            c = PitchCorrector.glide(speedHops * (1 + 4 * ramp) + relaxedHops * ramp * ramp)
        }
        correction = goal + c * (correction - goal)
    }
}

/// Allocation-free monophonic pitch tracker. Feed samples; read `hz` (0 = unvoiced).
///
/// The input is averaged down to an analysis rate near 24 kHz (pairs at 44.1 / 48 kHz, fours at
/// 88.2 / 96, eights at 176.4 / 192), so the window, the hop and the lowest pitch found are the
/// same at every sample rate. YIN in two passes, every 128 analysis samples (about 5.3 ms, one
/// reading per correction decision), always on the NEWEST samples of the window (each compared
/// with the samples one period before), integrated over a little more than the longest period
/// of the voice range (8 ms for a soprano, 27 ms for the full 40 Hz range):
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
    /// Input samples summed toward the next analysis sample, and how many.
    private var acc: Float = 0
    private var accCount = 0
    /// Input samples per analysis sample (2 at 44.1 / 48 kHz … 8 at 176.4 / 192 kHz).
    private var decimation = 2
    private var halfRate: Double = 24000
    private(set) var hz: Float = 0
    private(set) var confidence: Float = 0
    /// Half-rate samples analysed (the coarse pass reads half as many).
    static let windowSize = 1280
    /// Analysis samples between readings: 128 (about 5.3 ms), one fresh reading per correction decision.
    static let analysisHop = 128
    /// Quarter-rate integration window and the widest lags: 1,200 Hz … 40 Hz at 12 kHz.
    static let coarseN = 320
    static let minLag = 10, maxLag = 300
    /// The lags searched (a voice range narrows them: fewer octave mistakes, less work).
    private var lowLag = PitchTracker.minLag, highLag = PitchTracker.maxLag
    private var rangeHz: (low: Float, high: Float) = (40, 1200)
    /// The coarse and fine integration windows in use (quarter and half rate; the fine one is
    /// always twice the coarse, the same span of time).
    private var coarseLen = PitchTracker.coarseN

    mutating func prepare(sampleRate: Double) {
        decimation = PitchTracker.decimation(sampleRate)
        halfRate = sampleRate / Double(decimation)
        ring = [Float](repeating: 0, count: PitchTracker.windowSize)
        window = [Float](repeating: 0, count: PitchTracker.windowSize)
        quarter = [Float](repeating: 0, count: PitchTracker.windowSize / 2)
        diff = [Float](repeating: 0, count: PitchTracker.maxLag + 2)
        fill = 0; hop = 0; ringPos = 0; hz = 0; confidence = 0; acc = 0; accCount = 0
        setRange(low: rangeHz.low, high: rangeHz.high)
    }

    /// The pitches looked for, in Hz (a voice range). Clamped to the widest, 40 … 1,200 Hz at 48 kHz.
    mutating func setRange(low: Float, high: Float) {
        rangeHz = (low, high)
        let quarterRate = Float(halfRate / 2)
        lowLag = max(PitchTracker.minLag, min(PitchTracker.maxLag - 1, Int((quarterRate / max(high, 1)).rounded(.down))))
        highLag = max(lowLag + 1, min(PitchTracker.maxLag, Int((quarterRate / max(low, 1)).rounded(.up))))
        // Integrate over a little more than the longest period looked for: a high voice is heard
        // in 8 ms, a bass in about 20 ms, the full 40 Hz range in 27 ms.
        coarseLen = min(PitchTracker.coarseN, max(96, highLag + highLag / 4))
    }

    mutating func reset() { fill = 0; hop = 0; hz = 0; confidence = 0; acc = 0; accCount = 0 }

    /// Input samples per analysis sample: the power of two that brings the rate nearest 24 kHz.
    static func decimation(_ sampleRate: Double) -> Int {
        var d = 2
        while Double(d * 2) * 24_000 <= sampleRate * 1.25 { d *= 2 }
        return d
    }

    /// One sample in at the full rate (averaged down to the analysis rate).
    @inline(__always) mutating func push(_ x: Float) {
        acc += x
        accCount += 1
        guard accCount >= decimation else { return }
        let sample = acc / Float(decimation)
        acc = 0; accCount = 0
        let size = PitchTracker.windowSize
        ring[ringPos] = sample
        ringPos += 1; if ringPos >= size { ringPos = 0 }
        if fill < size { fill += 1 }
        hop += 1
        if hop >= PitchTracker.analysisHop && fill == size {
            hop = 0
            // Unroll the ring into the linear window once per hop.
            for i in 0..<size { var k = ringPos + i; if k >= size { k -= size }; window[i] = ring[k] }
            analyse()
        }
    }

    private mutating func analyse() {
        let qn = coarseLen, minLag = lowLag, maxLag = highLag
        for j in 0..<(PitchTracker.windowSize / 2) { quarter[j] = (window[2 * j] + window[2 * j + 1]) * 0.5 }
        var energy: Float = 0
        for i in (PitchTracker.windowSize / 2 - qn)..<(PitchTracker.windowSize / 2) { energy += quarter[i] * quarter[i] }
        guard energy > 1e-5 * Float(qn) else { hz = 0; confidence = 0; return }
        // Coarse: YIN's cumulative mean normalised difference.
        var running: Float = 0
        diff[0] = 1
        var bestLag = 0
        var bestValue: Float = 1
        // The newest `qn` samples against those `tau` before them: the decision hears the voice as
        // it is now (comparing the oldest part of the window heard every change ~50 ms late).
        let qEnd = PitchTracker.windowSize / 2 - qn
        quarter.withUnsafeBufferPointer { q in
            // d(τ) = Σa² + Σb(τ)² − 2·Σa·b(τ): the cross term eight lanes at a time
            // (VectorOps.dot), the shifted energy carried from one lag to the next.
            guard let base = q.baseAddress else { return }
            let a = base + qEnd
            let ea = Double(VectorOps.dot(a, a, count: qn))
            var eb = Double(VectorOps.dot(a - 1, a - 1, count: qn))
            for tau in 1...maxLag {
                if tau > 1 {
                    let enter = Double(q[qEnd - tau]), leave = Double(q[qEnd - tau + qn])
                    eb += enter * enter - leave * leave
                }
                let d = Float(max(0, ea + eb - 2 * Double(VectorOps.dot(a, a - tau, count: qn))))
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
        let fn = 2 * coarseLen, fEnd = PitchTracker.windowSize - fn, top = fEnd - 1
        func fine(_ tau: Int) -> Float {
            window.withUnsafeBufferPointer { w in
                var d: Float = 0
                for i in fEnd..<(fEnd + fn) { let e = w[i] - w[i - tau]; d += e * e }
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
        baseDelay = PeriodShifter.baseDelay(sampleRate)
        fallbackPeriod = Float(0.005 * sampleRate)
        maxPeriod = Float(0.025 * sampleRate)
        reset()
    }
    mutating func reset() { lineL.reset(); lineR.reset(); delay = Float(baseDelay); fadeLeft = 0; ratio = 1; quiet = 0 }
    /// Where the read head rests: about 0.5 ms behind the input at any sample rate.
    static func baseDelay(_ sampleRate: Double) -> Int { Int(0.0005 * sampleRate) + 1 }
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

/// Granular pitch shifter (NOTE, SHIFT, TUNE's studio path, PITCHLINE's LOW LATENCY and HIGH
/// QUALITY modes): two grains reading a delay line at a sweeping rate, crossfaded.
struct GrainShifter {
    let line = DelayLine()
    private var phase: Float = 0
    private var grain: Float = 2048
    private var ratio: Float = 1
    private let grainSeconds: Double
    init(grainSeconds: Double = 0.04) { self.grainSeconds = grainSeconds }
    mutating func prepare(sampleRate: Double) {
        line.prepare(maxSeconds: 0.1, sampleRate: sampleRate)
        // A whole, even number of samples: the resting tap sits exactly half a grain back, so an
        // unshifted sound comes out whole (not smeared between two samples) at every rate.
        grain = Float(GrainShifter.samples(grainSeconds: grainSeconds, sampleRate: sampleRate))
    }
    static func samples(grainSeconds: Double, sampleRate: Double) -> Int { 2 * Int(sampleRate * grainSeconds / 2) }
    mutating func set(semitones: Float) { ratio = powf(2, semitones / 12) }
    mutating func reset() { line.reset(); phase = 0 }
    /// Average delay: the two read heads sit half a grain apart and swap at the crossfade, so
    /// the output is half a grain (plus the one-sample read) behind the input.
    var latency: Int { Int(grain / 2) + 1 }
    /// The same, before a shifter is prepared (delay compensation for a mode not playing yet).
    static func latency(grainSeconds: Double, sampleRate: Double) -> Int { samples(grainSeconds: grainSeconds, sampleRate: sampleRate) / 2 + 1 }
    @inline(__always) mutating func process(_ x: Float) -> Float {
        line.push(x)
        // The read head moves at (1 - ratio): behind the write head for up-shifts, sawtooth.
        phase += (1 - ratio)
        if phase >= grain { phase -= grain } else if phase < 0 { phase += grain }
        let d1 = phase + 2, d2 = phase + 2 + grain / 2
        let a = line.read(d1 > grain ? d1 - grain : d1), c = line.read(d2 > grain ? d2 - grain : d2)
        // Raised-cosine crossfade. Each tap must be silent where its read point wraps (tap a
        // at phase 0, tap c at half a grain), so a's weight is w and c's is 1 − w.
        let w = Float(0.5 - 0.5 * cosf(2 * .pi * (phase / grain)))
        return a * w + c * (1 - w)
    }
}

/// Keeps (and moves) a voice's formants around any pitch shifter: PITCHLINE MODERN's FORMANT.
///
/// Linear prediction, a few hundred times a second, on the sound going into the shifter: its
/// inverse filter A(z) flattens the voice (`whiten`: the formants come off, the pitch stays), the
/// shifter moves the flat sound, and 1 / A(z) puts the formants back (`color`). Nothing waits for
/// the future, so it adds no delay and works in LIVE. FORMANT SHIFT reads the analysis window at a
/// different speed (faster = the formants a factor higher: a smaller, brighter voice; slower =
/// lower: bigger, darker), so the formants move on their own while the note stays where it is.
/// The colouring filter uses the analysis from as long ago as the shifter's own delay, so the
/// formants line up with the sound they came from. Allocation-free after `prepare`.
final class FormantLPC {
    private(set) var order = 24
    /// Formant shift as a frequency factor (1 = kept as sung; 2 = an octave up).
    var factor: Float = 1
    /// Samples between whitening and colouring (the shifter's delay): each sample is coloured
    /// with the envelope it was whitened with.
    var colourDelay = 0
    private var hopSize = 256
    private var hop = 0
    private var windowLength = 960
    private var ringSize = 1
    private var ring: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var w = 0
    private var window: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var frame: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var r: UnsafeMutablePointer<Double> = .allocate(capacity: 1)
    private var lagWindow: [Double] = [1]
    /// Bandwidth widening per tap (0.985 at 48 kHz: the same width in Hz at every rate).
    private var widen = 0.985
    private var work: UnsafeMutablePointer<Double> = .allocate(capacity: 1)
    private var next: UnsafeMutablePointer<Double> = .allocate(capacity: 1)
    /// The whitening filter's taps a[1…order] (A(z) = 1 + Σ a_i z^-i).
    private var whitenTaps: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    /// The colouring filters by age: `history` sets of `order` taps and their gains.
    static let history = 32
    private var colourTaps: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var colourGain: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var newest = 0
    /// When each colouring set took over (input sample count), and the set colouring now.
    private var setStart: UnsafeMutablePointer<Int> = .allocate(capacity: 1)
    private var colourSet = 0
    private var samplesIn = 0
    /// Level match: the voice going in and the coloured voice coming out (mean squares over
    /// about 30 ms; peaks with a 50 ms release going in, 5 ms coming out). The coloured voice
    /// keeps the singer's loudness and never peaks above 1.5 times what went in (a note's first
    /// envelope can be sharp).
    private var meanIn: Float = 0, meanOut: Float = 0, peakIn: Float = 0, peakOut: Float = 0
    private var meanCoef: Float = 0.001, peakRelease: Float = 0.9996, limitRelease: Float = 0.996
    /// Past inputs (whitening) and past outputs (colouring) per side, newest first from `pos`:
    /// each written twice (at pos and pos + order) so the newest `order` are always in one run.
    private var pastInL: UnsafeMutablePointer<Float> = .allocate(capacity: 1), pastInR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var pastOutL: UnsafeMutablePointer<Float> = .allocate(capacity: 1), pastOutR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var posIn = 0, posOut = 0
    private var prepared = false

    deinit { free() }

    private func free() {
        guard prepared else { return }
        for p in [ring, window, frame, whitenTaps, colourTaps, colourGain, pastInL, pastInR, pastOutL, pastOutR] { p.deallocate() }
        r.deallocate(); work.deallocate(); next.deallocate(); setStart.deallocate()
    }

    /// Main thread (or before the first block).
    func prepare(sampleRate: Double) {
        free()
        order = sampleRate > 60_000 ? 32 : 24
        // A new envelope every ~5.3 ms over a 20 ms window (the analysis hop, at any rate).
        hopSize = max(1, Int((sampleRate * 256 / 48_000).rounded()))
        meanCoef = Float(1 - exp(-1 / (0.03 * sampleRate)))
        peakRelease = Float(exp(-1 / (0.05 * sampleRate)))
        limitRelease = Float(exp(-1 / (0.005 * sampleRate)))
        windowLength = max(64, Int(sampleRate * 0.02))
        // The window read at up to twice the speed (FORMANT SHIFT +12) plus room to interpolate.
        ringSize = windowLength * 2 + 4
        ring = .allocate(capacity: ringSize); ring.initialize(repeating: 0, count: ringSize)
        window = .allocate(capacity: windowLength)
        for i in 0..<windowLength { window[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * (Double(i) + 0.5) / Double(windowLength))) }
        frame = .allocate(capacity: windowLength); frame.initialize(repeating: 0, count: windowLength)
        lagWindow = (0...order).map { k in exp(-0.5 * pow(2 * Double.pi * 80 * Double(k) / sampleRate, 2)) }
        widen = pow(0.985, 48_000 / sampleRate)
        r = .allocate(capacity: order + 1); work = .allocate(capacity: order + 1); next = .allocate(capacity: order + 1)
        whitenTaps = .allocate(capacity: order); whitenTaps.initialize(repeating: 0, count: order)
        colourTaps = .allocate(capacity: order * FormantLPC.history); colourTaps.initialize(repeating: 0, count: order * FormantLPC.history)
        colourGain = .allocate(capacity: FormantLPC.history); colourGain.initialize(repeating: 1, count: FormantLPC.history)
        setStart = .allocate(capacity: FormantLPC.history); setStart.initialize(repeating: 0, count: FormantLPC.history)
        pastInL = .allocate(capacity: 2 * order); pastInR = .allocate(capacity: 2 * order)
        pastOutL = .allocate(capacity: 2 * order); pastOutR = .allocate(capacity: 2 * order)
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        ring.update(repeating: 0, count: ringSize); w = 0; hop = 0
        whitenTaps.update(repeating: 0, count: order)
        colourTaps.update(repeating: 0, count: order * FormantLPC.history)
        colourGain.update(repeating: 1, count: FormantLPC.history)
        for p in [pastInL, pastInR, pastOutL, pastOutR] { p.update(repeating: 0, count: 2 * order) }
        setStart.update(repeating: 0, count: FormantLPC.history)
        posIn = 0; posOut = 0; newest = 0; colourSet = 0; samplesIn = 0
        meanIn = 0; meanOut = 0; peakIn = 0; peakOut = 0
    }

    /// The sound going into the shifter (mono), one sample. Re-analyses once per hop.
    @inline(__always) func analyse(_ mono: Float) {
        ring[w] = mono
        w += 1; if w >= ringSize { w = 0 }
        samplesIn += 1
        meanIn += (mono * mono - meanIn) * meanCoef
        peakIn = max(abs(mono), peakIn * peakRelease)
        hop += 1
        if hop >= hopSize { hop = 0; update() }
    }

    /// x → the flat excitation, per side.
    @inline(__always) func whiten(_ l: Float, _ r: Float) -> (Float, Float) {
        let el = l + VectorOps.dot(whitenTaps, pastInL + posIn, count: order)
        let er = r + VectorOps.dot(whitenTaps, pastInR + posIn, count: order)
        posIn -= 1; if posIn < 0 { posIn = order - 1 }
        pastInL[posIn] = l; pastInR[posIn] = r
        pastInL[posIn + order] = l; pastInR[posIn + order] = r
        return (el, er)
    }

    /// The (shifted) excitation → the voice with its formants (kept, or moved by `factor`).
    @inline(__always) func color(_ el: Float, _ er: Float) -> (Float, Float) {
        // Move on to the next set once the sample now leaving the shifter was whitened with it.
        let due = samplesIn - colourDelay
        while colourSet != newest {
            let n = (colourSet + 1) % FormantLPC.history
            guard setStart[n] <= due else { break }
            colourSet = n
        }
        let taps = colourTaps + colourSet * order
        let g = colourGain[colourSet]
        var yl = el * g - VectorOps.dot(taps, pastOutL + posOut, count: order)
        var yr = er * g - VectorOps.dot(taps, pastOutR + posOut, count: order)
        if !(yl.isFinite && yr.isFinite) || abs(yl) > 64 || abs(yr) > 64 {
            // Never ring away: start the colouring clean.
            pastOutL.update(repeating: 0, count: 2 * order); pastOutR.update(repeating: 0, count: 2 * order)
            yl = 0; yr = 0
        }
        posOut -= 1; if posOut < 0 { posOut = order - 1 }
        pastOutL[posOut] = yl; pastOutR[posOut] = yr
        pastOutL[posOut + order] = yl; pastOutR[posOut + order] = yr
        // The level heard leaves out what the peak limit takes off (a sharp first envelope).
        let mono = min(abs(yl + yr) * 0.5, peakIn * 1.5)
        meanOut += (mono * mono - meanOut) * meanCoef
        peakOut = max(abs(yl + yr) * 0.5, peakOut * limitRelease)
        var gain = meanOut > 1e-12 ? min(max((meanIn / meanOut).squareRoot(), 0.5), 2) : 1
        if peakOut * gain > peakIn * 1.5 { gain = peakIn * 1.5 / max(peakOut, 1e-9) }
        return (yl * gain, yr * gain)
    }

    /// One analysis: the whitening filter from the window as heard, the colouring filter from the
    /// window read `factor` times faster (formants that much higher).
    private func update() {
        guard let flat = predictor(speed: 1, into: whitenTaps) else { return }
        newest = (newest + 1) % FormantLPC.history
        if newest == colourSet { colourSet = (colourSet + 1) % FormantLPC.history }   // never overrun
        setStart[newest] = samplesIn
        let taps = colourTaps + newest * order
        if factor == 1 {
            taps.update(from: whitenTaps, count: order)
            colourGain[newest] = 1
        } else if let moved = predictor(speed: factor, into: taps) {
            // Same loudness: the moved envelope's error power against the kept one's.
            colourGain[newest] = Float((moved / flat).squareRoot())
        } else {
            taps.update(from: whitenTaps, count: order)
            colourGain[newest] = 1
        }
    }

    /// Linear prediction (autocorrelation + Levinson–Durbin, 0.985 bandwidth widening) of the
    /// newest window read at `speed`; writes the taps, returns the error power (nil = silence).
    private func predictor(speed: Float, into taps: UnsafeMutablePointer<Float>) -> Double? {
        let n = windowLength
        // Newest sample at the window's end; the window reaches back n · speed samples.
        let span = Float(n - 1) * speed
        for i in 0..<n {
            let back = span - Float(i) * speed          // samples behind the newest
            let b0 = Int(back)
            let f = back - Float(b0)
            var i0 = w - 1 - b0; if i0 < 0 { i0 += ringSize }
            var i1 = i0 - 1; if i1 < 0 { i1 += ringSize }
            frame[i] = (ring[i0] + (ring[i1] - ring[i0]) * f) * window[i]
        }
        for lag in 0...order { r[lag] = Double(VectorOps.dot(frame + lag, frame, count: n - lag)) }
        guard r[0] > 1e-9 * Double(n) else { return nil }
        // A floor of white noise 30 dB down and a lag window (about 80 Hz): the envelope stays
        // smooth over single harmonics, so a pure tone never makes a needle-sharp colouring filter.
        r[0] *= 1.001
        for lag in 1...order { r[lag] *= lagWindow[lag] }
        var err = r[0]
        for i in 0...order { work[i] = 0 }
        work[0] = 1
        for i in 1...order {
            var acc = r[i]
            for j in 1..<i { acc += work[j] * r[i - j] }
            let k = -acc / err
            guard abs(k) < 1 else { return nil }
            for j in 0...order { next[j] = work[j] }
            for j in 1..<i { next[j] = work[j] + k * work[i - j] }
            next[i] = k
            for j in 0...order { work[j] = next[j] }
            err *= 1 - k * k
        }
        var g = 1.0
        for i in 1...order { g *= widen; taps[i - 1] = Float(work[i] * g) }
        return max(err, 1e-12)
    }
}
