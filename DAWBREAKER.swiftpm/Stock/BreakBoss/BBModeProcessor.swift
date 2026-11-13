// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from BreakBoss. Renamed types: see Stock/BreakBoss/PORT_NOTES.md.
import Foundation

// MARK: - The sound of each faceplate, and the seven knobs on the bottom row
//
// MODERN   clean, hard-hitting, forward.
// VINTAGE  live drums, dry at 0%: its tape (saturation, a low-end bump and a rolled-off top like an
//          old sampler) comes in with DRIVE. No reverb or delay (Oct 26).
// TEXTURE  the same knobs, plus a downsampled (lower sample rate, 12-bit) sound, instability
//          (tape wow and flutter, and the warp below), a tempo-synced delay and a plate reverb.
//          WARP: every bar or two it rolls a new scene (how far the pitch swings up and down, how
//          fast it wobbles, its shape, how hard the resonant filter sweeps against it). GLITCH: some
//          1/16s stutter. Oct 17 (Face 2's Texture knobs): WARP and GLITCH have their own knobs
//          (they used to follow INSTABILITY), the reverb has DECAY and PRE-DELAY, and a double tap on
//          DELAY frees it from the tempo (300 ms) or locks it back to a dotted 1/8.
//
// Oct 24 (Tyrone): each mode has its own seven-knob section (TrackFX.params); DRIVE replaces BOOST
// in Vintage and Texture. Settings.keepSection keeps the other modes' knobs out of the sound.
//
// Oct 26 (Tyrone): Texture is the only mode with reverb and delay. Modern and Vintage are dry with
// every knob at 0%: Vintage's always-on tape lifted every drum's room tail about 5 dB (it sounded like
// reverb), so it now rides on DRIVE (none at 0%, the old full tape at 100%).
//
// Oct 28 (Tyrone): Texture is dry at 0% too. Nothing inside its algorithm plays on its own any more
// (no built-in downsampling, wow, warp, stutters or grit): each effect comes in only as its knob is
// turned up. Its reverb is a bright drum plate (PlateReverb), high-passed so it never muddies the lows.
//
// BOOST    low-end and level push into the chain.
// DRIVE    BOOST's push plus tape saturation into the GRIT stage (Vintage, Texture).
// PUNCH    transient shaper: louder attacks, a little less sustain.
// ANALOG EQ  console-style curve: tight low shelf, scooped low-mids, airy top.
// GRIT     saturation (2x oversampled so it doesn't alias).
// SHINE    high-frequency exciter.
// TIGHTEN  shortens every drum's tail (done per voice in the engine).
// NOISE    hiss / crackle under the drums; follows the drums so silence stays silent.
//
// All buffers are made in init(); process() never allocates.
//
// Oct 19 (Tyrone): each track on Face 2 has its own copy of these knobs. A track's copy is an
// insert on that track (`Settings.insert`): only what its own knobs add, none of the mode's fixed
// colour (Vintage's tape bump and top on DRIVE, Texture's grit), which the main chain already gives every drum.
// So a track with its knobs at zero sounds exactly as it did.

final class BusProcessor {
    private var sr: Float = 48_000

    // Boost / Vintage
    private var boostShelf = [BBBiquad(), BBBiquad()]
    private var headBump = [BBBiquad(), BBBiquad()]
    private var tapeLP = [BBBiquad(), BBBiquad()]
    // Punch
    private var fast = EnvelopeFollower()
    private var slow = EnvelopeFollower()
    // Analog EQ
    private var eqLow = [BBBiquad(), BBBiquad()]
    private var eqMid = [BBBiquad(), BBBiquad()]
    private var eqHigh = [BBBiquad(), BBBiquad()]
    // Grit (+ Vintage tape) at 2x
    private var oversample = HalfBandOversampler()
    // Shine
    private var shineHP = [BBBiquad(), BBBiquad()]
    private var shineShelf = [BBBiquad(), BBBiquad()]
    // Texture: downsampling
    private var holdPhase: Float = 0
    private var held: (Float, Float) = (0, 0)
    private var preDS = [BBBiquad(), BBBiquad()]
    // Texture: instability (modulated short delay)
    private let wowSize = 4096
    private let wow: UnsafeMutablePointer<Float>
    private var wowIndex = 0
    private var wowPhase: Float = 0
    private var flutterPhase: Float = 0
    private var drift: Float = 0
    private var driftTarget: Float = 0
    private var driftCount = 0
    // Texture: tempo-synced delay
    private let delaySize: Int
    private let delayL: UnsafeMutablePointer<Float>
    private let delayR: UnsafeMutablePointer<Float>
    private var delayIndex = 0
    private var delayLP = [OnePole(), OnePole()]
    private var delaySamples = Smoothed(12_000)
    // Texture: plate reverb
    private var verb: PlateReverb
    /// Stands in for `verb` while a chunk runs the real one from a local (processChunk).
    private var verbSpare = PlateReverb()
    // Texture: WARP. A two-head pitch shifter whose pitch swings up and down, a resonant filter
    // sweeping against it, and stutters that repeat the start of a 1/16. Its settings are a
    // random "scene" that changes every bar or two.
    private let warpSize: Int
    private let warpL: UnsafeMutablePointer<Float>
    private let warpR: UnsafeMutablePointer<Float>
    /// WARP's heads, filters and scene (processChunk runs it from a local; see Warp).
    private var warp = Warp()
    private let stutterSize: Int
    private let stutterL: UnsafeMutablePointer<Float>
    private let stutterR: UnsafeMutablePointer<Float>
    private var stutterIndex = 0
    private var glitchBeat: Double = 0
    private var stutterStep = Int.min
    private var stutterOn = false
    private var stutterStart = 0
    private var stutterLength = 1
    private var stutterPos = 0
    private var stutterReverse = false
    private var stutterMix = Smoothed(0)
    // Noise
    private var rng = KRandom(seed: 0xC0FFEE)
    private var noiseEnv = EnvelopeFollower()
    private var hissLP = [OnePole(), OnePole()]
    private var hissHP = [OnePole(), OnePole()]
    private var crackle: Float = 0
    // Clean-up: the DC filter fades out (20 ms) while every knob of the section sits at 0, so 0 is a true bypass
    private var dcBlock = [OnePole(), OnePole()]
    private var cleanUp = Smoothed(0)

    // Last settings (coefficients are only recomputed when something moves)
    private var lastBoost: Float = -1, lastEQ: Float = -1, lastShine: Float = -1, lastResample: Float = -1, lastMode = -1

