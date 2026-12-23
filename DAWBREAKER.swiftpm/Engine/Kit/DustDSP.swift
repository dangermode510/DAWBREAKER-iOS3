// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DUST: granular texture processor (stock Audio FX)
//
// A cloud of short grains read from a SOURCE: INPUT (the last 8 s of the track's own sound, kept
// in a ring) or SAMPLE (an imported sound). FREEZE stops the ring so the cloud plays what it
// holds for as long as you like. POSITION says where the grains read (on INPUT: how far back,
// up to 4 s; on SAMPLE: how far through), SCAN moves through a frozen ring or the sample (100 % =
// as fast as it was recorded). Each grain: SIZE long, shaped by SHAPE, PITCH and FINE moved,
// scattered in pitch (snapped to semitones, octaves or fifths if asked), in place, in time
// (JITTER), in the stereo field (SPREAD), sometimes REVERSE, and CHAOS varies level, length and
// lets the position wander. DENSITY is grains a second per voice, or SYNC puts one on every step
// of a note grid locked to the song. VOICES 1–4 play the cloud as a CHORD (polyphony). FEEDBACK
// writes the cloud back into the ring; TONE darkens it. MOTION records the POSITION knob's moves
// (with automation and modulation) over 1–8 bars and PLAYs them back in time with the song.
// No latency: the grains read the past. Fixed memory, no allocation on the audio thread; at most
// 32 grains sound at once (the oldest gives way).

enum Dust {
    static let typeID = "danger.dust"
    static let sources = ["INPUT", "SAMPLE"]
    static let shapes = ["SMOOTH", "TRIANGLE", "PLUCK", "SWELL", "FLAT", "BELL"]
    static let rates = ["1/4", "1/8", "1/8T", "1/16", "1/16T", "1/32", "1/64"]
    static let rateBeats: [Double] = [1, 0.5, 1.0 / 3, 0.25, 1.0 / 6, 0.125, 0.0625]
    static let quantizes = ["FREE", "SEMITONES", "OCTAVES", "FIFTHS"]
    static let chords = ["UNISON", "OCTAVES", "FIFTHS", "MAJOR", "MINOR", "SUS4", "WIDE"]
    /// Each chord's four voices, semitones from PITCH (voice 1 always the note itself).
    static let chordSemis: [[Float]] = [[0, 0, 0, 0], [0, 12, -12, 24], [0, 7, 12, 19], [0, 4, 7, 12],
                                        [0, 3, 7, 12], [0, 5, 7, 12], [0, 12, 19, -12]]
    static let motionModes = ["OFF", "RECORD", "PLAY"]
    static let motionLengths = ["1 BAR", "2 BARS", "4 BARS", "8 BARS"]
    static let motionBars: [Double] = [1, 2, 4, 8]
    /// Points in a motion loop.
    static let motionPoints = 256
    static let maxGrains = 32
    /// The INPUT ring's length, and how far back POSITION reaches.
    static let ringSeconds = 8.0
    static let reachSeconds = 4.0
    static let tableSize = 512

    /// What the face reads (`KitEffectDSP.meter`).
    enum Meter {
        static let level = 0, grainCount = 1, position = 2, motionPhase = 3, hasMotion = 4, frozen = 5, sample = 6
        /// 32 grains from here: where each reads (0…1 of the span), −1 when silent.
        static let grains = 8
    }

