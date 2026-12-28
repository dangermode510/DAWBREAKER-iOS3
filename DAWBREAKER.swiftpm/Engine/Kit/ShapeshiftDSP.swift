// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - SHAPESHIFT: vocal transformation (stock Audio FX)
//
// One monophonic voice in (the two sides averaged, with cancellation fallback), up to seven voices out:
//   LEAD        the voice itself, PITCH (±24 semitones and FINE cents) and FORMANT (±12) apart
//   DOUBLE      two copies a few cents and milliseconds off, spread left and right
//   VOICE 1–4   harmonies: an INTERVAL in steps of the key's scale (or in semitones), each with
//               its own FORMANT, LEVEL and PAN
//
// Pitch and formants are moved separately, never by resampling the voice. Every voice runs on
// the engines PITCHLINE and FORMANT already use (Engine/Kit/PitchLineEngine.swift):
//   PitchLineTracker   finds the sung pitch (YIN, a reading every 5.3 ms), for the scale-aware
//                      harmonies and for the period the shifters splice on
//   LPCPredictor       the voice's formant envelope (linear prediction, 20 ms, every 5.3 ms).
//                      Its inverse filter flattens the voice once (the excitation: pitch without
//                      formants); each voice colours its shifted excitation again with the
//                      envelope as sung (formants kept) or read faster or slower (moved)
//   PeriodHead         one pitch-synchronous read head per voice over the one excitation line:
//                      a voice is a read speed, spliced a whole sung period at a time
//
// TRANSFORM: NATURAL (formants stay, FORMANT moves them on their own), LINKED (formants ride with
// the pitch, as a sped-up tape would, plus FORMANT), ROBOT (each voice sung by a pulse at the
// scale note: a flat, synthetic tone with the singer's formants and consonants) and WHISPER (the
// pitch replaced by breath through the same formants).
//
// MODE: LIVE (about 0.5 ms: sing through it) or MIX (25 ms look-ahead: every harmony and splice
// decision lands on the sound it was heard in, with longer, smoother splices; delay compensation
// hides the wait). Intelligibility and transients: a sudden attack sends every head back to
// its resting point (the attack is played once, on time, not smeared by a splice), and the
// harmonies sit lower on consonants and breaths (they follow the voiced parts). SMOOTH glides
// every pitch move; HUMANIZE gives the doubles and harmonies their own slow pitch, timing and
// level drift.
//
// Foundation only: tools/shapeshift/check.sh compiles and measures it on Linux.

enum Shapeshift {
    static let typeID = "danger.shapeshift"
    static let modes = ["LIVE", "MIX"]
    static let transforms = ["NATURAL", "LINKED", "ROBOT", "WHISPER"]
    static let harmonyModes = ["SCALE", "SEMITONES"]
    static let harmonies = 4
    /// The four harmony voices' starting intervals in scale steps: a third and a fifth above,
    /// a fourth and an octave below.
    static let intervals = [2, 4, -3, -7]
    static let pans: [Double] = [-45, 45, -80, 80]
    /// The voices: 0 lead, 1–2 doubles, 3–6 harmonies.
    static let voices = 3 + harmonies

    static let params: [KitParam] = {
        var p: [KitParam] = [
            .steps("shape.mode", "MODE", modes, 0, auto: false),
            .steps("shape.transform", "TRANSFORM", transforms, 0),
            .steps("shape.range", "VOICE", PitchLine.voices, 1, auto: false),
            .steps("shape.root", "KEY", NoteName.letters, 0),
            .steps("shape.scale", "SCALE", MusicScale.all.map(\.name), 0),
            .toggle("shape.songkey", "FOLLOW PROJECT KEY", on: true),
            .count("shape.pitch", "PITCH", -24, 24, 0),
            .knob("shape.fine", "FINE", -100, 100, 0),
            .knob("shape.formant", "FORMANT", -12, 12, 0),
            .knob("shape.lead", "LEAD", -60, 6, 0, .decibels),
            .knob("shape.leadpan", "LEAD PAN", -100, 100, 0),
            .knob("shape.double", "DOUBLE", 0, 100, 0, .percent),
            .knob("shape.dbl.detune", "DETUNE", 0, 30, 8),
            .time("shape.dbl.delay", "SPREAD", 60, 18),
            .knob("shape.dbl.width", "WIDTH", 0, 100, 80, .percent),
            .steps("shape.hmode", "HARMONY", harmonyModes, 0)
        ]
        for n in 1...harmonies {
            p += [.toggle("shape.h\(n).on", "VOICE \(n)"),
                  .count("shape.h\(n).int", "INTERVAL \(n)", -24, 24, intervals[n - 1]),
                  .knob("shape.h\(n).formant", "FORMANT \(n)", -12, 12, 0),
                  .knob("shape.h\(n).level", "LEVEL \(n)", -60, 6, -6, .decibels),
                  .knob("shape.h\(n).pan", "PAN \(n)", -100, 100, pans[n - 1])]
        }
        p += [.time("shape.glide", "SMOOTH", 300, 40),
              .knob("shape.humanize", "HUMANIZE", 0, 100, 25, .percent),
              .knob("shape.input", "INPUT", -24, 24, 0, .decibels),
              .knob("shape.mix", "MIX", 0, 100, 100, .percent),
              .knob("shape.output", "OUTPUT", -24, 12, 0, .decibels)]
        return p
    }()
    static let ix = KitIndex(params)
    static let mode = ix["shape.mode"], transform = ix["shape.transform"], range = ix["shape.range"]
    static let root = ix["shape.root"], scale = ix["shape.scale"], songKey = ix["shape.songkey"]
    static let pitch = ix["shape.pitch"], fine = ix["shape.fine"], formant = ix["shape.formant"]
    static let lead = ix["shape.lead"], leadPan = ix["shape.leadpan"]
    static let double = ix["shape.double"], detune = ix["shape.dbl.detune"], spread = ix["shape.dbl.delay"], width = ix["shape.dbl.width"]
    static let harmonyMode = ix["shape.hmode"], glide = ix["shape.glide"], humanize = ix["shape.humanize"]
    static let input = ix["shape.input"], mix = ix["shape.mix"], output = ix["shape.output"]
    /// Harmony `n` (1…4): its first parameter; on, interval, formant, level and pan follow in order.
    static func harmony(_ n: Int) -> Int { ix["shape.h1.on"] + (n - 1) * 5 }