    /// `compact`: a track's insert (Face 2). Shorter delay and stutter memory (still more than the
    /// longest dotted 1/8 and stutter at 40 BPM, 48 kHz), so twelve tracks stay light.
    init(compact: Bool = false) {
        delaySize = compact ? 65_536 : 262_144
        warpSize = 16_384
        stutterSize = compact ? 32_768 : 131_072
        wow = .allocate(capacity: wowSize)
        wow.initialize(repeating: 0, count: wowSize)
        delayL = .allocate(capacity: delaySize)
        delayR = .allocate(capacity: delaySize)
        delayL.initialize(repeating: 0, count: delaySize)
        delayR.initialize(repeating: 0, count: delaySize)
        warpL = .allocate(capacity: warpSize)
        warpR = .allocate(capacity: warpSize)
        warpL.initialize(repeating: 0, count: warpSize)
        warpR.initialize(repeating: 0, count: warpSize)
        stutterL = .allocate(capacity: stutterSize)
        stutterR = .allocate(capacity: stutterSize)
        stutterL.initialize(repeating: 0, count: stutterSize)
        stutterR.initialize(repeating: 0, count: stutterSize)
        verb = PlateReverb()
        prepare(sampleRate: 48_000)
    }

    deinit {
        wow.deallocate()
        delayL.deallocate()
        delayR.deallocate()
        warpL.deallocate()
        warpR.deallocate()
        stutterL.deallocate()
        stutterR.deallocate()
    }

    func prepare(sampleRate: Double) {
        sr = Float(sampleRate)
        fast.set(attackMs: 0.3, releaseMs: 18, sr: sr)
        slow.set(attackMs: 12, releaseMs: 120, sr: sr)
        noiseEnv.set(attackMs: 2, releaseMs: 380, sr: sr)
        for c in 0..<2 {
            headBump[c].peak(95, q: 0.9, db: 2.5, sr: sr)
            tapeLP[c].lowPass(12_500, q: 0.6, sr: sr)
            preDS[c].lowPass(8_200, q: 0.7, sr: sr)
            shineHP[c].highPass(3_500, q: 0.7, sr: sr)
            delayLP[c].setCutoff(3_800, sr: sr)
            hissLP[c].setCutoff(7_000, sr: sr)
            hissHP[c].setCutoff(1_800, sr: sr)
            dcBlock[c].setCutoff(18, sr: sr)
        }
        delaySamples.configure(ms: 60, sr: sr)
        verb.prepare(sampleRate: sr)
        warp.window = min(Float(warpSize - 8), sr * 0.05)     // 50 ms grains
        warp.mix.configure(ms: 40, sr: sr)
        stutterMix.configure(ms: 3, sr: sr)
        cleanUp.configure(ms: 20, sr: sr)
        warp.filter0.set(1_200, q: 0.8, sr: sr); warp.filter1.set(1_200, q: 0.8, sr: sr)
        lastBoost = -1; lastEQ = -1; lastShine = -1; lastResample = -1; lastMode = -1
        // an 8 ms time constant: 95% of a turn is heard within ~25 ms, with no steps on the way
        glideCoef = 1 - expf(-Float(BusProcessor.glideChunk) / (0.008 * sr))
        reset()
    }

    func reset() {
        glideStarted = false
        for c in 0..<2 {
            boostShelf[c].reset(); headBump[c].reset(); tapeLP[c].reset()
            eqLow[c].reset(); eqMid[c].reset(); eqHigh[c].reset()
            shineHP[c].reset(); shineShelf[c].reset(); preDS[c].reset()
        }
        wow.update(repeating: 0, count: wowSize)
        delayL.update(repeating: 0, count: delaySize)
        delayR.update(repeating: 0, count: delaySize)
        verb.reset()
        warpL.update(repeating: 0, count: warpSize)
        warpR.update(repeating: 0, count: warpSize)
        stutterL.update(repeating: 0, count: stutterSize)
        stutterR.update(repeating: 0, count: stutterSize)
        warp.filter0.reset(); warp.filter1.reset()
        warp.mix.jump(0); stutterMix.jump(0); cleanUp.jump(0)
        stutterOn = false; stutterStep = Int.min; warp.head = 0; warp.ratio = 1; warp.sceneSteps = 0
        fast.value = 0; slow.value = 0; noiseEnv.value = 0
    }

    struct Settings {
        var mode: SoundMode = .modern
        var boost: Float = 0
        var punch: Float = 0
        var analogEQ: Float = 0
        var grit: Float = 0
        var shine: Float = 0
        var noise: Float = 0
        var tempo: Double = 120
        var resample: Float = 0
        var instability: Float = 0
        var delay: Float = 0
        var reverb: Float = 0
        var drive: Float = 0
        var warp: Float = 0
        var glitch: Float = 0
        var reverbDecay: Float = 0.5
        var reverbPredelay: Float = 0
        var delaySync = true
        /// A track's own knobs (Face 2): only what they add, without the mode's fixed colour.
        var insert = false
        /// The transport's beat at this block's first sample, while playing (stutters land on its 1/16s).
        var beat: Double?

        /// Oct 26 to 28, Texture's RESAMPLE and INSTABILITY sat on a built-in lo-fi floor: at zero
        /// they played like their old 50%. Only KnockState's migration of older saves still uses it.
        static let textureBase: Float = 0.5

        /// Only the mode's own FX section reaches the sound (Tyrone, Oct 24; TrackFX.params), so a
        /// knob left turned in another mode can't colour this one. DRIVE (Vintage, Texture) takes
        /// BOOST's push (level and low shelf) on top of its tape saturation; Texture's INSTABILITY
        /// also warps and stutters, its reverb at the middle DECAY and no PRE-DELAY.
        mutating func keepSection() {
            switch mode {
            case .modern:
                drive = 0
            case .vintage:
                boost = drive
            case .texture:
                boost = drive; punch = 0; analogEQ = 0; grit = 0
                warp = instability; glitch = instability
                reverbDecay = KParam.reverbDecay.defaultValue; reverbPredelay = KParam.reverbPredelay.defaultValue
            }
        }
    }

    // The knobs as the sound hears them: glided towards where they're set, so a turn sweeps
    // smoothly instead of stepping once per audio block (Tyrone, Oct 29: "stepped, not smooth").
    private var glided = Settings()
    private var glideStarted = false
    /// Samples per glide step, and how far each step closes the gap (most of the way in ~25 ms).
    private static let glideChunk = 32
    private var glideCoef: Float = 0.05

