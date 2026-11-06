// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TUNE (vocal pitch correction) · TUNER
//
// A real-time pitch tracker (YIN difference function on a half-rate window) finds the sung
// note; TUNE pulls it to the nearest note of the chosen key at the chosen speed through the
// grain shifter; TUNER just shows the note and cents on its face. No formant preservation
// yet (that is the VOXFORM entry, still planned), so hard settings sound like the classic
// effect rather than a transparent fix — which is what most people want it for anyway.

/// Allocation-free monophonic pitch tracker. Feed samples; read `hz` (0 = unvoiced).
struct PitchTracker {
    private var ring: [Float] = []
    private var ringPos = 0
    private var window: [Float] = []
    private var diff: [Float] = []
    private var fill = 0
    private var hop = 0
    private var hopCount = 0
    private var half: Float = 0
    private var haveHalf = false
    private var halfRate: Double = 24000
    private(set) var hz: Float = 0
    private(set) var confidence: Float = 0
    private let windowSize = 1024
    private let minLag = 20, maxLag = 400          // 1200 Hz … 60 Hz at 24 kHz

    mutating func prepare(sampleRate: Double) {
        halfRate = sampleRate / 2
        ring = [Float](repeating: 0, count: windowSize)
        window = [Float](repeating: 0, count: windowSize)
        diff = [Float](repeating: 0, count: maxLag + 1)
        fill = 0; hop = 0; ringPos = 0; hz = 0
    }

    mutating func reset() { fill = 0; hop = 0; hz = 0; confidence = 0 }

    /// One sample in at full rate (pairs are averaged to half rate).
    @inline(__always) mutating func push(_ x: Float) {
        if !haveHalf { half = x; haveHalf = true; return }
        haveHalf = false
        let s = (half + x) * 0.5
        ring[ringPos] = s
        ringPos += 1; if ringPos >= windowSize { ringPos = 0 }
        if fill < windowSize { fill += 1 }
        hop += 1
        if hop >= 256 && fill == windowSize {
            hop = 0
            // Unroll the ring into the linear window once per hop.
            for i in 0..<windowSize { var k = ringPos + i; if k >= windowSize { k -= windowSize }; window[i] = ring[k] }
            analyse()
        }
    }

    private mutating func analyse() {
        // YIN: d(tau) = sum (x[i] - x[i+tau])^2 over the first half of the window.
        let n = windowSize / 2
        var energy: Float = 0
        for i in 0..<n { energy += window[i] * window[i] }
        guard energy > 1e-5 * Float(n) else { hz = 0; confidence = 0; return }
        var running: Float = 0
        diff[0] = 1
        var bestLag = 0
        var bestValue: Float = 1
        for tau in 1...maxLag {
            var d: Float = 0
            window.withUnsafeBufferPointer { w in
                for i in 0..<n { let e = w[i] - w[i + tau]; d += e * e }
            }
            running += d
            let cmnd = running > 0 ? d * Float(tau) / running : 1      // cumulative mean normalised difference
            diff[tau] = cmnd
            if tau >= minLag && cmnd < 0.15 && bestLag == 0 {
                // First dip under the threshold: walk to its minimum.
                bestLag = tau; bestValue = cmnd
            } else if bestLag != 0 && tau == bestLag + 1 && cmnd < bestValue {
                bestLag = tau; bestValue = cmnd
            }
        }
        if bestLag == 0 {
            for tau in minLag...maxLag where diff[tau] < bestValue { bestValue = diff[tau]; bestLag = tau }
            guard bestValue < 0.4 else { hz = 0; confidence = 0; return }
        }
        // Parabolic interpolation around the lag.
        var lag = Float(bestLag)
        if bestLag > 1 && bestLag < maxLag {
            let a = diff[bestLag - 1], b = diff[bestLag], c = diff[bestLag + 1]
            let denom = a - 2 * b + c
            if abs(denom) > 1e-9 { lag += 0.5 * (a - c) / denom }
        }
        hz = Float(halfRate) / lag
        confidence = 1 - bestValue
    }
}

final class TuneModule: ModuleBase {
    enum I { static let root = 0, scale = 1, speed = 2, amount = 3, followKey = 4, mix = 5 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tune", displayName: "TUNE", subtitle: "Vocal pitch correction", category: .pitch,
        searchTags: ["autotune", "pitch correction", "tune", "vocal", "vocoder effect", "hard tune"],
        parameters: [.steps("tune.root", label: "KEY", names: MusicalKey.noteNames, defaultIndex: 0),
                     .steps("tune.scale", label: "SCALE", names: MusicScale.all.map { $0.name }, defaultIndex: 0),
                     .ms("tune.speed", "SPEED", 0, 400, 20, log: false), .pct("tune.amount", "AMOUNT", 100),
                     .toggle("tune.followkey", label: "SONG KEY", defaultOn: true), .pct("tune.mix", "MIX", 100)],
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
    override var latencySamples: Int { shifter.latency }
    override func setup() {
        tracker.prepare(sampleRate: sampleRate); shifter.prepare(sampleRate: sampleRate); shifterR.prepare(sampleRate: sampleRate)
        dryL.prepare(maxSeconds: TuneModule.grainSeconds, sampleRate: sampleRate); dryR.prepare(maxSeconds: TuneModule.grainSeconds, sampleRate: sampleRate)
    }
    override func update() {
        mask = on(I.followKey) && songMask != 0 ? songMask : MusicScale.all[min(step(I.scale), MusicScale.all.count - 1)].mask(root: step(I.root))
        // SPEED 0 is hard tune: the note snaps at once (the robotic effect). Otherwise the
        // correction glides over SPEED milliseconds.
        let hops = Double(p(I.speed)) / 1000 * sampleRate / 256
        coef = hops < 0.5 ? 0 : Float(exp(-1 / hops))
    }
    override func reset() { super.reset(); tracker.reset(); shifter.reset(); shifterR.reset(); dryL.reset(); dryR.reset(); currentShift = 0; hopCounter = 0 }
    override func render(_ b: StereoBlock) {
        let mix = p(I.mix) / 100, amount = p(I.amount) / 100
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
    private(set) var detectedHz: Float = 0
    override func publishTelemetry(into slot: inout ModuleTelemetry) { super.publishTelemetry(into: &slot); slot.detectedHz = detectedHz }
}

final class TunerModule: ModuleBase {
    enum I { static let reference = 0, mute = 1 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tuner", displayName: "TUNER", subtitle: "Chromatic tuner", category: .utility,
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