    /// The look-ahead a MODE adds (seconds): a switch, read on the audio thread.
    static func lookAheadSeconds(_ mode: Int) -> Double { mode == 1 ? 0.025 : 0 }
    static func lookAhead(mode: Int, sampleRate: Double) -> Int { Int((sampleRate * lookAheadSeconds(mode)).rounded()) }
    /// What delay compensation is told: the look-ahead plus a head's resting delay.
    static func latency(mode: Int, sampleRate: Double) -> Int {
        lookAhead(mode: mode, sampleRate: sampleRate) + PeriodHead.baseDelay(sampleRate) - 1
    }

    /// The scale mask in force: the song's key with FOLLOW on (when the song has one), else KEY + SCALE.
    static func mask(_ v: KitValues, songMask: UInt16) -> UInt16 {
        if v.on(songKey) && songMask != 0 { return songMask }
        return MusicScale.all[min(max(v.int(scale), 0), MusicScale.all.count - 1)].mask(root: min(max(v.int(root), 0), 11))
    }

    /// The note `steps` notes of the scale above (below) `note`, itself a note of the scale (an
    /// empty or full mask counts every semitone). Allocation-free.
    static func scaleStep(from note: Int, steps: Int, mask: UInt16) -> Int {
        guard steps != 0 else { return note }
        let m = mask & 0xFFF
        guard m != 0, m != 0xFFF else { return note + steps }
        var q = note, left = abs(steps)
        let dir = steps > 0 ? 1 : -1
        while left > 0 {
            q += dir
            if m & (1 << UInt16(((q % 12) + 12) % 12)) != 0 { left -= 1 }
        }
        return q
    }

    /// Meters for the face (KitMailbox.meters).
    enum Meter {
        /// The sung pitch as a MIDI number with cents (0 = none).
        static let sung = 0
        /// The input level (peak of the block, 0…1).
        static let level = 1
        /// The scale mask in force.
        static let mask = 2
        /// The lead's pitch as heard (MIDI with cents; 0 = none).
        static let lead = 3
        /// Harmonies 1…4: the note each sings (MIDI with cents; −1 = off, 0 = no voice heard).
        static let harmony1 = 4
        /// The doubles' level (0…1) and a transient (1 for the block one was heard in).
        static let double = 8
        static let transient = 9
    }
}

/// One output voice. A plain value in raw storage (`ShapeshiftDSP.voices`).
struct ShapeshiftVoice {
    var head = PeriodHead()
    var on = false, running = false
    /// Pitch move in semitones: as heard now, and where it glides.
    var semis: Float = 0, target: Float = 0
    /// Read speed this control tick and its step per sample.
    var ratio: Float = 1, ratioStep: Float = 0
    /// Formant factor for the next analysis (1 = as sung).
    var factor: Float = 1
    /// Level (linear) as heard and its aim; side gains.
    var gain: Float = 0, gainTarget: Float = 0
    var panL = GainRamp(), panR = GainRamp()
    /// Extra delay after colouring (doubles' SPREAD, HUMANIZE timing), samples: as heard and its aim.
    var delay: Float = 0, delayTarget: Float = 0
    // During a SPREAD automation move, interpolate each otherwise discrete
    // delay-control tick, and retain the existing 80 ms movement law.
    var spreadMotionFrames = 0, delayRampFrames = 0
    var delayRampStep: Float = 0, delayRampEnd: Float = 0
    /// HUMANIZE: pitch (semitones), timing (samples) and level (dB) drift, as heard and their aims.
    var drift: Float = 0, driftTarget: Float = 0
    var lag: Float = 0, lagTarget: Float = 0
    var wobble: Float = 0, wobbleTarget: Float = 0
    var nextDraw = 0
    /// Harmonies: the scale note the voice is counted from (hysteresis) and the move it makes.
    var baseNote = -1
    var harmony: Float = 0
    /// ROBOT's pulse: where in its period, and the share of a pulse owed to the next sample.
    var phase: Float = 0, carry: Float = 0
    /// Colouring: which set of the owner's history, the past outputs' position, level match.
    var owner = 0, colourSet = 0, posOut = 0
    var meanOut: Float = 0, peakOut: Float = 0
    /// Where the voice's own delay ring writes next.
    var outWrite = 0
    var random = AudioRandom()
}