    /// Processes `count` stereo samples in place, in short pieces while a knob is still gliding.
    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int, _ s: Settings) {
        if !glideStarted || s.mode != glided.mode || s.insert != glided.insert {
            // first block, or another mode / chain: its knobs come in where they are
            glided = s
            glideStarted = true
            processChunk(left, right, count: count, s)
            return
        }
        var done = 0
        var first = true
        while done < count {
            let n = glide(towards: s) ? min(BusProcessor.glideChunk, count - done) : count - done
            var piece = glided
            // the transport's beat belongs to the block's first sample only (stutters count on from it)
            piece.beat = first ? s.beat : nil
            processChunk(left + done, right + done, count: n, piece)
            done += n
            first = false
        }
    }

    /// One step of every knob towards its setting. True while any of them is still moving.
    private func glide(towards s: Settings) -> Bool {
        let c = glideCoef
        var moving = false
        moving = BusProcessor.step(&glided.boost, s.boost, c) || moving
        moving = BusProcessor.step(&glided.punch, s.punch, c) || moving
        moving = BusProcessor.step(&glided.analogEQ, s.analogEQ, c) || moving
        moving = BusProcessor.step(&glided.grit, s.grit, c) || moving
        moving = BusProcessor.step(&glided.shine, s.shine, c) || moving
        moving = BusProcessor.step(&glided.noise, s.noise, c) || moving
        moving = BusProcessor.step(&glided.resample, s.resample, c) || moving
        moving = BusProcessor.step(&glided.instability, s.instability, c) || moving
        moving = BusProcessor.step(&glided.delay, s.delay, c) || moving
        moving = BusProcessor.step(&glided.reverb, s.reverb, c) || moving
        moving = BusProcessor.step(&glided.drive, s.drive, c) || moving
        moving = BusProcessor.step(&glided.warp, s.warp, c) || moving
        moving = BusProcessor.step(&glided.glitch, s.glitch, c) || moving
        moving = BusProcessor.step(&glided.reverbDecay, s.reverbDecay, c) || moving
        moving = BusProcessor.step(&glided.reverbPredelay, s.reverbPredelay, c) || moving
        glided.tempo = s.tempo; glided.delaySync = s.delaySync
        return moving
    }

    @inline(__always)
    private static func step(_ v: inout Float, _ target: Float, _ c: Float) -> Bool {
        let d = target - v
        if abs(d) < 0.000_5 { v = target; return false }
        v += d * c
        return true
    }

    private func processChunk(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int, _ s: Settings) {
        let mode = s.mode
        updateCoefficients(s)
        let vintage = mode == .vintage
        // the mode's fixed colour (the main chain's, not a track's insert)
        let colour = !s.insert
        // Vintage's tape (main chain only): as much as DRIVE is turned up, none at 0% (Oct 26)
        let tape: Float = vintage && colour ? s.drive.clamped(0, 1) : 0
        // The Texture section runs on the main chain (so the delay and plate tails ring out as their
        // knobs come down); a track's insert skips it while all its Texture knobs are at zero. With
        // every knob at 0% it adds nothing (Oct 28): no built-in lo-fi, grit or room.
        let texture = mode == .texture && (colour || max(s.resample, s.instability, s.delay, s.reverb, s.warp, s.glitch) > 0.001)

        // Gains
        let boostGain = 1 + s.boost * 0.6 + tape * 0.35
        let punchAmount = s.punch * 1.6
        let gritAmount = s.grit + ((vintage || mode == .texture) ? s.drive * 0.8 : 0) + tape * 0.38
        let drive = 1 + gritAmount * 6
        let gritMakeup = 1 / Saturate.soft(drive) * 0.95
        let gritMix = min(1, gritAmount * 2.2)
        let shineAmount = s.shine * 0.55
        let noiseLevel = s.noise * s.noise * 0.06
        // Texture delay: dotted 1/8 at the current tempo, or 300 ms when it's freed from the tempo
        let beat = 60.0 / max(s.tempo, 40)
        let delaySeconds = s.delaySync ? beat * 0.75 : 0.3
        delaySamples.set(Float(min(Double(delaySize - 4), delaySeconds * Double(sr))))
        verb.set(decay: s.reverbDecay, predelay: s.reverbPredelay)
        let dsStep = texture ? min(1, (sr * powf(18_900 / sr, s.resample * 2)) / sr) : 1   // hold-and-sample down to ~19 kHz
        let wowDepth: Float = sr * 0.0022 * s.instability, flutterDepth: Float = sr * 0.00024 * s.instability
        // The wow's read head sits only as far back as its widest swing (plus 2 samples) instead of a
        // fixed 4 ms: the same wobble, but a Texture pad hit reaches the output ~3 ms sooner (Oct 26).
        let wowCenter = wowDepth + flutterDepth + 2
        let quantization = powf(2, 15 - s.resample * 8)
        // WARP: wider swings and more resonance; GLITCH: more stutters.
        let warpAmount = texture ? s.warp.clamped(0, 1) : 0
        let glitch = texture ? s.glitch.clamped(0, 1) : 0
        if warpAmount <= 0.001 { warp.mix.set(0); warp.sceneSteps = 0 }
        if glitch <= 0.001 { stutterOn = false }
        // Nothing in the section is turned up: the sound passes untouched (2026-11-13). Every stage
        // above is already skipped or at unity there; only the DC filter needs fading out.
        let flat = s.boost <= 0 && punchAmount <= 0.001 && s.analogEQ <= 0.001 && gritMix <= 0.001 && tape <= 0
            && shineAmount <= 0.001 && noiseLevel <= 0.000_01
            && (!texture || max(s.resample, s.instability, s.delay, s.reverb, warpAmount, glitch) <= 0.001)
        cleanUp.set(flat ? 0 : 1)
        let beatsPerSample = max(s.tempo, 40) / 60 / Double(sr)
        let warpQ = 0.8 + warpAmount * 3
        let stutterChance = glitch * glitch * 0.4
        if let b = s.beat { glitchBeat = b }

        // The filters run from locals for the whole chunk and are stored back after it: the same
        // samples, without Swift's per-access checks on this class's arrays (about half the bus's cost).
        var boostShelf0 = boostShelf[0], boostShelf1 = boostShelf[1]
        // BOOST (and Vintage's DRIVE, which takes its place) at 0: the shelf is left out, starting clean when it comes up
        let shelfOn = s.boost > 0
        if !shelfOn { boostShelf0.reset(); boostShelf1.reset() }
        var headBump0 = headBump[0], headBump1 = headBump[1]
        var tapeLP0 = tapeLP[0], tapeLP1 = tapeLP[1]
        var eqLow0 = eqLow[0], eqLow1 = eqLow[1]
        var eqMid0 = eqMid[0], eqMid1 = eqMid[1]
        var eqHigh0 = eqHigh[0], eqHigh1 = eqHigh[1]
        var shineHP0 = shineHP[0], shineHP1 = shineHP[1]
        var shineShelf0 = shineShelf[0], shineShelf1 = shineShelf[1]
        var preDS0 = preDS[0], preDS1 = preDS[1]
        var hissLP0 = hissLP[0], hissLP1 = hissLP[1]
        var hissHP0 = hissHP[0], hissHP1 = hissHP[1]
        var dcBlock0 = dcBlock[0], dcBlock1 = dcBlock[1]
        var cleanUpL = cleanUp
        var fastL = fast
        var slowL = slow
        var noiseEnvL = noiseEnv
        var oversampleL = oversample
        // Texture and noise state too (the methods below the loop never touch these).
        var holdPhaseL = holdPhase
        var heldL = held
        var wowIndexL = wowIndex
        var wowPhaseL = wowPhase
        var flutterPhaseL = flutterPhase
        var driftL = drift
        var driftTargetL = driftTarget
        var driftCountL = driftCount
        var stutterIndexL = stutterIndex
        var stutterStepL = stutterStep
        var stutterOnL = stutterOn
        var stutterStartL = stutterStart
        var stutterLengthL = stutterLength
        var stutterPosL = stutterPos
        var stutterReverseL = stutterReverse
        var stutterMixL = stutterMix
        var glitchBeatL = glitchBeat
        var delayIndexL = delayIndex
        var delaySamplesL = delaySamples
        var rngL = rng
        var crackleL = crackle
        var delayLP0 = delayLP[0], delayLP1 = delayLP[1]
        // The plate is swapped out to a local (its stand-in shares `verbSpare`'s buffers, so nothing is
        // allocated) and swapped back after the loop: its delay lines are written with no copies or checks.
        var verbL = verbSpare
        swap(&verbL, &verb)
        var warpW = warp
        for i in 0..<count {
            var l = left[i] * boostGain, r = right[i] * boostGain
            if shelfOn { l = boostShelf0.process(l); r = boostShelf1.process(r) }

            if vintage && colour {
                // run always in Vintage so DRIVE fades the bump in and out without a step
                let bl = headBump0.process(l), br = headBump1.process(r)
                l += (bl - l) * tape; r += (br - r) * tape
            }

            // PUNCH: attack = fast envelope above slow envelope
            if punchAmount > 0.001 {
                let level = max(abs(l), abs(r))
                let f = fastL.process(level), sl = slowL.process(level)
                let ratio = (f + 1e-5) / (sl + 1e-5)
                var g = powf(ratio, punchAmount * 0.55)
                g = min(g, 2.8)                     // at most about +9 dB on attacks
                let sustainCut = 1 - 0.18 * s.punch * (ratio < 1.05 ? 1 : 0)
                l *= g * sustainCut; r *= g * sustainCut
            }

            // ANALOG EQ
            if s.analogEQ > 0.001 {
                l = eqHigh0.process(eqMid0.process(eqLow0.process(l)))
                r = eqHigh1.process(eqMid1.process(eqLow1.process(r)))
            }

            // GRIT (+ Vintage tape drive), 2x oversampled
            if gritMix > 0.001 {
                let tapeBias: Float = vintage ? 0.14 : 0.05
                let u = oversampleL.up(SIMD2<Float>(l, r))
                let w = oversampleL.down(
                    even: SIMD2<Float>(Saturate.tape(u.even.x * drive, bias: tapeBias) * gritMakeup,
                                       Saturate.tape(u.even.y * drive, bias: tapeBias) * gritMakeup),
                    odd: SIMD2<Float>(Saturate.tape(u.odd.x * drive, bias: tapeBias) * gritMakeup,
                                      Saturate.tape(u.odd.y * drive, bias: tapeBias) * gritMakeup))
                let wl = w.x, wr = w.y
                // The oversampler delays by 15 samples; the dry share is small and blends in.
                l = l * (1 - gritMix) + wl * gritMix
                r = r * (1 - gritMix) + wr * gritMix
            }

            if vintage && colour {
                let tl = tapeLP0.process(l), tr = tapeLP1.process(r)
                l += (tl - l) * tape; r += (tr - r) * tape
            }

            // SHINE
            if shineAmount > 0.001 {
                let hl = shineHP0.process(l), hr = shineHP1.process(r)
                l += Saturate.soft(hl * 3) * shineAmount
                r += Saturate.soft(hr * 3) * shineAmount
                l = shineShelf0.process(l); r = shineShelf1.process(r)
            }

            // TEXTURE
            if texture {
                // Downsample: low-pass, sample-and-hold, 12-bit.
                let dl = preDS0.process(l), dr = preDS1.process(r)
                holdPhaseL += dsStep
                if holdPhaseL >= 1 {
                    holdPhaseL -= 1
                    heldL = ((dl * quantization).rounded() / quantization, (dr * quantization).rounded() / quantization)
                }
                if s.resample > 0.001 { l = heldL.0; r = heldL.1 }
                // Instability: wow and flutter on a short delay.
                wowPhaseL += 0.55 / sr; if wowPhaseL > 1 { wowPhaseL -= 1 }
                flutterPhaseL += 6.8 / sr; if flutterPhaseL > 1 { flutterPhaseL -= 1 }
                driftCountL -= 1
                if driftCountL <= 0 { driftTargetL = rngL.bipolar(); driftCountL = Int(sr * 0.4) }
                driftL += (driftTargetL - driftL) * (3 / sr)
                let mod = wowDepth * (0.6 * sinf(2 * .pi * wowPhaseL) + 0.4 * driftL) + flutterDepth * sinf(2 * .pi * flutterPhaseL)
                wowIndexL = (wowIndexL + 1) & (wowSize - 1)
                wow[wowIndexL] = (l + r) * 0.5
                let side = (l - r) * 0.5
                let readPos = Float(wowIndexL) - (wowCenter + mod)
                let mid = BusProcessor.readInterpolated(wow, wowSize, readPos)
                if s.instability > 0.001 { l = mid + side; r = mid - side }
                // WARP
                warpL[warpW.index] = l; warpR[warpW.index] = r
                if warpW.mix.target > 0 || warpW.mix.value > 0 {
                    let (wl, wr) = warpW.sample(warpL, warpR, warpSize, warpQ: warpQ, sr: sr)
                    let m = warpW.mix.next()
                    l += (wl - l) * m
                    r += (wr - r) * m
                }
                warpW.index = (warpW.index + 1) & (warpSize - 1)
                warpW.wobblePhase += warpW.sceneRate * beatsPerSample
                if warpW.wobblePhase >= 1 { warpW.wobblePhase -= 1; warpW.sceneHold = warpW.rng.bipolar() }
                // Stutters: on some 1/16s the first 1/32 (or 1/48, 1/64) repeats, sometimes backwards.
                stutterL[stutterIndexL] = l; stutterR[stutterIndexL] = r
                let step = Int((glitchBeatL * 4).rounded(.down))
                if step != stutterStepL {
                    stutterStepL = step
                    if warpAmount > 0.001 {
                        warpW.sceneSteps -= 1
                        if warpW.sceneSteps <= 0 { warpW.rollScene(warpAmount) }
                    }
                    stutterOnL = glitch > 0.001 && warpW.rng.unit() < stutterChance
                    if stutterOnL {
                        let pick = warpW.rng.int(4)
                        let fraction = pick < 2 ? 0.125 : (pick == 2 ? 1.0 / 12 : 0.0625)   // of a beat
                        stutterLengthL = Int(fraction / beatsPerSample).clamped(256, stutterSize / 4)
                        stutterStartL = stutterIndexL
                        stutterPosL = 0
                        stutterReverseL = warpW.rng.chance(0.3)
                    }
                }
                stutterMixL.set(stutterOnL && stutterPosL >= stutterLengthL ? 1 : 0)
                if stutterOnL || stutterMixL.value > 0 {
                    let q = stutterPosL % stutterLengthL
                    let at = (stutterStartL + (stutterReverseL ? stutterLengthL - 1 - q : q)) & (stutterSize - 1)
                    // A short fade at each repeat's edges keeps the loop seams from clicking.
                    let edge = min(1, Float(min(q, stutterLengthL - 1 - q)) / 48)
                    let m = stutterMixL.next()
                    l += (stutterL[at] * edge - l) * m
                    r += (stutterR[at] * edge - r) * m
                    stutterPosL += 1
                }
                stutterIndexL = (stutterIndexL + 1) & (stutterSize - 1)
                glitchBeatL += beatsPerSample
                // Plate reverb (a send).
                let (vl, vr) = verbL.process(l, r)
                // Delay: dotted 1/8, filtered feedback.
                let d = delaySamplesL.next()
                let rp = Float(delayIndexL) - d
                let el = BusProcessor.readInterpolated(delayL, delaySize, rp)
                let er = BusProcessor.readInterpolated(delayR, delaySize, rp)
                delayL[delayIndexL] = l + delayLP0.lowPass(er) * 0.34   // ping-pong
                delayR[delayIndexL] = r + delayLP1.lowPass(el) * 0.34
                delayIndexL += 1; if delayIndexL == delaySize { delayIndexL = 0 }
                l += el * s.delay * 0.5 + vl * s.reverb * 0.45
                r += er * s.delay * 0.5 + vr * s.reverb * 0.45
            }

            // NOISE, following the drums
            if noiseLevel > 0.000_01 {
                let env = noiseEnvL.process(max(abs(l), abs(r)))
                let gate = min(1, env * 6)
                var nl = rngL.bipolar(), nr = rngL.bipolar()
                switch mode {
                case .modern:
                    nl = hissHP0.highPass(nl); nr = hissHP1.highPass(nr)
                case .vintage, .texture:
                    nl = hissLP0.lowPass(nl); nr = hissLP1.lowPass(nr)
                    // Crackle: sparse little clicks.
                    if rngL.unit() < (mode == .vintage ? 0.0009 : 0.0005) { crackleL = rngL.bipolar() * 6 }
                    nl += crackleL; nr += crackleL * 0.8
                    crackleL *= 0.55
                }
                l += nl * noiseLevel * gate
                r += nr * noiseLevel * gate
            }

            let hl = dcBlock0.highPass(l), hr = dcBlock1.highPass(r)
            let clean = cleanUpL.next()
            left[i] = l + (hl - l) * clean
            right[i] = r + (hr - r) * clean
        }
        boostShelf[0] = boostShelf0; boostShelf[1] = boostShelf1
        headBump[0] = headBump0; headBump[1] = headBump1
        tapeLP[0] = tapeLP0; tapeLP[1] = tapeLP1
        eqLow[0] = eqLow0; eqLow[1] = eqLow1
        eqMid[0] = eqMid0; eqMid[1] = eqMid1
        eqHigh[0] = eqHigh0; eqHigh[1] = eqHigh1
        shineHP[0] = shineHP0; shineHP[1] = shineHP1
        shineShelf[0] = shineShelf0; shineShelf[1] = shineShelf1
        preDS[0] = preDS0; preDS[1] = preDS1
        hissLP[0] = hissLP0; hissLP[1] = hissLP1
        hissHP[0] = hissHP0; hissHP[1] = hissHP1
        dcBlock[0] = dcBlock0; dcBlock[1] = dcBlock1
        cleanUp = cleanUpL
        fast = fastL
        slow = slowL
        noiseEnv = noiseEnvL
        holdPhase = holdPhaseL
        held = heldL
        wowIndex = wowIndexL
        wowPhase = wowPhaseL
        flutterPhase = flutterPhaseL
        drift = driftL
        driftTarget = driftTargetL
        driftCount = driftCountL
        stutterIndex = stutterIndexL
        stutterStep = stutterStepL
        stutterOn = stutterOnL
        stutterStart = stutterStartL
        stutterLength = stutterLengthL
        stutterPos = stutterPosL
        stutterReverse = stutterReverseL
        stutterMix = stutterMixL
        glitchBeat = glitchBeatL
        delayIndex = delayIndexL
        delaySamples = delaySamplesL
        rng = rngL
        crackle = crackleL
        delayLP[0] = delayLP0; delayLP[1] = delayLP1
        swap(&verbL, &verb)
        warp = warpW
        oversample = oversampleL
    }

    @inline(__always)
    fileprivate static func readInterpolated(_ buffer: UnsafeMutablePointer<Float>, _ size: Int, _ position: Float) -> Float {
        var p = position
        while p < 0 { p += Float(size) }
        let whole = Int(p)
        var i0 = whole
        while i0 >= size { i0 -= size }     // the same index as `whole % size`, without a divide
        let frac = p - Float(whole)
        let i1 = i0 + 1 == size ? 0 : i0 + 1
        return buffer[i0] + (buffer[i1] - buffer[i0]) * frac
    }

    private func updateCoefficients(_ s: Settings) {
        let modeKey = s.mode.rawValue + (s.insert ? 8 : 0)
        // landing on 0 always re-sets the shelf, so a knob glided back down ends exactly flat
        if abs(s.boost - lastBoost) > 0.001 || (s.boost == 0 && lastBoost != 0) || modeKey != lastMode {
            let db = s.boost * 6 + (s.mode == .vintage && !s.insert ? s.drive.clamped(0, 1) * 1.5 : 0)
            for c in 0..<2 { boostShelf[c].lowShelf(80, db: db, sr: sr) }
            lastBoost = s.boost
        }
        if abs(s.analogEQ - lastEQ) > 0.001 {
            for c in 0..<2 {
                eqLow[c].lowShelf(60, db: s.analogEQ * 4.5, sr: sr)
                eqMid[c].peak(360, q: 0.8, db: -s.analogEQ * 4, sr: sr)
                eqHigh[c].highShelf(10_000, db: s.analogEQ * 3.5, sr: sr)
            }
            lastEQ = s.analogEQ
        }
        if abs(s.shine - lastShine) > 0.001 {
            for c in 0..<2 { shineShelf[c].highShelf(12_000, db: s.shine * 4, sr: sr) }
            lastShine = s.shine
        }
        if abs(s.resample - lastResample) > 0.001 {
            // RESAMPLE's low-pass opens all the way at 0% and reaches its 8.2 kHz at 50% and above,
            // so the knob fades the lo-fi in from nothing instead of stepping to a dull top (Oct 28).
            let t = min(1, s.resample.clamped(0, 1) * 2), top = sr * 0.45
            for c in 0..<2 { preDS[c].lowPass(top * powf(8_200 / top, t), q: 0.7, sr: sr) }
            lastResample = s.resample
        }
        lastMode = modeKey
    }
}