    static let params: [KitParam] = [
        .steps("dust.source", "SOURCE", sources, 0),
        .toggle("dust.freeze", "FREEZE"),
        .knob("dust.position", "POSITION", 0, 100, 20, .percent),
        .knob("dust.scan", "SCAN", -200, 200, 0, .percent),
        .knob("dust.size", "SIZE", 5, 1000, 120, .milliseconds, log: true),
        .knob("dust.density", "DENSITY", 1, 200, 16, log: true),
        .toggle("dust.sync", "SYNC"),
        .steps("dust.rate", "GRID", rates, 3),
        .count("dust.pitch", "PITCH", -24, 24, 0),
        .knob("dust.fine", "FINE", -100, 100, 0),
        .knob("dust.pscatter", "PITCH SCATTER", 0, 24, 0),
        .steps("dust.pquant", "SNAP", quantizes, 0),
        .knob("dust.pscat", "POS SCATTER", 0, 100, 10, .percent),
        .knob("dust.jitter", "JITTER", 0, 100, 0, .percent),
        .knob("dust.reverse", "REVERSE", 0, 100, 0, .percent),
        .steps("dust.shape", "SHAPE", shapes, 0),
        .knob("dust.spread", "SPREAD", 0, 100, 50, .percent),
        .knob("dust.chaos", "CHAOS", 0, 100, 0, .percent),
        .count("dust.voices", "VOICES", 1, 4, 1),
        .steps("dust.chord", "CHORD", chords, 1),
        .knob("dust.feedback", "FEEDBACK", 0, 90, 0, .percent),
        .knob("dust.tone", "TONE", 200, 20_000, 20_000, .hertz, log: true),
        .steps("dust.motion", "MOTION", motionModes, 0, auto: false),
        .steps("dust.motionLen", "LENGTH", motionLengths, 1, auto: false),
        .knob("dust.mix", "MIX", 0, 100, 50, .percent),
        .knob("dust.output", "OUTPUT", -24, 12, 0, .decibels),
    ]
    static let ix = KitIndex(params)
    static let source = ix["dust.source"], freeze = ix["dust.freeze"], position = ix["dust.position"], scan = ix["dust.scan"]
    static let size = ix["dust.size"], density = ix["dust.density"], sync = ix["dust.sync"], rate = ix["dust.rate"]
    static let pitch = ix["dust.pitch"], fine = ix["dust.fine"], pscatter = ix["dust.pscatter"], pquant = ix["dust.pquant"]
    static let posScatter = ix["dust.pscat"], jitter = ix["dust.jitter"], reverse = ix["dust.reverse"], shape = ix["dust.shape"]
    static let spread = ix["dust.spread"], chaos = ix["dust.chaos"], voices = ix["dust.voices"], chord = ix["dust.chord"]
    static let feedback = ix["dust.feedback"], tone = ix["dust.tone"], motion = ix["dust.motion"], motionLen = ix["dust.motionLen"]
    static let mix = ix["dust.mix"], output = ix["dust.output"]

    /// A grain envelope, 0…1 at `x` (0…1 through the grain).
    static func envelope(_ shape: Int, _ x: Double) -> Double {
        let t = min(1, max(0, x))
        switch shape {
        case 1: return 1 - abs(2 * t - 1)                                         // TRIANGLE
        case 2: return min(1, t * 40) * exp(-5 * t) * (1 - t)                      // PLUCK: hard in, falls away
        case 3: return exp(-5 * (1 - t)) * min(1, (1 - t) * 40) * t                // SWELL: rises, cut short
        case 4:                                                                    // FLAT: flat top, short edges
            let e = 0.1
            return t < e ? 0.5 - 0.5 * cos(Double.pi * t / e) : t > 1 - e ? 0.5 - 0.5 * cos(Double.pi * (1 - t) / e) : 1
        case 5: return exp(-0.5 * pow((t - 0.5) / 0.15, 2)) * (0.5 - 0.5 * cos(2 * Double.pi * t))   // BELL: narrow
        default: return 0.5 - 0.5 * cos(2 * Double.pi * t)                        // SMOOTH (Hann)
        }
    }

    /// A pitch scatter snapped as SNAP says: semitones, octaves, or octaves and fifths.
    static func snap(_ semis: Float, _ mode: Int) -> Float {
        switch mode {
        case 1: return semis.rounded()
        case 2: return (semis / 12).rounded() * 12
        case 3:
            let oct = (semis / 12).rounded(.down) * 12
            let options: [Float] = [oct - 5, oct, oct + 7, oct + 12, oct + 19]
            var best = options[0]
            for o in options where abs(o - semis) < abs(best - semis) { best = o }
            return best
        default: return semis
        }
    }

    /// How many quarter notes a MOTION loop lasts.
    static func motionBeats(_ index: Int, beatsPerBar: Double) -> Double {
        motionBars[min(max(index, 0), motionBars.count - 1)] * max(1, beatsPerBar)
    }

    /// A motion loop's value at `phase` (0…1): straight lines between its points, wrapping.
    static func motionValue(_ pts: UnsafePointer<Float>, _ phase: Double) -> Double {
        let n = motionPoints
        let p = (phase - floor(phase)) * Double(n)
        let i = Int(p) % n, j = (i + 1) % n
        let f = Float(p - floor(p))
        return Double(pts[i] + (pts[j] - pts[i]) * f)
    }
}