final class ShapeshiftDSP: KitEffectDSP, SongKeyFollower, KitLatencyModes {
    /// Set by the engine from the project's key (FOLLOW on); whole-word write.
    var songMask: UInt16 = 0
    let latencyParameters = ["shape.mode"]
    private(set) var latencyMode = 0
    func setLatencyValues(_ values: [Double]) { if let m = values.first { latencyMode = min(max(Int(m.rounded()), 0), 1) } }
    var latencySamples: Int { Shapeshift.latency(mode: latencyMode, sampleRate: sampleRate) }

    static func inMode(_ mode: Int) -> ShapeshiftDSP { let d = ShapeshiftDSP(); d.setLatencyValues([Double(mode)]); return d }

    private var sampleRate: Double = 48_000
    private var tracker = PitchLineTracker()
    private let lpc = LPCPredictor()
    private let excitation = DelayLine(), ahead = DelayLine(), dryL = DelayLine(), dryR = DelayLine()
    /// Each voice's own delay after colouring (raw rings, one per voice, `outSize` long).
    private var outRing: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var outSize = 1
    private var voices: UnsafeMutablePointer<ShapeshiftVoice> = .allocate(capacity: Shapeshift.voices)
    private var order = 24
    static let history = 16

    /// Whitening (shared) and each owner's colouring history: taps, gains, when each took over.
    private var whitenTaps: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var pastIn: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var posIn = 0
    private var colourTaps: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var colourGain: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var setStart: UnsafeMutablePointer<Int> = .allocate(capacity: 1)
    private var newestSet: UnsafeMutablePointer<Int> = .allocate(capacity: Shapeshift.voices)
    private var pastOut: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var prepared = false

    // Tracking and its schedule (MIX plays each reading on the sound it describes).
    private var hop = 0, hopSize = 256
    private var now = 0
    private var due = [Int](repeating: 0, count: 32), dueHz = [Float](repeating: 0, count: 32)
    private var queueHead = 0, queued = 0
    private var sung: Float = 0, period: Float = 0, voiced = false
    /// ROBOT: the scale note nearest the voice (every voice sings from it).
    private var robotNote: Float = 60
    private var voicedLevel: Float = 0
    private var lastRange = -1, playing = -1

    // Levels and detectors.
    private var meanIn: Float = 0, peakIn: Float = 0, excEnv: Float = 0
    private var fastEnv: Float = 0, slowEnv: Float = 0, holdoff = 0, quiet = 0
    private var meanCoef: Float = 0.001, peakRelease: Float = 0.9996, limitRelease: Float = 0.996
    private var envCoef: Float = 0.01, fastAttack: Float = 0.1, fastRelease: Float = 0.01, slowCoef: Float = 0.001
    private var samplesIn = 0, lpcHop = 0
    private var voiceInput = PitchVoiceInput()
    private var blockPeak: Float = 0, sawTransient = false
    private var mask: UInt16 = 0xFFF
    /// Gains as heard: input, output, MIX (they start where they are set, after a reset).
    private var inGain: Float = 1, outGain: Float = 1, wet: Float = 1
    private var meterTransform = 0
    private var snapGains = true

    deinit { free(); voices.deinitialize(count: prepared ? Shapeshift.voices : 0); voices.deallocate(); newestSet.deallocate() }

    private func free() {
        guard prepared else { return }
        for p in [whitenTaps, pastIn, colourTaps, colourGain, pastOut, outRing] { p.deallocate() }
        setStart.deallocate()
    }

