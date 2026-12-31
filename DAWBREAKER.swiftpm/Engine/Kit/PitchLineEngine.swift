// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A mono vocal-analysis signal with a cancellation fallback. Ordinarily identical to the
/// original channel average; only strongly anti-correlated channels blend toward the left
/// channel. Energy and the transition are smoothed to avoid polarity-switching at zero
/// crossings. No allocation, additional latency or changes to PITCHLINE's stereo output.
struct PitchVoiceInput {
    private var midEnergy: Float = 0, sideEnergy: Float = 0, blend: Float = 0
    private var coefficient: Float = 0.001

    mutating func prepare(sampleRate: Double) {
        coefficient = Float(1 - exp(-1 / (0.010 * max(1, sampleRate))))
        reset()
    }
    mutating func reset() { midEnergy = 0; sideEnergy = 0; blend = 0 }

    @inline(__always) mutating func sample(_ l: Float, _ r: Float) -> Float {
        let mid = (l + r) * 0.5, side = (l - r) * 0.5
        midEnergy += (mid * mid - midEnergy) * coefficient
        sideEnergy += (side * side - sideEnergy) * coefficient
        // A normal in-phase or uncorrelated stereo signal retains its exact mono sum.
        let excess = sideEnergy - 4 * midEnergy
        let target: Float = excess > 0 && sideEnergy > 1e-12
            ? min(1, excess / (sideEnergy * 0.75)) : 0
        blend += (target - blend) * coefficient
        return mid + side * blend
    }
}

// MARK: - PITCHLINE's own pitch correction engine (the stock Audio FX)
//
// PITCHLINE and TUNE (the 500-series module) run completely separate engines: this file is
// PITCHLINE's alone, and Engine/PitchCorrection.swift belongs to TUNE and the other 500-series
// pitch modules (NOTE, SHIFT). Changing one never changes the other's sound.
//
//   PitchLineTracker      YIN on the newest samples, a reading every 5.3 ms, 44.1–192 kHz.
//   PitchLineCorrector    the decisions: nearest note of the key, AMOUNT, FLEX TUNE, SPEED,
//                         HUMANIZE, KEEP VIBRATO, DETUNE, per-note bypass, TRANSPOSE.
//   PitchLineShifter      every MODE: a pitch-synchronous delay line, about 0.5 ms of its own.
//   PitchLineSchedule     plays each decision on the audio it was heard in (after the look-ahead).
//   FormantLPC            FORMANT: keeps and moves the voice's formants round any shifter.
//
// Foundation only: tools/kit/check.sh compiles it with Engine/Kit/*.swift.

/// A causal envelope of actual periodic pitch movement. Unlike a fixed 180 ms average,
/// alternating extrema measure the singer's own vibrato cycle (roughly 3.5–10 Hz).
/// A pair of consistent half-cycles is required before an oscillation may influence
/// the pitch centre. A bend, consonant gap or abrupt note transition never qualifies
/// merely because its pitch passes through a local maximum. All state is scalar;
/// it runs once per pitch decision, with no allocation or additional look-ahead.
private struct PitchLineVibratoCentre {
    private var count = 0
    private var direction = 0
    private var extreme: Float = 0
    private var extremeAt = 0
    private var turn: Float = 0
    private var turnAt = 0
    private var half: Float = 0
    private var span: Float = 0
    private var consistent = 0
    private var previous: Float = 0
    private var centre: Float = 0
    private var depth: Float = 0
    private var active = false
    private var steadyLow: Float = 0, steadyHigh: Float = 0
    private var steadyCount = 0
    private(set) var releasedToNote = false

    mutating func reset() { self = PitchLineVibratoCentre() }

    mutating func read(_ pitch: Float, hopSeconds: Float) -> Float? {
        releasedToNote = false
        // A large pitch step is a note transition, not another vibrato extremum.
        if count == 0 || abs(pitch - previous) > 0.38 {
            let transition = active
            reset(); count = 1; previous = pitch; extreme = pitch; turn = pitch; releasedToNote = transition; return nil
        }
        count += 1; previous = pitch
        if steadyCount == 0 || max(steadyHigh, pitch) - min(steadyLow, pitch) > 0.055 {
            steadyCount = 1; steadyLow = pitch; steadyHigh = pitch
        } else {
            steadyCount += 1; steadyLow = min(steadyLow, pitch); steadyHigh = max(steadyHigh, pitch)
        }
        // A new note landing inside the previous vibrato's range is ambiguous until
        // it forms a true plateau. Even at 4 Hz a 65c excursion spends less than 40 ms
        // in this 5.5c window around its turning point. Release the old centre early
        // once the voice has levelled away from it, rather than holding for a full cycle.
        if active && abs(pitch - centre) > 0.35 && Float(steadyCount) * hopSeconds >= 0.040 {
            reset(); count = 1; previous = pitch; extreme = pitch; turn = pitch; releasedToNote = true; return nil
        }
        if direction == 0 {
            if abs(pitch - extreme) >= 0.035 {
                direction = pitch > extreme ? 1 : -1
                extreme = pitch; extremeAt = count
            }
            return nil
        }
        if Float(direction) * (pitch - extreme) >= 0 {
            extreme = pitch; extremeAt = count
        } else if abs(pitch - extreme) >= 0.035 {
            let dt = Float(extremeAt - turnAt) * hopSeconds
            let distance = abs(extreme - turn)
            // The fast moving average tracks subtle vibrato plus gradual vocal drift
            // better than delayed extrema. Use the periodic centre for wider motion
            // (about +/-30 cents and above), which risks crossing a note boundary.
            // Alternating similarly sized excursions distinguish it from scoops.
            let plausible = turnAt > 0 && dt >= 0.045 && dt <= 0.15 && distance >= 0.60 && distance <= 1.9
            if plausible {
                let agrees = half > 0 && abs(dt - half) <= half * 0.35 &&
                    abs(distance - span) <= max(0.08, span * 0.45)
                consistent = agrees ? consistent + 1 : 1
                half = dt; span = distance
                if consistent >= 2 {
                    let mid = 0.5 * (extreme + turn)
                    centre = active ? centre + 0.65 * (mid - centre) : mid
                    depth = 0.5 * distance
                    active = true
                } else { active = false }
            } else { consistent = 0; half = 0; span = 0; active = false }
            turn = extreme; turnAt = extremeAt
            direction = -direction; extreme = pitch; extremeAt = count
        }
        // Release immediately on a scoop or changed target outside the tracked excursion,
        // and after a missing reversal. A held note must not inherit the previous vibrato.
        if active && (abs(pitch - centre) > depth + 0.25 ||
                      Float(count - turnAt) * hopSeconds > half * 1.65) {
            reset(); count = 1; previous = pitch; extreme = pitch; turn = pitch; return nil
        }
        return active ? centre : nil
    }
}

/// What a correction decides, once per hop (256 samples at 48 kHz), from a tracker it feeds. Allocation-free.
struct PitchLineCorrector {
    private(set) var tracker = PitchLineTracker()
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
    /// 0…1: HUMANIZE. Once a held note has landed, its movement (vibrato, wobble) is evened out
    /// more and more slowly over a quarter of a second (up to five times SPEED plus 120 ms) and
    /// more of it is left as sung, so short notes snap and long ones breathe, on hard tune too.
    /// The note itself always stays on pitch: its centre keeps being pulled to the note.
    var humanize: Float = 0
    /// 0…1: FLEX TUNE. The note always lands; FLEX decides which of the voice's moves around it
    /// are corrected. A move close to the note (inside a window from 50 cents at 0 down to 5
    /// cents at 100 %, on a curve) is pulled in, a wider one (a scoop, a bend, a fall, a wide
    /// vibrato) is left as sung, fading over the same width again.
    var flex: Float = 0
    /// Per-hop glide toward the target (0 = hard tune, the note snaps at once).
    private(set) var coef: Float = 0
    private var hop = 0
    private var speedHops: Double = 0
    /// Decisions since the note now pulled to began (its landing, HUMANIZE).
    private var held = 0
    /// The landing: the offset correction it starts from, where it is now, the wobble
    /// correction, and SPEED in decisions.
    private var landing = false
    private var offsetFrom: Float = 0, offsetNow: Float = 0, wobbleNow: Float = 0
    private var landHops: Float = 0
    private var landSeconds: Float = 0
    /// 120 ms in decisions (HUMANIZE's slowest evening-out on top of SPEED).
    private var relaxedHops: Double = 22
    /// The note's pitch centre: the mean of the readings since the note began, over at most one
    /// vibrato cycle (`centreHops`, about 180 ms). The NOTE is chosen from it, so a wide vibrato or
    /// a wobble never flips the target to the next note; KEEP VIBRATO measures the wobble from it.
    private var recent = [Float](repeating: 0, count: PitchLineCorrector.centreHops)
    private var recentCount = 0, recentPos = 0
    private var recentSum: Float = 0
    private(set) var centre: Float = 0
    private var expressionCentre = PitchLineVibratoCentre()
    /// Decisions in a row the voice has been far from its centre (a new note once it reaches 2).
    private var away = 0
    /// The last two readings and the pitch's slope (semitones per decision), and how
    /// many readings in a row there have been on this note.
    private var last1: Float = 0, last2: Float = 0, slope: Float = 0
    private var run = 0
    // Hard tuning must recognise a short, steady new syllable without waiting for the
    // 180 ms vibrato-centre history. Require a genuinely level plateau, not a vibrato peak.
    private var fastNote = -1, fastCount = 0
    private var fastLow: Float = 0, fastHigh: Float = 0
    private var fastJitter = false
    /// Samples the sound waits before it is shifted (the MODE's look-ahead). Where the tracker's
    /// delay is longer (LIVE; low voices in LOW LATENCY) the pitch is predicted that far ahead from
    /// its slope, so a vibrato or a scoop is corrected where it is now, not where it was.
    var aheadSamples = 0
    private var voiced = false
    /// Decisions without a voice; the correction is held through short gaps (a consonant, a
    /// breath between legato notes, a glide the tracker cannot follow) before it lets go.
    private var silentHops = 0
    private var holdHops = 10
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
    /// How long ago (input samples) the voice the last decision heard was sung: the tracker's
    /// own delay. The look-ahead modes apply each decision that much later, on the audio it heard.
    var heardSamplesAgo: Int { tracker.delaySamples }

