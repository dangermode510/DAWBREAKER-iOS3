// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TUNE (vocal pitch correction) · TUNER
//
// A real-time pitch tracker (YIN, a quarter-rate search refined at half rate) finds the sung
// note; TUNE pulls it to the nearest note of the chosen key at the chosen speed through the
// grain shifter; TUNER just shows the note and cents on its face. No formant preservation
// yet (that is the VOXFORM entry, still planned), so hard settings sound like the classic
// effect rather than a transparent fix — which is what most people want it for anyway.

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
    /// Quarter-rate integration window and lags: 1,200 Hz … 40 Hz at 12 kHz.
    static let coarseN = 320
    static let minLag = 10, maxLag = 300
    /// Half-rate integration window for the fine pass.
    static let fineN = 640

    mutating func prepare(sampleRate: Double) {
        halfRate = sampleRate / 2
        ring = [Float](repeating: 0, count: PitchTracker.windowSize)
        window = [Float](repeating: 0, count: PitchTracker.windowSize)
        quarter = [Float](repeating: 0, count: PitchTracker.windowSize / 2)
        diff = [Float](repeating: 0, count: PitchTracker.maxLag + 2)
        fill = 0; hop = 0; ringPos = 0; hz = 0; confidence = 0; haveHalf = false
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
        let qn = PitchTracker.coarseN, minLag = PitchTracker.minLag, maxLag = PitchTracker.maxLag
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

/// TUNE's low-latency shifter (for singing through it live). A pitch-synchronous delay line:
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
    /// The delay the head sits at right now (samples behind the input, reading after the push).
    var currentDelay: Float { delay - 1 }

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

final class TuneModule: ModuleBase {
    enum I { static let root = 0, scale = 1, speed = 2, amount = 3, followKey = 4, mix = 5, latency = 6 }
    /// LATENCY: AUTO = the low-latency shifter while the track is monitored with Low Latency
    /// Mode on (recording through it), the studio shifter otherwise; LOW = always low latency;
    /// STUDIO = always the studio shifter (smoothest on big moves, about 10 ms behind).
    static let latencyNames = ["AUTO", "LOW", "STUDIO"]
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tune", displayName: "TUNE", subtitle: "Vocal pitch correction", category: .pitch,
        searchTags: ["autotune", "pitch correction", "tune", "vocal", "vocoder effect", "hard tune"],
        parameters: [.steps("tune.root", label: "KEY", names: MusicalKey.noteNames, defaultIndex: 0),
                     .steps("tune.scale", label: "SCALE", names: MusicScale.all.map { $0.name }, defaultIndex: 0),
                     .ms("tune.speed", "SPEED", 0, 400, 20, log: false), .pct("tune.amount", "AMOUNT", 100),
                     .toggle("tune.followkey", label: "SONG KEY", defaultOn: true), .pct("tune.mix", "MIX", 100),
                     .steps("tune.latency", label: "LATENCY", names: TuneModule.latencyNames, defaultIndex: 0)],
        dryWetIsCorrelated: false, make: { TuneModule(descriptor: TuneModule.descriptor) })
    private var tracker = PitchTracker()
    // 20 ms grains (two periods of a 100 Hz voice; corrections are small shifts, so the short
    // grain is clean): the shifter runs about 10 ms behind, half of the 40 ms grain it had.
    private var shifter = GrainShifter(grainSeconds: TuneModule.grainSeconds)
    private var shifterR = GrainShifter(grainSeconds: TuneModule.grainSeconds)
    static let grainSeconds = 0.02
    // MIX blends the input back in: delayed by the shifter's own delay so the blend never combs.
    private let dryL = DelayLine(), dryR = DelayLine()
    private var currentShift: Float = 0          // semitones, glides toward the target
    private var mask: UInt16 = 0
    private var coef: Float = 0
    /// Samples since the last pitch decision. Kept between blocks: the engine's blocks are
    /// often shorter than one 256-sample hop, so a counter reset every block never fired.
    private var hopCounter = 0
    /// Set by the engine from the project's key (SONG KEY on).
    var songMask: UInt16 = 0
    /// Set by the engine (main thread, whole-word write): this track is monitored with Low
    /// Latency Mode on, so LATENCY AUTO uses the low-latency shifter.
    var lowLatencyWanted = false
    private var live = PeriodShifter()
    /// The path the last render used (switching resets the other one).
    private var wasLow = false
    /// The low-latency shifter is the one playing (LATENCY LOW, or AUTO while monitoring).
    /// LATENCY as the project has it (0 AUTO, 1 LOW, 2 STUDIO), set by the engine with the
    /// rest of the graph (main thread, whole-word write) so the reported delay and the delay
    /// compensation always agree with the path that plays.
    var latencyChoice = 0
    var lowLatency: Bool {
        switch latencyChoice {
        case 1: return true
        case 2: return false
        default: return lowLatencyWanted
        }
    }
    override var latencySamples: Int { lowLatency ? live.baseDelay - 1 : shifter.latency }
    override func setup() {
        tracker.prepare(sampleRate: sampleRate); shifter.prepare(sampleRate: sampleRate); shifterR.prepare(sampleRate: sampleRate)
        live.prepare(sampleRate: sampleRate)
        dryL.prepare(maxSeconds: TuneModule.grainSeconds, sampleRate: sampleRate); dryR.prepare(maxSeconds: TuneModule.grainSeconds, sampleRate: sampleRate)
    }
    override func update() {
        mask = on(I.followKey) && songMask != 0 ? songMask : MusicScale.all[min(step(I.scale), MusicScale.all.count - 1)].mask(root: step(I.root))
        // SPEED 0 is hard tune: the note snaps at once (the robotic effect). Otherwise the
        // correction glides over SPEED milliseconds.
        let hops = Double(p(I.speed)) / 1000 * sampleRate / 256
        coef = hops < 0.5 ? 0 : Float(exp(-1 / hops))
    }
    override func reset() { super.reset(); tracker.reset(); shifter.reset(); shifterR.reset(); live.reset(); dryL.reset(); dryR.reset(); currentShift = 0; hopCounter = 0 }
    override func render(_ b: StereoBlock) {
        let mix = p(I.mix) / 100, amount = p(I.amount) / 100
        let low = lowLatency
        if low != wasLow {
            // Switching paths: the one coming in starts clean.
            if low { live.reset() } else { shifter.reset(); shifterR.reset() }
            dryL.reset(); dryR.reset()
            wasLow = low
        }
        if low { renderLowLatency(b, mix: mix, amount: amount); return }
        let dryDelay = shifter.latency + 1      // read(d) after push is d − 1 back
        for i in 0..<b.frames {
            let mono = (b.left[i] + b.right[i]) * 0.5
            tracker.push(mono)
            hopCounter += 1
            if hopCounter >= 256 {
                hopCounter = 0
                var target: Float = 0
                if tracker.hz > 0 && tracker.confidence > 0.5 {
                    let midi = 69 + 12 * log2f(tracker.hz / 440)
                    let nearest = Float(MusicScale.snap(Int(midi.rounded()), mask: mask))
                    target = (nearest - midi) * amount
                }
                currentShift = target + coef * (currentShift - target)
                shifter.set(semitones: currentShift); shifterR.set(semitones: currentShift)
            }
            dryL.push(b.left[i]); dryR.push(b.right[i])
            b.left[i] = lerp(dryL.readInt(dryDelay), shifter.process(b.left[i]), mix)
            b.right[i] = lerp(dryR.readInt(dryDelay), shifterR.process(b.right[i]), mix)
        }
        gainReductionDB = 0
        detectedHz = tracker.hz
    }

    /// The low-latency path: the same tracker and decisions, the period shifter instead of grains.
    private func renderLowLatency(_ b: StereoBlock, mix: Float, amount: Float) {
        let dryDelay = live.baseDelay           // read(d) after push is d − 1 back
        var period: Float = tracker.hz > 0 && tracker.confidence > 0.5 ? Float(sampleRate) / tracker.hz : 0
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            tracker.push((l + r) * 0.5)
            hopCounter += 1
            if hopCounter >= 256 {
                hopCounter = 0
                var target: Float = 0
                if tracker.hz > 0 && tracker.confidence > 0.5 {
                    let midi = 69 + 12 * log2f(tracker.hz / 440)
                    let nearest = Float(MusicScale.snap(Int(midi.rounded()), mask: mask))
                    target = (nearest - midi) * amount
                    period = Float(sampleRate) / tracker.hz
                } else {
                    period = 0
                }
                currentShift = target + coef * (currentShift - target)
                live.set(semitones: currentShift)
            }
            let (wl, wr) = live.process(l, r, period: period)
            dryL.push(l); dryR.push(r)
            b.left[i] = lerp(dryL.readInt(dryDelay), wl, mix)
            b.right[i] = lerp(dryR.readInt(dryDelay), wr, mix)
        }
        gainReductionDB = 0
        detectedHz = tracker.hz
    }
    private(set) var detectedHz: Float = 0
    override func publishTelemetry(into slot: inout ModuleTelemetry) { super.publishTelemetry(into: &slot); slot.detectedHz = detectedHz }
}

final class TunerModule: ModuleBase {
    enum I { static let reference = 0, mute = 1 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tuner", displayName: "TUNER", subtitle: "Chromatic tuner", category: .metering,
        searchTags: ["tuner", "tuning", "pitch", "guitar", "bass", "cents"],
        parameters: [.num("tuner.reference", "A =", 430, 450, 440), .toggle("tuner.mute", label: "MUTE")],
        dryWetIsCorrelated: true, make: { TunerModule(descriptor: TunerModule.descriptor) })
    private var tracker = PitchTracker()
    private(set) var detectedHz: Float = 0
    override func setup() { tracker.prepare(sampleRate: sampleRate) }
    override func reset() { super.reset(); tracker.reset() }
    override func render(_ b: StereoBlock) {
        let mute = on(I.mute)
        for i in 0..<b.frames {
            tracker.push((b.left[i] + b.right[i]) * 0.5)
            if mute { b.left[i] = 0; b.right[i] = 0 }
        }
        detectedHz = tracker.confidence > 0.5 ? tracker.hz : 0
    }
    override func publishTelemetry(into slot: inout ModuleTelemetry) {
        super.publishTelemetry(into: &slot)
        slot.detectedHz = detectedHz
        slot.referenceHz = p(I.reference)
    }
}