    func prepare(sampleRate: Double, maximumFrames: Int) {
        if prepared { voices.deinitialize(count: Shapeshift.voices) }
        free()
        self.sampleRate = sampleRate
        tracker.prepare(sampleRate: sampleRate)
        voiceInput.prepare(sampleRate: sampleRate)
        // LINKED reads the envelope up to two octaves apart (factor ½ … 2).
        lpc.prepare(sampleRate: sampleRate, fastestSpeed: 2)
        // Formant peaks as sharp as sung (PITCHLINE widens each by about 230 Hz): SHAPESHIFT's
        // harmonics land far from where they were sung, and a widened envelope leaves part of
        // the sung peaks in the excitation, where they would move with the pitch. The lag
        // window and the noise floor still keep a peak from closing on a single harmonic.
        lpc.setWidening(1)
        order = lpc.order
        hopSize = LPCPredictor.hopSize(sampleRate)
        let reach = 0.0005 + 0.025 + 0.004 * 3 + 0.002
        excitation.prepare(maxSeconds: reach + 0.01, sampleRate: sampleRate)
        ahead.prepare(maxSeconds: Shapeshift.lookAheadSeconds(1) + 0.005, sampleRate: sampleRate)
        dryL.prepare(maxSeconds: 0.05, sampleRate: sampleRate); dryR.prepare(maxSeconds: 0.05, sampleRate: sampleRate)
        outSize = Int(0.1 * sampleRate) + 4
        outRing = .allocate(capacity: Shapeshift.voices * outSize); outRing.initialize(repeating: 0, count: Shapeshift.voices * outSize)
        let h = ShapeshiftDSP.history, n = Shapeshift.voices
        newestSet.initialize(repeating: 0, count: n)
        whitenTaps = .allocate(capacity: order); whitenTaps.initialize(repeating: 0, count: order)
        pastIn = .allocate(capacity: 2 * order); pastIn.initialize(repeating: 0, count: 2 * order)
        colourTaps = .allocate(capacity: n * h * order); colourTaps.initialize(repeating: 0, count: n * h * order)
        colourGain = .allocate(capacity: n * h); colourGain.initialize(repeating: 1, count: n * h)
        setStart = .allocate(capacity: n * h); setStart.initialize(repeating: 0, count: n * h)
        pastOut = .allocate(capacity: n * 2 * order); pastOut.initialize(repeating: 0, count: n * 2 * order)
        voices.initialize(repeating: ShapeshiftVoice(), count: n)
        for v in 0..<n {
            voices[v].head.prepare(sampleRate: sampleRate)
            voices[v].random = AudioRandom(seed: (AudioRandom.fixedSeed ?? UInt64.random(in: 1...UInt64.max)) &+ UInt64(v) &* 0x9E37_79B9)
        }
        prepared = true
        meanCoef = Float(1 - exp(-1 / (0.03 * sampleRate)))
        peakRelease = Float(exp(-1 / (0.05 * sampleRate)))
        limitRelease = Float(exp(-1 / (0.005 * sampleRate)))
        envCoef = Float(1 - exp(-1 / (0.01 * sampleRate)))
        fastAttack = Float(1 - exp(-1 / (0.0005 * sampleRate)))
        fastRelease = Float(1 - exp(-1 / (0.005 * sampleRate)))
        slowCoef = Float(1 - exp(-1 / (0.04 * sampleRate)))
        lastRange = -1; playing = -1
        reset()
    }

    func reset() {
        guard prepared else { return }
        tracker.reset(); voiceInput.reset(); lpc.reset()
        excitation.reset(); ahead.reset(); dryL.reset(); dryR.reset()
        outRing.update(repeating: 0, count: Shapeshift.voices * outSize)
        whitenTaps.update(repeating: 0, count: order); pastIn.update(repeating: 0, count: 2 * order); posIn = 0
        let h = ShapeshiftDSP.history, n = Shapeshift.voices
        colourTaps.update(repeating: 0, count: n * h * order); colourGain.update(repeating: 1, count: n * h)
        setStart.update(repeating: 0, count: n * h); pastOut.update(repeating: 0, count: n * 2 * order)
        for v in 0..<n {
            newestSet[v] = 0
            voices[v].head.reset()
            voices[v].running = false; voices[v].gain = 0; voices[v].colourSet = 0; voices[v].posOut = 0
            voices[v].meanOut = 0; voices[v].peakOut = 0; voices[v].baseNote = -1; voices[v].phase = 0; voices[v].carry = 0
        }
        hop = 0; now = 0; queueHead = 0; queued = 0; sung = 0; period = 0; voiced = false; voicedLevel = 0
        snapGains = true
        meanIn = 0; peakIn = 0; excEnv = 0; fastEnv = 0; slowEnv = 0; holdoff = 0; quiet = 0; samplesIn = 0; lpcHop = 0
    }

    // MARK: Block