/// Texture's WARP: a two-head pitch shifter whose pitch swings up and down, a resonant filter
/// sweeping against it, and the random "scene" (wobble speed, swing, shape, filter) that changes
/// every bar or two. The random source also picks GLITCH's stutters. A value type, so
/// BusProcessor runs it from a local for each chunk with no per-sample checks on its own fields.
private struct Warp {
    var index = 0
    var head: Float = 0
    var window: Float = 2_400
    var ratio: Float = 1
    var wobblePhase: Double = 0
    var filter0 = StateVariableFilter(), filter1 = StateVariableFilter()
    var control = 0
    var mix = Smoothed(0)
    var rng = KRandom(seed: 0x6A17C4)
    var sceneSteps = 0              // 1/16s left in this scene
    var sceneRate: Double = 1       // wobbles per beat
    var sceneSemis: Float = 0       // how far the pitch swings, either way
    var sceneShape = 0              // 0 sine, 1 triangle, 2 random steps
    var sceneBand: Float = 0        // how much of the sweep is the resonant band-pass
    var sceneHold: Float = 0        // the current random step (shape 2)

    /// A new WARP scene, every one or two bars: wobble speed (1/2 to 1/32), swing (2 to 12
    /// semitones), shape, filter, and how much of it you hear (sometimes none: only stutters).
    mutating func rollScene(_ amount: Float) {
        sceneSteps = 16 * (1 + rng.int(2))
        sceneRate = 0.5 * pow(2, Double(rng.int(5)))
        sceneSemis = amount * rng.range(2, 12)
        sceneShape = rng.int(3)
        sceneBand = rng.range(0, 0.7) * amount
        mix.set(rng.chance(0.25) ? 0 : min(0.85, amount * rng.range(0.6, 1.6)))
    }