    /// The decisions averaged into the pitch centre: 34 hops, one cycle of a 5.5 Hz vibrato.
    static let centreHops = 34
    /// A steady voice: the last `steadyHops` readings within `steadySpread` semitones, and the
    /// whole centre window within `steadyCycle` (a vibrato's swing is wider).
    static let steadyHops = 8
    static let steadySpread: Float = 0.1, steadyCycle: Float = 0.5
    /// Semitones from the centre that mean a new note (held for two decisions).
    static let newNote: Float = 0.6
    /// The most the prediction may move a reading, in semitones.
    static let leadLimit: Float = 0.35

    mutating func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        tracker.minimumMeanSquare = 1e-7
        tracker.fastAcquire = true
        tracker.prepare(sampleRate: sampleRate)
        // The tracker and corrector must share the EXACT analysis hop, including at
        // 44.1/88.2/176.4 kHz; otherwise old readings are reused as fresh pitch decisions.
        hopSize = tracker.inputHopSize
        holdHops = Int((0.05 * sampleRate / Double(hopSize)).rounded())
        relaxedHops = 0.12 * sampleRate / Double(hopSize)
        reset()
    }

    mutating func reset() {
        landing = false; offsetFrom = 0; offsetNow = 0; wobbleNow = 0
        tracker.reset(); hop = 0; correction = 0; sung = 0; target = -1; period = 0; centre = 0; voiced = false; held = 0
        restartCentre(0); expressionCentre.reset(); silentHops = 0; run = 0; slope = 0
        fastNote = -1; fastCount = 0; fastLow = 0; fastHigh = 0; fastJitter = false
    }

    private mutating func restartCentre(_ midi: Float) {
        recentCount = 0; recentPos = 0; recentSum = 0; away = 0; centre = midi
    }

    private mutating func addToCentre(_ midi: Float) {
        if recentCount == PitchLineCorrector.centreHops { recentSum -= recent[recentPos] } else { recentCount += 1 }
        recent[recentPos] = midi
        recentSum += midi
        recentPos += 1; if recentPos == PitchLineCorrector.centreHops { recentPos = 0 }
        centre = recentSum / Float(recentCount)
        // A steady voice (no vibrato: the last ~40 ms within 10 cents, the whole cycle within 50)
        // is followed sooner: its centre is those last readings, so a small step to the next note
        // (a sloppy semitone, 25 cents of movement) is heard in about 40 ms, not after a vibrato
        // cycle. A vibrato's turning points are steady for a moment too, but its cycle is not.
        var low = Float.greatestFiniteMagnitude, high = -Float.greatestFiniteMagnitude
        var lowAll = low, highAll = high, sum: Float = 0
        var j = recentPos
        for n in 0..<recentCount {
            j -= 1; if j < 0 { j = PitchLineCorrector.centreHops - 1 }
            let m = recent[j]
            lowAll = min(lowAll, m); highAll = max(highAll, m)
            if n < PitchLineCorrector.steadyHops { low = min(low, m); high = max(high, m); sum += m }
        }
        if recentCount > 0 && high - low < PitchLineCorrector.steadySpread && highAll - lowAll < PitchLineCorrector.steadyCycle {
            centre = sum / Float(min(recentCount, PitchLineCorrector.steadyHops))
        }
    }

    /// SPEED in milliseconds (0 = hard tune).
    mutating func setSpeed(milliseconds: Double) {
        speedHops = milliseconds / 1000 * sampleRate / Double(hopSize)
        landHops = Float(speedHops)
        landSeconds = Float(milliseconds / 1000)
        // The wobble is evened out with a time constant of a third of SPEED: at 20 ms most of a
        // vibrato is taken out, at 200 ms most of it stays (a natural sound), the note lands either way.
        coef = PitchLineCorrector.glide(speedHops / 3)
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
        let hard = landSeconds <= 0.005 && keepVibrato == 0 && flex == 0
        // Humanize is a sustain control: it must never disable a fast attack.
        let expressive = keepVibrato > 0 || humanize > 0
        if !expressive { expressionCentre.reset() }
        // Only the aggressive setting uses a pitch-adaptive analysis window. The range,
        // period selection and full-length fallback still protect against false octaves.
        tracker.adaptiveWindow = hard && aheadSamples < tracker.fullWindowDelaySamples
        if tracker.hz > 0 {
            let midi = 69 + 12 * log2f(tracker.hz / 440)
            // Do not humanize a fresh syllable simply because its pitch matches the
            // previous note. Consonants retain the existing shift hold for continuity.
            if expressive && silentHops >= 3 {
                expressionCentre.reset(); held = 0; landing = false
            }
            silentHops = 0
            if !voiced { restartCentre(midi); expressionCentre.reset(); voiced = true; held = 0; fastNote = -1; fastCount = 0 }
            let naturalCentre = expressive ? expressionCentre.read(midi, hopSeconds: Float(Double(hopSize) / sampleRate)) : nil
            if expressive && expressionCentre.releasedToNote { restartCentre(midi); run = 0 }
            // A new note: the voice has left the centre by more than a vibrato swings, two
            // decisions running; the centre starts again from it (until then the note is chosen
            // from the voice itself, so a new note is never pulled back to the last one).
            let leaving = naturalCentre == nil && abs(midi - centre) > PitchLineCorrector.newNote && recentCount > 0
            away = leaving ? away + 1 : 0
            if away >= 2 { restartCentre(midi); run = 0 }
            addToCentre(midi)
            if let naturalCentre { centre = naturalCentre }
            // Slope over the last two decisions; only within one note.
            slope = run >= 2 ? 0.5 * (midi - last2) : 0
            last2 = run >= 1 ? last1 : midi; last1 = midi
            run = leaving ? 0 : run + 1
            // 70 % of the way: the slope is itself a decision old, and a full lead overshoots a
            // vibrato's turn (measured: the least wobble left on a 5.5 Hz vibrato).
            let lead = 0.7 * (Float(max(0, tracker.delaySamples - aheadSamples)) / Float(hopSize) + 0.5)
            let predicted = midi + max(-PitchLineCorrector.leadLimit, min(PitchLineCorrector.leadLimit, slope * lead))
            sung = midi
            period = Float(sampleRate) / tracker.hz
            // At fast settings, a stable raw pitch on a different note should escape a
            // long centre window quickly. Keep the normal vibrato-aware path whenever
            // preservation is requested, and require a clear margin across the boundary.
            let raw = midi - detune
            let rawNote = PitchLineCorrector.nearest(raw, mask: mask)
            if hard && naturalCentre == nil && target >= 0 && rawNote != target &&
               abs(raw - Float(target)) - abs(raw - Float(rawNote)) > 0.24 && abs(midi - centre) > 0.33 {
                if fastNote != rawNote {
                    // Look behind the start of this candidate, not at its turning point.
                    // A previously steady note supports a small real note step with jitter;
                    // if the previous 60 ms was already moving, keep the stricter vibrato gate.
                    fastJitter = false
                    if recentCount >= 17 {
                        var low = Float.greatestFiniteMagnitude, high = -Float.greatestFiniteMagnitude
                        for age in 5...16 {
                            let j = (recentPos + PitchLineCorrector.centreHops - 1 - age) % PitchLineCorrector.centreHops
                            low = min(low, recent[j]); high = max(high, recent[j])
                        }
                        fastJitter = high - low < 0.15
                    }
                    fastNote = rawNote; fastCount = 0; fastLow = midi; fastHigh = midi
                }
                let spread: Float = fastJitter ? 0.12 : 0.035
                if max(fastHigh, midi) - min(fastLow, midi) > spread {
                    fastCount = 1; fastLow = midi; fastHigh = midi
                } else {
                    fastCount += 1; fastLow = min(fastLow, midi); fastHigh = max(fastHigh, midi)
                }
                // A pitch step after a stable note may include 12 cents of real vocal
                // jitter; a moving predecessor retains the established 3.5 cent gate.
                if fastCount >= (fastJitter ? 8 : 7) {
                    restartCentre(midi); addToCentre(midi); fastNote = -1; fastCount = 0
                }
            } else { fastNote = -1; fastCount = 0 }
            let chooseFrom = (leaving ? midi : centre) - detune
            var nearest = PitchLineCorrector.nearest(chooseFrom, mask: mask)
            // Hysteresis: a voice right between two notes stays on the one it was on until its
            // centre is 12 cents past the half-way point (no warble flipping between notes at the edge).
            if target >= 0, nearest != target, mask & (1 << UInt16(target % 12)) != 0,
               abs(chooseFrom - Float(target)) < abs(chooseFrom - Float(nearest)) + 2 * PitchLineCorrector.hysteresis {
                nearest = target
            }
            if bypass & (1 << UInt16(nearest % 12)) != 0 {
                target = -1; held = 0
            } else {
                if nearest == target && landing { held += 1 } else {
                    // A new note (or the voice coming back): the landing starts from the note as
                    // sung (the last note's correction is not carried onto this one).
                    held = 0; offsetFrom = landHops <= 0 ? 0 : (landing ? 0 : offsetNow); landing = true
                }
                target = nearest
                // The distance splits in two. The OFFSET (the note against the voice's pitch
                // centre: how far off the singer is) always lands in full, in exactly SPEED ms,
                // eased out, so a slow SPEED is a slower landing, never a weaker correction, and
                // it keeps following the centre while the note is held: no knob lets a held note
                // drift off pitch. The WOBBLE (the voice against its centre: vibrato, scoops,
                // jitter) is evened out as fast as SPEED allows; KEEP VIBRATO, FLEX TUNE and
                // HUMANIZE each leave a share of it as sung.
                let offset = Float(nearest) - (centre - detune)
                let move = centre - predicted
                var kept = keepVibrato
                if flex > 0 {
                    // FLEX TUNE: a move inside the window is pulled in, one past twice its width
                    // is left as sung. The window narrows on a curve (50 cents at 0, 30 at 25 %,
                    // 16 at 50 %, 5 at 100 %) so the whole knob is heard.
                    let open = 1 - flex
                    let window = 0.05 + 0.45 * open * open
                    let past = abs(move) - window
                    if past > 0 { kept += (1 - kept) * min(1, past / window) }
                }
                let landed = landHops <= 0 ? Float(1) : min(1, Float(held + 1) / landHops)
                // Eased out: most of the way early, settling gently onto the note.
                let s = 1 - (1 - landed) * (1 - landed)
                offsetNow = offsetFrom + (offset - offsetFrom) * s
                // HUMANIZE: once a held note has landed, over a quarter of a second its wobble is
                // left more and more as sung and evened out more slowly (up to five times as slow
                // plus 120 ms): the note stays in tune, the sustain breathes.
                var ramp: Float = 0
                if humanize > 0 && landed >= 1 {
                    let heldSeconds = Float(Double(held * hopSize) / sampleRate) - landSeconds
                    ramp = humanize * min(1, max(0, heldSeconds) / 0.25)
                }
                let wobble = move * (1 - kept) * (1 - ramp)
                let c = ramp > 0 ? PitchLineCorrector.glide(Double(landHops) / 3 * Double(1 + 4 * ramp) + relaxedHops * Double(ramp)) : coef
                wobbleNow = wobble + c * (wobbleNow - wobble)
                correction = (offsetNow + wobbleNow) * amount
                return
            }
        } else {
            silentHops += 1
            fastNote = -1; fastCount = 0
            sung = 0
            if silentHops <= holdHops && voiced {
                // A short gap: hold the correction where it is.
                return
            }
            voiced = false; target = -1; held = 0; run = 0; expressionCentre.reset()
        }
        // No note to pull to (silence, or a bypassed note): the correction lets go at SPEED.
        landing = false
        offsetNow *= coef; wobbleNow *= coef; correction *= coef
        if sung == 0 && abs(correction) < 0.001 { period = 0 }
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
struct PitchLineTracker {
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
    /// How long ago (input samples) the voice the last reading describes was sung.
    private(set) var delaySamples = 0
    /// While no voice is heard: the last reading that passed (a voice starts when the next agrees),
    /// and readings in a row without a voice.
    private var candidate: Float = 0
    private var quietReadings = 99
    /// Half-rate samples analysed (the coarse pass reads half as many).
    static let windowSize = 1280
    /// Analysis samples between readings: 128 (about 5.3 ms), one fresh reading per correction decision.
    static let analysisHop = 128
    /// Quarter-rate integration window and the widest lags: 1,200 Hz … 40 Hz at 12 kHz.
    static let coarseN = 320
    static let minLag = 10, maxLag = 300
    /// How shallow the normalised dip may be and still count as one pitched voice (deeper = more
    /// periodic: a clean sung vowel reads under 0.01, a breathy one 0.04 – 0.1; a chord or two
    /// voices in a voice range read 0.17 – 0.25). A voice starts under `onsetDip` and is followed
    /// down to `voicedDip` (the mixed readings across a legato note change read 0.3 – 0.4).
    static let onsetDip: Float = 0.15, voicedDip: Float = 0.4
    // PITCHLINE can follow quiet but clearly periodic vocal tails. Other processors retain
    // their established gate.
    var minimumMeanSquare: Float = 1e-5
    // PITCHLINE can analyse the available recent samples before the whole 53 ms
    // ring fills, without excluding any lag in the selected voice range.
    var fastAcquire = false
    // In hard tune, a clearly tracked voice can use a short recent window based on its
    // own period instead of the lowest possible note in the selected range. Other users
    // of the tracker keep their original integration window.
    var adaptiveWindow = false
    // The independent output meter can run at a lower rate; the correction uses 1.
    var analysisStride = 1
    var inputHopSize: Int { PitchLineTracker.analysisHop * decimation * max(1, analysisStride) }
    /// The lags searched (a voice range narrows them: fewer octave mistakes, less work).
    private var lowLag = PitchLineTracker.minLag, highLag = PitchLineTracker.maxLag
    private var rangeHz: (low: Float, high: Float) = (40, 1200)
    /// The coarse and fine integration windows in use (quarter and half rate; the fine one is
    /// always twice the coarse, the same span of time).
    private var coarseLen = PitchLineTracker.coarseN
    /// The ear's low-pass at the analysis rate (two second-order sections, cut at the top of the
    /// voice range): one loud harmonic near a formant (a low male "ah": the ninth harmonic far over
    /// the fundamental) can no longer pass for the pitch, and the coarse pass reads fewer
    /// half-rate sharp edges between its integer lags.
    private var lp = (b0: Float(1), b1: Float(0), b2: Float(0), a1: Float(0), a2: Float(0))
    private var lpState: (Float, Float, Float, Float) = (0, 0, 0, 0)
    /// The low-pass's delay at low frequencies, in input samples (0.45 / cutoff seconds).
    private var lowPassDelay = 0

    /// The original full-aperture delay for this pitch, not the last actual reading's
    /// (which may have used the short aperture). Comparing the look-ahead to the last
    /// reading's delay would switch short/full every hop near the 7.5 ms mode boundary.
    var fullWindowDelaySamples: Int {
        let lag = hz > 0 ? min(highLag, max(lowLag, Int((Float(halfRate / 2) / hz).rounded()))) : highLag
        return (coarseLen + lag) * decimation + lowPassDelay
    }

    mutating func prepare(sampleRate: Double) {
        decimation = PitchLineTracker.decimation(sampleRate)
        halfRate = sampleRate / Double(decimation)
        ring = [Float](repeating: 0, count: PitchLineTracker.windowSize)
        window = [Float](repeating: 0, count: PitchLineTracker.windowSize)
        quarter = [Float](repeating: 0, count: PitchLineTracker.windowSize / 2)
        diff = [Float](repeating: 0, count: PitchLineTracker.maxLag + 3)
        fill = 0; hop = 0; ringPos = 0; hz = 0; confidence = 0; acc = 0; accCount = 0
        setRange(low: rangeHz.low, high: rangeHz.high)
    }

    /// The pitches looked for, in Hz (a voice range). Clamped to the widest, 40 … 1,200 Hz at 48 kHz.
    mutating func setRange(low: Float, high: Float) {
        rangeHz = (low, high)
        let quarterRate = Float(halfRate / 2)
        lowLag = max(PitchLineTracker.minLag, min(PitchLineTracker.maxLag - 1, Int((quarterRate / max(high, 1)).rounded(.down))))
        highLag = max(lowLag + 1, min(PitchLineTracker.maxLag, Int((quarterRate / max(low, 1)).rounded(.up))))
        // Integrate over a little more than the longest period looked for: a high voice is heard
        // in 8 ms, a bass in about 20 ms, the full 40 Hz range in 27 ms.
        coarseLen = min(PitchLineTracker.coarseN, max(96, highLag + highLag / 4))
        // The low-pass sits at the top of the range (about −6 dB there, −24 dB an octave above).
        let cutoff = Double(min(high, 1600))
        lowPassDelay = Int(0.45 / cutoff * halfRate * Double(decimation))
        let w = 2 * Double.pi * cutoff / halfRate
        let alpha = sin(w) / (2 * 0.7071), cw = cos(w), a0 = 1 + alpha
        lp = (Float((1 - cw) / 2 / a0), Float((1 - cw) / a0), Float((1 - cw) / 2 / a0), Float(-2 * cw / a0), Float((1 - alpha) / a0))
    }

    mutating func reset() { fill = 0; hop = 0; hz = 0; confidence = 0; acc = 0; accCount = 0; lpState = (0, 0, 0, 0); candidate = 0; quietReadings = 99 }

    /// Two passes of the low-pass (transposed direct form II).
    @inline(__always) private mutating func lowPass(_ x: Float) -> Float {
        let y1 = lp.b0 * x + lpState.0
        lpState.0 = lp.b1 * x - lp.a1 * y1 + lpState.1
        lpState.1 = lp.b2 * x - lp.a2 * y1
        let y2 = lp.b0 * y1 + lpState.2
        lpState.2 = lp.b1 * y1 - lp.a1 * y2 + lpState.3
        lpState.3 = lp.b2 * y1 - lp.a2 * y2
        return y2
    }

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
        let sample = lowPass(acc / Float(decimation))
        acc = 0; accCount = 0
        let size = PitchLineTracker.windowSize
        ring[ringPos] = sample
        ringPos += 1; if ringPos >= size { ringPos = 0 }
        if fill < size { fill += 1 }
        hop += 1
        let needed = fastAcquire ? 2 * (highLag + 1 + 96) : size
        if hop >= PitchLineTracker.analysisHop * max(1, analysisStride) {
            hop = 0
            guard fill >= needed else { return }
            // Unroll the ring into the linear window once per hop.
            for i in 0..<size { var k = ringPos + i; if k >= size { k -= size }; window[i] = ring[k] }
            analyse()
        }
    }

    private mutating func noVoice() { hz = 0; confidence = 0; quietReadings += 1 }

    private mutating func analyse(preferFull: Bool = false) {
        let minLag = lowLag, maxLag = highLag
        // Preserve the entire search range even with a cold ring. All compared
        // samples are real; the unused zero-padded prefix never enters either pass.
        let full = fastAcquire ? min(coarseLen, fill / 2 - maxLag - 1) : coarseLen
        let previous = hz
        var qn = full
        if adaptiveWindow && !preferFull && previous > 0 && confidence > 0.90 {
            let lag = Float(halfRate / 2) / previous
            qn = min(full, max(96, Int((1.25 * lag).rounded(.up))))
        }
        let shortened = qn < full
        guard qn >= 96 else { noVoice(); return }
        for j in 0..<(PitchLineTracker.windowSize / 2) { quarter[j] = (window[2 * j] + window[2 * j + 1]) * 0.5 }
        var energy: Float = 0
        for i in (PitchLineTracker.windowSize / 2 - qn)..<(PitchLineTracker.windowSize / 2) { energy += quarter[i] * quarter[i] }
        guard energy > minimumMeanSquare * Float(qn) else { noVoice(); return }
        // Coarse: YIN's cumulative mean normalised difference.
        var running: Float = 0
        diff[0] = 1
        // The newest `qn` samples against those `tau` before them: the decision hears the voice as
        // it is now (comparing the oldest part of the window heard every change ~50 ms late).
        let qEnd = PitchLineTracker.windowSize / 2 - qn
        quarter.withUnsafeBufferPointer { q in
            // d(τ) = Σa² + Σb(τ)² − 2·Σa·b(τ): the cross term eight lanes at a time
            // (VectorOps.dot), the shifted energy carried from one lag to the next.
            guard let base = q.baseAddress else { return }
            let a = base + qEnd
            let ea = Double(VectorOps.dot(a, a, count: qn))
            var eb = Double(VectorOps.dot(a - 1, a - 1, count: qn))
            for tau in 1...(maxLag + 1) {
                if tau > 1 {
                    let enter = Double(q[qEnd - tau]), leave = Double(q[qEnd - tau + qn])
                    eb += enter * enter - leave * leave
                }
                let d = Float(max(0, ea + eb - 2 * Double(VectorOps.dot(a, a - tau, count: qn))))
                running += d
                diff[tau] = running > 0 ? d * Float(tau) / running : 1
            }
        }
        // The period: the SHORTEST lag whose dip is nearly as deep as the deepest. Each dip is read
        // between lags (a parabola), so a high voice whose period falls between two quarter-rate
        // samples is not out-scored by its own double period (an octave-down slip), and a lag a
        // little deeper further out (one period of a loud upper harmonic, or two periods) cannot win
        // on its own.
        var deepest: Float = 1
        for tau in minLag...maxLag where diff[tau] < deepest { deepest = diff[tau] }
        // A voice must be clearly periodic to start (`onsetDip`) and may then turn breathier
        // (`voicedDip`) without being dropped: a chord or two voices at once rarely start.
        let limit = hz > 0 ? PitchLineTracker.voicedDip : PitchLineTracker.onsetDip
        guard deepest < limit else {
            if shortened { analyse(preferFull: true); return }
            noVoice(); candidate = 0; return
        }
        let accept = min(limit, deepest + 0.1)
        var bestLag = 0
        var bestValue: Float = 1
        for tau in minLag...maxLag where diff[tau] <= diff[tau - 1] && diff[tau] <= diff[tau + 1] {
            let a = diff[tau - 1], b = diff[tau], c = diff[tau + 1]
            let den = a - 2 * b + c
            let floor = den > 1e-9 ? max(0, b - (a - c) * (a - c) / (8 * den)) : b
            if floor <= accept { bestLag = tau; bestValue = floor; break }
        }
        guard bestLag > 0 else {
            if shortened { analyse(preferFull: true); return }
            noVoice(); return
        }
        if shortened && (bestValue > 0.12 || abs(log2f((Float(halfRate / 2) / Float(bestLag)) / previous)) > 0.25) {
            // Ambiguous short readings and sizeable note changes get the original search.
            analyse(preferFull: true); return
        }
        // Fine: the plain difference at half rate around twice the coarse lag (±3 samples, wider
        // when the minimum sits on an edge), then a parabola through the minimum and its neighbours.
        let fn = 2 * qn, fEnd = PitchLineTracker.windowSize - fn
        let top = min(fEnd - 1, fill - fn - 1)
        func fine(_ tau: Int) -> Float {
            window.withUnsafeBufferPointer { w in
                var d: Float = 0
                for i in fEnd..<(fEnd + fn) { let e = w[i] - w[i - tau]; d += e * e }
                return d
            }
        }
        var lo = max(2, 2 * bestLag - 3), hi = min(top, 2 * bestLag + 3)
        guard lo <= hi else { noVoice(); return }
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
        let found = Float(halfRate) / lag
        if hz == 0 && quietReadings > 2 * qn / PitchLineTracker.analysisHop + 1 {
            // After a silence a voice starts on two readings in a row that agree (within 30
            // cents): a chord or a room can line up for one reading by chance, a voice does it
            // every time. (A gap no longer than the window inside a phrase, the mixed readings of
            // a legato note change, needs only the one.)
            let agree = candidate > 0 && abs(log2f(found / candidate)) < 0.025
            candidate = found
            guard agree else { confidence = 0; return }
        }
        candidate = 0
        quietReadings = 0
        hz = found
        confidence = 1 - bestValue
        // The reading describes the middle of what it compared (the newest `qn` quarter-rate
        // samples and those one period before them), plus the low-pass's own delay.
        delaySamples = (qn + bestLag) * decimation + lowPassDelay
    }
}