    func process(_ block: StereoBlock, _ v: KitValues) {
        let mode = latencyMode
        if mode != playing {
            // A new MODE starts clean (the look-ahead and the heads hold another delay).
            reset()
            for i in 0..<Shapeshift.voices { voices[i].head.setFades(smooth: mode == 1) }
            playing = mode
        }
        let range = min(max(v.int(Shapeshift.range), 0), PitchLine.voices.count - 1)
        if range != lastRange { lastRange = range; tracker.setRange(low: PitchLine.voiceHz[range].low, high: PitchLine.voiceHz[range].high) }
        mask = Shapeshift.mask(v, songMask: songMask)
        let transform = min(max(v.int(Shapeshift.transform), 0), 3)
        meterTransform = transform
        let lookAhead = Shapeshift.lookAhead(mode: mode, sampleRate: sampleRate)
        let latency = Shapeshift.latency(mode: mode, sampleRate: sampleRate)
        let inTarget = powf(10, v.f(Shapeshift.input) / 20), outTarget = powf(10, v.f(Shapeshift.output) / 20)
        let wetTarget = MixLaw.wet(v.f(Shapeshift.mix) / 100)      // the shared early-in MIX curve
        if snapGains { inGain = inTarget; outGain = outTarget; wet = wetTarget; snapGains = false }
        let glide = v.f(Shapeshift.glide) / 1000
        let tick = 32
        let glideCoef: Float = glide < 0.0005 ? 1 : 1 - expf(-Float(tick) / (glide * Float(sampleRate)))
        let gainCoef = 1 - expf(-1 / (0.01 * Float(sampleRate)))
        let driftCoef = 1 - expf(-Float(tick) / (0.25 * Float(sampleRate)))
        let delayCoef = 1 - expf(-Float(tick) / (0.08 * Float(sampleRate)))
        configure(v, frames: block.frames)
        var top: Float = 0
        sawTransient = false
        let order = self.order
        var i = 0
        while i < block.frames {
            let end = min(block.frames, i + tick)
            controlTick(v, transform: transform, glideCoef: glideCoef, driftCoef: driftCoef, delayCoef: delayCoef, samples: end - i)
            while i < end {
                let l = block.left[i], r = block.right[i]
                top = max(top, max(abs(l), abs(r)))
                inGain += (inTarget - inGain) * gainCoef
                outGain += (outTarget - outGain) * gainCoef
                wet += (wetTarget - wet) * gainCoef
                let x = voiceInput.sample(l, r) * inGain
                // The tracker hears the voice as it arrives; the path plays it after the look-ahead.
                tracker.push(x)
                hop += 1
                if hop >= hopSize { hop = 0; heard(lookAhead: lookAhead) }
                playDue()
                var p = x
                if lookAhead > 0 { ahead.push(x); p = ahead.readInt(lookAhead + 1) }
                // Levels, the attack detector and the analysis of the sound being played.
                meanIn += (p * p - meanIn) * meanCoef
                peakIn = max(abs(p), peakIn * peakRelease)
                let a = abs(p)
                fastEnv += (a - fastEnv) * (a > fastEnv ? fastAttack : fastRelease)
                slowEnv += (a - slowEnv) * slowCoef
                if holdoff > 0 { holdoff -= 1 }
                if holdoff == 0 && fastEnv > 0.004 && fastEnv > 4 * slowEnv {
                    // An attack: every head starts again at its resting point, so it plays once, on time.
                    for k in 0..<Shapeshift.voices where voices[k].running { voices[k].head.rejoin(fade: 24, ratio: voices[k].ratio) }
                    holdoff = Int(0.06 * sampleRate)
                    sawTransient = true
                }
                if a < 1e-5 { quiet += 1 } else { quiet = 0 }
                lpc.push(p)
                samplesIn += 1
                lpcHop += 1
                if lpcHop >= hopSize { lpcHop = 0; analyse() }
                // Whiten once: the excitation every voice shifts.
                let e = p + Self.lpcDot(whitenTaps, pastIn + posIn, order: order)
                posIn -= 1; if posIn < 0 { posIn = order - 1 }
                pastIn[posIn] = p; pastIn[posIn + order] = p
                excitation.push(e)
                excEnv += (e * e - excEnv) * envCoef
                let silent = quiet > 256
                var sumL: Float = 0, sumR: Float = 0
                for k in 0..<Shapeshift.voices where voices[k].running {
                    let y = voice(k, transform: transform, silent: silent, gainCoef: gainCoef)
                    sumL += y * voices[k].panL.next(); sumR += y * voices[k].panR.next()
                }
                dryL.push(l); dryR.push(r)
                let dl = dryL.readInt(latency + 1), dr = dryR.readInt(latency + 1)
                block.left[i] = (dl + (sumL - dl) * wet) * outGain
                block.right[i] = (dr + (sumR - dr) * wet) * outGain
                now += 1
                i += 1
            }
        }
        blockPeak = top
    }

    // Both LPC orders are fixed multiples of eight (24 at base rates, 32 at
    // high rates). Unroll those tiny dot products: no per-sample loop setup,
    // remainder test, or Accelerate call overhead while colouring each voice.
    // The reduction order is identical to VectorOps.dot's SIMD fallback.
    @inline(__always) private static func lpcDot(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, order: Int) -> Float {
        guard order == 24 || order == 32 else { return VectorOps.dot(a, b, count: order) }
        let x = UnsafeRawPointer(a), y = UnsafeRawPointer(b)
        var sum = x.loadUnaligned(as: SIMD8<Float>.self) * y.loadUnaligned(as: SIMD8<Float>.self)
        sum += x.loadUnaligned(fromByteOffset: 32, as: SIMD8<Float>.self) * y.loadUnaligned(fromByteOffset: 32, as: SIMD8<Float>.self)
        sum += x.loadUnaligned(fromByteOffset: 64, as: SIMD8<Float>.self) * y.loadUnaligned(fromByteOffset: 64, as: SIMD8<Float>.self)
        if order == 32 {
            sum += x.loadUnaligned(fromByteOffset: 96, as: SIMD8<Float>.self) * y.loadUnaligned(fromByteOffset: 96, as: SIMD8<Float>.self)
        }
        return sum.sum()
    }

    // MARK: Voices

