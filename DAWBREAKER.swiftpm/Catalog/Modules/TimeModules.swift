// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DELAY · REVERB · MODULATION · PITCH
//
// ECHO (stereo digital delay, tempo sync), TAPE ECHO (wow, saturation, tone), SPACE (hall),
// PLATE, SPRING, ENSEMBLE (chorus), MOTION (tremolo / auto-pan), SWEEP (phaser), FLANGE,
// PULSE FX (tempo gate), NOTE (pitch shift), SHIFT (micro-pitch widener).
// Tempo-synced modules read the host clock through `HostClockBox` set at prepare time.

/// Note lengths for the SYNC steps, in beats.
let syncDivisions: [(String, Double)] = [("FREE", 0), ("1/32", 0.125), ("1/16", 0.25), ("1/16D", 0.375), ("1/8T", 1.0 / 3), ("1/8", 0.5), ("1/8D", 0.75),
                                         ("1/4T", 2.0 / 3), ("1/4", 1), ("1/4D", 1.5), ("1/2", 2), ("1 BAR", 4)]
let syncNames = syncDivisions.map { $0.0 }

/// The DAW's tempo for synced modules (set once by the engine; read on the audio thread).
enum ModuleClock {
    static weak var host: HostClockBox?
    @inline(__always) static var tempo: Double { max(20, host?.tempo ?? 120) }
}