    /// One sample of WARP's wet signal from the `left` / `right` rings: pitch shifted by the
    /// wobble, through the swept filter.
    @inline(__always)
    mutating func sample(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ size: Int,
                         warpQ: Float, sr: Float) -> (Float, Float) {
        // Pitch and filter move at control rate (every 16 samples).
        control -= 1
        if control <= 0 {
            control = 16
            let lfo: Float, sweep: Float
            switch sceneShape {
            case 0:     // sine; the filter a quarter-cycle behind, opening as the pitch passes the middle
                lfo = Float(sin(2 * Double.pi * wobblePhase))
                sweep = Float(cos(2 * Double.pi * wobblePhase))
            case 1:     // triangle; the filter against it
                lfo = Float(4 * abs(wobblePhase - 0.5) - 1)
                sweep = -lfo
            default:    // random steps, a new one each wobble; the filter falls through each step
                lfo = sceneHold
                sweep = Float(1 - 2 * wobblePhase)
            }
            ratio = exp2f(sceneSemis * lfo / 12)
            let cutoff = 300 * powf(9_000 / 300, 0.5 + 0.5 * sweep)
            filter0.set(cutoff, q: warpQ, sr: sr); filter1.set(cutoff, q: warpQ, sr: sr)
        }
        // Two read heads half a grain apart, each faded in and out (they sum to 1).
        head += (1 - ratio) / window
        if head >= 1 { head -= 1 } else if head < 0 { head += 1 }
        var wl: Float = 0, wr: Float = 0
        for h in 0..<2 {
            var p = head + Float(h) * 0.5
            if p >= 1 { p -= 1 }
            let g = 0.5 - 0.5 * cosf(2 * .pi * p)
            let at = Float(index) - (2 + p * window)
            wl += BusProcessor.readInterpolated(left, size, at) * g
            wr += BusProcessor.readInterpolated(right, size, at) * g
        }
        let (ll, lb) = filter0.process(wl)
        let (rl, rb) = filter1.process(wr)
        let band = sceneBand
        return (Saturate.soft(ll * (1 - band * 0.5) + lb * band), Saturate.soft(rl * (1 - band * 0.5) + rb * band))
    }
}