/// PITCHLINE's shifter, every MODE. A pitch-synchronous delay line: one read head moves at the
/// corrected speed, and when it has drifted a whole sung period away from where it started it
/// jumps back by exactly that period, cross-faded. Because the jump is one period of the voice,
/// the splice lands on the same point of the waveform and is not heard as a grain (a held vowel
/// comes out as clean as it went in, where two free-running grains measured 15–25 dB rougher on a
/// fifth's shift). The head never sits more than one period behind the input (half a period on
/// average, 1–5 ms for most voices) and rests at `baseDelay` (about 0.5 ms) when nothing is
/// corrected, which is the delay it reports. No block of its own: it works sample by sample at
/// any I/O buffer, 64 samples included. The look-ahead MODEs feed it audio that has waited for
/// the tracker, and splice with longer fades.
///
/// Reading faster than the sound was written folds everything above half the sample rate ÷ the
/// read speed back down into the voice as inharmonic hash. A voice barely reaches there, but its
/// whitened excitation (FORMANT keep) is flat to the top, so a fifth up measured 7 dB rougher and
/// an octave 18 dB. `bandLimited` runs the input through a 4th-order low-pass just under that
/// limit first when reading faster (faded in over the first semitone up; 10.8 kHz at 48 kHz an
/// octave up), and the head reads with
/// 4-point interpolation, which keeps the top end steady where linear interpolation dulls it by
/// an amount that changes as the read point sweeps.
struct PitchLineShifter {
    let lineL = DelayLine(), lineR = DelayLine()
    private var head = PeriodHead()
    /// Low-pass the input under the folding point of the read speed (see above).
    var bandLimited = false
    /// Manual FORMANT sweeps use bounded splices and a guard for a moving ratio.
    var smoothMovingPitch = false
    private var guardL = ShifterGuard(), guardR = ShifterGuard()
    private var guardCoef = ShifterGuard.Coefficients()
    private var guardCountdown = 0
    /// How much of the low-pass is heard: none at or under the written speed (nothing folds,
    /// the sound passes untouched), all of it from a semitone up.
    private var guardWeight: Float = 0
    private var guardTarget: Float = 0, guardStep: Float = 0
    var baseDelay: Int { head.baseDelay }
    /// Read speed (1 = unshifted); the engine moves it sample by sample.
    var ratio: Float = 1
    private var quiet = 0
    /// Age of the dominant read head after this sample (0 = current input sample).
    private(set) var readAge = 0
    /// The other contributing head during a splice. Weight is zero outside the fade.
    private(set) var alternateAge = 0
    private(set) var alternateWeight: Float = 0