    /// One voice, one sample: its excitation (shifted, a pulse or breath), coloured, levelled, delayed.
    @inline(__always) private func voice(_ k: Int, transform: Int, silent: Bool, gainCoef: Float) -> Float {
        var s: Float
        var colourDelay = 0
        switch transform {
        case 2, 3:
            // ROBOT: a pulse at the voice's note while a voice is heard (breath on consonants);
            // WHISPER: breath. Each at the excitation's level.
            let level = excEnv.squareRoot()
            if transform == 2 && voiced && sung > 0 {
                let hz = 440 * exp2f((robotNote + voices[k].semis - 69) / 12)
                let p = Float(sampleRate) / max(hz, 20)
                s = voices[k].carry
                voices[k].carry = 0
                voices[k].phase += 1 / p
                if voices[k].phase >= 1 {
                    voices[k].phase -= 1
                    // Split between this sample and the next by where the period ended.
                    let f = voices[k].phase * p
                    let amp = level * p.squareRoot()
                    s += amp * (1 - min(f, 1)); voices[k].carry = amp * min(f, 1)
                }
            } else {
                s = voices[k].random.bipolar() * 1.732 * level
            }
        default:
            voices[k].ratio += voices[k].ratioStep
            let at = voices[k].head.step(ratio: voices[k].ratio, period: period, silent: silent)
            s = excitation.read(at.delay)
            if at.fading { s = s * (1 - at.weight) + excitation.read(at.from) * at.weight }
            colourDelay = Int(at.delay) - 1
        }
        var y = colour(k, s, due: samplesIn - colourDelay)
        // The voice keeps the singer's loudness (mean squares over ~30 ms) and never peaks above
        // 1.5 times the voice going in.
        let m = min(abs(y), peakIn * 1.5)
        voices[k].meanOut += (m * m - voices[k].meanOut) * meanCoef
        voices[k].peakOut = max(abs(y), voices[k].peakOut * limitRelease)
        var match = voices[k].meanOut > 1e-12 ? min(max((meanIn / voices[k].meanOut).squareRoot(), 0.5), 2) : 1
        if voices[k].peakOut * match > peakIn * 1.5 { match = peakIn * 1.5 / max(voices[k].peakOut, 1e-9) }
        voices[k].gain += (voices[k].gainTarget - voices[k].gain) * gainCoef
        y *= match * voices[k].gain
        let movingSpread = voices[k].delayRampFrames > 0
        if movingSpread {
            voices[k].delayRampFrames -= 1
            voices[k].delay = voices[k].delayRampFrames == 0 ? voices[k].delayRampEnd : voices[k].delay + voices[k].delayRampStep
        }
        if movingSpread || voices[k].delay > 0.5 || voices[k].delayTarget > 0.5 {
            // The voice's own ring: write, then read `delay` samples back (linear between two).
            let ring = outRing + k * outSize
            var w = voices[k].outWrite
            ring[w] = y
            let d = min(voices[k].delay, Float(outSize - 3))
            let i = Int(d), f = d - Float(i)
            var a = w - i; if a < 0 { a += outSize }
            var b = a - 1; if b < 0 { b += outSize }
            y = ring[a] + (ring[b] - ring[a]) * f
            w += 1; if w >= outSize { w = 0 }
            voices[k].outWrite = w
        }
        if !voices[k].on && voices[k].gain < 1e-4 { voices[k].running = false }
        return y
    }

    /// The (shifted) excitation → the voice with its formants (the owner's envelope as heard
    /// `due`). Each sample uses the envelope it was whitened with.
    @inline(__always) private func colour(_ k: Int, _ e: Float, due: Int) -> Float {
        let h = ShapeshiftDSP.history, owner = voices[k].owner, newest = newestSet[owner]
        var set = voices[k].colourSet
        while set != newest {
            let n = (set + 1) % h
            guard setStart[owner * h + n] <= due else { break }
            set = n
        }
        voices[k].colourSet = set
        let taps = colourTaps + (owner * h + set) * order
        let past = pastOut + k * 2 * order
        var pos = voices[k].posOut
        var y = e * colourGain[owner * h + set] - Self.lpcDot(taps, past + pos, order: order)
        if !y.isFinite || abs(y) > 64 {
            // Never ring away: start the colouring clean.
            past.update(repeating: 0, count: 2 * order)
            y = 0
        }
        pos -= 1; if pos < 0 { pos = order - 1 }
        past[pos] = y; past[pos + order] = y
        voices[k].posOut = pos
        return y
    }

    /// One analysis: the whitening filter as heard, and each owner's colouring filter (the
    /// envelope read `factor` times faster: formants that much higher).
    private func analyse() {
        // One autocorrelation serves every envelope (each owner's is that one read at its speed).
        guard lpc.measure(), let flat = lpc.predictMeasured(speed: 1, into: whitenTaps) else { return }
        let h = ShapeshiftDSP.history
        for k in 0..<Shapeshift.voices where voices[k].running && voices[k].owner == k {
            let newest = (newestSet[k] + 1) % h
            newestSet[k] = newest
            setStart[k * h + newest] = samplesIn
            for j in 0..<Shapeshift.voices where voices[j].owner == k && voices[j].colourSet == newest {
                voices[j].colourSet = (newest + 1) % h          // never overrun
            }
            let taps = colourTaps + (k * h + newest) * order
            let f = voices[k].factor
            if abs(f - 1) < 1e-4 {
                taps.update(from: whitenTaps, count: order); colourGain[k * h + newest] = 1
            } else if let moved = lpc.predictMeasured(speed: f, into: taps) {
                // Same loudness: the moved envelope's error power against the kept one's.
                colourGain[k * h + newest] = Float((moved / flat).squareRoot())
            } else {
                taps.update(from: whitenTaps, count: order); colourGain[k * h + newest] = 1
            }
        }
    }

