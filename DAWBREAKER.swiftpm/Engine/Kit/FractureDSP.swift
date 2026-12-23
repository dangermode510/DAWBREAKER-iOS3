// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - FRACTURE: tempo-locked glitch sequencer (stock Audio FX)
//
// A step sequencer of glitches, locked to the song: up to 16 steps on a GRID (1/8 to 1/32). Each
// step plays one MOVE on the sound coming in: REPEAT (the slice just before the step, looped at
// REPEAT's length), STUTTER (a short gated repeat), REVERSE (the time before the step, played
// backwards), SCRATCH (back and forth over it), TAPE STOP (slowing to a stop), PITCH UP / PITCH
// DOWN (by PITCH semitones, in time), FILTER (a low-pass closing to FILTER at RESONANCE) or
// nothing. Each step has a CHANCE (probability) and a RATCHET (1–4: the move restarts that many
// times inside the step). Four PATTERNs (A–D) are kept in the song; VARIATION is the chance that
// a step plays a different move from the one written. Moves fade in and out of the dry sound over
// SMOOTH (each ratchet too), so no edge clicks. Everything reads a 4-second ring of the input: no
// latency, fixed memory.
// Patterns: extras numbers "pattern0" … "pattern3", 16 × (move, chance %, ratchet).

enum Fracture {
    static let typeID = "danger.fracture"
    static let moves = ["—", "REPEAT", "STUTTER", "REVERSE", "SCRATCH", "TAPE STOP", "PITCH UP", "PITCH DOWN", "FILTER"]
    enum Move: Int { case off = 0, repeatSlice, stutter, reverse, scratch, tapeStop, pitchUp, pitchDown, filter }
    static let grids = ["1/8", "1/16", "1/16T", "1/32"]
    static let gridBeats: [Double] = [0.5, 0.25, 1.0 / 6, 0.125]
    static let repeats = ["1/4", "1/8", "1/16", "1/32", "1/64"]
    static let repeatBeats: [Double] = [1, 0.5, 0.25, 0.125, 0.0625]
    static let patternNames = ["A", "B", "C", "D"]
    static let maxSteps = 16
    static let ringSeconds = 4.0