    mutating func prepare(sampleRate: Double) {
        lineL.prepare(maxSeconds: 0.06, sampleRate: sampleRate); lineR.prepare(maxSeconds: 0.06, sampleRate: sampleRate)
        head.prepare(sampleRate: sampleRate)
        reset()
    }
    mutating func reset() {
        lineL.reset(); lineR.reset(); head.reset(); ratio = 1; quiet = 0; readAge = head.baseDelay - 1
        alternateAge = readAge; alternateWeight = 0
        guardL = ShifterGuard(); guardR = ShifterGuard(); guardCoef = ShifterGuard.Coefficients(); guardCountdown = 0; guardWeight = 0; guardTarget = 0; guardStep = 0
    }
    /// LIVE and LOW LATENCY fade a splice over half a period (at most 1.5 ms); HIGH QUALITY over
    /// a whole one (at most 4 ms): smoother still where the voice changes from period to period.
    mutating func setFades(smooth: Bool) { head.setFades(smooth: smooth) }
    /// Where the read head rests: about 0.5 ms behind the input at any sample rate.
    static func baseDelay(_ sampleRate: Double) -> Int { PeriodHead.baseDelay(sampleRate) }

    /// One stereo sample. `period` is the sung period in samples (0 = none found).
    @inline(__always) mutating func process(_ l: Float, _ r: Float, period: Float) -> (Float, Float) {
        if bandLimited {
            // The cutoff follows the read speed, re-checked every 32 samples (a ramp is smooth).
            if guardCountdown == 0 {
                guardCountdown = 32
                guardCoef.aim(cutoff: ShifterGuard.cutoff(ratio: ratio))
                guardTarget = ShifterGuard.weight(ratio: ratio)
                if smoothMovingPitch { guardStep = (guardTarget - guardWeight) / 32 }
                else { guardWeight = guardTarget }
            }
            guardCountdown -= 1
            // A manual octave sweep crosses the anti-alias engagement range much
            // faster than normal correction. Keep the filter state warm and
            // interpolate the wet share instead of switching it every 32 samples.
            // PITCHLINE retains its existing correction path and behavior.
            if smoothMovingPitch {
                guardWeight = guardCountdown == 0 ? guardTarget : guardWeight + guardStep
            }
            if guardWeight > 0 || smoothMovingPitch {
                let fl = guardL.run(l, guardCoef), fr = guardR.run(r, guardCoef)
                lineL.push(l + (fl - l) * guardWeight); lineR.push(r + (fr - r) * guardWeight)
            } else {
                // Resting: nothing to fold. The filter starts from silence when the speed rises,
                // where its share is still nearly nothing.
                guardL = ShifterGuard(); guardR = ShifterGuard()
                lineL.push(l); lineR.push(r)
            }
        } else {
            lineL.push(l); lineR.push(r)
        }
        // Silence: the head goes home (nothing to hear, so no fade needed).
        if abs(l) + abs(r) < 1e-5 { quiet += 1 } else { quiet = 0 }
        let at = head.step(ratio: ratio, period: period, silent: quiet > 256, movingPitch: smoothMovingPitch)
        let oldDominates = at.fading && at.weight > 0.5
        readAge = max(0,Int((oldDominates ? at.from : at.delay).rounded())-1)
        alternateWeight = at.fading ? (oldDominates ? 1 - at.weight : at.weight) : 0
        alternateAge = alternateWeight > 0 ? max(0,Int((oldDominates ? at.delay : at.from).rounded())-1) : readAge
        var outL = lineL.readCubic(at.delay), outR = lineR.readCubic(at.delay)
        if at.fading {
            outL = outL * (1 - at.weight) + lineL.readCubic(at.from) * at.weight
            outR = outR * (1 - at.weight) + lineR.readCubic(at.from) * at.weight
        }
        return (outL, outR)
    }
}