    // MARK: Tracking

    /// A reading from the tracker: played at once in LIVE, on the sound it describes in MIX.
    private func heard(lookAhead: Int) {
        let hz = tracker.hz
        if lookAhead == 0 { take(hz); return }
        guard queued < due.count else { return }
        let i = (queueHead + queued) % due.count
        due[i] = now + max(0, lookAhead - tracker.delaySamples)
        dueHz[i] = hz
        queued += 1
    }

    @inline(__always) private func playDue() {
        while queued > 0 && due[queueHead] <= now {
            take(dueHz[queueHead])
            queueHead = (queueHead + 1) % due.count
            queued -= 1
        }
    }

    private func take(_ hz: Float) {
        if hz > 0 {
            sung = 69 + 12 * log2f(hz / 440)
            period = Float(sampleRate) / hz
            voiced = true
            robotNote = Float(PitchLineCorrector.nearest(sung, mask: mask))
        } else {
            voiced = false
        }
        harmonies()
    }

    /// Each harmony's move from the sung note: INTERVAL steps of the scale (from the scale note
    /// nearest the voice, held until the voice is past half way plus a margin) or semitones.
    private func harmonies() {
        guard scaleSteps else {
            for n in 1...Shapeshift.harmonies { voices[2 + n].harmony = Float(intervals[n - 1]) }
            return
        }
        guard voiced, sung > 0 else { return }
        for n in 1...Shapeshift.harmonies {
            let k = 2 + n
            guard voices[k].on else { continue }
            var base = voices[k].baseNote
            if base < 0 || abs(sung - Float(base)) > 0.5 + PitchLineCorrector.hysteresis || mask & (1 << UInt16(((base % 12) + 12) % 12)) == 0 {
                base = PitchLineCorrector.nearest(sung, mask: mask)
            }
            voices[k].baseNote = base
            voices[k].harmony = Float(Shapeshift.scaleStep(from: base, steps: intervals[n - 1], mask: mask) - base)
        }
    }

    // MARK: Controls

    private var intervals = [Int](repeating: 0, count: Shapeshift.harmonies)
    private var scaleSteps = true

    /// Once per block: which voices sound, their levels, pans, formants and base delays.
    private func configure(_ v: KitValues, frames: Int) {
        scaleSteps = v.int(Shapeshift.harmonyMode) == 0
        let sr = Float(sampleRate)
        func pan(_ p: Float) -> (Float, Float) {
            let a = (min(max(p, -1), 1) + 1) * Float.pi / 4
            return (cosf(a) * 1.41421356, sinf(a) * 1.41421356)
        }
        func db(_ x: Float) -> Float { x <= -59.9 ? 0 : powf(10, x / 20) }
        let leadFormant = v.f(Shapeshift.formant)
        // LEAD
        set(0, on: true, gain: db(v.f(Shapeshift.lead)), pan: pan(v.f(Shapeshift.leadPan) / 100), formant: leadFormant, owner: 0, delay: 0, frames: frames)
        // DOUBLE: two copies, left and right of the lead by WIDTH, SPREAD and 0.6 × SPREAD late.
        let amount = v.f(Shapeshift.double) / 100
        let width = v.f(Shapeshift.width) / 100
        let spread = v.f(Shapeshift.spread) / 1000 * sr
        let dbl = amount * 0.8
        set(1, on: amount > 0, gain: dbl, pan: pan(-width), formant: leadFormant, owner: 0, delay: spread, frames: frames)
        set(2, on: amount > 0, gain: dbl, pan: pan(width), formant: leadFormant, owner: 0, delay: spread * 0.6, frames: frames)
        // VOICE 1–4
        for n in 1...Shapeshift.harmonies {
            let b = Shapeshift.harmony(n), k = 2 + n
            let interval = Int(v[b + 1].rounded())
            if interval != intervals[n - 1] { intervals[n - 1] = interval; voices[k].baseNote = -1 }
            set(k, on: v.on(b), gain: db(v.f(b + 3)), pan: pan(v.f(b + 4) / 100), formant: v.f(b + 2), owner: k, delay: 0, frames: frames)
        }
        harmonies()
    }

    private var formantSemis = [Float](repeating: 0, count: Shapeshift.voices)
    private var baseDelay = [Float](repeating: 0, count: Shapeshift.voices)
    private var baseGain = [Float](repeating: 0, count: Shapeshift.voices)