    static let params: [KitParam] = [
        .steps("fr.pattern", "PATTERN", patternNames, 0),
        .count("fr.steps", "STEPS", 1, maxSteps, 16),
        .steps("fr.grid", "GRID", grids, 1),
        .knob("fr.variation", "VARIATION", 0, 100, 0, .percent),
        .steps("fr.repeat", "REPEAT", repeats, 2),
        .count("fr.pitch", "PITCH", 1, 24, 12),
        .knob("fr.filter", "FILTER", 100, 8000, 600, .hertz, log: true),
        .knob("fr.res", "RESONANCE", 0, 100, 40, .percent),
        .knob("fr.scratch", "SCRATCH", 0, 100, 60, .percent),
        .time("fr.smooth", "SMOOTH", 20, 3),
        .knob("fr.mix", "MIX", 0, 100, 100, .percent),
        .knob("fr.output", "OUTPUT", -24, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let pattern = ix["fr.pattern"], steps = ix["fr.steps"], grid = ix["fr.grid"], variation = ix["fr.variation"]
    static let repeatLength = ix["fr.repeat"], pitch = ix["fr.pitch"], filter = ix["fr.filter"], res = ix["fr.res"]
    static let scratch = ix["fr.scratch"], smooth = ix["fr.smooth"], mix = ix["fr.mix"], output = ix["fr.output"]

    static func patternKey(_ p: Int) -> String { "pattern\(p)" }

    /// One step as written.
    struct Step: Equatable {
        var move: Int = 0
        var chance: Double = 100
        var ratchet: Int = 1
    }

    /// The factory patterns: A busy glitch, B sparse accents, C ratchets and pitch, D stops.
    static let factory: [[Step]] = {
        func p(_ list: [(Int, Int, Double, Int)]) -> [Step] {
            var s = [Step](repeating: Step(), count: maxSteps)
            for (i, m, c, r) in list { s[i] = Step(move: m, chance: c, ratchet: r) }
            return s
        }
        return [
            p([(3, 1, 100, 1), (6, 2, 70, 2), (7, 3, 100, 1), (11, 1, 80, 2), (14, 4, 60, 1), (15, 2, 100, 4)]),
            p([(7, 3, 100, 1), (15, 1, 100, 2)]),
            p([(2, 1, 100, 2), (5, 6, 80, 1), (10, 1, 100, 3), (12, 7, 80, 1), (14, 2, 100, 4), (15, 8, 100, 1)]),
            p([(7, 5, 100, 1), (12, 8, 100, 1), (15, 5, 100, 1)]),
        ]
    }()

    /// A pattern from its saved numbers (16 × move, chance, ratchet), else the factory one.
    static func steps(_ numbers: [Double]?, pattern: Int) -> [Step] {
        guard let n = numbers, n.count == maxSteps * 3 else { return factory[min(max(pattern, 0), 3)] }
        let lastMove: Int = moves.count - 1
        return (0..<maxSteps).map { (i: Int) -> Step in
            let move: Int = min(max(Int(n[i * 3].rounded()), 0), lastMove)
            let chance: Double = min(max(n[i * 3 + 1], 0), 100)
            let ratchet: Int = min(max(Int(n[i * 3 + 2].rounded()), 1), 4)
            return Step(move: move, chance: chance, ratchet: ratchet)
        }
    }
    static func numbers(_ steps: [Step]) -> [Double] {
        steps.flatMap { [Double($0.move), $0.chance, Double($0.ratchet)] }
    }
    /// All four patterns, ready for the audio thread.
    static func program(extras: KitExtras) -> FractureProgram {
        FractureProgram((0..<4).map { steps(extras.numbers[patternKey($0)], pattern: $0) })
    }

    /// What the face reads.
    enum Meter { static let step = 0, move = 1, playing = 2, level = 3 }
}

/// The four patterns as the audio thread reads them (fixed memory, made on the main thread).
final class FractureProgram {
    let moves: UnsafeMutablePointer<Int32>
    let chances: UnsafeMutablePointer<Float>
    let ratchets: UnsafeMutablePointer<Int32>
    init(_ patterns: [[Fracture.Step]]) {
        let n = 4 * Fracture.maxSteps
        moves = .allocate(capacity: n); chances = .allocate(capacity: n); ratchets = .allocate(capacity: n)
        for p in 0..<4 {
            for s in 0..<Fracture.maxSteps {
                let st = patterns.indices.contains(p) && patterns[p].indices.contains(s) ? patterns[p][s] : Fracture.Step()
                moves[p * Fracture.maxSteps + s] = Int32(st.move)
                chances[p * Fracture.maxSteps + s] = Float(st.chance / 100)
                ratchets[p * Fracture.maxSteps + s] = Int32(st.ratchet)
            }
        }
    }
    deinit { moves.deallocate(); chances.deallocate(); ratchets.deallocate() }
}

final class FractureDSP: KitEffectDSP {
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { 1 }

    private var sampleRate: Double = 48_000
    private var ringL: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var ringR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var ringSize = 1, mask = 0
    private var write = 0
    private var program = FractureProgram(Fracture.factory)
    private var random = AudioRandom()
    // The song's place (see DustDSP: the host's beat at each new block, run on between slices).
    private var beatPos: Double = 0
    private var lastHostBeat: Double = -1
    private var wasPlaying = false
    private var freeBeat: Double = 0
    // The step playing.
    private var stepIndex = -1
    private var stepCounter: Double = -1
    private var move = 0
    private var ratchet = 1
    private var stepStart = 0          // ring index when the step began
    private var stepFrames: Double = 1
    private var t: Double = 0          // frames into the step
    // PITCH: the delay-line shifter's phase. FILTER: a state-variable low-pass.
    private var shiftPhase: Double = 0
    private var ic1L: Float = 0, ic2L: Float = 0, ic1R: Float = 0, ic2R: Float = 0
    private var mixRamp = GainRamp(1), outRamp = GainRamp(1)
    private var level: Float = 0
    private var shownMove = 0

    init() {}
    deinit { ringL.deallocate(); ringR.deallocate() }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        var size = 1
        while Double(size) < Fracture.ringSeconds * sampleRate { size <<= 1 }
        if size != ringSize {
            ringL.deallocate(); ringR.deallocate()
            ringL = .allocate(capacity: size); ringR = .allocate(capacity: size)
            ringSize = size; mask = size - 1
        }
        reset()
    }

    func reset() {
        ringL.initialize(repeating: 0, count: ringSize); ringR.initialize(repeating: 0, count: ringSize)
        write = 0; stepIndex = -1; stepCounter = -1; move = 0; t = 0
        ic1L = 0; ic2L = 0; ic1R = 0; ic2R = 0; freeBeat = 0; level = 0
    }

    func take(_ object: AnyObject) {
        if let p = object as? FractureProgram { program = p }
    }

    var readout: Float { level }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Fracture.Meter.step] = Float(stepIndex)
        out[Fracture.Meter.move] = Float(shownMove)
        out[Fracture.Meter.playing] = wasPlaying ? 1 : 0
        out[Fracture.Meter.level] = level
    }

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        guard n > 0 else { return }
        let sr = sampleRate
        let host = ModuleClock.host
        let tempo = ModuleClock.tempo
        let playing = host?.playing ?? false
        if playing, let hb = host?.beat, hb != lastHostBeat || !wasPlaying {
            beatPos = hb
            lastHostBeat = hb
        }
        if !playing && wasPlaying { stepIndex = -1; stepCounter = -1 }
        wasPlaying = playing
        let beatsPerFrame = tempo / 60 / sr

        let pattern = min(max(v.int(Fracture.pattern), 0), 3)
        let count = min(max(v.int(Fracture.steps), 1), Fracture.maxSteps)
        let grid = Fracture.gridBeats[min(max(v.int(Fracture.grid), 0), Fracture.gridBeats.count - 1)]
        let variation = Float(v[Fracture.variation] / 100)
        let repeatFrames = max(32, Fracture.repeatBeats[min(max(v.int(Fracture.repeatLength), 0), Fracture.repeatBeats.count - 1)] / beatsPerFrame)
        let semis = Double(min(max(v.int(Fracture.pitch), 1), 24))
        let scratchDepth = v[Fracture.scratch] / 100
        let fade = max(16, v[Fracture.smooth] * 0.001 * sr)
        // FILTER: the low-pass closes from 18 kHz to FILTER over the step.
        let filterEnd = min(v[Fracture.filter], 0.45 * sr)
        let k = Float(2 - 1.9 * v[Fracture.res] / 100)
        mixRamp.set(MixLaw.wet(v.f(Fracture.mix) / 100)); mixRamp.begin(frames: n)
        outRamp.set(powf(10, v.f(Fracture.output) / 20)); outRamp.begin(frames: n)
        stepFrames = grid / beatsPerFrame
        let sizeD = Double(ringSize)
        let window = (0.04 * sr).rounded()   // the shifter's window: 40 ms at every rate

        let L = block.left, R = block.right
        var peak: Float = 0
        for i in 0..<n {
            let dl = L[i], dr = R[i]
            ringL[write] = dl; ringR[write] = dr
            // Which step: from the song's beat when playing, else on a free clock at the tempo.
            let beat = playing ? beatPos + Double(i) * beatsPerFrame : freeBeat
            let counter = floor(beat / grid)
            if counter != stepCounter {
                stepCounter = counter
                let index = Int(counter.truncatingRemainder(dividingBy: Double(count)) + Double(count)) % count
                startStep(index, pattern: pattern, variation: variation)
                t = (beat / grid - counter) * stepFrames
            }
            if !playing { freeBeat += beatsPerFrame }

            // The move. `w` is how much of it is heard: each segment (a step, or one ratchet of
            // it) fades in from the dry sound and back out over SMOOTH, so no step edge jumps.
            var el = dl, er = dr
            var w: Float = 0
            if move != 0 {
                let seg = stepFrames / Double(ratchet)
                let segT = t.truncatingRemainder(dividingBy: seg)
                w = edge(segT, seg, min(fade, seg * 0.25))
                var env: Float = 1
                var pos: Double = 0
                var reads = true
                switch Fracture.Move(rawValue: move) ?? .off {
                case .repeatSlice:
                    let slice = min(seg, repeatFrames)
                    let at = segT.truncatingRemainder(dividingBy: slice)
                    pos = Double(stepStart) - slice + at
                    env = edge(at, slice, min(fade, slice * 0.25))
                case .stutter:
                    let slice = max(64, min(seg, repeatFrames) / 4)
                    let at = segT.truncatingRemainder(dividingBy: slice)
                    pos = Double(stepStart) - slice + at
                    env = edge(at, slice * 0.55, min(fade, slice * 0.12))
                case .reverse:
                    pos = Double(stepStart) - 1 - segT
                case .scratch:
                    // Back and forth twice a segment over the time just before the step.
                    let swing = seg * 0.5 * max(0.05, scratchDepth)
                    pos = Double(stepStart) - swing + swing * cos(2 * Double.pi * 2 * segT / seg)
                case .tapeStop:
                    let x = min(segT, seg)
                    pos = Double(stepStart) + x - x * x / (2 * seg)
                    env = Float(max(0, min(1, (seg - segT) / max(seg * 0.2, 1))))
                case .pitchUp, .pitchDown:
                    reads = false
                    let ratio = pow(2, (move == Fracture.Move.pitchUp.rawValue ? semis : -semis) / 12)
                    shiftPhase += (1 - ratio) / window
                    shiftPhase -= floor(shiftPhase)
                    let p2 = shiftPhase + 0.5 - floor(shiftPhase + 0.5)
                    // Two taps half a window apart, crossfaded so their gains always sum to one.
                    let g1 = Float(sin(Double.pi * shiftPhase)), g2 = Float(sin(Double.pi * p2))
                    let h1 = g1 * g1, h2 = g2 * g2
                    let (a1, b1) = read(Double(write) - shiftPhase * window - 2, sizeD)
                    let (a2, b2) = read(Double(write) - p2 * window - 2, sizeD)
                    el = a1 * h1 + a2 * h2; er = b1 * h1 + b2 * h2
                case .filter:
                    reads = false
                    let x = min(1, segT / max(seg, 1))
                    let fc = 18_000 * pow(filterEnd / 18_000, x)
                    let g = Float(tan(Double.pi * min(fc, 0.45 * sr) / sr))
                    el = svf(dl, g, k, &ic1L, &ic2L); er = svf(dr, g, k, &ic1R, &ic2R)
                case .off:
                    reads = false
                }
                if reads {
                    let (a, b) = read(pos, sizeD)
                    el = a * env; er = b * env
                }
            }
            let fl = dl + (el - dl) * w, fr = dr + (er - dr) * w
            let m = mixRamp.next(), o = outRamp.next()
            L[i] = (dl + (fl - dl) * m) * o
            R[i] = (dr + (fr - dr) * m) * o
            peak = max(peak, abs(L[i]), abs(R[i]))
            write = (write + 1) & mask
            t += 1
        }
        if playing { beatPos += Double(n) * beatsPerFrame }
        level = max(peak, level * 0.8)
        if !level.isFinite { level = 0 }
    }

    /// A step begins: its move (if its CHANCE allows, VARIATION may swap it) and its ratchet.
    private func startStep(_ index: Int, pattern: Int, variation: Float) {
        stepIndex = index
        let at = pattern * Fracture.maxSteps + index
        var m = Int(program.moves[at])
        let chance = program.chances[at]
        if m != 0 && random.unit() >= chance { m = 0 }
        if variation > 0 && random.unit() < variation { m = 1 + Int(random.unit() * Float(Fracture.moves.count - 1)) % (Fracture.moves.count - 1) }
        move = m
        shownMove = m
        ratchet = max(1, Int(program.ratchets[at]))
        stepStart = write
        if m == Fracture.Move.filter.rawValue { ic1L = 0; ic2L = 0; ic1R = 0; ic2R = 0 }
    }

    /// Fades a slice in and out over `fade` frames.
    @inline(__always) private func edge(_ at: Double, _ length: Double, _ fade: Double) -> Float {
        guard at < length else { return 0 }
        return Float(max(0, min(1, min(at / fade, (length - at) / fade))))
    }

    @inline(__always) private func read(_ pos: Double, _ sizeD: Double) -> (Float, Float) {
        var p = pos.truncatingRemainder(dividingBy: sizeD)
        if p < 0 { p += sizeD }
        let i = Int(p)
        let f = Float(p - Double(i))
        let a = i & mask, b = (i + 1) & mask
        return (ringL[a] + (ringL[b] - ringL[a]) * f, ringR[a] + (ringR[b] - ringR[a]) * f)
    }

    /// One step of a trapezoidal state-variable low-pass.
    @inline(__always) private func svf(_ x: Float, _ g: Float, _ k: Float, _ ic1: inout Float, _ ic2: inout Float) -> Float {
        let a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2
        let v3 = x - ic2
        let v1 = a1 * ic1 + a2 * v3
        let v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        return v2.isFinite ? v2 : 0
    }
}