/// `PitchLineShifter`'s band limit: a 4th-order Butterworth low-pass (two biquads, transposed
/// direct form II) for one channel. Allocation-free.
struct ShifterGuard {
    struct Coefficients {
        var a = (b0: Float(1), b1: Float(0), b2: Float(0), a1: Float(0), a2: Float(0))
        var b = (b0: Float(1), b1: Float(0), b2: Float(0), a1: Float(0), a2: Float(0))
        /// The cutoff the coefficients were made for (share of the sample rate; 0 = none yet).
        private(set) var made: Float = 0
        /// New coefficients only when the cutoff moved more than 1 %.
        mutating func aim(cutoff: Float) {
            guard made == 0 || abs(cutoff - made) > made * 0.01 else { return }
            made = cutoff
            a = Coefficients.section(cutoff, q: 0.541_196_1)
            b = Coefficients.section(cutoff, q: 1.306_563)
        }
        static func section(_ cutoff: Float, q: Float) -> (b0: Float, b1: Float, b2: Float, a1: Float, a2: Float) {
            let w = 2 * Float.pi * cutoff, c = cosf(w), alpha = sinf(w) / (2 * q)
            let a0 = 1 + alpha
            let b0 = (1 - c) * 0.5 / a0
            return (b0, 2 * b0, b0, -2 * c / a0, (1 - alpha) / a0)
        }
    }
    private var s1: Float = 0, s2: Float = 0, t1: Float = 0, t2: Float = 0

    /// Just under the folding point of a read speed (share of the sample rate).
    static func cutoff(ratio: Float) -> Float { 0.45 / max(ratio, 1) }
    /// The low-pass's share by read speed: 0 at or under 1, all of it a semitone up (a small
    /// correction folds nothing a voice has; the change is gradual, so it never clicks).
    static func weight(ratio: Float) -> Float { min(max((ratio - 1) / 0.059_463, 0), 1) }

    @inline(__always) mutating func run(_ x: Float, _ k: Coefficients) -> Float {
        let y = k.a.b0 * x + s1
        s1 = k.a.b1 * x - k.a.a1 * y + s2
        s2 = k.a.b2 * x - k.a.a2 * y
        let z = k.b.b0 * y + t1
        t1 = k.b.b1 * y - k.b.a1 * z + t2
        t2 = k.b.b2 * y - k.b.a2 * z
        return z
    }
}

/// The read head of a pitch-synchronous shifter, without the delay line it reads: PITCHLINE's
/// shifter (one head over a stereo pair) and SHAPESHIFT's voices (several heads over one line)
/// splice the same way. The head drifts at the read speed and, a whole sung period away from where
/// it started, jumps back by exactly that period, cross-faded (see `PitchLineShifter`).
struct PeriodHead {
    private(set) var baseDelay: Int = 25
    private var delay: Float = 25
    /// The head being faded out after a jump (its delay), and how far the fade is.
    private var fromDelay: Float = 0
    private var fadeLeft = 0
    private var fadeLength = 1
    /// A splice fades over this share of a period, up to `fadeLongest` samples.
    private var fadePeriods: Float = 0.5
    private var fadeLongest: Float = 72
    private var fallbackPeriod: Float = 240
    private var maxPeriod: Float = 1200
    private var sampleRate: Double = 48000