/// TEXTURE's reverb (Tyrone, Oct 28): a plate, the drum favourite. Bright, dense, smooth tails
/// that don't muddy the low end: the send is high-passed at 200 Hz and only its very top is
/// softened before it reaches the plate. A figure-of-eight tank (Dattorro's plate topology, four
/// input diffusers, two slowly modulated all-passes so the tail never rings metallic), tapped
/// in several places per side for a wide stereo tail. DECAY (0...1) sets the tail, about 1.7 s
/// in the middle; PRE-DELAY (0 to 120 ms) holds the hit back before it reaches the plate.
/// Buffers are made in prepare(); process() never allocates.
struct PlateReverb {
    /// A delay line read `d` samples back from the next write (fractional for the modulated all-passes).
    /// Its samples live in a buffer it owns through `Store` and reaches through a raw pointer, so a
    /// write costs no copy-on-write check. Copies of a Line share the buffer: BusProcessor only
    /// ever runs one copy of its plate (the stand-in in `verbSpare` is never processed).
    struct Line {
        final class Store {
            let p: UnsafeMutablePointer<Float>
            let count: Int
            init(_ n: Int) { count = n; p = .allocate(capacity: n); p.initialize(repeating: 0, count: n) }
            deinit { p.deallocate() }
        }
        private let store: Store
        private let buf: UnsafeMutablePointer<Float>
        let count: Int
        var index = 0

        init(_ n: Int = 1) { store = Store(max(1, n) + 2); buf = store.p; count = store.count }

        @inline(__always) mutating func write(_ x: Float) {
            buf[index] = x
            index += 1
            if index == count { index = 0 }
        }

        @inline(__always) func read(_ d: Int) -> Float {
            var p = index - d
            if p < 0 { p += count }
            return buf[p]
        }

        @inline(__always) func read(_ d: Float) -> Float {
            var p = Float(index) - d
            if p < 0 { p += Float(count) }
            let i0 = Int(p), frac = p - Float(i0)
            let i1 = i0 + 1 == count ? 0 : i0 + 1
            return buf[i0] + (buf[i1] - buf[i0]) * frac
        }

        func reset() { buf.update(repeating: 0, count: count) }
    }

    struct AllPass {
        var line = Line()
        var length = 1
        var g: Float = 0.5

        init(_ n: Int = 1, extra: Int = 0, g: Float = 0.5) { line = Line(n + extra); length = n; self.g = g }

        @inline(__always) mutating func process(_ x: Float) -> Float {
            let v = line.read(length)
            let w = x + g * v
            line.write(w)
            return v - g * w
        }

        @inline(__always) mutating func process(_ x: Float, at d: Float) -> Float {
            let v = line.read(d)
            let w = x + g * v
            line.write(w)
            return v - g * w
        }
    }