final class EchoModule: ModuleBase {
    enum I { static let time = 0, sync = 1, feedback = 2, tone = 3, pingpong = 4, mix = 5 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.echo", displayName: "ECHO", subtitle: "Stereo delay, tempo sync", category: .delay,
        searchTags: ["delay", "echo", "ping pong", "sync", "stereo"],
        parameters: [.ms("echo.time", "TIME", 1, 2000, 375), .steps("echo.sync", label: "SYNC", names: syncNames, defaultIndex: 0),
                     .pct("echo.feedback", "FEEDBACK", 35, 0, 95), .hz("echo.tone", "TONE", 500, 20000, 6000),
                     .toggle("echo.pingpong", label: "PING PONG"), .pct("echo.mix", "MIX", 35)],
        dryWetIsCorrelated: false, make: { EchoModule(descriptor: EchoModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var tone = DAWStereoBiquad()
    private var delaySamples = SmoothedValue(0)
    override var silentTailSeconds: Double { 2.2 }
    override func setup() { dl.prepare(maxSeconds: 2.2, sampleRate: sampleRate); dr.prepare(maxSeconds: 2.2, sampleRate: sampleRate); delaySamples.configure(smoothingSeconds: 0.05, sampleRate: sampleRate) }
    override func update() {
        let sync = step(I.sync)
        let ms = sync == 0 ? Double(p(I.time)) : syncDivisions[sync].1 * 60000 / ModuleClock.tempo
        delaySamples.set(min(2.0, ms / 1000) * sampleRate)
        tone.set(.lowpass, frequency: Double(p(I.tone)), q: 0.6, sampleRate: sampleRate)
    }
    override func reset() { super.reset(); dl.reset(); dr.reset(); tone.reset(); delaySamples.snap() }
    override func render(_ b: StereoBlock) {
        let fb = p(I.feedback) / 100, mix = p(I.mix) / 100, pp = on(I.pingpong)
        for i in 0..<b.frames {
            let d = delaySamples.step()
            let tl = tone.l.process(dl.read(d)), tr = tone.r.process(dr.read(d))
            let l = b.left[i], r = b.right[i]
            if pp {
                dl.push((l + r) * 0.5 + tr * fb); dr.push(tl * fb)
            } else {
                dl.push(l + tl * fb); dr.push(r + tr * fb)
            }
            b.left[i] = lerp(l, tl, mix); b.right[i] = lerp(r, tr, mix)
        }
    }
}

final class TapeEchoModule: ModuleBase {
    enum I { static let time = 0, sync = 1, feedback = 2, wow = 3, drive = 4, mix = 5 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.tapeecho", displayName: "TAPE ECHO", subtitle: "Tape delay with wow and drive", category: .delay,
        searchTags: ["tape", "echo", "delay", "space echo", "wow", "flutter"],
        parameters: [.ms("tape.time", "TIME", 20, 1500, 420), .steps("tape.sync", label: "SYNC", names: syncNames, defaultIndex: 0),
                     .pct("tape.feedback", "REPEATS", 45, 0, 110), .pct("tape.wow", "WOW", 25), .num("tape.drive", "DRIVE", 0, 10, 3), .pct("tape.mix", "MIX", 35)],
        dryWetIsCorrelated: false, make: { TapeEchoModule(descriptor: TapeEchoModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var head = DAWStereoBiquad(), hp = DAWStereoBiquad()
    private var lfo = LFO(), lfo2 = LFO()
    private var delaySamples = SmoothedValue(0)
    override var silentTailSeconds: Double { 1.7 }
    override func setup() {
        dl.prepare(maxSeconds: 1.7, sampleRate: sampleRate); dr.prepare(maxSeconds: 1.7, sampleRate: sampleRate)
        delaySamples.configure(smoothingSeconds: 0.25, sampleRate: sampleRate)
        lfo.set(rateHz: 0.7, sampleRate: sampleRate); lfo2.set(rateHz: 6.3, sampleRate: sampleRate)
        head.set(.lowpass, frequency: 4200, q: 0.5, sampleRate: sampleRate); hp.set(.highpass, frequency: 120, q: 0.6, sampleRate: sampleRate)
    }
    override func update() {
        let sync = step(I.sync)
        let ms = sync == 0 ? Double(p(I.time)) : syncDivisions[sync].1 * 60000 / ModuleClock.tempo
        delaySamples.set(min(1.5, ms / 1000) * sampleRate)
    }
    override func reset() { super.reset(); dl.reset(); dr.reset(); head.reset(); hp.reset(); delaySamples.snap() }
    override func render(_ b: StereoBlock) {
        let fb = p(I.feedback) / 100, mix = p(I.mix) / 100, wow = p(I.wow) / 100, drive = 1 + p(I.drive) * 0.5
        let depth = Float(sampleRate) * 0.004 * wow
        for i in 0..<b.frames {
            let mod = lfo.next() * depth + lfo2.next() * depth * 0.15
            let d = max(8, delaySamples.step() + mod)
            var tl = dl.read(d), tr = dr.read(d)
            tl = head.l.process(hp.l.process(Shaper.tape(tl * drive) / drive)); tr = head.r.process(hp.r.process(Shaper.tape(tr * drive) / drive))
            let l = b.left[i], r = b.right[i]
            dl.push(l + tl * fb); dr.push(r + tr * fb)
            b.left[i] = lerp(l, tl, mix); b.right[i] = lerp(r, tr, mix)
        }
    }
}




final class EnsembleModule: ModuleBase {
    enum I { static let rate = 0, depth = 1, voices = 2, mix = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.ensemble", displayName: "ENSEMBLE", subtitle: "Chorus / ensemble", category: .modulation,
        searchTags: ["chorus", "ensemble", "wide", "modulation", "detune"],
        parameters: [.num("ensemble.rate", "RATE", 0.05, 5, 0.6), .pct("ensemble.depth", "DEPTH", 50), .steps("ensemble.voices", label: "VOICES", names: ["2", "4", "6"], defaultIndex: 1), .pct("ensemble.mix", "MIX", 50)],
        dryWetIsCorrelated: false, make: { EnsembleModule(descriptor: EnsembleModule.descriptor) })
    private let dl = DelayLine(), dr = DelayLine()
    private var lfo = LFO()
    /// Bucket-brigade ensembles band-limit their delayed voices (the BBD's clock filters):
    /// the wet is darker than the dry, which is much of the classic ensemble sound.
    private var bbd = DAWStereoBiquad()
    override func setup() {
        dl.prepare(maxSeconds: 0.06, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.06, sampleRate: sampleRate)
        bbd.set(.lowpass, frequency: min(9000, sampleRate * 0.45), q: 0.6, sampleRate: sampleRate)
    }
    override func update() { lfo.set(rateHz: Double(p(I.rate)), sampleRate: sampleRate) }
    override func reset() { super.reset(); dl.reset(); dr.reset(); bbd.reset() }
    override func render(_ b: StereoBlock) {
        let mix = p(I.mix) / 100, depth = Float(sampleRate) * 0.006 * p(I.depth) / 100, voices = [2, 4, 6][step(I.voices)]
        let center = Float(sampleRate) * 0.012
        for i in 0..<b.frames {
            dl.push(b.left[i]); dr.push(b.right[i])
            var wl: Float = 0, wr: Float = 0
            _ = lfo.next()
            for v in 0..<voices {
                let m = lfo.peek(phaseOffset: Float(v) / Float(voices))
                let d = center + m * depth + Float(v) * 37
                if v % 2 == 0 { wl += dl.read(d); wr += dr.read(d * 1.07) } else { wr += dr.read(d); wl += dl.read(d * 1.07) }
            }
            let norm = 1 / Float(voices)
            wl = bbd.l.process(wl * norm); wr = bbd.r.process(wr * norm)
            b.left[i] = lerp(b.left[i], wl, mix); b.right[i] = lerp(b.right[i], wr, mix)
        }
    }
}

final class MotionModule: ModuleBase {
    enum I { static let rate = 0, sync = 1, depth = 2, shape = 3, mode = 4 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.motion", displayName: "MOTION", subtitle: "Tremolo / auto-pan", category: .modulation,
        searchTags: ["tremolo", "auto pan", "pan", "motion", "lfo"],
        parameters: [.num("motion.rate", "RATE", 0.1, 20, 4), .steps("motion.sync", label: "SYNC", names: syncNames, defaultIndex: 0), .pct("motion.depth", "DEPTH", 60),
                     .steps("motion.shape", label: "SHAPE", names: ["SINE", "TRI", "SQUARE"], defaultIndex: 0), .steps("motion.mode", label: "MODE", names: ["TREMOLO", "PAN"], defaultIndex: 0)],
        dryWetIsCorrelated: true, make: { MotionModule(descriptor: MotionModule.descriptor) })
    private var lfo = LFO()
    override func update() {
        let sync = step(I.sync)
        let hz = sync == 0 ? Double(p(I.rate)) : ModuleClock.tempo / 60 / syncDivisions[sync].1
        lfo.set(rateHz: hz, sampleRate: sampleRate)
        lfo.shape = [.sine, .triangle, .square][step(I.shape)]
    }
    override func render(_ b: StereoBlock) {
        let depth = p(I.depth) / 100, pan = step(I.mode) == 1
        for i in 0..<b.frames {
            let m = lfo.next()
            if pan {
                let a = (m * depth + 1) * 0.25 * Float.pi
                b.left[i] *= cosf(a) * 1.414; b.right[i] *= sinf(a) * 1.414
            } else {
                let g = 1 - depth * (0.5 - m * 0.5)
                b.left[i] *= g; b.right[i] *= g
            }
        }
    }
}



final class PulseModule: ModuleBase {
    enum I { static let sync = 0, pattern = 1, smooth = 2, depth = 3 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.pulsefx", displayName: "PULSE FX", subtitle: "Tempo gate / trance gate", category: .modulation,
        searchTags: ["gate", "trance", "pulse", "rhythm", "sync", "chop"],
        parameters: [.steps("pulse.sync", label: "RATE", names: Array(syncNames.dropFirst()), defaultIndex: 1),
                     .steps("pulse.pattern", label: "PATTERN", names: ["X.X.", "XX..", "X..X", "XXX.", "X.XX", "RANDOM"], defaultIndex: 0),
                     .ms("pulse.smooth", "SMOOTH", 1, 100, 8), .pct("pulse.depth", "DEPTH", 100)],
        dryWetIsCorrelated: true, make: { PulseModule(descriptor: PulseModule.descriptor) })
    private var g: Float = 1
    private var coef: Float = 0
    private var lastStep = -1
    private var randomHeld: Float = 1
    private var rng = AudioRandom()
    /// With the transport stopped the gate keeps running at the song tempo from its own
    /// clock, as a hardware tempo gate does (it never freezes on a closed step).
    private var freeBeat: Double = 0
    private(set) var currentStep: Int = 0
    private static let patterns: [[Bool]] = [[true, false, true, false], [true, true, false, false], [true, false, false, true], [true, true, true, false], [true, false, true, true]]
    override func update() { coef = Float(exp(-1 / (Double(p(I.smooth)) / 1000 * sampleRate))) }
    override func render(_ b: StereoBlock) {
        guard let host = ModuleClock.host else { return }
        let div = syncDivisions[step(I.sync) + 1].1, depth = p(I.depth) / 100, pat = step(I.pattern)
        let framesPerBeat = sampleRate * 60 / ModuleClock.tempo
        let beat = host.playing ? host.beat : freeBeat
        for i in 0..<b.frames {
            let pos = beat + Double(i) / framesPerBeat
            let stepIndex = Int(floor(pos / div))
            if stepIndex != lastStep { lastStep = stepIndex; randomHeld = Float.random(in: 0...1, using: &rng) < 0.6 ? 1 : 0 }
            let open: Float
            if pat == 5 { open = randomHeld } else { open = PulseModule.patterns[pat][((stepIndex % 4) + 4) % 4] ? 1 : 0 }
            let target = 1 - depth * (1 - open)
            g = target + coef * (g - target)
            b.left[i] *= g; b.right[i] *= g
        }
        freeBeat = beat + Double(b.frames) / framesPerBeat
        if freeBeat > 1e6 { freeBeat = 0 }
        currentStep = ((lastStep % 16) + 16) % 16
    }
    /// The face's 16 keys follow the step the gate is on (also while stopped).
    override func publishTelemetry(into slot: inout ModuleTelemetry) { super.publishTelemetry(into: &slot); slot.readout = Float(currentStep) }
}

/// Granular pitch shifter: two grains reading a delay line at a sweeping rate, crossfaded.
struct GrainShifter {
    let line = DelayLine()
    private var phase: Float = 0
    private var grain: Float = 2048
    private var ratio: Float = 1
    private let grainSeconds: Double
    init(grainSeconds: Double = 0.04) { self.grainSeconds = grainSeconds }
    mutating func prepare(sampleRate: Double) { line.prepare(maxSeconds: 0.1, sampleRate: sampleRate); grain = Float(sampleRate * grainSeconds) }
    mutating func set(semitones: Float) { ratio = powf(2, semitones / 12) }
    mutating func reset() { line.reset(); phase = 0 }
    /// Average delay: the two read heads sit half a grain apart and swap at the crossfade, so
    /// the output is half a grain (plus the one-sample read) behind the input.
    var latency: Int { Int(grain / 2) + 1 }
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

final class NoteModule: ModuleBase {
    enum I { static let semitones = 0, cents = 1, mix = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.note", displayName: "NOTE", subtitle: "Pitch shifter", category: .pitch,
        searchTags: ["pitch", "shift", "transpose", "semitone", "octave"],
        parameters: [.num("note.semitones", "SEMITONES", -12, 12, 0), .num("note.cents", "CENTS", -100, 100, 0), .pct("note.mix", "MIX", 100)],
        dryWetIsCorrelated: false, make: { NoteModule(descriptor: NoteModule.descriptor) })
    private var gl = GrainShifter(), gr = GrainShifter()
    override func setup() { gl.prepare(sampleRate: sampleRate); gr.prepare(sampleRate: sampleRate) }
    override func update() { let st = p(I.semitones) + p(I.cents) / 100; gl.set(semitones: st); gr.set(semitones: st) }
    override func reset() { super.reset(); gl.reset(); gr.reset() }
    override func render(_ b: StereoBlock) {
        let mix = p(I.mix) / 100
        for i in 0..<b.frames {
            b.left[i] = lerp(b.left[i], gl.process(b.left[i]), mix); b.right[i] = lerp(b.right[i], gr.process(b.right[i]), mix)
        }
    }
}

final class ShiftModule: ModuleBase {
    enum I { static let detune = 0, delay = 1, mix = 2 }
    static let descriptor: ProcessorDescriptor = ProcessorDescriptor(
        typeID: "danger.shift", displayName: "SHIFT", subtitle: "Micro-pitch widener", category: .pitch,
        searchTags: ["detune", "micro pitch", "wide", "doubler", "thicken"],
        parameters: [.num("shift.detune", "DETUNE", 0, 50, 12), .ms("shift.delay", "DELAY", 0, 40, 12, log: false), .pct("shift.mix", "MIX", 50)],
        dryWetIsCorrelated: false, make: { ShiftModule(descriptor: ShiftModule.descriptor) })
    private var up = GrainShifter(), down = GrainShifter()
    private let dl = DelayLine(), dr = DelayLine()
    override func setup() { up.prepare(sampleRate: sampleRate); down.prepare(sampleRate: sampleRate); dl.prepare(maxSeconds: 0.05, sampleRate: sampleRate); dr.prepare(maxSeconds: 0.05, sampleRate: sampleRate) }
    override func update() { up.set(semitones: p(I.detune) / 100); down.set(semitones: -p(I.detune) / 100) }
    override func reset() { super.reset(); up.reset(); down.reset(); dl.reset(); dr.reset() }
    override func render(_ b: StereoBlock) {
        let mix = p(I.mix) / 100, d = Float(Double(p(I.delay)) / 1000 * sampleRate)
        for i in 0..<b.frames {
            let l = b.left[i], r = b.right[i]
            dl.push(up.process(l)); dr.push(down.process(r))
            b.left[i] = lerp(l, dl.read(max(1, d)), mix); b.right[i] = lerp(r, dr.read(max(1, d * 1.3)), mix)
        }
    }
}