    mutating func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        baseDelay = PeriodHead.baseDelay(sampleRate)
        fallbackPeriod = Float(0.005 * sampleRate)
        maxPeriod = Float(0.025 * sampleRate)
        setFades(smooth: false)
        reset()
    }
    mutating func reset() { delay = Float(baseDelay); fadeLeft = 0 }
    mutating func setFades(smooth: Bool) {
        fadePeriods = smooth ? 1 : 0.5
        fadeLongest = Float((smooth ? 0.004 : 0.0015) * sampleRate)
    }
    static func baseDelay(_ sampleRate: Double) -> Int { Int(0.0005 * sampleRate) + 1 }
    /// The longest a head can sit behind the input (samples): the resting point, the longest
    /// period it follows and the fade ahead of a jump up.
    var reach: Float { Float(baseDelay) + maxPeriod + fadeLongest * 3 + 2 }

    /// Back to the resting point at once (ahead of it by what a jump up needs at `ratio`), faded
    /// over `fade` samples: a transient starts clean, on time.
    mutating func rejoin(fade: Int, ratio: Float) {
        guard fadeLeft == 0 else { return }
        fromDelay = delay
        delay = Float(baseDelay) + fadeLongest * max(0, ratio - 1)
        fadeLength = max(1, fade)
        fadeLeft = fadeLength
    }

    /// One sample on, after the line took the new sample: where to read, and while a splice
    /// fades, where the old head reads and its weight.
    @inline(__always) mutating func step(ratio: Float, period: Float, silent: Bool, movingPitch: Bool = false) -> (delay: Float, from: Float, weight: Float, fading: Bool) {
        if silent && fadeLeft == 0 { delay = Float(baseDelay) }
        delay += 1 - ratio
        if fadeLeft > 0 { fromDelay += 1 - ratio }
        let p = period > 8 ? min(period, maxPeriod) : fallbackPeriod
        let normalFade = min(p * fadePeriods, fadeLongest)
        // A splice must finish before the next period crossing. For manual pitch
        // sweeps leave additional room at the read head for the ratio to rise.
        let fade = max(16, Int(movingPitch ? min(normalFade, p * 0.65 / max(1, abs(ratio - 1))) : normalFade))
        // Shifting up, the head closes on the input: it jumps early enough that the head fading
        // out never passes the resting point (it would read sound not yet written).
        let base = Float(baseDelay) + Float(fade) * max(0, ratio - 1) + (movingPitch ? Float(fade) * 0.3 : 0)
        if fadeLeft == 0 && (delay < base || delay > base + p) {
            // Jump by whole periods into the band [base, base + period].
            fromDelay = delay
            if delay < base { delay += p * (((base - delay) / p).rounded(.up)) }
            else { delay -= p * (((delay - base - p) / p).rounded(.up)) }
            delay = max(base, delay)
            fadeLength = fade
            fadeLeft = fadeLength
        }
        guard fadeLeft > 0 else { return (delay, 0, 0, false) }
        let t = Float(fadeLeft) / Float(fadeLength)          // 1 → 0 across the fade
        let w = 0.5 - 0.5 * cosf(.pi * t)                     // the old head's weight
        fadeLeft -= 1
        return (delay, max(1, fromDelay), w, true)
    }
}

/// The decisions in time order, played on the audio they describe. Each decision is due when
/// the sound the tracker heard for it leaves the look-ahead (at once in LIVE, which has none), and
/// the read speed moves to it in a straight line over one decision's length, so it never steps.
/// Allocation-free after `prepare`.
struct PitchLineSchedule {
    private var due: [Int] = [], ratios: [Float] = [], periods: [Float] = []
    private var head = 0, count = 0
    /// Input samples since the start.
    private(set) var now = 0
    private(set) var ratio: Float = 1
    private(set) var period: Float = 0
    private var step: Float = 0
    private var stepsLeft = 0
    private var rampLength = 256
    static let capacity = 32

    mutating func prepare(hopSize: Int) {
        due = [Int](repeating: 0, count: PitchLineSchedule.capacity)
        ratios = [Float](repeating: 1, count: PitchLineSchedule.capacity)
        periods = [Float](repeating: 0, count: PitchLineSchedule.capacity)
        rampLength = max(1, hopSize)
        reset(ratio: 1)
    }
    mutating func reset(ratio: Float) { head = 0; count = 0; now = 0; self.ratio = ratio; period = 0; step = 0; stepsLeft = 0 }

    /// Sets the speed outright (nothing decided yet: TRANSPOSE alone).
    mutating func hold(ratio: Float) { if count == 0 && stepsLeft == 0 { self.ratio = ratio } }

    /// A decision made now, about sound heard `heardAgo` samples back, played through a look-ahead of `ahead`.
    mutating func add(ratio: Float, period: Float, heardAgo: Int, ahead: Int) {
        guard count < PitchLineSchedule.capacity else { return }
        // Centred: the ramp's middle lands on the sound the decision was made from.
        let at = now + max(0, ahead - heardAgo - rampLength / 2)
        let i = (head + count) % PitchLineSchedule.capacity
        due[i] = at; ratios[i] = ratio; periods[i] = period
        count += 1
    }

