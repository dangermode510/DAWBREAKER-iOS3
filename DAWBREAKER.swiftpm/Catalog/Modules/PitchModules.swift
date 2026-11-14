// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TUNE (vocal pitch correction) · TUNER
//
// A real-time pitch tracker (YIN, a quarter-rate search refined at half rate) finds the sung
// note; TUNE pulls it to the nearest note of the chosen key at the chosen speed through the
// grain shifter (or the low-latency period shifter); TUNER just shows the note and cents on its
// face. The tracker, the decisions and the low-latency shifter are in Engine/PitchCorrection.swift,
// shared with PITCHLINE (the stock Audio FX pitch correction).

final class TuneModule: ModuleBase, SongKeyFollower {
    enum I { static let root = 0, scale = 1, speed = 2, amount = 3, followKey = 4, mix = 5, latency = 6 }
    /// LATENCY: AUTO = the low-latency shifter while the track is monitored with Low Latency
    /// Mode on (recording through it), the studio shifter otherwise; LOW = always low latency;
    /// STUDIO = always the studio shifter (smoothest on big moves, about 10 ms behind).
    static let latencyNames = ["AUTO", "LOW", "STUDIO"]
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tune", displayName: "TUNE", subtitle: "Vocal pitch correction", category: .pitch,
        searchTags: ["pitch correction", "tune", "vocal", "vocoder effect", "hard tune"],
        parameters: [.steps("tune.root", label: "KEY", names: MusicalKey.noteNames, defaultIndex: 0),
                     .steps("tune.scale", label: "SCALE", names: MusicScale.all.map { $0.name }, defaultIndex: 0),
                     .ms("tune.speed", "SPEED", 0, 400, 20, log: false), .pct("tune.amount", "AMOUNT", 100),
                     .toggle("tune.followkey", label: "SONG KEY", defaultOn: true), .pct("tune.mix", "MIX", 100),
                     .steps("tune.latency", label: "LATENCY", names: TuneModule.latencyNames, defaultIndex: 0)],
        dryWetIsCorrelated: true, make: { TuneModule(descriptor: TuneModule.descriptor) })
    /// The tracker and the note decisions (Engine/PitchCorrection.swift, shared with PITCHLINE).
    private var corrector = PitchCorrector()
    // 20 ms grains (two periods of a 100 Hz voice; corrections are small shifts, so the short
    // grain is clean): the shifter runs about 10 ms behind, half of the 40 ms grain it had.
    private var shifter = GrainShifter(grainSeconds: TuneModule.grainSeconds)
    private var shifterR = GrainShifter(grainSeconds: TuneModule.grainSeconds)
    static let grainSeconds = 0.02
    // MIX blends the input back in: delayed by the shifter's own delay so the blend never combs.
    private let dryL = DelayLine(), dryR = DelayLine()
    /// Set by the engine from the project's key (SONG KEY on).
    var songMask: UInt16 = 0
    /// Set by the engine (main thread, whole-word write): this track is monitored with Low
    /// Latency Mode on, so LATENCY AUTO uses the low-latency shifter.
    var lowLatencyWanted = false
    private var live = PeriodShifter()
    private var mixRamp = GainRamp()
    /// The path the last render used (switching resets the other one).
    private var wasLow = false
    /// LATENCY as the project has it (0 AUTO, 1 LOW, 2 STUDIO), set by the engine with the
    /// rest of the graph (main thread, whole-word write) so the reported delay and the delay
    /// compensation always agree with the path that plays.
    var latencyChoice = 0
    /// The low-latency shifter is the one playing (LATENCY LOW, or AUTO while monitoring).
    var lowLatency: Bool {
        switch latencyChoice {
        case 1: return true
        case 2: return false
        default: return lowLatencyWanted
        }
    }
    override var latencySamples: Int { lowLatency ? live.baseDelay - 1 : shifter.latency }
    override func setup() {
        corrector.prepare(sampleRate: sampleRate); shifter.prepare(sampleRate: sampleRate); shifterR.prepare(sampleRate: sampleRate)
        live.prepare(sampleRate: sampleRate)
        dryL.prepare(maxSeconds: TuneModule.grainSeconds, sampleRate: sampleRate); dryR.prepare(maxSeconds: TuneModule.grainSeconds, sampleRate: sampleRate)
    }
    override func update() {
        corrector.mask = on(I.followKey) && songMask != 0 ? songMask : MusicScale.all[min(step(I.scale), MusicScale.all.count - 1)].mask(root: step(I.root))
        // SPEED 0 is hard tune: the note snaps at once (the robotic effect). Otherwise the
        // correction glides over SPEED milliseconds.
        corrector.setSpeed(milliseconds: Double(p(I.speed)))
        mixRamp.set(MixLaw.wet(p(I.mix) / 100))
    }
    override func reset() { super.reset(); corrector.reset(); shifter.reset(); shifterR.reset(); live.reset(); dryL.reset(); dryR.reset(); mixRamp.snap() }
    override func render(_ b: StereoBlock) {
        mixRamp.begin(frames: b.frames)
        corrector.amount = p(I.amount) / 100
        let low = lowLatency
        if low != wasLow {
            // Switching paths: the one coming in starts clean.
            if low { live.reset() } else { shifter.reset(); shifterR.reset() }
            dryL.reset(); dryR.reset()
            wasLow = low
        }
        if low { renderLowLatency(b); return }
        let dryDelay = shifter.latency + 1      // read(d) after push is d − 1 back
        for i in 0..<b.frames {
            if corrector.push((b.left[i] + b.right[i]) * 0.5) {
                shifter.set(semitones: corrector.shift); shifterR.set(semitones: corrector.shift)
            }
            dryL.push(b.left[i]); dryR.push(b.right[i])
            let mix = mixRamp.next()
            b.left[i] = lerp(dryL.readInt(dryDelay), shifter.process(b.left[i]), mix)
            b.right[i] = lerp(dryR.readInt(dryDelay), shifterR.process(b.right[i]), mix)
        }
        gainReductionDB = 0
        detectedHz = corrector.hz
    }

    /// The low-latency path: the same tracker and decisions, the period shifter instead of grains.
    private func renderLowLatency(_ b: StereoBlock) {
        let dryDelay = live.baseDelay           // read(d) after push is d − 1 back
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            if corrector.push((l + r) * 0.5) { live.set(semitones: corrector.shift) }
            let (wl, wr) = live.process(l, r, period: corrector.period)
            dryL.push(l); dryR.push(r)
            let mix = mixRamp.next()
            b.left[i] = lerp(dryL.readInt(dryDelay), wl, mix)
            b.right[i] = lerp(dryR.readInt(dryDelay), wr, mix)
        }
        gainReductionDB = 0
        detectedHz = corrector.hz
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