    private var sr: Float = 48_000
    private var inputHP = BBBiquad()
    private var inputLP = OnePole()
    private var pre = Line()
    private var preSamples = 0
    /// The four input diffusers (separate fields, not an array: no copy-on-write check per sample).
    private var dif0 = AllPass(), dif1 = AllPass(), dif2 = AllPass(), dif3 = AllPass()
    private var prepared = false
    private var mod1 = AllPass(), mod2 = AllPass()
    private var d1 = Line(), d2 = Line(), d3 = Line(), d4 = Line()
    private var len1 = 1, len2 = 1, len3 = 1, len4 = 1
    private var ap1 = AllPass(), ap2 = AllPass()
    private var damp1 = OnePole(), damp2 = OnePole()
    private var excursion: Float = 0
    private var lfoPhase: Float = 0
    private var lfoStep: Float = 0
    private var fromHalf2: Float = 0
    private var decay: Float = 0.6
    private var taps = [Int](repeating: 1, count: 14)

    mutating func prepare(sampleRate sr: Float) {
        self.sr = sr
        let scale = sr / 29_761                 // the plate's lengths are tuned at 29.761 kHz
        func n(_ samples: Float) -> Int { max(1, Int((samples * scale).rounded())) }
        inputHP.highPass(200, q: 0.707, sr: sr)
        inputLP.setCutoff(10_000, sr: sr)
        pre = Line(Int(0.125 * sr))
        dif0 = AllPass(n(142), g: 0.75); dif1 = AllPass(n(107), g: 0.75)
        dif2 = AllPass(n(379), g: 0.625); dif3 = AllPass(n(277), g: 0.625)
        prepared = true
        excursion = 12 * scale
        let room = Int(excursion) + 4
        mod1 = AllPass(n(672), extra: room, g: -0.7)
        mod2 = AllPass(n(908), extra: room, g: -0.7)
        len1 = n(4_453); len2 = n(3_720); len3 = n(4_217); len4 = n(3_163)
        d1 = Line(len1); d2 = Line(len2); d3 = Line(len3); d4 = Line(len4)
        ap1 = AllPass(n(1_800), g: 0.5)
        ap2 = AllPass(n(2_656), g: 0.5)
        damp1.setCutoff(9_000, sr: sr); damp2.setCutoff(9_000, sr: sr)
        lfoStep = 1 / sr                        // 1 Hz
        taps = [266, 2_974, 1_913, 1_996, 1_990, 187, 1_066, 353, 3_627, 1_228, 2_673, 2_111, 335, 121].map { n(Float($0)) }
        reset()
    }

    /// DECAY and PRE-DELAY knobs, 0...1. DECAY 0.5 (where Texture holds it) is about a 1.7 s tail.
    mutating func set(decay d: Float, predelay: Float) {
        decay = 0.4 + 0.4 * d.clamped(0, 1)                                // 0.40 ... 0.80
        let g = (decay + 0.15).clamped(0.25, 0.5)
        ap1.g = g; ap2.g = g
        preSamples = min(pre.count - 3, Int(predelay.clamped(0, 1) * 0.12 * sr))
    }

    mutating func reset() {
        inputHP.reset(); inputLP.z = 0; pre.reset()
        dif0.line.reset(); dif1.line.reset(); dif2.line.reset(); dif3.line.reset()
        mod1.line.reset(); mod2.line.reset(); ap1.line.reset(); ap2.line.reset()
        d1.reset(); d2.reset(); d3.reset(); d4.reset()
        damp1.z = 0; damp2.z = 0
        fromHalf2 = 0; lfoPhase = 0
    }

    mutating func process(_ l: Float, _ r: Float) -> (Float, Float) {
        guard prepared else { return (0, 0) }
        var x = inputLP.lowPass(inputHP.process((l + r) * 0.5))
        if preSamples > 0 {
            pre.write(x)
            x = pre.read(preSamples + 1)
        }
        x = dif0.process(x); x = dif1.process(x); x = dif2.process(x); x = dif3.process(x)
        lfoPhase += lfoStep; if lfoPhase >= 1 { lfoPhase -= 1 }
        let m = sinf(2 * .pi * lfoPhase) * excursion
        // half 1
        d1.write(mod1.process(x + fromHalf2 * decay, at: Float(mod1.length) + m))
        let t1 = ap1.process(damp1.lowPass(d1.read(len1)) * decay)
        d2.write(t1)
        let end1 = d2.read(len2)
        // half 2
        d3.write(mod2.process(x + end1 * decay, at: Float(mod2.length) - m))
        let t2 = ap2.process(damp2.lowPass(d3.read(len3)) * decay)
        d4.write(t2)
        fromHalf2 = d4.read(len4)
        // taps around the tank
        var yl: Float = d3.read(taps[0]) + d3.read(taps[1])
        yl -= ap2.line.read(taps[2])
        yl += d4.read(taps[3]) - d1.read(taps[4])
        yl -= ap1.line.read(taps[5]) + d2.read(taps[6])
        var yr: Float = d1.read(taps[7]) + d1.read(taps[8])
        yr -= ap1.line.read(taps[9])
        yr += d2.read(taps[10]) - d3.read(taps[11])
        yr -= ap2.line.read(taps[12]) + d4.read(taps[13])
        return (yl * 0.6, yr * 0.6)
    }
}

// MARK: - Master section (top panel)

/// FILTER (low-pass, open at the top), CLIP DRIVE into the CLIPPER, then OUTPUT. Also feeds
/// the screen's waveform.
final class MasterBus {
    private var sr: Float = 48_000
    private var filter = [BBBiquad(), BBBiquad()]
    private var cutoff = Smoothed(20_000)
    private var lastCutoff: Float = -1
    private var drive = Smoothed(1)
    private var output = Smoothed(1)
    private var oversample = HalfBandOversampler()
    private var counter = 0

    // Waveform for the screen: 1024 points, written here, read by the UI (tearing is harmless).
    // Each point keeps the average (the line), the lowest and highest sample it covers (the
    // band a hi-hat's fizz fills, like a real scope's phosphor) and how loud its lows and highs
    // are (bass under 150 Hz, top over 2.5 kHz), so the screen can follow what's playing.
    static let scopeSize = 1024
    let scope: UnsafeMutablePointer<Float>
    let scopeLow: UnsafeMutablePointer<Float>
    let scopeHigh: UnsafeMutablePointer<Float>
    let scopeBass: UnsafeMutablePointer<Float>
    let scopeTop: UnsafeMutablePointer<Float>
    private(set) var scopeWrite = 0
    /// Counts clearScope calls, so the screen's copy knows to take the whole ring again.
    private(set) var scopeCleared = 0
    private var scopeAccum: Float = 0
    private var scopeMin: Float = 0
    private var scopeMax: Float = 0
    private var bassAccum: Float = 0
    private var topAccum: Float = 0
    private var bassLP: Float = 0
    private var topLP: Float = 0
    private var bassCoef: Float = 0.02
    private var topCoef: Float = 0.28
    private var scopeCount = 0
    private var scopeDecimate = 8