/// What the instance hands DUST from the song: its imported sound (nil = none) and its saved
/// MOTION loop (nil = none recorded), always together so neither can be lost to the other.
final class DustSource {
    let sample: KitSampleData?
    let motion: [Float]?
    /// The face's picture of the sound (made on the design queue; the audio thread ignores it).
    let overview: [Float]
    init(_ s: KitSampleData?, motion: [Float]? = nil, overview: [Float] = []) { sample = s; self.motion = motion; self.overview = overview }

    /// |peak| of each of `bins` equal stretches (the face's picture of the sound).
    static func overview(_ s: KitSampleData, bins: Int = 320) -> [Float] { PlatinumAnalyzer.overviewOf(s, bins: bins) }
}

struct DustGrain {
    var pos: Double = 0
    var rate: Double = 1
    /// Envelope table position and step.
    var phase: Float = 0
    var step: Float = 0
    var gainL: Float = 0, gainR: Float = 0
    var shape = 0
    var on = false
    var born = 0
}

final class DustDSP: KitEffectDSP {
    var latencySamples: Int { 0 }
    var silentTailSeconds: Double { Dust.reachSeconds + 1 }

    private var sampleRate: Double = 48_000
    // The INPUT ring (power-of-two long, so it wraps with a mask).
    private var ringL: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var ringR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var ringSize = 1, mask = 0
    private var write = 0
    private var grains: UnsafeMutablePointer<DustGrain> = .allocate(capacity: Dust.maxGrains)
    private var tables: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var random = AudioRandom()
    private var sample: KitSampleData?
    // Clocks.
    private var clock: Double = 1
    private var lastStep: Double = -1
    private var pending = -1
    private var scanPhase: Double = 0
    private var wander: Double = 0
    private var born = 0
    /// Grains sounding now (the loop stops once it has met them all).
    private var active = 0
    // Tone and feedback.
    private var toneL = DAWOnePole(), toneR = DAWOnePole()
    private var toneHz = -1.0
    private var lastL: Float = 0, lastR: Float = 0
    private var mixRamp = GainRamp(0), outRamp = GainRamp(1), fbRamp = GainRamp(0)
    // MOTION.
    /// The loop as recorded (read by the main thread after RECORD ends, to save it).
    let motionPoints: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: Dust.motionPoints)
        p.initialize(repeating: 0.2, count: Dust.motionPoints)
        return p
    }()
    /// Points written since RECORD began (main thread reads it), and whether a loop is held.
    private(set) var motionWritten = 0
    private(set) var hasMotion = false
    private var motionClock: Double = 0
    private var lastMotionIndex = -1
    // For the face.
    private var level: Float = 0
    private var playedPosition: Double = 0
    private var motionPhaseShown: Double = -1
    private var wasFrozen = false
    private var shownSample = false
    private var shownReach: Double = 1
    private var beatPos: Double = 0
    private var lastHostBeat: Double = -1
    private var wasPlaying = false

    init() {
        grains.initialize(repeating: DustGrain(), count: Dust.maxGrains)
        let n = Dust.tableSize + 1
        tables = .allocate(capacity: Dust.shapes.count * n)
        for s in 0..<Dust.shapes.count {
            for i in 0..<n { tables[s * n + i] = Float(Dust.envelope(s, Double(i) / Double(Dust.tableSize))) }
        }
    }

    deinit {
        ringL.deallocate(); ringR.deallocate(); grains.deallocate(); tables.deallocate(); motionPoints.deallocate()
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        self.sampleRate = sampleRate
        var size = 1
        while Double(size) < Dust.ringSeconds * sampleRate { size <<= 1 }
        if size != ringSize {
            ringL.deallocate(); ringR.deallocate()
            ringL = .allocate(capacity: size); ringR = .allocate(capacity: size)
            ringSize = size; mask = size - 1
        }
        toneHz = -1
        reset()
    }

    func reset() {
        ringL.initialize(repeating: 0, count: ringSize); ringR.initialize(repeating: 0, count: ringSize)
        write = 0
        for i in 0..<Dust.maxGrains { grains[i].on = false }
        active = 0
        clock = 1; lastStep = -1; pending = -1; scanPhase = 0; wander = 0
        toneL.reset(); toneR.reset(); lastL = 0; lastR = 0
        level = 0
    }

    func take(_ object: AnyObject) {
        guard let src = object as? DustSource else { return }
        if src.sample !== sample {
            sample = src.sample
            for i in 0..<Dust.maxGrains where grains[i].on && sampleSourced(i) { grains[i].on = false; active -= 1 }
        }
        if let m = src.motion, m.count == Dust.motionPoints {
            for i in 0..<Dust.motionPoints { motionPoints[i] = m[i].isFinite ? min(1, max(0, m[i])) : 0 }
            hasMotion = true
        } else if src.motion == nil {
            hasMotion = false
        }
    }
    /// Grains born while SAMPLE was the source (`born` < 0 marks them).
    private func sampleSourced(_ i: Int) -> Bool { grains[i].born < 0 }

    var readout: Float { level }

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[0] = level
        out[1] = Float(active)
        out[2] = Float(playedPosition)
        out[3] = Float(motionPhaseShown)
        out[4] = hasMotion ? 1 : 0
        out[5] = wasFrozen ? 1 : 0
        out[6] = shownSample ? 1 : 0
        // Where each grain reads, as a share of the span POSITION covers (−1 = silent slot).
        let reach = max(shownReach, 1)
        for g in 0..<Dust.maxGrains {
            guard grains[g].on else { out[Dust.Meter.grains + g] = -1; continue }
            let at: Double
            if grains[g].born < 0 { at = grains[g].pos / reach } else {
                var back = Double(write) - grains[g].pos
                if back < 0 { back += Double(ringSize) }
                at = back / reach
            }
            out[Dust.Meter.grains + g] = Float(min(1, max(0, at)))
        }
    }

    // MARK: Processing

    func process(_ block: StereoBlock, _ v: KitValues) {
        let n = block.frames
        guard n > 0 else { return }
        let sr = sampleRate
        let useSample = v.int(Dust.source) == 1 && (sample?.frames ?? 0) > 64
        let frozen = v.on(Dust.freeze) || useSample
        wasFrozen = v.on(Dust.freeze)
        let host = ModuleClock.host
        let tempo = ModuleClock.tempo
        let playing = host?.playing ?? false
        // The song's place: from the host at each new block it plays; between (the kit slices a
        // block while a knob glides) it runs on from where the last slice ended.
        if playing, let hb = host?.beat, hb != lastHostBeat || !wasPlaying {
            beatPos = hb
            lastHostBeat = hb
        }
        wasPlaying = playing
        let beat = beatPos
        defer { beatPos += Double(n) / sampleRate * ModuleClock.tempo / 60 }
        let bpb = host?.beatsPerBar ?? 4

        // POSITION, with MOTION.
        var position = v[Dust.position] / 100
        let motionMode = v.int(Dust.motion)
        let loopBeats = Dust.motionBeats(v.int(Dust.motionLen), beatsPerBar: bpb)
        let blockBeats = Double(n) / sr * tempo / 60
        let loopPhase: Double
        if playing { loopPhase = (beat / loopBeats).truncatingRemainder(dividingBy: 1) } else {
            motionClock = (motionClock + blockBeats / loopBeats).truncatingRemainder(dividingBy: 1)
            loopPhase = motionClock
        }
        if motionMode == 1 {
            let idx = min(Dust.motionPoints - 1, max(0, Int(loopPhase * Double(Dust.motionPoints))))
            if lastMotionIndex < 0 { motionWritten = 0 }
            // Fill every point the block passed (and the jump when the loop wraps).
            var k = lastMotionIndex < 0 || lastMotionIndex == idx ? idx : (lastMotionIndex + 1) % Dust.motionPoints
            var guardCount = 0
            while guardCount < Dust.motionPoints {
                motionPoints[k] = Float(position)
                guardCount += 1
                if k == idx { break }
                k = (k + 1) % Dust.motionPoints
            }
            motionWritten = min(Dust.motionPoints, motionWritten + guardCount)
            if motionWritten >= Dust.motionPoints { hasMotion = true }
            lastMotionIndex = idx
            motionPhaseShown = loopPhase
        } else {
            lastMotionIndex = -1
            if motionMode == 2 && hasMotion {
                position = Dust.motionValue(motionPoints, loopPhase)
                motionPhaseShown = loopPhase
            } else {
                motionPhaseShown = -1
            }
        }

        // Settings for the block.
        let sizeFrames = max(16, v[Dust.size] * 0.001 * sr)
        let voices = min(4, max(1, v.int(Dust.voices)))
        let chord = Dust.chordSemis[min(max(v.int(Dust.chord), 0), Dust.chords.count - 1)]
        let pitch = v.f(Dust.pitch) + v.f(Dust.fine) / 100
        let pScatter = v.f(Dust.pscatter), quant = v.int(Dust.pquant)
        let posScatter = v[Dust.posScatter] / 100, jitter = v[Dust.jitter] / 100
        let reverse = v.f(Dust.reverse) / 100, spread = v.f(Dust.spread) / 100, chaos = v.f(Dust.chaos) / 100
        let shape = min(max(v.int(Dust.shape), 0), Dust.shapes.count - 1)
        let sync = v.on(Dust.sync)
        let gridBeats = Dust.rateBeats[min(max(v.int(Dust.rate), 0), Dust.rateBeats.count - 1)]
        let perSecond = sync ? tempo / 60 / gridBeats : v[Dust.density]
        let overlap = perSecond * Double(voices) * sizeFrames / sr
        let norm = Float(1.2 / sqrt(max(1, overlap)))
        let scanRate = v[Dust.scan] / 100
        let reachFrames = useSample ? Double(sample!.frames) : Dust.reachSeconds * sr
        let toneWanted = min(v[Dust.tone], 0.45 * sr)
        if toneWanted != toneHz {
            toneHz = toneWanted
            toneL.setLowpass(frequency: toneWanted, sampleRate: sr); toneR.setLowpass(frequency: toneWanted, sampleRate: sr)
        }
        let toneOn = toneWanted < 0.44 * sr
        mixRamp.set(MixLaw.wet(v.f(Dust.mix) / 100)); mixRamp.begin(frames: n)
        outRamp.set(powf(10, v.f(Dust.output) / 20)); outRamp.begin(frames: n)
        fbRamp.set(useSample ? 0 : v.f(Dust.feedback) / 100); fbRamp.begin(frames: n)
        if !frozen { scanPhase = 0 }
        let stride = Dust.tableSize + 1
        let sizeD = Double(ringSize)
        let interval = sr / max(perSecond, 0.01)
        playedPosition = position
        shownSample = useSample
        shownReach = reachFrames

        let L = block.left, R = block.right
        var peak: Float = 0
        for i in 0..<n {
            // When a grain starts.
            var fire = false
            if sync && playing {
                let b = beat + Double(i) / sr * tempo / 60
                let step = floor(b / gridBeats)
                if step != lastStep {
                    lastStep = step
                    if jitter > 0 { if pending >= 0 { fire = true }; pending = Int(Double(random.unit()) * jitter * interval) }
                    else { fire = true }
                }
            } else {
                lastStep = -1
                clock += perSecond / sr
                if clock >= 1 {
                    clock -= 1
                    if jitter > 0 { clock -= Double(random.unit()) * jitter * 0.9 }
                    fire = true
                }
            }
            if pending >= 0 {
                if pending == 0 { fire = true; pending = -1 } else { pending -= 1 }
            }
            if fire {
                wander = min(0.5, max(-0.5, wander + Double(random.bipolar()) * Double(chaos) * 0.02))
                for k in 0..<voices {
                    var semis = pitch + chord[k] + (pScatter > 0 ? Dust.snap(random.bipolar() * pScatter, quant) : 0)
                    if voices == 1 && pScatter == 0 { semis = pitch }
                    let ratio = Double(powf(2, semis / 12))
                    let backwards = random.unit() < reverse
                    let len = max(16, sizeFrames * (1 + Double(chaos) * (Double(random.unit()) * 1.5 - 0.5)))
                    let gain = norm * (1 - chaos * random.unit() * 0.8)
                    let pan = random.bipolar() * spread
                    // SCAN wraps round the frozen ring (or the sample); the scatter round it stays inside.
                    let centre = frozen ? (position + scanPhase) - floor(position + scanPhase) : position
                    let place = min(1, max(0, centre + wander + posScatter * Double(random.bipolar()) * 0.5))
                    var start: Double
                    if useSample, let s = sample {
                        let frames = Double(s.frames)
                        start = min(place * frames, frames - 2)
                        if backwards { start = min(frames - 2, start + len * ratio) }
                    } else {
                        // How far back: never so near the write head that a grain overtakes it.
                        let fwd = frozen ? len * ratio + 4 : len * max(ratio - 1, 0) + 4
                        let back = backwards ? len * ratio + 4 : fwd
                        let span = max(1, reachFrames - back)
                        let delay = min(sizeD - len * ratio - 8, back + place * span)
                        start = Double(write) - delay
                        if start < 0 { start += sizeD }
                    }
                    startGrain(pos: start, rate: backwards ? -ratio : ratio, length: len, gain: gain, pan: pan, shape: shape, fromSample: useSample)
                }
            }
            if frozen && scanRate != 0 {
                scanPhase += scanRate / max(reachFrames, 1)
                scanPhase -= floor(scanPhase)
            }

            // The cloud.
            var cl: Float = 0, cr: Float = 0
            var left = active, g = -1
            while left > 0 {
                g += 1
                guard grains[g].on else { continue }
                left -= 1
                let ti = Int(grains[g].phase)
                let tf = grains[g].phase - Float(ti)
                let base = grains[g].shape * stride + ti
                let env = tables[base] + (tables[base + 1] - tables[base]) * tf
                let (x, y): (Float, Float)
                if grains[g].born < 0 {
                    if let s = sample { (x, y) = readSample(s, grains[g].pos) } else { (x, y) = (0, 0) }
                } else {
                    (x, y) = readRing(grains[g].pos)
                }
                cl += x * env * grains[g].gainL
                cr += y * env * grains[g].gainR
                advance(g, sizeD)
            }
            if toneOn { cl = toneL.process(cl); cr = toneR.process(cr) }

            // The ring hears the input (and the cloud, with FEEDBACK) unless frozen.
            let dl = L[i], dr = R[i]
            let fb = fbRamp.next()
            if !frozen {
                ringL[write] = dl + fb * Self.soft(lastL)
                ringR[write] = dr + fb * Self.soft(lastR)
                write = (write + 1) & mask
            }
            lastL = cl; lastR = cr
            let m = mixRamp.next(), o = outRamp.next()
            L[i] = (dl + (cl - dl) * m) * o
            R[i] = (dr + (cr - dr) * m) * o
            peak = max(peak, abs(cl), abs(cr))
        }
        level = max(peak, level * 0.8)
        if !level.isFinite { level = 0 }
    }

    @inline(__always) private static func soft(_ x: Float) -> Float {
        let c = min(3, max(-3, x))
        return c * (27 + c * c) / (27 + 9 * c * c)
    }

    @inline(__always) private func startGrain(pos: Double, rate: Double, length: Double, gain: Float, pan: Float, shape: Int, fromSample: Bool) {
        // A free slot, else the oldest grain gives way.
        var slot = -1, oldest = 0, oldestAge = Int.max
        for g in 0..<Dust.maxGrains {
            if !grains[g].on { slot = g; break }
            let age = abs(grains[g].born)
            if age < oldestAge { oldestAge = age; oldest = g }
        }
        if slot < 0 { slot = oldest } else { active += 1 }
        born += 1
        let (pl, pr) = (sqrtf(0.5 * (1 - pan)), sqrtf(0.5 * (1 + pan)))
        grains[slot] = DustGrain(pos: pos, rate: rate, phase: 0, step: Float(Double(Dust.tableSize) / length),
                                 gainL: gain * pl * 1.414, gainR: gain * pr * 1.414, shape: shape, on: true,
                                 born: fromSample ? -born : born)
    }

    @inline(__always) private func advance(_ g: Int, _ sizeD: Double) {
        grains[g].phase += grains[g].step
        if grains[g].phase >= Float(Dust.tableSize) { grains[g].on = false; active -= 1; return }
        var p = grains[g].pos + grains[g].rate
        if grains[g].born < 0 {
            let frames = Double(sample?.frames ?? 1)
            if p >= frames - 2 { p -= frames - 2 } else if p < 0 { p += frames - 2 }
        } else {
            if p >= sizeD { p -= sizeD } else if p < 0 { p += sizeD }
        }
        grains[g].pos = p
    }

    @inline(__always) private func readRing(_ pos: Double) -> (Float, Float) {
        let i = Int(pos)
        let f = Float(pos - Double(i))
        let a = i & mask, b = (i + 1) & mask
        return (ringL[a] + (ringL[b] - ringL[a]) * f, ringR[a] + (ringR[b] - ringR[a]) * f)
    }

    @inline(__always) private func readSample(_ s: KitSampleData, _ pos: Double) -> (Float, Float) {
        let i = Int(pos)
        guard i >= 0 && i < s.frames - 1 else { return (0, 0) }
        let f = Float(pos - Double(i))
        return (s.left[i] + (s.left[i + 1] - s.left[i]) * f, s.right[i] + (s.right[i + 1] - s.right[i]) * f)
    }

    /// Main thread, after RECORD ends: the loop to save (nil while none was recorded).
    func recordedMotion() -> [Float]? {
        guard hasMotion else { return nil }
        return (0..<Dust.motionPoints).map { motionPoints[$0] }
    }
}