    /// One sample on: the speed for the sample leaving the look-ahead now.
    @inline(__always) mutating func advance() {
        if count > 0 && due[head] <= now {
            let target = ratios[head]
            period = periods[head]
            step = (target - ratio) / Float(rampLength)
            stepsLeft = rampLength
            head = (head + 1) % PitchLineSchedule.capacity
            count -= 1
        }
        if stepsLeft > 0 { ratio += step; stepsLeft -= 1 }
        now += 1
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
    /// The analysis: the window heard and its linear prediction.
    let lpc = LPCPredictor()
    var order: Int { lpc.order }
    /// Formant shift as a frequency factor (1 = kept as sung; 2 = an octave up).
    var factor: Float = 1
    /// Estimated period corresponding to the audio entering this stage (samples, 0 unvoiced).
    /// A sparse high-register harmonic series needs a smoother vocal-tract estimate than a
    /// bass vowel; otherwise the shifter mistakes individual harmonics for vocal resonances.
    /// Divide by the period only at the existing LPC analysis hop, never per sample.
    var fundamentalPeriod: Float = 0
    private var analysisRate: Float = 48_000
    private var appliedFactor: Float = 1
    private var factorPrimed = false
    private var factorAlpha: Float = 1
    /// Samples between whitening and colouring (the shifter's delay): each sample is coloured
    /// with the envelope it was whitened with.
    var colourDelay = 0
    var alternateDelay = 0
    var alternateWeight: Float = 0
    private var hopSize = 256
    private var hop = 0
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
    private var validSets = 1
    private let meanLine = DelayLine(), peakLine = DelayLine()
    /// Level match: the voice going in and the coloured voice coming out (mean squares over
    /// about 30 ms; peaks with a 50 ms release going in, 5 ms coming out). The coloured voice
    /// keeps the singer's loudness and is guarded from peaking far above what went in (a note's
    /// first envelope can be sharp).
    private var meanIn: Float = 0, meanOut: Float = 0, peakIn: Float = 0, peakOut: Float = 0
    private var readPeak: Float = 0
    // A moved vowel has a different crest and can ring when a new envelope arrives.
    // Matching the raw output mean over the old 30 ms and releasing the guard over
    // 50 ms kept attenuating the *following* syllable long after that transient.
    // Shorter but bounded times for deliberate FORMANT SHIFT restore its energy;
    // keeping the original formants uses the original time constants exactly.
    private var movedMeanCoef: Float = 0.001, movedGuardRelease: Float = 0.001
    private var meanCoef: Float = 0.001, peakRelease: Float = 0.9996, limitRelease: Float = 0.996
    /// The peak guard's gain and how fast it moves down and back up.
    private var guardGain: Float = 1, guardAttack: Float = 0.04, guardRelease: Float = 0.0004
    /// How far the coloured voice may peak over the voice going in: the smoothed guard's level
    /// and the hard limit over it.
    static let peakCeiling: Float = 1.5, hardCeiling: Float = 1.8
    /// Past inputs (whitening) and past outputs (colouring) per side, newest first from `pos`:
    /// each written twice (at pos and pos + order) so the newest `order` are always in one run.
    private var pastInL: UnsafeMutablePointer<Float> = .allocate(capacity: 1), pastInR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var pastOutL: UnsafeMutablePointer<Float> = .allocate(capacity: 1), pastOutR: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var posIn = 0, posOut = 0
    private var prepared = false

    deinit { free() }

    private func free() {
        guard prepared else { return }
        for p in [whitenTaps, colourTaps, colourGain, pastInL, pastInR, pastOutL, pastOutR] { p.deallocate() }
        setStart.deallocate()
    }

    /// Main thread (or before the first block).
    func prepare(sampleRate: Double) {
        free()
        lpc.prepare(sampleRate: sampleRate, fastestSpeed: 2)
        analysisRate = Float(sampleRate)
        meanLine.prepare(maxSeconds: 0.06,sampleRate: sampleRate)
        peakLine.prepare(maxSeconds: 0.06,sampleRate: sampleRate)
        let order = lpc.order
        // A new envelope every ~5.3 ms over a 20 ms window (the analysis hop, at any rate).
        hopSize = LPCPredictor.hopSize(sampleRate)
        factorAlpha = Float(1 - exp(-Double(hopSize) / (0.012 * sampleRate)))
        meanCoef = Float(1 - exp(-1 / (0.03 * sampleRate)))
        movedMeanCoef = Float(1 - exp(-1 / (0.012 * sampleRate)))
        movedGuardRelease = Float(1 - exp(-1 / (0.015 * sampleRate)))
        peakRelease = Float(exp(-1 / (0.05 * sampleRate)))
        limitRelease = Float(exp(-1 / (0.005 * sampleRate)))
        guardAttack = Float(1 - exp(-1 / (0.0005 * sampleRate)))
        guardRelease = Float(1 - exp(-1 / (0.05 * sampleRate)))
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
        lpc.reset(); hop = 0; factorPrimed = false; appliedFactor = 1; fundamentalPeriod = 0
        whitenTaps.update(repeating: 0, count: order)
        colourTaps.update(repeating: 0, count: order * FormantLPC.history)
        colourGain.update(repeating: 1, count: FormantLPC.history)
        pastInL.update(repeating: 0, count: 2 * order); pastInR.update(repeating: 0, count: 2 * order)
        pastOutL.update(repeating: 0, count: 2 * order); pastOutR.update(repeating: 0, count: 2 * order)
        setStart.update(repeating: 0, count: FormantLPC.history)
        posIn = 0; posOut = 0; newest = 0; colourSet = 0; samplesIn = 0; validSets = 1
        meanLine.reset(); peakLine.reset()
        meanIn = 0; meanOut = 0; peakIn = 0; peakOut = 0; readPeak = 0; guardGain = 1
    }

    /// The sound going into the shifter (mono), one sample. Re-analyses once per hop.
    @inline(__always) func analyse(_ mono: Float, left: Float, right: Float) {
        if !factorPrimed { appliedFactor = factor; factorPrimed = true }
        lpc.push(mono)
        samplesIn += 1
        // Mono is the analysis signal ONLY. The loudness servo and peak protection apply
        // to the two actual channels; using the mono sum here collapses anti-phase vocal
        // audio and clips a hard-panned voice at less than its original amplitude.
        meanIn += (0.5 * (left * left + right * right) - meanIn) * (appliedFactor == 1 ? meanCoef : movedMeanCoef)
        peakIn = max(max(abs(left), abs(right)), peakIn * peakRelease)
        meanLine.push(meanIn); peakLine.push(peakIn)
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
        let oldest = (newest + FormantLPC.history - validSets + 1) % FormantLPC.history
        // A pitch-synchronous splice may jump back by a full period. Restore the envelope
        // belonging to that earlier excitation, not the new vowel that just entered.
        while colourSet != oldest && setStart[colourSet] > due {
            colourSet = (colourSet + FormantLPC.history - 1) % FormantLPC.history
        }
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
        // The level servo and peak guard compare the waveform against its own input age.
        // Using today's loudness for samples read from a preceding quiet/loud syllable
        // creates a brief gain hole or surge at that syllable's boundary.
        // A splice is the weighted sum of two read heads, not exclusively its
        // dominant head. Keep even a short attack in the quieter alternate head.
        // Cubic interpolation also reads one frame newer than its nominal source.
        func peakNear(_ age: Int) -> Float {
            max(peakLine.readInt(age+1), peakLine.readInt(max(1,age)), peakLine.readInt(max(1,age-1)))
        }
        var sourceMean = meanLine.readInt(colourDelay + 1)
        var sourcePeak = peakNear(colourDelay)
        if alternateWeight > 0 {
            sourceMean += (meanLine.readInt(alternateDelay + 1) - sourceMean) * alternateWeight
            // Peak protection is a ceiling, not another application of the fade:
            // let either contributing input peak protect its real waveform.
            sourcePeak = max(sourcePeak, peakNear(alternateDelay))
        }
        // The colouring filter and interpolation retain a short tail when the
        // head jumps backward into quiet audio. Retain the last actual source
        // peak over the same release as the input envelope, rather than gating
        // that tail out abruptly.
        readPeak = max(sourcePeak, readPeak * peakRelease)
        sourcePeak = readPeak
        let ceilingL = min(abs(yl), sourcePeak * FormantLPC.hardCeiling)
        let ceilingR = min(abs(yr), sourcePeak * FormantLPC.hardCeiling)
        meanOut += (0.5 * (ceilingL * ceilingL + ceilingR * ceilingR) - meanOut) * (appliedFactor == 1 ? meanCoef : movedMeanCoef)
        peakOut = max(max(abs(yl), abs(yr)), peakOut * limitRelease)
        let gain = meanOut > 1e-12 ? min(max((sourceMean / meanOut).squareRoot(), 0.5), 2) : 1
        // The guard against a sharp first envelope rides a smoothed gain (0.5 ms down, 50 ms
        // back up). Clamped sample by sample, it cut into every pulse of a voice moved well down
        // (its pulses are further apart, so each one peaks higher) and buzzed: an octave down
        // measured a burst of hash on a third of all 2 ms stretches.
        let ceiling = peakOut * gain > sourcePeak * FormantLPC.peakCeiling ? sourcePeak * FormantLPC.peakCeiling / max(peakOut * gain, 1e-9) : 1
        guardGain += (ceiling - guardGain) * (ceiling < guardGain ? guardAttack : (appliedFactor == 1 ? guardRelease : movedGuardRelease))
        var level = gain * guardGain
        // What the smoothed guard is too slow for (the very first peak of a note) is still held
        // under a hard limit, a little above the guard so it only meets that peak.
        let hard = sourcePeak * FormantLPC.hardCeiling
        let top = max(abs(yl), abs(yr)) * level
        if top > hard { level *= hard / top }
        return (yl * level, yr * level)
    }

    /// One analysis: the whitening filter from the window as heard, the colouring filter from the
    /// window read `factor` times faster (formants that much higher).
    private func update() {
        // Formant SHIFT must not take an envelope from a longer/shorter time span:
        // a factor of 2 used the previous 40 ms against a 20 ms whitening window,
        // letting an earlier vowel linger over the current one. Warp the *same*
        // measured autocorrelation for both filters instead, with buffered taps.
        // Interpolate parameter changes in log-frequency space at the existing LPC hop;
        // a fixed setting starts at its exact value and incurs no extra latency.
        if appliedFactor != factor {
            let ratio = factor / appliedFactor
            appliedFactor *= powf(ratio, factorAlpha)
            if abs(log2f(factor / appliedFactor)) < 0.0005 { appliedFactor = factor }
        }
        let measured = appliedFactor != 1 && lpc.measure()
        // Increase the covariance taper only when an intentional formant shift is
        // active and harmonics are unusually far apart. Leave the existing neutral
        // preservation path and the generic LPC users unchanged.
        let fundamentalHz = fundamentalPeriod > 0 ? analysisRate / fundamentalPeriod : 0
        let harmonicSmoothing = Double(min(180, max(0, (fundamentalHz - 180) * 0.5)))
        let flatPower = measured ? lpc.predictMeasured(speed: 1, into: whitenTaps, noiseFloor: 0.001, smoothingHz: harmonicSmoothing)
                                 : lpc.predict(speed: 1, into: whitenTaps)
        guard let flat = flatPower else { return }
        newest = (newest + 1) % FormantLPC.history
        validSets = min(validSets+1,FormantLPC.history)
        if newest == colourSet { colourSet = (colourSet + 1) % FormantLPC.history }   // never overrun
        setStart[newest] = samplesIn
        let taps = colourTaps + newest * order
        if appliedFactor == 1 {
            taps.update(from: whitenTaps, count: order)
            colourGain[newest] = 1
        } else if let moved = (measured ? lpc.predictMeasured(speed: appliedFactor, into: taps, noiseFloor: 0.001, smoothingHz: harmonicSmoothing * Double(appliedFactor))
                                         : lpc.predict(speed: appliedFactor, into: taps)) {
            // Same loudness: the moved envelope's error power against the kept one's.
            colourGain[newest] = Float((moved / flat).squareRoot())
        } else {
            taps.update(from: whitenTaps, count: order)
            colourGain[newest] = 1
        }
    }
}

/// The analysis half of FORMANT's engine, shared by FORMANT, PITCHLINE and SHAPESHIFT: the newest
/// 20 ms of the voice and its linear prediction (autocorrelation + Levinson–Durbin with bandwidth
/// widening), read at any speed up to `fastestSpeed` (faster = the formants that factor higher).
/// Allocation-free after `prepare`; main thread prepares, the audio thread pushes and predicts.
final class LPCPredictor {
    private(set) var order = 24
    private var windowLength = 960
    private var ringSize = 1
    private var ring: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var w = 0
    private var window: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var frame: UnsafeMutablePointer<Float> = .allocate(capacity: 1)
    private var r: UnsafeMutablePointer<Double> = .allocate(capacity: 1)
    private var lagWindow: [Double] = [1]
    private var sampleRate = 48_000.0
    /// Bandwidth widening per tap (0.985 at 48 kHz: the same width in Hz at every rate).
    private var widen = 0.985
    private var work: UnsafeMutablePointer<Double> = .allocate(capacity: 1)
    private var next: UnsafeMutablePointer<Double> = .allocate(capacity: 1)
    /// `measure`'s autocorrelation of the window as heard, out to the lags the fastest speed reads.
    private var measured: UnsafeMutablePointer<Double> = .allocate(capacity: 1)
    private var measuredLags = 0
    private var prepared = false