    init() {
        scope = .allocate(capacity: MasterBus.scopeSize)
        scopeLow = .allocate(capacity: MasterBus.scopeSize)
        scopeHigh = .allocate(capacity: MasterBus.scopeSize)
        scopeBass = .allocate(capacity: MasterBus.scopeSize)
        scopeTop = .allocate(capacity: MasterBus.scopeSize)
        for ring in [scope, scopeLow, scopeHigh, scopeBass, scopeTop] { ring.initialize(repeating: 0, count: MasterBus.scopeSize) }
        prepare(sampleRate: 48_000)
    }

    deinit { for ring in [scope, scopeLow, scopeHigh, scopeBass, scopeTop] { ring.deallocate() } }

    /// Silence on the screen (the engine stops calling process when nothing has played for a while).
    func clearScope() {
        guard scopeHigh[(scopeWrite - 1) & (MasterBus.scopeSize - 1)] != 0
                || scopeLow[(scopeWrite - 1) & (MasterBus.scopeSize - 1)] != 0 else { return }
        scope.update(repeating: 0, count: MasterBus.scopeSize)
        scopeLow.update(repeating: 0, count: MasterBus.scopeSize)
        scopeHigh.update(repeating: 0, count: MasterBus.scopeSize)
        scopeBass.update(repeating: 0, count: MasterBus.scopeSize)
        scopeTop.update(repeating: 0, count: MasterBus.scopeSize)
        scopeCleared &+= 1
        scopeAccum = 0; scopeCount = 0; scopeMin = 0; scopeMax = 0; bassAccum = 0; topAccum = 0
        bassLP = 0; topLP = 0
    }

    func prepare(sampleRate: Double) {
        sr = Float(sampleRate)
        cutoff.configure(ms: 30, sr: sr)
        drive.configure(ms: 20, sr: sr)
        output.configure(ms: 20, sr: sr)
        scopeDecimate = max(1, Int(sampleRate / 6_000))
        bassCoef = 1 - exp(-2 * .pi * 150 / sr)
        topCoef = 1 - exp(-2 * .pi * 2_500 / sr)
        lastCutoff = -1
        for c in 0..<2 { filter[c].reset() }
    }

    struct Settings {
        var filter: Float = 1
        var clipDrive: Float = 0
        var output: Float = 0.75
        var clipperOn = true
    }

    /// The clipper's ceiling: -0.3 dBFS.
    static let ceiling: Float = 0.966

    func process(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, count: Int, _ s: Settings) {
        let open = s.filter > 0.995
        cutoff.set(KnockMath.filterCutoff(s.filter))
        drive.set(KnockMath.dbToGain(KnockMath.clipDriveDB(s.clipDrive)))
        output.set(KnockMath.dbToGain(KnockMath.outputDB(s.output)))
        let ceiling = MasterBus.ceiling
        // The block runs from locals (the clipper's oversamplers, filters, smoothers and scope
        // accumulators) and hands them back after it: the same samples, without this class's
        // per-access checks on every one.
        var oversampleL = oversample
        var filter0 = filter[0], filter1 = filter[1]
        var cutoffL = cutoff, driveL = drive, outputL = output
        var counterL = counter, lastCutoffL = lastCutoff
        var scopeWriteL = scopeWrite, scopeCountL = scopeCount
        var scopeAccumL = scopeAccum, scopeMinL = scopeMin, scopeMaxL = scopeMax
        var bassAccumL = bassAccum, topAccumL = topAccum, bassLPL = bassLP, topLPL = topLP
        let bassCoef = self.bassCoef, topCoef = self.topCoef, scopeDecimate = self.scopeDecimate, sr = self.sr
        let scope = self.scope, scopeLow = self.scopeLow, scopeHigh = self.scopeHigh
        let scopeBass = self.scopeBass, scopeTop = self.scopeTop
        for i in 0..<count {
            var l = left[i], r = right[i]
            let fc = cutoffL.next()
            if !open || fc < 19_000 {
                counterL += 1
                if counterL >= 16 || abs(fc - lastCutoffL) > 200 && counterL >= 4 {
                    counterL = 0
                    if abs(fc - lastCutoffL) > 0.5 {
                        filter0.lowPass(fc, q: 0.85, sr: sr)
                        filter1.lowPass(fc, q: 0.85, sr: sr)
                        lastCutoffL = fc
                    }
                }
                l = filter0.process(l); r = filter1.process(r)
            }
            let g = driveL.next()
            if s.clipperOn {
                let u = oversampleL.up(SIMD2<Float>(l * g, r * g))
                let c = oversampleL.down(
                    even: SIMD2<Float>(Saturate.clip(u.even.x, ceiling: ceiling, knee: 0.18), Saturate.clip(u.even.y, ceiling: ceiling, knee: 0.18)),
                    odd: SIMD2<Float>(Saturate.clip(u.odd.x, ceiling: ceiling, knee: 0.18), Saturate.clip(u.odd.y, ceiling: ceiling, knee: 0.18)))
                l = c.x; r = c.y
                // The half-band filter can ring a hair over the ceiling; hold the line.
                l = min(max(l, -ceiling), ceiling)
                r = min(max(r, -ceiling), ceiling)
            } else {
                l *= g; r *= g
            }
            let o = outputL.next()
            l *= o; r *= o
            left[i] = l; right[i] = r
            // Scope
            let m = (l + r) * 0.5
            if scopeCountL == 0 { scopeMinL = m; scopeMaxL = m }
            scopeAccumL += m
            scopeMinL = min(scopeMinL, m); scopeMaxL = max(scopeMaxL, m)
            bassLPL += (m - bassLPL) * bassCoef
            topLPL += (m - topLPL) * topCoef
            let top = m - topLPL
            bassAccumL += bassLPL * bassLPL
            topAccumL += top * top
            scopeCountL += 1
            if scopeCountL >= scopeDecimate {
                let c = Float(scopeCountL)
                scope[scopeWriteL] = scopeAccumL / c
                scopeLow[scopeWriteL] = scopeMinL
                scopeHigh[scopeWriteL] = scopeMaxL
                scopeBass[scopeWriteL] = (bassAccumL / c).squareRoot()
                scopeTop[scopeWriteL] = (topAccumL / c).squareRoot()
                scopeWriteL = (scopeWriteL + 1) & (MasterBus.scopeSize - 1)
                scopeAccumL = 0; bassAccumL = 0; topAccumL = 0
                scopeCountL = 0
            }
        }
        oversample = oversampleL
        filter[0] = filter0; filter[1] = filter1
        cutoff = cutoffL; drive = driveL; output = outputL
        counter = counterL; lastCutoff = lastCutoffL
        scopeWrite = scopeWriteL; scopeCount = scopeCountL
        scopeAccum = scopeAccumL; scopeMin = scopeMinL; scopeMax = scopeMaxL
        bassAccum = bassAccumL; topAccum = topAccumL; bassLP = bassLPL; topLP = topLPL
    }
}