    private func set(_ k: Int, on: Bool, gain: Float, pan: (Float, Float), formant: Float, owner: Int, delay: Float, frames: Int) {
        if voices[k].running && delay != baseDelay[k] {
            // Eight decay constants cover the whole transition to its settled tap;
            // do not alter the fixed-preset HUMANIZE-only delay path.
            voices[k].spreadMotionFrames = Int(0.64 * sampleRate)
        }
        if on && !voices[k].running {
            // A voice starting: from silence, at its resting point, with a clean colouring.
            voices[k].running = true
            voices[k].gain = 0
            voices[k].head.reset()
            voices[k].semis = voices[k].target
            voices[k].ratio = exp2f(voices[k].semis / 12)
            voices[k].ratioStep = 0
            voices[k].colourSet = newestSet[owner]
            voices[k].posOut = 0
            (pastOut + k * 2 * order).update(repeating: 0, count: 2 * order)
            voices[k].meanOut = 0; voices[k].peakOut = 0
            voices[k].delay = delay
            voices[k].spreadMotionFrames = 0; voices[k].delayRampFrames = 0
            voices[k].panL = GainRamp(pan.0); voices[k].panR = GainRamp(pan.1)
            (outRing + k * outSize).update(repeating: 0, count: outSize)
            voices[k].outWrite = 0
        }
        voices[k].on = on
        voices[k].owner = owner
        baseGain[k] = on ? gain : 0
        voices[k].panL.set(pan.0); voices[k].panR.set(pan.1)
        voices[k].panL.begin(frames: frames); voices[k].panR.begin(frames: frames)
        formantSemis[k] = formant
        baseDelay[k] = delay
    }

    /// Every 32 samples: pitch targets and glides, HUMANIZE's drift, formant factors, read speeds.
    @inline(__always) private func controlTick(_ v: KitValues, transform: Int, glideCoef: Float, driftCoef: Float, delayCoef: Float, samples: Int) {
        let leadSemis = Float(v.int(Shapeshift.pitch)) + v.f(Shapeshift.fine) / 100
        let detune = v.f(Shapeshift.detune) / 100
        let human = v.f(Shapeshift.humanize) / 100
        let sr = Float(sampleRate)
        // The harmonies sit lower on consonants and breaths (they follow the voiced parts).
        voicedLevel += ((voiced ? 1 : 0.3) - voicedLevel) * 0.12
        for k in 0..<Shapeshift.voices where voices[k].running {
            var target: Float
            switch k {
            case 0: target = leadSemis
            case 1: target = leadSemis - detune
            case 2: target = leadSemis + detune
            default: target = voices[k].harmony
            }
            // HUMANIZE: doubles and harmonies drift on their own, a new aim every 0.15–0.45 s.
            if k > 0 {
                if now >= voices[k].nextDraw {
                    voices[k].nextDraw = now + Int((0.15 + 0.3 * abs(voices[k].random.bipolar())) * sr)
                    voices[k].driftTarget = voices[k].random.bipolar() * human * (k < 3 ? 0.08 : 0.12)
                    voices[k].lagTarget = abs(voices[k].random.bipolar()) * human * 0.015 * sr
                    voices[k].wobbleTarget = voices[k].random.bipolar() * human * 1.5
                }
                voices[k].drift += (voices[k].driftTarget - voices[k].drift) * driftCoef
                voices[k].lag += (voices[k].lagTarget - voices[k].lag) * driftCoef
                voices[k].wobble += (voices[k].wobbleTarget - voices[k].wobble) * driftCoef
                target += voices[k].drift
            }
            voices[k].target = target
            voices[k].semis += (target - voices[k].semis) * glideCoef
            let next = exp2f(voices[k].semis / 12)
            voices[k].ratioStep = (next - voices[k].ratio) / Float(max(samples, 1))
            let formant = formantSemis[voices[k].owner]
            voices[k].factor = min(2, max(0.5, exp2f((formant + (transform == 1 ? voices[k].semis : 0)) / 12)))
            let duck: Float = k >= 3 ? voicedLevel : 1
            voices[k].gainTarget = baseGain[k] * duck * (k > 0 ? exp2f(voices[k].wobble / 6.02) : 1)
            voices[k].delayTarget = baseDelay[k] + voices[k].lag
            let nextDelay = voices[k].delay + (voices[k].delayTarget - voices[k].delay) * delayCoef
            if voices[k].spreadMotionFrames > 0 {
                voices[k].spreadMotionFrames = max(0, voices[k].spreadMotionFrames - samples)
                voices[k].delayRampEnd = nextDelay
                voices[k].delayRampStep = (nextDelay - voices[k].delay) / Float(max(samples, 1))
                voices[k].delayRampFrames = samples
            } else {
                voices[k].delay = nextDelay
                voices[k].delayRampFrames = 0
            }
        }
    }

    // MARK: Meters

    func meter(_ out: UnsafeMutablePointer<Float>) {
        out[Shapeshift.Meter.sung] = voiced ? sung : 0
        out[Shapeshift.Meter.level] = blockPeak
        out[Shapeshift.Meter.mask] = Float(mask)
        let heardPitch = meterTransform == 2 ? robotNote : sung
        let pitched = voiced && meterTransform != 3 && wet > 0.0001 && blockPeak > 0.0001
        out[Shapeshift.Meter.lead] = pitched && voices[0].gain > 0.0001 ? heardPitch + voices[0].semis : 0
        for n in 1...Shapeshift.harmonies {
            let k = 2 + n
            out[Shapeshift.Meter.harmony1 + n - 1] = voices[k].on ? (pitched && voices[k].gain > 0.0001 ? heardPitch + voices[k].semis : 0) : -1
        }
        out[Shapeshift.Meter.double] = voices[1].running ? voices[1].gain / 0.8 : 0
        out[Shapeshift.Meter.transient] = sawTransient ? 1 : 0
    }
}