    /// Samples between analyses: about 5.3 ms at any rate.
    static func hopSize(_ sampleRate: Double) -> Int { max(1, Int((sampleRate * 256 / 48_000).rounded())) }

    deinit { free() }

    private func free() {
        guard prepared else { return }
        for p in [ring, window, frame] { p.deallocate() }
        r.deallocate(); work.deallocate(); next.deallocate(); measured.deallocate()
    }

    func prepare(sampleRate: Double, fastestSpeed: Float) {
        free()
        order = sampleRate > 60_000 ? 32 : 24
        windowLength = max(64, Int(sampleRate * 0.02))
        // The window read at up to `fastestSpeed` plus room to interpolate.
        ringSize = Int((Float(windowLength) * max(1, fastestSpeed)).rounded(.up)) + 4
        ring = .allocate(capacity: ringSize); ring.initialize(repeating: 0, count: ringSize)
        window = .allocate(capacity: windowLength)
        for i in 0..<windowLength { window[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * (Double(i) + 0.5) / Double(windowLength))) }
        frame = .allocate(capacity: windowLength); frame.initialize(repeating: 0, count: windowLength)
        self.sampleRate = sampleRate
        lagWindow = (0...order).map { k in exp(-0.5 * pow(2 * Double.pi * 80 * Double(k) / sampleRate, 2)) }
        widen = pow(0.985, 48_000 / sampleRate)
        r = .allocate(capacity: order + 1); work = .allocate(capacity: order + 1); next = .allocate(capacity: order + 1)
        measuredLags = Int((Float(order) * max(1, fastestSpeed)).rounded(.up)) + 4
        measured = .allocate(capacity: measuredLags + 1); measured.initialize(repeating: 0, count: measuredLags + 1)
        prepared = true
        reset()
    }

    func reset() {
        guard prepared else { return }
        ring.update(repeating: 0, count: ringSize); w = 0
    }

    /// Bandwidth widening per tap, given as at 48 kHz (0.985 unless set: about 230 Hz added to
    /// every peak). Less widening keeps the formant peaks as sharp as sung.
    func setWidening(_ perTapAt48k: Double) { widen = pow(perTapAt48k, 48_000 / sampleRate) }

    @inline(__always) func push(_ mono: Float) {
        ring[w] = mono
        w += 1; if w >= ringSize { w = 0 }
    }

    /// Linear prediction (autocorrelation + Levinson–Durbin, 0.985 bandwidth widening) of the
    /// newest window read at `speed`; writes the taps, returns the error power (nil = silence).
    func predict(speed: Float, into taps: UnsafeMutablePointer<Float>) -> Double? {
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
        return solve(into: taps)
    }

    /// One look at the window as heard, for many envelopes at once (SHAPESHIFT): its
    /// autocorrelation out to the fastest speed's lags. False = silence.
    func measure() -> Bool {
        let n = windowLength
        for i in 0..<n {
            var k = w - n + i; if k < 0 { k += ringSize }
            frame[i] = ring[k] * window[i]
        }
        for lag in 0...measuredLags { measured[lag] = Double(VectorOps.dot(frame + lag, frame, count: n - lag)) }
        return measured[0] > 1e-9 * Double(n)
    }

    /// The prediction of the measured window read at `speed`, from its autocorrelation alone: the
    /// voice read `speed` times faster has, at lag k, the autocorrelation the voice has at lag
    /// k · speed. Eight-point interpolation keeps the fractional lags accurate enough for
    /// downward moves: a low-order cubic can make their covariance cease to be positive.
    /// Call after `measure`; the measured path uses a lower regularization floor.
    func predictMeasured(speed: Float, into taps: UnsafeMutablePointer<Float>, noiseFloor: Double = 0.0001, smoothingHz: Double = 0) -> Double? {
        let s = Double(min(max(speed, 0.25), Float(measuredLags - 4) / Float(order)))
        for lag in 0...order {
            let at = Double(lag) * s
            let i = Int(at), f = at - Double(i)
            if f == 0 { r[lag] = measured[i]; continue }
            // Fixed eight-point Lagrange stencil. Hoist the shared numerators and
            // unroll the constant denominators: the identical ordered products and
            // sums keep the measured filter bit-exact, without nested loop branches.
            // Autocorrelation is even, including across lag zero.
            let fm3 = f - (-3.0)
            let fm2 = f - (-2.0)
            let fm1 = f - (-1.0)
            let fp0 = f - (0.0)
            let fp1 = f - (1.0)
            let fp2 = f - (2.0)
            let fp3 = f - (3.0)
            let fp4 = f - (4.0)
            var value = 0.0
            value += ((fm2 / (-1.0)) * (fm1 / (-2.0)) * (fp0 / (-3.0)) * (fp1 / (-4.0)) * (fp2 / (-5.0)) * (fp3 / (-6.0)) * (fp4 / (-7.0))) * measured[abs(i + (-3))]
            value += ((fm3 / (1.0)) * (fm1 / (-1.0)) * (fp0 / (-2.0)) * (fp1 / (-3.0)) * (fp2 / (-4.0)) * (fp3 / (-5.0)) * (fp4 / (-6.0))) * measured[abs(i + (-2))]
            value += ((fm3 / (2.0)) * (fm2 / (1.0)) * (fp0 / (-1.0)) * (fp1 / (-2.0)) * (fp2 / (-3.0)) * (fp3 / (-4.0)) * (fp4 / (-5.0))) * measured[abs(i + (-1))]
            value += ((fm3 / (3.0)) * (fm2 / (2.0)) * (fm1 / (1.0)) * (fp1 / (-1.0)) * (fp2 / (-2.0)) * (fp3 / (-3.0)) * (fp4 / (-4.0))) * measured[abs(i + (0))]
            value += ((fm3 / (4.0)) * (fm2 / (3.0)) * (fm1 / (2.0)) * (fp0 / (1.0)) * (fp2 / (-1.0)) * (fp3 / (-2.0)) * (fp4 / (-3.0))) * measured[abs(i + (1))]
            value += ((fm3 / (5.0)) * (fm2 / (4.0)) * (fm1 / (3.0)) * (fp0 / (2.0)) * (fp1 / (1.0)) * (fp3 / (-1.0)) * (fp4 / (-2.0))) * measured[abs(i + (2))]
            value += ((fm3 / (6.0)) * (fm2 / (5.0)) * (fm1 / (4.0)) * (fp0 / (3.0)) * (fp1 / (2.0)) * (fp2 / (1.0)) * (fp4 / (-1.0))) * measured[abs(i + (3))]
            value += ((fm3 / (7.0)) * (fm2 / (6.0)) * (fm1 / (5.0)) * (fp0 / (4.0)) * (fp1 / (3.0)) * (fp2 / (2.0)) * (fp3 / (1.0))) * measured[abs(i + (4))]
            r[lag] = value
        }
        return solve(into: taps, noiseFloor: noiseFloor, smoothingHz: smoothingHz)
    }

    /// Levinson–Durbin on `r` (lag window, white-noise floor, bandwidth widening).
    private func solve(into taps: UnsafeMutablePointer<Float>, noiseFloor: Double = 0.001, smoothingHz: Double = 0) -> Double? {
        let n = windowLength
        guard r[0] > 1e-9 * Double(n) else { return nil }
        // A regularizing white-noise floor and a lag window (about 80 Hz): the envelope stays
        // smooth over single harmonics, so a pure tone never makes a needle-sharp colouring filter.
        r[0] *= 1 + noiseFloor
        if smoothingHz > 0 {
            // Gaussian lag taper, evaluated by a recurrence rather than a pow per tap.
            let root = exp(-0.5 * pow(2 * Double.pi * smoothingHz / sampleRate, 2))
            var weight = root, step = root * root * root
            for lag in 1...order { r[lag] *= lagWindow[lag] * weight; weight *= step; step *= root * root }
        } else {
            for lag in 1...order { r[lag] *= lagWindow[lag] }
        }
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
