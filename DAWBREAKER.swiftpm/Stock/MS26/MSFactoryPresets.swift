// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// MARK: - The 700 factory presets (ANALOG, WEST COAST, TRAP, R&B, PATCH LAB)
//
// Every preset below is designed on its own: oscillator shapes and tuning intervals, both
// filters, both envelopes, the LFO and one of the Patch Router setups (MS26RouterPreset), each
// at its own depth (70 setups, see below). Nothing is generated from a formula, so no two presets share a recipe.
//
// How a preset is written:
//
//     bass("Copper Sub", .filterSweep, depth: 0.7) {
//         $0.waveA = tri; $0.octaveA = -1
//         $0.cutoff = 380
//     }
//
//   • `bass(...)` starts from the BASS starting sound (`bassBase`), then the lines in { }
//     change only what makes this preset different.
//   • `.filterSweep` is the Patch Router setup (cords), `depth` scales how deep every cord is.
//
// Units: cutoff / highpass in Hz, times in seconds, tuneB in semitones, everything else 0…1.
//
// The recipes use the 0.7.6 filter-envelope rule: `cutoff` is where the low-pass sits while ENV 2
// holds its sustain level, and `envAmount` moves it from there (4 octaves at 1). `build` converts
// every recipe to the current engine, so a new recipe written the same way sounds as intended.
// Waves: saw, square, tri, arc, edge. LFO shapes: sine, triangle, squareLFO, sawLFO.

/// One factory sound, in plain musical terms. Converted to parameter values by `values()`.
struct MS26FactorySound {
    struct Envelope {
        var attack: Float, decay: Float, sustain: Float, release: Float
        init(_ attack: Float, _ decay: Float, _ sustain: Float, _ release: Float) {
            self.attack = attack; self.decay = decay; self.sustain = sustain; self.release = release
        }
    }

    var name = ""
    var router: MS26RouterPreset = .filterSweep
    var routerDepth: Float = 1
    var colorShift = 0

    // Oscillators
    var waveA: Float = 0, waveB: Float = 1
    var octaveA: Float = 0, octaveB: Float = 0
    var levelA: Float = 0.8, levelB: Float = 0.45
    /// OSC B tuning against OSC A, in semitones (7 = a fifth, 12 = an octave, 0.1 = a slow beat).
    var tuneB: Float = 0.08
    var pwA: Float = 0.5, pwB: Float = 0.5
    var pwmA: Float = 0, pwmB: Float = 0
    /// 0 = manual, 1 = LFO, 2 = ENV 2.
    var pwmSourceA: Float = 1, pwmSourceB: Float = 1
    var noise: Float = 0
    var ring: Float = 0

    // Filters
    var cutoff: Float = 5000, resonance: Float = 0.2
    var highpass: Float = 50, highpassRes: Float = 0.05
    /// How far ENV 2 moves the low-pass from `cutoff` (0.7.6 rule, see the note at the top).
    /// Ignored when the router setup has a cord in LP CUTOFF, as it was in 0.7.6.
    var envAmount: Float = 0.3
    var lfoToFilter: Float = 0
    var keyTrack: Float = 0.3
    var drive: Float = 0

    // Envelopes: ENV 1 is the amplifier, ENV 2 shapes filter / pitch / PWM.
    var amp = Envelope(0.005, 0.4, 0.8, 0.25)
    var mod = Envelope(0.005, 0.35, 0.2, 0.3)
    /// ENV 1 SUS TIME: how long the sustain holds before fading (30 = HOLD forever).
    var ampHold: Float = 30

    // LFO and pitch
    var lfoRate: Float = 4
    var lfoShape: Float = 1
    var lfoFade: Float = 0
    var lfoRetrig: Float = 0
    /// LFO to pitch (vibrato). 0.01 is about a quarter of a semitone.
    var vibrato: Float = 0
    /// ENV 2 to pitch (PITCHENV knob). 0.5 starts an octave up and falls.
    var pitchEnv: Float = 0
    var glide: Float = 0

    var volume: Float = 0.72
    var sequence: MS26SequencerSnapshot?
    /// Made for 0.8.2's PW, which shapes every wave (saw and wavetables too). The TRAP and R&B
    /// banks are; the ANALOG and WEST COAST recipes keep exactly the sound they were made with.
    var everyWavePW = false

    func values() -> [Float] {
        var v = Array(repeating: Float(0), count: MS26ParamID.totalParameterCount)
        MS26ParamDefaults.applyFaceplateDefaults(to: &v)
        for spec in PanelLayout.shared.knobs where v.indices.contains(spec.parameter) {
            v[spec.parameter] = Float(spec.defaultValue)
        }
        func set(_ id: MS26ParamID, _ value: Float) { v[id.rawValue] = value }
        set(.vco1Wave, waveA); set(.vco2Wave, waveB)
        set(.vco1Octave, octaveA); set(.vco2Octave, octaveB)
        set(.vco1Level, levelA); set(.vco2Level, levelB)
        set(.vco2Detune, tuneB)
        set(.vco1PulseWidth, pwA); set(.vco2PulseWidth, pwB)
        set(.vco1PWMAmount, pwmA); set(.vco2PWMAmount, pwmB)
        set(.vco1PWMSource, pwmSourceA); set(.vco2PWMSource, pwmSourceB)
        set(.noiseLevel, noise); set(.ringModDepth, ring)
        set(.lpfCutoff, cutoff); set(.lpfPeak, resonance)
        set(.hpfCutoff, highpass); set(.hpfPeak, highpassRes)
        set(.lpfEG, envAmount); set(.lpfMG, lfoToFilter)
        set(.keyTrack, keyTrack); set(.filterDrive, drive)
        set(.eg1Attack, amp.attack); set(.eg1Decay, amp.decay); set(.eg1Sustain, amp.sustain); set(.eg1Release, amp.release)
        set(.eg2Attack, mod.attack); set(.eg2Decay, mod.decay); set(.eg2Sustain, mod.sustain); set(.eg2Release, mod.release)
        set(.eg1SustainTime, ampHold)
        set(.lfoRate, lfoRate); set(.lfoWave, lfoShape); set(.lfoFade, lfoFade); set(.lfoRetrig, lfoRetrig)
        set(.fmMG, vibrato); set(.fmEG, pitchEnv)
        set(.portamento, glide)
        set(.masterVolume, volume)
        set(.mgShape, 0.5)
        set(.espLow, 50); set(.espHigh, 5000); set(.espThreshold, 0.15)
        set(.espAttack, 0.006); set(.espRelease, 0.18)
        return v
    }
}

// MARK: - The 70 Patch Router setups

/// Seventy different ways of wiring the Patch Router: the first 20 (one cord per input) and the
/// 50 MULTI CORD setups (stacked inputs and mults, RouterSetupsMultiCord.swift). Every factory
/// preset uses one of them, at its own depth, so the expanded PATCH ROUTER window shows a real
/// variety of cord setups.
enum MS26RouterPreset: Int, CaseIterable {
    case filterSweep        // ENV 2 opens the filter, velocity adds drive
    case pwmChorus          // LFO moves both pulse widths in opposite directions
    case fmBell             // OSC B frequency-modulates OSC A: metallic, bell-like
    case filterFMGrowl      // OSC B modulates the filter at audio rate: growl
    case wobble             // LFO on the filter, aftertouch adds resonance
    case velocityBite       // play harder: brighter, dirtier, a little pitch blip
    case keyBright          // higher notes are brighter, ENV 2 thins the low end
    case randomSampleHold   // stepped random filter and stereo position
    case noiseGrit          // noise jitters OSC B pitch: breath and grit
    case stereoDrift        // LFO pans, random drifts OSC B
    case envelopeRhythm     // LFO re-fires ENV 2: rhythmic filter pulses
    case wheelMorph         // mod wheel opens the filter, widens the pulse, adds drive
    case aftertouchSwell    // pressure opens and drives, LFO vibrato on OSC B
    case crossMod           // OSC A moves OSC B's pulse, OSC B ruffles the high-pass
    case envelopePitchZap   // ENV 2 sweeps both oscillators' pitch
    case resonanceDance     // LFO moves resonance, key position moves the high-pass
    case sequencerFilter    // the sequencer's pitch row also moves filter and pan
    case dualEnvelope       // ENV 1 shapes the filter, ENV 2 the pulse width and pitch
    case wideUnison         // tiny random / LFO detune and slow panning
    case noiseDrive         // noise into the drive, key gate pings the resonance
    // MULTI CORD (many-to-many: up to 4 cords per input, one output to many inputs).
    // Their titles, sounds and cords are in RouterSetupsMultiCord.swift.
    case stackedSweep, quadFilter, envelopeMult, lfoMult, velocityWeb, pressureWeb, wheelWeb, fmStack, dualFM, audioFilter,
         growlStack, randomWeb, sampleHoldRhythm, doubleTrigger, seqWeb, seqTrigger, keyMap, stereoSpread, pwmQuad, pulseCrossfire,
         resonanceStack, highpassWeb, driveStack, kickDrop, vibratoStack, detuneCloud, breath, envelopeCrossover, ampEnvelopeMult, gatePing,
         wheelVibrato, pressureBend, wobbleStack, talkFilter, panChase, punch, velocityFM, noiseHat, envelopeSnap, crossFMWeb,
         bellStack, randomTrigger, pulseTrain, evolver, seqDrive, pressureWah, wheelGrowl, tapeWarble, fullWeb, airLift

    var title: String {
        guard group != .multi else { return multiCord.title }
        return ["FILTER SWEEP", "PWM CHORUS", "FM BELL", "FILTER FM GROWL", "WOBBLE", "VELOCITY BITE",
                "KEY BRIGHT", "RANDOM S&H", "NOISE GRIT", "STEREO DRIFT", "ENV RHYTHM", "WHEEL MORPH",
                "AFTERTOUCH SWELL", "CROSS MOD", "PITCH ZAP", "RESONANCE DANCE", "SEQ FILTER",
                "DUAL ENVELOPE", "WIDE UNISON", "NOISE DRIVE"][rawValue]
    }

    /// Groups shown in the left list of ROUTER MEMORY.
    enum Group: String, CaseIterable {
        case filter = "FILTER"
        case pitch = "PITCH & FM"
        case playing = "PLAYING"
        case space = "SPACE & MOTION"
        case multi = "MULTI CORD"

        var icon: String {
            switch self {
            case .filter: return "line.3.horizontal.decrease"
            case .pitch: return "waveform.path"
            case .playing: return "hand.point.up.left"
            case .space: return "arrow.left.and.right"
            case .multi: return "arrow.triangle.branch"
            }
        }
    }

    var group: Group {
        switch self {
        case .filterSweep, .wobble, .keyBright, .resonanceDance, .envelopeRhythm: return .filter
        case .fmBell, .filterFMGrowl, .envelopePitchZap, .crossMod, .noiseGrit: return .pitch
        case .velocityBite, .wheelMorph, .aftertouchSwell, .dualEnvelope, .sequencerFilter: return .playing
        case .pwmChorus, .randomSampleHold, .stereoDrift, .wideUnison, .noiseDrive: return .space
        default: return .multi
        }
    }

    /// One plain sentence: what you hear.
    var summary: String {
        switch self {
        case .filterSweep: return "ENV 2 opens the filter on every note. Play harder for more drive."
        case .pwmChorus: return "The LFO moves both pulse widths in opposite directions: a wide, chorused sound."
        case .fmBell: return "OSC B bends OSC A's pitch at audio speed: metallic, bell-like tones."
        case .filterFMGrowl: return "OSC B shakes the filter at audio speed: a growling, gritty edge."
        case .wobble: return "The LFO sweeps the filter up and down. Press harder for more resonance."
        case .velocityBite: return "Harder playing makes the note brighter and dirtier, with a small pitch blip."
        case .keyBright: return "Higher notes are brighter. ENV 2 thins out the low end as each note starts."
        case .randomSampleHold: return "A new random filter setting and stereo position at every LFO step."
        case .noiseGrit: return "Noise jitters OSC B's pitch: breath, grit and an unstable analog feel."
        case .stereoDrift: return "The LFO pans the sound left and right while OSC B drifts slightly."
        case .envelopeRhythm: return "The LFO re-fires ENV 2 while you hold a key: rhythmic filter pulses."
        case .wheelMorph: return "The mod wheel opens the filter, widens the pulse and adds drive."
        case .aftertouchSwell: return "Press into the keys to open and drive the sound. LFO vibrato on OSC B."
        case .crossMod: return "OSC A moves OSC B's pulse width and OSC B ruffles the high-pass: complex and raw."
        case .envelopePitchZap: return "ENV 2 sweeps both oscillators' pitch: zaps, drops and drum hits."
        case .resonanceDance: return "The LFO moves the resonance while key position moves the high-pass."
        case .sequencerFilter: return "The sequencer's pitch row also moves the filter and the stereo position."
        case .dualEnvelope: return "ENV 1 shapes the filter, ENV 2 shapes the pulse width and pitch."
        case .wideUnison: return "Tiny random and LFO detuning plus slow panning: a wide, lush unison."
        case .noiseDrive: return "Noise feeds the drive and each key press pings the resonance."
        default: return multiCord.summary
        }
    }

    /// The cords as (from, to, depth), for showing in the panel.
    var cordList: [(from: MS26Jack, to: MS26Jack, depth: Float)] {
        cords.map { (from: $0.0, to: $0.1, depth: $0.2) }
    }

    /// The setup whose cords (same jacks, any depth) match `cables`, or nil for a custom patch.
    static func matching(_ cables: [PanelCable]) -> MS26RouterPreset? {
        let plugged = Set(cables.map { "\($0.output.rawValue)>\($0.input.rawValue)" })
        guard !plugged.isEmpty else { return nil }
        return allCases.first { setup in
            Set(setup.cords.map { "\($0.0.rawValue)>\($0.1.rawValue)" }) == plugged
        }
    }

    /// The cords: (from, to, depth). Pitch cords are tiny on purpose: 0.04 is about one semitone.
    private var cords: [(MS26Jack, MS26Jack, Float)] {
        switch self {
        case .filterSweep:      return [(.eg2Out, .lpf, 0.45), (.velocityOut, .driveIn, 0.25)]
        case .pwmChorus:        return [(.mgTriangle, .pwmA, 0.35), (.mgTriangle, .pwmB, -0.30), (.eg2Out, .lpf, 0.20)]
        case .fmBell:           return [(.oscBOut, .pitchA, 0.05), (.eg2Out, .lpf, 0.30), (.velocityOut, .hpRes, 0.20)]
        case .filterFMGrowl:    return [(.oscBOut, .lpf, 0.22), (.eg2Out, .driveIn, 0.40)]
        case .wobble:           return [(.mgTriangle, .lpf, 0.40), (.aftertouchOut, .lpRes, 0.30)]
        case .velocityBite:     return [(.velocityOut, .lpf, 0.45), (.velocityOut, .driveIn, 0.35), (.eg2Out, .pitchA, 0.006)]
        case .keyBright:        return [(.keyboardCV, .lpf, 0.35), (.eg2Out, .hpf, 0.15)]
        case .randomSampleHold: return [(.randomOut, .lpf, 0.35), (.randomOut, .panIn, 0.60)]
        case .noiseGrit:        return [(.whiteNoise, .pitchB, 0.02), (.eg2Out, .lpf, 0.30)]
        case .stereoDrift:      return [(.mgTriangle, .panIn, 0.70), (.randomOut, .pitchB, 0.006)]
        case .envelopeRhythm:   return [(.mgTriangle, .trigger, 1.0), (.eg2Out, .lpf, 0.50)]
        case .wheelMorph:       return [(.wheel, .lpf, 0.40), (.wheel, .pwmA, 0.40), (.wheel, .driveIn, 0.30)]
        case .aftertouchSwell:  return [(.aftertouchOut, .lpf, 0.40), (.aftertouchOut, .driveIn, 0.35), (.mgTriangle, .pitchB, 0.005)]
        case .crossMod:         return [(.oscAOut, .pwmB, 0.40), (.oscBOut, .hpf, 0.08), (.eg2Out, .lpf, 0.30)]
        case .envelopePitchZap: return [(.eg2Out, .pitchA, 0.20), (.eg2Out, .pitchB, 0.25), (.velocityOut, .lpf, 0.30)]
        case .resonanceDance:   return [(.mgTriangle, .lpRes, 0.35), (.eg2Out, .lpf, 0.35), (.keyboardCV, .hpf, 0.20)]
        case .sequencerFilter:  return [(.seqCV, .lpf, 0.40), (.seqCV, .panIn, 0.50), (.eg2Out, .driveIn, 0.25)]
        case .dualEnvelope:     return [(.eg1Out, .lpf, 0.35), (.eg2Out, .pwmA, 0.40), (.eg2Out, .pitchB, 0.015)]
        case .wideUnison:       return [(.randomOut, .pitchA, 0.004), (.mgTriangle, .pitchB, 0.005), (.mgTriangle, .panIn, 0.50)]
        case .noiseDrive:       return [(.whiteNoise, .driveIn, 0.15), (.eg2Out, .lpf, 0.40), (.keyboardTrigger, .hpRes, 0.25)]
        default:                return multiCord.cords
        }
    }

    /// The cords at `depth` (1 = as designed). Colors rotate so neighbouring presets look different too.
    func cables(depth: Float, colorShift: Int) -> [PanelCable] {
        let colors = PanelCable.colorCount
        let list = cords.enumerated().map { index, cord in
            PanelCable(output: cord.0, input: cord.1,
                       colorIndex: (rawValue + colorShift + index * 2) % colors,
                       amount: max(-1, min(1, cord.2 * depth)))
        }
        return PanelCable.sanitized(list)
    }
}

// MARK: - The banks

enum MS26FactoryBank {
    static func makeAll() -> [MS26Preset] {
        let banks = [(MS26Banks.analog, analogBank()), (MS26Banks.westCoast, westCoastBank()),
                     (MS26Banks.trap, trapBank()), (MS26Banks.rnb, rnbBank())]
        // The first ten sounds of every category keep their places (slots and AUv3 factory preset
        // numbers stay the same); the ten added to each category in 1.0 follow, then PATCH LAB.
        return banks.flatMap { build(bank: $0.0, $0.1, variants: 0..<10) }
            + banks.flatMap { build(bank: $0.0, $0.1, variants: 10..<20) }
            + build(bank: MS26Banks.patchLab, patchLabBank(), variants: 0..<10)
    }

    private static func build(bank: String, _ categories: [(String, [MS26FactorySound])],
                              variants: Range<Int>) -> [MS26Preset] {
        var result: [MS26Preset] = []
        for (category, sounds) in categories {
            for (variant, sound) in sounds.enumerated() where variants.contains(variant) {
                let cables = sound.router.cables(depth: sound.routerDepth, colorShift: variant + sound.colorShift)
                // The recipes were voiced with the 0.7.6 engine; this converts them to the
                // current one (see PanelPresetMigration.upgradeFilterEnvelope) so each
                // factory sound is exactly what it was.
                var values = PanelPresetMigration.values(sound.values(), cables: cables)
                // PW on every wave: always for the sounds made for it, and for the older
                // recipes wherever it leaves them sounding exactly the same.
                values[MS26ParamID.pwShapesAllWaves.rawValue] =
                    (sound.everyWavePW || PanelPresetMigration.pwShapesEveryWaveIsSafe(values, cables: cables)) ? 1 : 0
                result.append(MS26Preset(
                    // A fixed ID per factory patch, so favorites and "current preset" survive relaunches.
                    id: MS26StableID.make("FACTORY|\(bank)|\(category)|\(variant)"),
                    name: sound.name,
                    category: category,
                    values: values,
                    isFactory: true,
                    cables: cables,
                    bank: bank,
                    sequencer: sound.sequence,
                    author: "MS26 FACTORY"
                ))
            }
        }
        return result
    }

    // Wave and LFO shape names used in the recipes.
    static let saw: Float = 0, square: Float = 1, tri: Float = 2, arc: Float = 6, edge: Float = 7
    static let sine: Float = 0, triangle: Float = 1, squareLFO: Float = 2, sawLFO: Float = 3
    typealias Env = MS26FactorySound.Envelope

    /// Start from `base`, name it, pick its router setup, then apply the preset's own changes.
    static func make(_ base: MS26FactorySound, _ name: String, _ router: MS26RouterPreset, depth: Float,
                             _ changes: (inout MS26FactorySound) -> Void) -> MS26FactorySound {
        var sound = base
        sound.name = name
        sound.router = router
        sound.routerDepth = depth
        changes(&sound)
        return sound
    }

    /// A sequencer pattern. Pitch row in semitones (-12…12), filter and motion rows -1…1.
    static func pattern(_ tempo: Double, base: UInt8, pitch: [Double], filter: [Double],
                                motion: [Double], gates: String) -> MS26SequencerSnapshot {
        MS26SequencerSnapshot(
            tempo: tempo, baseNote: base,
            channelA: pitch.map { $0 / 12 },
            channelB: filter,
            channelC: motion,
            gates: gates.map { $0 == "x" }
        )
    }

    // MARK: Starting sounds per category

    static var bassBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.octaveA = -1; s.octaveB = -1; s.levelB = 0.4
        s.cutoff = 600; s.resonance = 0.25; s.envAmount = 0.45; s.keyTrack = 0.2
        s.amp = Env(0.002, 0.4, 0.85, 0.12); s.mod = Env(0.002, 0.28, 0.1, 0.15)
        s.volume = 0.8
        return s
    }
    static var leadBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.cutoff = 3200; s.resonance = 0.3; s.envAmount = 0.35; s.keyTrack = 0.5
        s.amp = Env(0.006, 0.5, 0.85, 0.22); s.mod = Env(0.01, 0.6, 0.4, 0.3)
        s.vibrato = 0.008; s.lfoRate = 5.5; s.lfoFade = 0.5; s.glide = 0.05
        s.volume = 0.66
        return s
    }
    static var pluckBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.cutoff = 900; s.resonance = 0.3; s.envAmount = 0.6; s.keyTrack = 0.5
        s.amp = Env(0.001, 0.35, 0.0, 0.25); s.mod = Env(0.001, 0.15, 0.0, 0.15)
        s.volume = 0.74
        return s
    }
    static var keysBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = tri; s.waveB = tri; s.octaveB = 1; s.levelB = 0.3; s.tuneB = 0.03
        s.cutoff = 2400; s.resonance = 0.12; s.envAmount = 0.3; s.keyTrack = 0.6
        s.amp = Env(0.004, 1.2, 0.45, 0.6); s.mod = Env(0.003, 0.8, 0.2, 0.5)
        s.volume = 0.7
        return s
    }
    static var padBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = saw; s.waveB = saw; s.tuneB = 0.12; s.levelB = 0.6
        s.cutoff = 1800; s.resonance = 0.18; s.envAmount = 0.25; s.keyTrack = 0.3
        s.amp = Env(0.9, 1.5, 0.85, 2.5); s.mod = Env(1.2, 2.0, 0.5, 2.5)
        s.lfoRate = 0.4; s.lfoShape = sine
        s.volume = 0.6
        return s
    }
    static var brassBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = saw; s.waveB = saw; s.tuneB = 0.1; s.levelB = 0.55
        s.cutoff = 1200; s.resonance = 0.15; s.envAmount = 0.5; s.keyTrack = 0.4
        s.amp = Env(0.05, 0.6, 0.8, 0.25); s.mod = Env(0.07, 0.5, 0.35, 0.3)
        s.vibrato = 0.005; s.lfoRate = 5; s.lfoFade = 0.8
        s.volume = 0.64
        return s
    }
    static var motionBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.cutoff = 1400; s.resonance = 0.45; s.envAmount = 0.5
        s.amp = Env(0.002, 0.3, 0.6, 0.15); s.mod = Env(0.002, 0.18, 0.1, 0.12)
        s.lfoRate = 3
        s.volume = 0.7
        return s
    }
    static var droneBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.octaveA = -1; s.octaveB = -1; s.levelB = 0.6
        s.cutoff = 900; s.resonance = 0.35; s.envAmount = 0.2
        s.amp = Env(1.5, 2, 1, 4); s.mod = Env(2.5, 3, 0.6, 4)
        s.lfoRate = 0.2; s.lfoShape = sine
        s.volume = 0.6
        return s
    }
    static var percBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.levelB = 0
        s.cutoff = 1200; s.resonance = 0.2; s.envAmount = 0.6
        s.amp = Env(0.001, 0.18, 0.0, 0.12); s.mod = Env(0.001, 0.06, 0.0, 0.06)
        s.volume = 0.8
        return s
    }
    static var fxBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.cutoff = 2500; s.resonance = 0.6; s.envAmount = 0.5
        s.amp = Env(0.01, 1.5, 0.7, 1.5); s.mod = Env(0.5, 2, 0.3, 2)
        s.lfoRate = 7
        s.volume = 0.62
        return s
    }
    static var subBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = tri; s.octaveA = -2; s.octaveB = -1; s.levelB = 0.2; s.tuneB = 0.04
        s.cutoff = 320; s.resonance = 0.1; s.envAmount = 0.2; s.keyTrack = 0.1
        s.amp = Env(0.003, 0.6, 0.9, 0.18); s.mod = Env(0.003, 0.3, 0.2, 0.2)
        s.volume = 0.85
        return s
    }
    static var glideBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = square; s.levelB = 0.3; s.tuneB = 0.05
        s.cutoff = 2800; s.resonance = 0.25; s.envAmount = 0.3; s.keyTrack = 0.4
        s.amp = Env(0.01, 0.6, 0.9, 0.3); s.mod = Env(0.02, 0.6, 0.5, 0.3)
        s.glide = 0.2; s.vibrato = 0.01; s.lfoRate = 5.2; s.lfoFade = 0.6; s.lfoShape = sine
        s.volume = 0.64
        return s
    }
    static var whistleBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = tri; s.octaveA = 1; s.levelB = 0; s.tuneB = 0
        s.cutoff = 9000; s.resonance = 0.05; s.envAmount = 0.05; s.keyTrack = 0.5
        s.amp = Env(0.02, 0.5, 1, 0.25); s.mod = Env(0.02, 0.5, 0.5, 0.3)
        s.glide = 0.12; s.vibrato = 0.012; s.lfoRate = 5.6; s.lfoFade = 0.5; s.lfoShape = sine
        s.volume = 0.6
        return s
    }
    static var bellBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = arc; s.waveB = tri; s.octaveA = 1; s.octaveB = 2; s.tuneB = 0; s.ring = 0.3; s.levelB = 0.35
        s.cutoff = 7000; s.resonance = 0.1; s.envAmount = 0.2; s.keyTrack = 0.6
        s.amp = Env(0.001, 2.5, 0.0, 2.0); s.mod = Env(0.001, 1.2, 0.0, 1.0); s.ampHold = 30
        s.volume = 0.6
        return s
    }
    static var chordBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = saw; s.waveB = saw; s.tuneB = 7; s.levelB = 0.65
        s.cutoff = 2200; s.resonance = 0.2; s.envAmount = 0.4; s.keyTrack = 0.4
        s.amp = Env(0.005, 0.7, 0.5, 0.4); s.mod = Env(0.003, 0.4, 0.2, 0.3)
        s.volume = 0.62
        return s
    }
    static var funkBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = square; s.octaveA = -1; s.octaveB = -1; s.levelB = 0.35; s.tuneB = 0.06
        s.cutoff = 500; s.resonance = 0.55; s.envAmount = 0.6; s.keyTrack = 0.3
        s.amp = Env(0.002, 0.3, 0.7, 0.1); s.mod = Env(0.002, 0.16, 0.05, 0.1)
        s.glide = 0.03
        s.volume = 0.76
        return s
    }

    // MARK: ANALOG bank

    private static func analogBank() -> [(String, [MS26FactorySound])] {
        [("BASS", analogBass() + analogBass2()), ("LEADS", analogLeads() + analogLeads2()),
         ("PLUCKS", analogPlucks() + analogPlucks2()), ("KEYS", analogKeys() + analogKeys2()),
         ("PADS", analogPads() + analogPads2()), ("BRASS", analogBrass() + analogBrass2()),
         ("MOTION", analogMotion() + analogMotion2()), ("DRONES", analogDrones() + analogDrones2()),
         ("PERC", analogPerc() + analogPerc2()), ("FX", analogFX() + analogFX2())]
    }

    private static func analogBass() -> [MS26FactorySound] {
        let b = bassBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Copper Sub", .filterSweep, depth: 0.6) {
            $0.waveA = tri; $0.waveB = saw; $0.octaveB = -2; $0.levelB = 0.35
            $0.cutoff = 380; $0.resonance = 0.1; $0.drive = 0.15
        })
        list.append(make(b, "Valve Bass", .velocityBite, depth: 1.0) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.12; $0.cutoff = 700; $0.resonance = 0.35; $0.drive = 0.55
        })
        list.append(make(b, "Iron Floor", .crossMod, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.3; $0.octaveA = -2; $0.waveB = square
            $0.cutoff = 520; $0.mod = Env(0.002, 0.6, 0.15, 0.2)
        })
        list.append(make(b, "Pulse Weight", .pwmChorus, depth: 1.0) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = -0.1; $0.pwmA = 0.45; $0.pwmB = 0.3
            $0.lfoRate = 0.7; $0.cutoff = 900
        })
        list.append(make(b, "Dark Current", .keyBright, depth: 0.8) {
            $0.waveA = arc; $0.waveB = tri; $0.octaveB = -2; $0.cutoff = 260; $0.resonance = 0.5; $0.keyTrack = 0.6
        })
        list.append(make(b, "Resonant Low", .filterSweep, depth: 1.3) {
            $0.waveA = saw; $0.levelB = 0; $0.cutoff = 300; $0.resonance = 0.78
            $0.mod = Env(0.001, 0.22, 0.0, 0.12)
        })
        list.append(make(b, "Tube Pressure", .noiseDrive, depth: 0.9) {
            $0.waveA = edge; $0.waveB = square; $0.octaveB = -2; $0.drive = 0.8; $0.cutoff = 1200; $0.resonance = 0.15
        })
        list.append(make(b, "Brown Wire", .resonanceDance, depth: 0.7) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = 0; $0.levelB = 0.2; $0.tuneB = 7
            $0.cutoff = 640; $0.lfoRate = 1.2
        })
        list.append(make(b, "Deep Relay", .aftertouchSwell, depth: 0.9) {
            $0.waveA = tri; $0.octaveA = -2; $0.waveB = tri; $0.tuneB = 0.05; $0.glide = 0.08
            $0.cutoff = 2200; $0.amp = Env(0.01, 0.8, 1, 0.3)
        })
        list.append(make(b, "Heavy Coil", .filterFMGrowl, depth: 0.8) {
            $0.waveA = saw; $0.noise = 0.08; $0.ring = 0.25; $0.cutoff = 450; $0.resonance = 0.45; $0.drive = 0.4
        })
        return list
    }

    private static func analogLeads() -> [MS26FactorySound] {
        let b = leadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Hot Needle", .wheelMorph, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = 1; $0.levelB = 0.3
            $0.cutoff = 3800; $0.resonance = 0.45; $0.drive = 0.35; $0.glide = 0.04
        })
        list.append(make(b, "Brass Signal", .dualEnvelope, depth: 0.8) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.15; $0.cutoff = 1800; $0.envAmount = 0.55
            $0.amp = Env(0.04, 0.5, 0.85, 0.25)
        })
        list.append(make(b, "Voltage Lead", .velocityBite, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.25; $0.waveB = square; $0.tuneB = 12; $0.cutoff = 5000; $0.glide = 0
        })
        list.append(make(b, "Amber Line", .aftertouchSwell, depth: 1.0) {
            $0.waveA = tri; $0.waveB = saw; $0.tuneB = -5; $0.levelB = 0.35; $0.cutoff = 2600; $0.glide = 0.12
        })
        list.append(make(b, "Edge Runner", .noiseGrit, depth: 0.6) {
            $0.waveA = edge; $0.waveB = edge; $0.octaveB = 1; $0.tuneB = 0.2; $0.drive = 0.5; $0.cutoff = 7000
        })
        list.append(make(b, "Glass Wire", .fmBell, depth: 0.5) {
            $0.waveA = arc; $0.octaveA = 1; $0.waveB = tri; $0.tuneB = 7; $0.ring = 0.2
            $0.cutoff = 9000; $0.vibrato = 0.004
        })
        list.append(make(b, "Burning Rail", .filterFMGrowl, depth: 0.6) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 0.07; $0.drive = 0.9; $0.resonance = 0.6; $0.cutoff = 2400
        })
        list.append(make(b, "Arc Pointer", .stereoDrift, depth: 1.0) {
            $0.waveA = arc; $0.waveB = square; $0.octaveB = -1; $0.glide = 0.2; $0.cutoff = 3000
            $0.vibrato = 0.014; $0.lfoFade = 0.9
        })
        list.append(make(b, "Bright Current", .keyBright, depth: 1.1) {
            $0.waveA = square; $0.pwmA = 0.4; $0.pwmSourceA = 2; $0.waveB = saw; $0.octaveB = 1
            $0.cutoff = 6500; $0.keyTrack = 0.5
        })
        list.append(make(b, "Mono Torch", .envelopeRhythm, depth: 0.8) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = -12; $0.cutoff = 1500; $0.resonance = 0.55
            $0.lfoRate = 6; $0.lfoShape = squareLFO; $0.vibrato = 0
        })
        return list
    }

    private static func analogPlucks() -> [MS26FactorySound] {
        let b = pluckBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Short Circuit", .envelopePitchZap, depth: 0.3) {
            $0.waveA = square; $0.pwA = 0.2; $0.levelB = 0; $0.cutoff = 600; $0.resonance = 0.55
            $0.mod = Env(0.001, 0.12, 0, 0.1)
        })
        list.append(make(b, "Copper Pluck", .filterSweep, depth: 1.0) {
            $0.waveA = saw; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 0.05
        })
        list.append(make(b, "Dry Contact", .noiseGrit, depth: 0.7) {
            $0.waveA = tri; $0.waveB = square; $0.octaveB = 1; $0.tuneB = 7; $0.cutoff = 2500
            $0.noise = 0.1; $0.mod = Env(0.001, 0.08, 0, 0.08)
        })
        list.append(make(b, "Spring Pin", .fmBell, depth: 0.8) {
            $0.waveA = arc; $0.octaveA = 1; $0.waveB = arc; $0.octaveB = 2; $0.ring = 0.4; $0.cutoff = 5000
            $0.amp = Env(0.001, 0.6, 0, 0.5)
        })
        list.append(make(b, "Tiny Relay", .keyBright, depth: 1.0) {
            $0.waveA = square; $0.octaveA = 1; $0.pwA = 0.1; $0.levelB = 0; $0.cutoff = 4000
            $0.highpass = 400; $0.amp = Env(0.001, 0.12, 0, 0.1)
        })
        list.append(make(b, "Hard Tap", .velocityBite, depth: 1.2) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.3; $0.drive = 0.6; $0.cutoff = 1100; $0.resonance = 0.3
        })
        list.append(make(b, "Muted Wire", .dualEnvelope, depth: 0.6) {
            $0.waveA = tri; $0.octaveA = -1; $0.waveB = square; $0.octaveB = -1; $0.levelB = 0.3
            $0.cutoff = 500; $0.resonance = 0.1; $0.amp = Env(0.001, 0.5, 0, 0.3)
        })
        list.append(make(b, "Pulse Pick", .pwmChorus, depth: 0.8) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.1; $0.pwmA = 0.3; $0.pwmSourceA = 2
            $0.pwmB = 0.3; $0.cutoff = 1800; $0.lfoRate = 2.5
        })
        list.append(make(b, "Knock Point", .crossMod, depth: 0.9) {
            $0.waveA = edge; $0.octaveA = -1; $0.waveB = square; $0.pitchEnv = 0.15; $0.cutoff = 1600
            $0.amp = Env(0.001, 0.2, 0, 0.15)
        })
        list.append(make(b, "Fast Valve", .resonanceDance, depth: 0.8) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 3; $0.cutoff = 1400; $0.resonance = 0.4; $0.lfoRate = 3
        })
        return list
    }

    private static func analogKeys() -> [MS26FactorySound] {
        let b = keysBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Dust Keys", .velocityBite, depth: 0.6) {
            $0.noise = 0.04; $0.cutoff = 2600
        })
        list.append(make(b, "Warm Contact", .aftertouchSwell, depth: 0.8) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = 0; $0.tuneB = 0.06; $0.cutoff = 1500
        })
        list.append(make(b, "Brown Ivory", .keyBright, depth: 0.9) {
            $0.waveA = arc; $0.waveB = arc; $0.cutoff = 3200
        })
        list.append(make(b, "Soft Relay", .stereoDrift, depth: 0.7) {
            $0.waveB = square; $0.octaveB = 0; $0.pwB = 0.3; $0.levelB = 0.25; $0.lfoRate = 0.8
        })
        list.append(make(b, "Vintage Glass", .fmBell, depth: 0.6) {
            $0.waveA = arc; $0.octaveA = 1; $0.octaveB = 2; $0.tuneB = 7; $0.ring = 0.15; $0.cutoff = 6000
        })
        list.append(make(b, "Round Key", .filterSweep, depth: 0.9) {
            $0.waveA = square; $0.waveB = square; $0.cutoff = 1200; $0.resonance = 0.25; $0.envAmount = 0.45
        })
        list.append(make(b, "Quiet Circuit", .wideUnison, depth: 1.0) {
            $0.levelB = 0; $0.highpass = 200; $0.cutoff = 1800
        })
        list.append(make(b, "Amber Keys", .dualEnvelope, depth: 0.8) {
            $0.waveA = saw; $0.waveB = saw; $0.octaveB = 0; $0.tuneB = 12; $0.cutoff = 2000; $0.drive = 0.25
        })
        list.append(make(b, "Mellow Plate", .wobble, depth: 0.3) {
            $0.octaveA = -1; $0.waveB = arc; $0.octaveB = 0; $0.levelB = 0.4; $0.cutoff = 900; $0.lfoRate = 0.8
        })
        list.append(make(b, "Old Current", .pwmChorus, depth: 0.7) {
            $0.waveA = edge; $0.waveB = square; $0.octaveB = 0; $0.tuneB = -0.08; $0.pwmB = 0.35
            $0.cutoff = 2300; $0.resonance = 0.35; $0.lfoRate = 1.5
        })
        return list
    }

    private static func analogPads() -> [MS26FactorySound] {
        let b = padBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Velvet Voltage", .wideUnison, depth: 1.2) {
            $0.cutoff = 1600
        })
        list.append(make(b, "Slow Arc", .stereoDrift, depth: 0.8) {
            $0.waveA = arc; $0.waveB = arc; $0.octaveB = 1; $0.tuneB = 7; $0.amp = Env(1.6, 2, 0.9, 3)
        })
        list.append(make(b, "Copper Cloud", .pwmChorus, depth: 1.0) {
            $0.waveA = square; $0.waveB = square; $0.pwmA = 0.5; $0.pwmB = 0.45; $0.lfoRate = 0.3
        })
        list.append(make(b, "Warm Machine", .filterSweep, depth: 0.8) {
            $0.waveB = tri; $0.octaveB = -1; $0.cutoff = 900; $0.resonance = 0.35; $0.mod = Env(2, 3, 0.4, 3)
        })
        list.append(make(b, "Night Panel", .resonanceDance, depth: 0.6) {
            $0.waveA = edge; $0.waveB = arc; $0.tuneB = 5; $0.lfoRate = 0.25
        })
        list.append(make(b, "Soft Current", .aftertouchSwell, depth: 0.8) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 4; $0.cutoff = 2400
        })
        list.append(make(b, "Faded Brass", .wheelMorph, depth: 0.8) {
            $0.tuneB = 0.2; $0.amp = Env(0.9, 1, 0.8, 2); $0.envAmount = 0.4
        })
        list.append(make(b, "Analog Air", .noiseGrit, depth: 0.4) {
            $0.waveA = tri; $0.levelB = 0; $0.noise = 0.35; $0.highpass = 600; $0.highpassRes = 0.5; $0.cutoff = 4000
        })
        list.append(make(b, "Low Horizon", .wobble, depth: 0.5) {
            $0.octaveA = -1; $0.waveB = square; $0.octaveB = -1; $0.tuneB = -12; $0.cutoff = 500; $0.lfoRate = 0.2
        })
        list.append(make(b, "Valve Bloom", .dualEnvelope, depth: 0.9) {
            $0.waveA = square; $0.pwA = 0.2; $0.tuneB = 7; $0.drive = 0.3
            $0.amp = Env(2.5, 2, 0.9, 3); $0.mod = Env(3, 2, 0.6, 3); $0.envAmount = 0.6
        })
        return list
    }

    private static func analogBrass() -> [MS26FactorySound] {
        let b = brassBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Horn Circuit", .filterSweep, depth: 0.9) {
            $0.mod = Env(0.08, 0.5, 0.4, 0.3)
        })
        list.append(make(b, "Copper Brass", .velocityBite, depth: 0.9) {
            $0.waveB = square; $0.pwB = 0.4; $0.cutoff = 1500
        })
        list.append(make(b, "Wide Valve", .stereoDrift, depth: 0.8) {
            $0.tuneB = -0.18; $0.cutoff = 1700
        })
        list.append(make(b, "Burnished Stack", .dualEnvelope, depth: 0.7) {
            $0.tuneB = 7; $0.cutoff = 1300
        })
        list.append(make(b, "Vintage Stab", .envelopePitchZap, depth: 0.1) {
            $0.waveA = square; $0.amp = Env(0.01, 0.35, 0.3, 0.2); $0.mod = Env(0.01, 0.25, 0.1, 0.2)
        })
        list.append(make(b, "Warm Section", .aftertouchSwell, depth: 0.9) {
            $0.octaveA = -1; $0.cutoff = 1400; $0.amp = Env(0.12, 0.8, 0.85, 0.4)
        })
        list.append(make(b, "Round Horn", .keyBright, depth: 0.8) {
            $0.waveA = arc; $0.cutoff = 1600; $0.resonance = 0.1
        })
        list.append(make(b, "Power Brass", .noiseDrive, depth: 0.8) {
            $0.waveB = square; $0.tuneB = 12; $0.drive = 0.5; $0.cutoff = 2000
        })
        list.append(make(b, "Dark Brass", .resonanceDance, depth: 0.6) {
            $0.octaveA = -1; $0.octaveB = -1; $0.cutoff = 700; $0.resonance = 0.4; $0.lfoRate = 2
        })
        list.append(make(b, "Tube Ensemble", .wideUnison, depth: 1.3) {
            $0.waveA = edge; $0.tuneB = 0.25; $0.amp = Env(0.2, 1, 0.85, 0.8)
        })
        return list
    }

    private static func analogMotion() -> [MS26FactorySound] {
        let b = motionBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Clock Drift", .envelopeRhythm, depth: 1.0) {
            $0.lfoRate = 6; $0.lfoShape = squareLFO; $0.waveB = square; $0.tuneB = 7
        })
        list.append(make(b, "Relay Motion", .randomSampleHold, depth: 1.0) {
            $0.lfoRate = 8; $0.waveA = square; $0.levelB = 0.2; $0.resonance = 0.6
        })
        list.append(make(b, "Pulse Engine", .sequencerFilter, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.3; $0.octaveA = -1
            $0.sequence = pattern(124, base: 36, pitch: [0, 0, 12, 0, 7, 0, 10, 12, 0, 3, 0, 7],
                                  filter: [0.2, -0.3, 0.6, -0.2, 0.4, -0.5, 0.3, 0.8, -0.1, 0.2, -0.4, 0.5],
                                  motion: Array(repeating: 0, count: 12), gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Rotor Line", .wobble, depth: 0.9) {
            $0.lfoRate = 3; $0.lfoShape = sine; $0.waveA = edge; $0.resonance = 0.55
        })
        list.append(make(b, "Slow Sequence", .sequencerFilter, depth: 1.0) {
            $0.waveA = tri; $0.waveB = saw; $0.tuneB = 12; $0.amp = Env(0.01, 0.6, 0.5, 0.5)
            $0.sequence = pattern(88, base: 48, pitch: [0, 3, 7, 10, 12, 10, 7, 3, 0, -2, 0, 5],
                                  filter: [-0.5, -0.3, 0, 0.3, 0.6, 0.3, 0, -0.3, -0.5, -0.6, -0.5, 0],
                                  motion: [0, 0.2, 0.4, 0.2, 0, -0.2, -0.4, -0.2, 0, 0.2, 0.4, 0.2], gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Voltage Walk", .randomSampleHold, depth: 0.6) {
            $0.lfoRate = 2; $0.waveA = arc; $0.waveB = tri; $0.tuneB = 5; $0.resonance = 0.35
        })
        list.append(make(b, "Mechanical Tide", .wobble, depth: 1.2) {
            $0.lfoRate = 0.5; $0.lfoShape = sawLFO; $0.waveB = saw; $0.tuneB = -0.15; $0.amp = Env(0.3, 1, 0.9, 1.2)
        })
        list.append(make(b, "Modular Step", .crossMod, depth: 0.8) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 7
            $0.sequence = pattern(128, base: 41, pitch: [0, 12, 0, 7, 0, 12, 5, 0, 0, 12, 3, 10],
                                  filter: [0.5, 0, -0.5, 0.2, 0.6, 0, -0.3, 0.4, 0.5, 0, -0.5, 0.8],
                                  motion: [0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, -0.5],
                                  gates: "xx.xx.x.xx.x")
        })
        list.append(make(b, "Current Loop", .envelopeRhythm, depth: 0.7) {
            $0.lfoRate = 4; $0.lfoShape = triangle; $0.waveA = tri; $0.waveB = square; $0.octaveB = 1; $0.resonance = 0.6
        })
        list.append(make(b, "Circuit Runner", .stereoDrift, depth: 1.0) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 12; $0.lfoRate = 1.5
            $0.sequence = pattern(140, base: 45, pitch: [0, 0, 0, 12, 0, 0, 10, 0, 7, 0, 5, 3],
                                  filter: [0.8, -0.4, 0.2, 0.6, -0.6, 0.1, 0.5, -0.3, 0.4, -0.2, 0.3, 0],
                                  motion: [0, 0.3, 0, -0.3, 0, 0.3, 0, -0.3, 0, 0.3, 0, -0.3], gates: "x.xxx.xxx.xx")
        })
        return list
    }

    private static func analogDrones() -> [MS26FactorySound] {
        let b = droneBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Iron Drone", .wobble, depth: 0.5) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.05; $0.cutoff = 600; $0.lfoRate = 0.15
        })
        list.append(make(b, "Deep Machine", .crossMod, depth: 0.7) {
            $0.waveA = square; $0.octaveA = -2; $0.ring = 0.3
        })
        list.append(make(b, "Black Current", .noiseGrit, depth: 0.9) {
            $0.waveA = arc; $0.noise = 0.3; $0.cutoff = 1100
        })
        list.append(make(b, "Long Coil", .stereoDrift, depth: 0.6) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveB = -2; $0.tuneB = 7; $0.cutoff = 1400
        })
        list.append(make(b, "Factory Air", .resonanceDance, depth: 0.5) {
            $0.levelA = 0.2; $0.levelB = 0; $0.noise = 0.5; $0.highpass = 300; $0.resonance = 0.7; $0.cutoff = 2000
        })
        list.append(make(b, "Static Chamber", .randomSampleHold, depth: 0.5) {
            $0.waveA = edge; $0.waveB = arc; $0.tuneB = 5; $0.lfoRate = 0.6
        })
        list.append(make(b, "Heavy Voltage", .filterFMGrowl, depth: 0.5) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = -12; $0.drive = 0.7
        })
        list.append(make(b, "Dark Relay", .keyBright, depth: 0.7) {
            $0.waveA = arc; $0.octaveA = -2; $0.waveB = square; $0.pwB = 0.2; $0.cutoff = 500
        })
        list.append(make(b, "Rust Horizon", .pwmChorus, depth: 1.2) {
            $0.waveA = square; $0.waveB = square; $0.pwmA = 0.6; $0.pwmB = 0.5; $0.lfoRate = 0.1
        })
        list.append(make(b, "Endless Valve", .wideUnison, depth: 1.5) {
            $0.waveA = saw; $0.waveB = tri; $0.octaveB = 0; $0.tuneB = 4; $0.cutoff = 1600
        })
        return list
    }

    private static func analogPerc() -> [MS26FactorySound] {
        let b = percBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Circuit Kick", .envelopePitchZap, depth: 0.6) {
            $0.waveA = tri; $0.octaveA = -2; $0.pitchEnv = 0.45; $0.cutoff = 400; $0.amp = Env(0.001, 0.25, 0, 0.15)
        })
        list.append(make(b, "Metal Tick", .fmBell, depth: 1.2) {
            $0.waveA = square; $0.octaveA = 2; $0.waveB = square; $0.octaveB = 2; $0.levelB = 0.5; $0.tuneB = 5
            $0.ring = 0.8; $0.highpass = 3000; $0.amp = Env(0.001, 0.05, 0, 0.05)
        })
        list.append(make(b, "Noise Snap", .noiseDrive, depth: 1.0) {
            $0.levelA = 0; $0.noise = 0.9; $0.highpass = 1200; $0.cutoff = 6000; $0.amp = Env(0.001, 0.12, 0, 0.1)
        })
        list.append(make(b, "Relay Hit", .velocityBite, depth: 1.0) {
            $0.waveA = saw; $0.levelB = 0.4; $0.waveB = square; $0.tuneB = 7
        })
        list.append(make(b, "Voltage Tom", .envelopePitchZap, depth: 0.3) {
            $0.waveA = tri; $0.octaveA = -1; $0.pitchEnv = 0.25; $0.amp = Env(0.001, 0.4, 0, 0.3)
        })
        list.append(make(b, "Dry Click", .keyBright, depth: 1.0) {
            $0.waveA = square; $0.octaveA = 2; $0.pwA = 0.05; $0.amp = Env(0.001, 0.02, 0, 0.02); $0.cutoff = 8000
        })
        list.append(make(b, "Wire Drum", .crossMod, depth: 0.9) {
            $0.waveA = tri; $0.octaveA = -1; $0.noise = 0.4; $0.levelB = 0.3; $0.amp = Env(0.001, 0.3, 0, 0.2)
        })
        list.append(make(b, "Pulse Knock", .resonanceDance, depth: 0.8) {
            $0.waveA = square; $0.octaveA = -1; $0.resonance = 0.7; $0.cutoff = 300
        })
        list.append(make(b, "Copper Hat", .randomSampleHold, depth: 0.6) {
            $0.levelA = 0; $0.noise = 0.8; $0.highpass = 6000; $0.highpassRes = 0.3; $0.cutoff = 12000
            $0.amp = Env(0.001, 0.07, 0, 0.06); $0.lfoRate = 9
        })
        list.append(make(b, "Analog Perc", .dualEnvelope, depth: 0.9) {
            $0.waveA = arc; $0.pitchEnv = 0.2; $0.amp = Env(0.001, 0.35, 0, 0.25)
        })
        return list
    }

    private static func analogFX() -> [MS26FactorySound] {
        let b = fxBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Broken Relay", .randomSampleHold, depth: 1.2) {
            $0.ring = 0.9; $0.waveB = square; $0.tuneB = 6; $0.lfoRate = 14
        })
        list.append(make(b, "Radio Arc", .wobble, depth: 1.0) {
            $0.waveA = arc; $0.noise = 0.3; $0.resonance = 0.9; $0.lfoRate = 9
        })
        list.append(make(b, "Voltage Dust", .noiseGrit, depth: 1.5) {
            $0.noise = 0.6; $0.waveA = edge; $0.levelB = 0
        })
        list.append(make(b, "Wire Rain", .envelopeRhythm, depth: 1.0) {
            $0.waveA = square; $0.octaveA = 2; $0.pwA = 0.1; $0.lfoRate = 11; $0.mod = Env(0.001, 0.05, 0, 0.05)
        })
        list.append(make(b, "Circuit Wind", .wheelMorph, depth: 1.0) {
            $0.levelA = 0; $0.levelB = 0; $0.noise = 0.8; $0.resonance = 0.85; $0.cutoff = 1200
        })
        list.append(make(b, "Static Door", .crossMod, depth: 1.4) {
            $0.waveA = edge; $0.waveB = square; $0.tuneB = -11; $0.amp = Env(0.3, 2, 0.6, 2)
        })
        list.append(make(b, "Machine Sweep", .filterSweep, depth: 1.5) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.3; $0.cutoff = 200; $0.mod = Env(3, 4, 0.2, 3)
        })
        list.append(make(b, "Coil Burst", .fmBell, depth: 2.0) {
            $0.waveA = tri; $0.octaveA = 1; $0.waveB = square; $0.octaveB = 2; $0.tuneB = 3; $0.ring = 0.6
        })
        list.append(make(b, "Feedback Hall", .resonanceDance, depth: 1.2) {
            $0.waveA = edge; $0.resonance = 0.95; $0.lfoRate = 0.3; $0.amp = Env(0.5, 3, 0.8, 4)
        })
        list.append(make(b, "Power Drop", .envelopePitchZap, depth: 1.0) {
            $0.waveA = tri; $0.pitchEnv = 0.8; $0.mod = Env(0.001, 1.5, 0, 1); $0.amp = Env(0.001, 1.6, 0, 1)
        })
        return list
    }

    // MARK: WEST COAST bank

    private static func westCoastBank() -> [(String, [MS26FactorySound])] {
        [("SUBS", westSubs() + westSubs2()), ("GLIDE LEADS", westGlideLeads() + westGlideLeads2()),
         ("WHISTLES", westWhistles() + westWhistles2()), ("KEYS", westKeys() + westKeys2()),
         ("BELLS", westBells() + westBells2()), ("PLUCKS", westPlucks() + westPlucks2()),
         ("PADS", westPads() + westPads2()), ("CHORDS", westChords() + westChords2()),
         ("FUNK BASS", westFunkBass() + westFunkBass2()), ("FX", westFX() + westFX2())]
    }

    private static func westSubs() -> [MS26FactorySound] {
        let b = subBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Boulevard Sub", .filterSweep, depth: 0.4) {
            $0.levelB = 0; $0.cutoff = 300
        })
        list.append(make(b, "Palm Low", .keyBright, depth: 0.6) {
            $0.octaveA = -1; $0.waveB = tri; $0.octaveB = -2; $0.levelB = 0.5
        })
        list.append(make(b, "Sunset Weight", .velocityBite, depth: 0.7) {
            $0.waveA = square; $0.cutoff = 250; $0.resonance = 0.2
        })
        list.append(make(b, "Coast Pressure", .noiseDrive, depth: 0.5) {
            $0.waveA = arc; $0.drive = 0.4; $0.cutoff = 450
        })
        list.append(make(b, "Crenshaw Low", .aftertouchSwell, depth: 0.7) {
            $0.waveA = saw; $0.cutoff = 180; $0.resonance = 0.3; $0.glide = 0.06
        })
        list.append(make(b, "Pacific Sub", .pwmChorus, depth: 0.6) {
            $0.waveB = square; $0.pwB = 0.15; $0.levelB = 0.2; $0.pwmB = 0.3; $0.lfoRate = 0.5
        })
        list.append(make(b, "Night Cruise", .wheelMorph, depth: 0.8) {
            $0.octaveA = -1; $0.glide = 0.15; $0.cutoff = 600
        })
        list.append(make(b, "West Low", .dualEnvelope, depth: 0.6) {
            $0.waveA = arc; $0.octaveA = -1; $0.waveB = square; $0.octaveB = -2; $0.levelB = 0.3
        })
        list.append(make(b, "Chrome Trunk", .envelopePitchZap, depth: 0.08) {
            $0.waveA = square; $0.waveB = saw; $0.cutoff = 400; $0.envAmount = 0.4
            $0.amp = Env(0.001, 0.5, 0.7, 0.15)
        })
        list.append(make(b, "Curb Rumble", .crossMod, depth: 0.4) {
            $0.noise = 0.05; $0.cutoff = 260
        })
        return list
    }

    private static func westGlideLeads() -> [MS26FactorySound] {
        let b = glideBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Sunset Glide", .wheelMorph, depth: 0.8) {
            $0.levelB = 0; $0.glide = 0.18; $0.cutoff = 3000
        })
        list.append(make(b, "Palm Glide", .aftertouchSwell, depth: 1.0) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = 1; $0.glide = 0.25
        })
        list.append(make(b, "Chrome Slide", .filterFMGrowl, depth: 0.3) {
            $0.waveA = edge; $0.glide = 0.3; $0.drive = 0.4
        })
        list.append(make(b, "Coastline Lead", .keyBright, depth: 1.0) {
            $0.waveA = tri; $0.waveB = square; $0.tuneB = 12; $0.glide = 0.12
        })
        list.append(make(b, "Boulevard Bend", .dualEnvelope, depth: 0.8) {
            $0.pwA = 0.3; $0.pwmA = 0.35; $0.pwmSourceA = 2; $0.glide = 0.2
        })
        list.append(make(b, "Night Rider", .stereoDrift, depth: 1.0) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = -12; $0.glide = 0.35; $0.cutoff = 2000
        })
        list.append(make(b, "Pacific Glide", .fmBell, depth: 0.3) {
            $0.waveA = arc; $0.octaveA = 1; $0.glide = 0.22; $0.cutoff = 6000
        })
        list.append(make(b, "Street Light Lead", .velocityBite, depth: 0.9) {
            $0.waveB = saw; $0.tuneB = 7; $0.glide = 0.1
        })
        list.append(make(b, "Candy Slide", .pwmChorus, depth: 0.9) {
            $0.waveA = tri; $0.octaveA = 1; $0.waveB = square; $0.octaveB = 1; $0.tuneB = 0.1; $0.pwmB = 0.4; $0.glide = 0.4
        })
        list.append(make(b, "Lowrider Lead", .resonanceDance, depth: 0.7) {
            $0.waveA = saw; $0.octaveA = -1; $0.glide = 0.3; $0.drive = 0.5; $0.resonance = 0.5
        })
        return list
    }

    private static func westWhistles() -> [MS26FactorySound] {
        let b = whistleBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Coast Whistle", .wheelMorph, depth: 0.4) { _ in })
        list.append(make(b, "Palm Whistle", .aftertouchSwell, depth: 0.6) {
            $0.octaveA = 2; $0.vibrato = 0.008; $0.lfoRate = 6.2
        })
        list.append(make(b, "Highway Whistle", .stereoDrift, depth: 0.7) {
            $0.glide = 0.25; $0.vibrato = 0.016; $0.lfoRate = 4.8
        })
        list.append(make(b, "Sunset Tone", .keyBright, depth: 0.6) {
            $0.waveA = arc; $0.cutoff = 5000; $0.amp = Env(0.08, 0.5, 1, 0.5)
        })
        list.append(make(b, "Airline Lead", .noiseGrit, depth: 0.3) {
            $0.noise = 0.06; $0.glide = 0.08
        })
        list.append(make(b, "Pacific Air", .wideUnison, depth: 1.0) {
            $0.levelB = 0.3; $0.waveB = tri; $0.tuneB = 0.06; $0.octaveB = 1
        })
        list.append(make(b, "Bright Coast", .velocityBite, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.5; $0.cutoff = 3500; $0.glide = 0.06
        })
        list.append(make(b, "Skyline Whistle", .dualEnvelope, depth: 0.5) {
            $0.octaveA = 2; $0.glide = 0.18; $0.amp = Env(0.15, 0.5, 1, 0.6)
        })
        list.append(make(b, "Chrome Air", .randomSampleHold, depth: 0.2) {
            $0.waveA = arc; $0.vibrato = 0.02; $0.lfoRate = 7
        })
        list.append(make(b, "West Breeze", .wobble, depth: 0.2) {
            $0.octaveA = 1; $0.glide = 0.3; $0.amp = Env(0.3, 0.5, 1, 1)
        })
        return list
    }

    private static func westKeys() -> [MS26FactorySound] {
        let b = keysBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Coast Keys", .velocityBite, depth: 0.7) {
            $0.waveA = arc; $0.waveB = tri
        })
        list.append(make(b, "Sunset EP", .fmBell, depth: 0.25) {
            $0.waveA = tri; $0.waveB = arc; $0.octaveB = 2; $0.amp = Env(0.002, 1.5, 0.3, 0.8)
        })
        list.append(make(b, "Palm Keys", .stereoDrift, depth: 0.9) {
            $0.waveB = square; $0.octaveB = 0; $0.pwB = 0.25; $0.lfoRate = 4.5
        })
        list.append(make(b, "Boulevard Chime", .keyBright, depth: 0.8) {
            $0.waveA = arc; $0.octaveA = 1; $0.ring = 0.1; $0.amp = Env(0.001, 1.8, 0.2, 1)
        })
        list.append(make(b, "Pacific Keys", .wideUnison, depth: 1.0) {
            $0.waveA = saw; $0.waveB = saw; $0.octaveB = 0; $0.tuneB = 0.1; $0.cutoff = 1600
        })
        list.append(make(b, "Warm Cruise", .aftertouchSwell, depth: 0.7) {
            $0.waveA = tri; $0.octaveA = -1; $0.cutoff = 1200
        })
        list.append(make(b, "Night Keys", .filterSweep, depth: 0.6) {
            $0.waveA = square; $0.waveB = tri; $0.cutoff = 900; $0.resonance = 0.3
        })
        list.append(make(b, "Chrome EP", .crossMod, depth: 0.5) {
            $0.waveA = arc; $0.waveB = square; $0.octaveB = 1; $0.levelB = 0.2
        })
        list.append(make(b, "Golden Keys", .pwmChorus, depth: 0.8) {
            $0.waveA = square; $0.waveB = square; $0.octaveB = 0; $0.pwmA = 0.3; $0.pwmB = 0.3; $0.lfoRate = 2
        })
        list.append(make(b, "Street Ivory", .dualEnvelope, depth: 0.6) {
            $0.waveA = saw; $0.waveB = tri; $0.octaveB = 1; $0.cutoff = 2000
        })
        return list
    }

    private static func westBells() -> [MS26FactorySound] {
        let b = bellBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Palm Bell", .fmBell, depth: 0.8) { _ in })
        list.append(make(b, "Sunset Bell", .keyBright, depth: 0.8) {
            $0.waveA = tri; $0.tuneB = 7; $0.ring = 0.45
        })
        list.append(make(b, "Chrome Bell", .crossMod, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.2; $0.ring = 0.6; $0.cutoff = 9000
        })
        list.append(make(b, "Coast Chime", .stereoDrift, depth: 0.8) {
            $0.octaveA = 2; $0.amp = Env(0.001, 1.6, 0, 1.6)
        })
        list.append(make(b, "Boulevard Bell", .velocityBite, depth: 0.6) {
            $0.waveA = arc; $0.waveB = arc; $0.tuneB = 5; $0.ring = 0.2
        })
        list.append(make(b, "Pacific Bell", .wideUnison, depth: 1.2) {
            $0.waveB = tri; $0.tuneB = 0.15; $0.ring = 0.1; $0.amp = Env(0.001, 4, 0, 3)
        })
        list.append(make(b, "Night Chime", .resonanceDance, depth: 0.4) {
            $0.waveA = tri; $0.resonance = 0.5; $0.cutoff = 4000
        })
        list.append(make(b, "Golden Bell", .fmBell, depth: 1.6) {
            $0.waveA = tri; $0.waveB = square; $0.tuneB = 3; $0.ring = 0.35
        })
        list.append(make(b, "Street Bell", .dualEnvelope, depth: 0.6) {
            $0.waveA = square; $0.octaveA = 1; $0.waveB = square; $0.pwmA = 0.3; $0.ring = 0.5
        })
        list.append(make(b, "West Glass", .noiseGrit, depth: 0.2) {
            $0.waveA = arc; $0.octaveA = 2; $0.ring = 0.7; $0.amp = Env(0.001, 0.8, 0, 0.8)
        })
        return list
    }

    private static func westPlucks() -> [MS26FactorySound] {
        let b = pluckBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Palm Pluck", .keyBright, depth: 0.9) {
            $0.waveA = tri; $0.waveB = square; $0.octaveB = 1; $0.levelB = 0.3
        })
        list.append(make(b, "Sunset Pluck", .filterSweep, depth: 1.1) {
            $0.waveA = square; $0.waveB = saw; $0.tuneB = 7; $0.resonance = 0.45
        })
        list.append(make(b, "Coast Pick", .velocityBite, depth: 1.0) {
            $0.waveA = arc; $0.levelB = 0; $0.cutoff = 2000
        })
        list.append(make(b, "Chrome Pluck", .fmBell, depth: 0.5) {
            $0.waveA = tri; $0.octaveA = 1; $0.waveB = square; $0.octaveB = 1; $0.tuneB = 7
        })
        list.append(make(b, "Boulevard Pick", .pwmChorus, depth: 0.7) {
            $0.waveA = square; $0.pwmA = 0.3; $0.waveB = square; $0.pwmB = 0.3; $0.lfoRate = 3
        })
        list.append(make(b, "Pacific Pluck", .stereoDrift, depth: 0.8) {
            $0.waveA = arc; $0.waveB = arc; $0.octaveB = 1; $0.amp = Env(0.001, 0.6, 0, 0.6)
        })
        list.append(make(b, "Night Pluck", .dualEnvelope, depth: 0.7) {
            $0.waveA = saw; $0.octaveA = -1; $0.cutoff = 600; $0.resonance = 0.5
        })
        list.append(make(b, "Candy Pick", .envelopePitchZap, depth: 0.15) {
            $0.waveA = tri; $0.octaveA = 1; $0.levelB = 0; $0.amp = Env(0.001, 0.2, 0, 0.2)
        })
        list.append(make(b, "Street Pluck", .noiseGrit, depth: 0.5) {
            $0.waveA = edge; $0.waveB = tri; $0.noise = 0.06
        })
        list.append(make(b, "West Snap", .noiseDrive, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.15; $0.amp = Env(0.001, 0.1, 0, 0.08); $0.cutoff = 2400
        })
        return list
    }

    private static func westPads() -> [MS26FactorySound] {
        let b = padBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Pacific Pad", .wideUnison, depth: 1.0) {
            $0.waveA = arc; $0.waveB = saw; $0.tuneB = 0.1
        })
        list.append(make(b, "Sunset Haze", .wobble, depth: 0.3) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 7; $0.lfoRate = 0.3
        })
        list.append(make(b, "Palm Air", .noiseGrit, depth: 0.3) {
            $0.waveA = tri; $0.noise = 0.2; $0.levelB = 0; $0.highpass = 250
        })
        list.append(make(b, "Boulevard Pad", .pwmChorus, depth: 0.8) {
            $0.waveA = square; $0.waveB = square; $0.pwmA = 0.4; $0.pwmB = 0.35; $0.lfoRate = 0.5
        })
        list.append(make(b, "Golden Coast", .aftertouchSwell, depth: 0.7) {
            $0.tuneB = 4; $0.cutoff = 2200
        })
        list.append(make(b, "Night Drive Pad", .filterSweep, depth: 0.7) {
            $0.octaveA = -1; $0.tuneB = 12; $0.cutoff = 800; $0.mod = Env(2.5, 3, 0.5, 3)
        })
        list.append(make(b, "Chrome Cloud", .stereoDrift, depth: 1.0) {
            $0.waveA = edge; $0.waveB = arc; $0.tuneB = 5
        })
        list.append(make(b, "Warm Pacific", .dualEnvelope, depth: 0.5) {
            $0.waveA = tri; $0.waveB = saw; $0.tuneB = 3; $0.cutoff = 1500
        })
        list.append(make(b, "City Glow", .keyBright, depth: 0.8) {
            $0.waveA = arc; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 0.08; $0.amp = Env(0.5, 1, 0.9, 2)
        })
        list.append(make(b, "West Horizon", .resonanceDance, depth: 0.4) {
            $0.waveB = square; $0.tuneB = -5; $0.resonance = 0.4; $0.lfoRate = 0.15
        })
        return list
    }

    private static func westChords() -> [MS26FactorySound] {
        let b = chordBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Coast Chord", .filterSweep, depth: 0.8) { _ in })
        list.append(make(b, "Sunset Stab", .velocityBite, depth: 1.0) {
            $0.tuneB = 3; $0.amp = Env(0.002, 0.3, 0.2, 0.2)
        })
        list.append(make(b, "Palm Chord", .pwmChorus, depth: 0.8) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 4; $0.pwmA = 0.3; $0.pwmB = 0.3; $0.lfoRate = 1
        })
        list.append(make(b, "Boulevard Stack", .wideUnison, depth: 1.2) {
            $0.tuneB = 12; $0.amp = Env(0.01, 1, 0.7, 0.8)
        })
        list.append(make(b, "Pacific Stab", .envelopePitchZap, depth: 0.05) {
            $0.tuneB = 5; $0.amp = Env(0.001, 0.25, 0.1, 0.15)
        })
        list.append(make(b, "Night Chord", .aftertouchSwell, depth: 0.7) {
            $0.waveA = tri; $0.waveB = saw; $0.tuneB = 9; $0.cutoff = 1500
        })
        list.append(make(b, "Chrome Chord", .crossMod, depth: 0.6) {
            $0.waveA = edge; $0.waveB = square; $0.tuneB = 8
        })
        list.append(make(b, "Golden Stack", .dualEnvelope, depth: 0.7) {
            $0.waveA = arc; $0.tuneB = 7; $0.octaveB = 1
        })
        list.append(make(b, "Street Chord", .keyBright, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 10; $0.cutoff = 1800
        })
        list.append(make(b, "West Stab", .noiseDrive, depth: 0.7) {
            $0.tuneB = 3; $0.drive = 0.4; $0.amp = Env(0.001, 0.2, 0, 0.2)
        })
        return list
    }

    private static func westFunkBass() -> [MS26FactorySound] {
        let b = funkBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Palm Funk", .filterSweep, depth: 1.0) { _ in })
        list.append(make(b, "Coast Bounce", .velocityBite, depth: 1.0) {
            $0.waveA = saw; $0.resonance = 0.4
        })
        list.append(make(b, "Sunset Funk", .envelopeRhythm, depth: 0.8) {
            $0.lfoRate = 8; $0.lfoShape = squareLFO
        })
        list.append(make(b, "Chrome Bass", .filterFMGrowl, depth: 0.5) {
            $0.waveA = edge; $0.drive = 0.4
        })
        list.append(make(b, "Boulevard Funk", .dualEnvelope, depth: 0.8) {
            $0.pwA = 0.3; $0.waveB = saw; $0.octaveB = -2
        })
        list.append(make(b, "Pacific Bounce", .resonanceDance, depth: 0.6) {
            $0.waveA = tri; $0.resonance = 0.7; $0.lfoRate = 2
        })
        list.append(make(b, "Night Funk", .aftertouchSwell, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 12
        })
        list.append(make(b, "Candy Bass", .pwmChorus, depth: 0.7) {
            $0.pwmA = 0.4; $0.pwmB = 0.3; $0.lfoRate = 1.5
        })
        list.append(make(b, "Street Bounce", .keyBright, depth: 1.0) {
            $0.waveA = arc; $0.glide = 0.08
        })
        list.append(make(b, "West Funk", .wheelMorph, depth: 0.9) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.15; $0.drive = 0.3
        })
        return list
    }

    private static func westFX() -> [MS26FactorySound] {
        let b = fxBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Siren Coast", .wobble, depth: 0.4) {
            $0.waveA = tri; $0.vibrato = 0.3; $0.lfoRate = 0.8; $0.lfoShape = triangle
        })
        list.append(make(b, "Street Sweep", .filterSweep, depth: 1.3) {
            $0.noise = 0.4; $0.mod = Env(2, 3, 0, 2)
        })
        list.append(make(b, "Palm Noise", .randomSampleHold, depth: 0.8) {
            $0.levelA = 0; $0.levelB = 0; $0.noise = 0.7; $0.lfoRate = 12
        })
        list.append(make(b, "Boulevard FX", .envelopeRhythm, depth: 1.0) {
            $0.waveA = square; $0.octaveA = 1; $0.ring = 0.4; $0.lfoRate = 9
        })
        list.append(make(b, "Pacific Drop", .envelopePitchZap, depth: 1.5) {
            $0.waveA = tri; $0.mod = Env(0.001, 2.5, 0, 2)
        })
        list.append(make(b, "Night Siren", .stereoDrift, depth: 1.0) {
            $0.waveA = square; $0.vibrato = 0.4; $0.lfoRate = 1.2; $0.lfoShape = sine
        })
        list.append(make(b, "Chrome Sweep", .crossMod, depth: 1.5) {
            $0.waveA = edge; $0.waveB = saw; $0.tuneB = 0.5
        })
        list.append(make(b, "City Signal", .fmBell, depth: 1.8) {
            $0.waveA = square; $0.octaveA = 1; $0.waveB = square; $0.octaveB = 2; $0.ring = 0.5
        })
        list.append(make(b, "West Alarm", .resonanceDance, depth: 1.0) {
            $0.waveA = square; $0.octaveA = 1; $0.lfoRate = 6; $0.lfoShape = squareLFO; $0.vibrato = 0.2
        })
        list.append(make(b, "Sunset FX", .noiseGrit, depth: 2.0) {
            $0.waveA = arc; $0.noise = 0.2; $0.amp = Env(1, 2, 0.6, 3)
        })
        return list
    }

    // MARK: TRAP and R&B banks (0.8.2)
    //
    // Made for 0.8.2's PW, which shapes every wave: on a saw or wavetable it squeezes one half
    // of the cycle and stretches the other, so PW, PWM AMOUNT (from the LFO or ENV 2) and the
    // PWM A / PWM B cords move saws and wavetables as well as squares.

    static func modern(_ base: MS26FactorySound) -> MS26FactorySound {
        var s = base
        s.everyWavePW = true
        return s
    }

    static var trap808Base: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = tri; s.octaveA = -2; s.levelA = 0.95; s.levelB = 0; s.tuneB = 0
        s.cutoff = 260; s.resonance = 0.05; s.envAmount = 0.15; s.keyTrack = 0.15; s.drive = 0.3
        s.amp = Env(0.001, 1.8, 0.0, 0.35); s.mod = Env(0.001, 0.07, 0.0, 0.05)
        s.pitchEnv = 0.04; s.glide = 0.08
        s.volume = 0.86
        return modern(s)
    }
    static var trapLeadBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = saw; s.waveB = square; s.levelB = 0.35; s.tuneB = 0.06
        s.pwA = 0.32; s.pwmA = 0.35; s.pwmSourceA = 1; s.pwB = 0.4; s.pwmB = 0.3; s.pwmSourceB = 1
        s.cutoff = 2600; s.resonance = 0.22; s.envAmount = 0.3; s.keyTrack = 0.5
        s.amp = Env(0.004, 0.6, 0.85, 0.28); s.mod = Env(0.01, 0.5, 0.4, 0.3)
        s.lfoRate = 4.8; s.lfoShape = triangle; s.vibrato = 0.006; s.lfoFade = 0.4; s.glide = 0.06
        s.volume = 0.64
        return modern(s)
    }
    static var trapBellBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = arc; s.waveB = tri; s.octaveA = 1; s.octaveB = 2; s.levelB = 0.3; s.tuneB = 0
        s.pwA = 0.5; s.pwmA = 0.45; s.pwmSourceA = 2
        s.cutoff = 6500; s.resonance = 0.1; s.envAmount = 0.2; s.keyTrack = 0.6
        s.amp = Env(0.001, 2.2, 0.0, 1.8); s.mod = Env(0.001, 0.5, 0.0, 0.6)
        s.volume = 0.6
        return modern(s)
    }
    static var trapPadBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = saw; s.waveB = saw; s.levelB = 0.6; s.tuneB = 0.11
        s.pwA = 0.4; s.pwmA = 0.5; s.pwmSourceA = 1; s.pwB = 0.6; s.pwmB = 0.45; s.pwmSourceB = 1
        s.cutoff = 1100; s.resonance = 0.18; s.envAmount = 0.2; s.keyTrack = 0.3
        s.amp = Env(1.2, 1.5, 0.85, 2.8); s.mod = Env(1.5, 2.0, 0.5, 2.5)
        s.lfoRate = 0.25; s.lfoShape = sine
        s.volume = 0.58
        return modern(s)
    }
    static var trapPluckBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = saw; s.waveB = square; s.levelB = 0.3; s.tuneB = 12
        s.pwA = 0.25; s.pwmA = 0.5; s.pwmSourceA = 2
        s.cutoff = 900; s.resonance = 0.32; s.envAmount = 0.6; s.keyTrack = 0.5
        s.amp = Env(0.001, 0.4, 0.0, 0.3); s.mod = Env(0.001, 0.18, 0.0, 0.2)
        s.volume = 0.72
        return modern(s)
    }

    static var rnbKeysBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = tri; s.waveB = arc; s.octaveB = 1; s.levelB = 0.28; s.tuneB = 0.04
        s.pwA = 0.45; s.pwB = 0.5; s.pwmB = 0.3; s.pwmSourceB = 2
        s.cutoff = 2600; s.resonance = 0.1; s.envAmount = 0.3; s.keyTrack = 0.6
        s.amp = Env(0.003, 1.4, 0.4, 0.7); s.mod = Env(0.002, 0.7, 0.15, 0.5)
        s.lfoRate = 4.5; s.lfoShape = sine
        s.volume = 0.68
        return modern(s)
    }
    static var rnbPadBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = saw; s.waveB = tri; s.levelB = 0.5; s.tuneB = 0.09
        s.pwA = 0.42; s.pwmA = 0.4; s.pwmSourceA = 1
        s.cutoff = 1600; s.resonance = 0.12; s.envAmount = 0.25; s.keyTrack = 0.35
        s.amp = Env(0.7, 1.6, 0.8, 2.2); s.mod = Env(0.9, 1.8, 0.45, 2.0)
        s.lfoRate = 0.35; s.lfoShape = sine
        s.volume = 0.6
        return modern(s)
    }
    static var rnbBassBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = saw; s.waveB = tri; s.octaveA = -1; s.octaveB = -2; s.levelB = 0.55; s.tuneB = 0
        s.pwA = 0.35; s.pwmA = 0.25; s.pwmSourceA = 2
        s.cutoff = 520; s.resonance = 0.2; s.envAmount = 0.4; s.keyTrack = 0.2
        s.amp = Env(0.003, 0.5, 0.8, 0.14); s.mod = Env(0.002, 0.25, 0.1, 0.15)
        s.glide = 0.04
        s.volume = 0.8
        return modern(s)
    }
    static var rnbLeadBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = square; s.waveB = saw; s.levelB = 0.25; s.tuneB = 0.05
        s.pwA = 0.42; s.pwmA = 0.25; s.pwmSourceA = 1; s.pwB = 0.45; s.pwmB = 0.2; s.pwmSourceB = 1
        s.cutoff = 2200; s.resonance = 0.15; s.envAmount = 0.25; s.keyTrack = 0.5
        s.amp = Env(0.02, 0.6, 0.9, 0.35); s.mod = Env(0.03, 0.6, 0.5, 0.35)
        s.glide = 0.14; s.vibrato = 0.009; s.lfoRate = 5.2; s.lfoFade = 0.7; s.lfoShape = sine
        s.volume = 0.62
        return modern(s)
    }
    static var rnbPluckBase: MS26FactorySound {
        var s = MS26FactorySound()
        s.waveA = arc; s.waveB = square; s.levelB = 0.25; s.tuneB = 7
        s.pwA = 0.38; s.pwmA = 0.35; s.pwmSourceA = 2
        s.cutoff = 1500; s.resonance = 0.18; s.envAmount = 0.5; s.keyTrack = 0.55
        s.amp = Env(0.001, 0.7, 0.0, 0.45); s.mod = Env(0.001, 0.3, 0.0, 0.3)
        s.volume = 0.7
        return modern(s)
    }

    // MARK: TRAP bank

    private static func trapBank() -> [(String, [MS26FactorySound])] {
        [("808S", trap808s() + trap808s2()), ("LEADS", trapLeads() + trapLeads2()), ("BELLS", trapBells() + trapBells2()),
         ("PADS", trapPads() + trapPads2()), ("PLUCKS", trapPlucks() + trapPlucks2())]
    }

    private static func trap808s() -> [MS26FactorySound] {
        let b = trap808Base
        var list: [MS26FactorySound] = []
        list.append(make(b, "Long 808", .filterSweep, depth: 0.3) {
            $0.amp = Env(0.001, 3.0, 0.0, 0.6)
        })
        list.append(make(b, "Dirty 808", .velocityBite, depth: 0.8) {
            $0.waveA = saw; $0.pwA = 0.18; $0.cutoff = 300; $0.drive = 0.75; $0.resonance = 0.12
        })
        list.append(make(b, "Slide 808", .keyBright, depth: 0.4) {
            $0.glide = 0.22; $0.amp = Env(0.001, 2.6, 0.0, 0.5)
        })
        list.append(make(b, "Punch 808", .envelopePitchZap, depth: 0.25) {
            $0.amp = Env(0.001, 1.2, 0.0, 0.25); $0.drive = 0.45; $0.pitchEnv = 0.08
        })
        list.append(make(b, "Hollow 808", .filterSweep, depth: 0.4) {
            $0.pwA = 0.3; $0.pwmA = 0.35; $0.pwmSourceA = 2; $0.mod = Env(0.001, 0.4, 0.0, 0.2)
        })
        list.append(make(b, "Growl 808", .filterFMGrowl, depth: 0.5) {
            $0.levelB = 0.25; $0.waveB = saw; $0.octaveB = -1; $0.pwB = 0.25; $0.drive = 0.6; $0.cutoff = 340
        })
        list.append(make(b, "Round 808", .velocityBite, depth: 0.3) {
            $0.pwA = 0.55; $0.drive = 0.15; $0.amp = Env(0.001, 2.2, 0.0, 0.4)
        })
        list.append(make(b, "Knock 808", .noiseDrive, depth: 0.3) {
            $0.noise = 0.08; $0.amp = Env(0.001, 0.9, 0.0, 0.2); $0.drive = 0.5; $0.pitchEnv = 0.1
        })
        list.append(make(b, "Detroit 808", .keyBright, depth: 0.6) {
            $0.waveA = arc; $0.pwA = 0.36; $0.cutoff = 320; $0.drive = 0.55; $0.glide = 0.12
        })
        list.append(make(b, "Mud 808", .filterSweep, depth: 0.5) {
            $0.waveA = edge; $0.pwA = 0.6; $0.cutoff = 220; $0.drive = 0.35; $0.amp = Env(0.001, 2.8, 0.0, 0.5)
        })
        return list
    }

    private static func trapLeads() -> [MS26FactorySound] {
        let b = trapLeadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Ice Lead", .pwmChorus, depth: 0.8) {
            $0.cutoff = 3400; $0.resonance = 0.18
        })
        list.append(make(b, "Haunted Flute", .aftertouchSwell, depth: 0.6) {
            $0.waveA = tri; $0.waveB = saw; $0.levelB = 0.15; $0.pwA = 0.3; $0.pwmA = 0.3; $0.noise = 0.06
            $0.cutoff = 2400; $0.amp = Env(0.05, 0.6, 0.9, 0.4); $0.vibrato = 0.012
        })
        list.append(make(b, "Siren Saw", .wheelMorph, depth: 0.9) {
            $0.pwA = 0.2; $0.pwmA = 0.55; $0.glide = 0.18; $0.lfoRate = 3.2
        })
        list.append(make(b, "Dark Whistle", .stereoDrift, depth: 0.5) {
            $0.waveA = arc; $0.octaveA = 1; $0.levelB = 0; $0.pwA = 0.4; $0.pwmA = 0.25
            $0.cutoff = 5200; $0.glide = 0.12; $0.vibrato = 0.014
        })
        list.append(make(b, "Plugg Lead", .dualEnvelope, depth: 0.8) {
            $0.waveB = saw; $0.tuneB = 12; $0.pwA = 0.28; $0.pwmA = 0.2
            $0.mod = Env(0.005, 0.4, 0.3, 0.3)
        })
        list.append(make(b, "Rage Lead", .velocityBite, depth: 1.0) {
            $0.waveB = saw; $0.tuneB = 0.15; $0.levelB = 0.6; $0.pwA = 0.15; $0.pwmA = 0.45
            $0.drive = 0.55; $0.cutoff = 4200; $0.resonance = 0.25
        })
        list.append(make(b, "Glass Lead", .keyBright, depth: 0.7) {
            $0.waveA = edge; $0.waveB = square; $0.pwA = 0.35; $0.pwmA = 0.3; $0.pwB = 0.2
            $0.cutoff = 4800
        })
        list.append(make(b, "Pluto Lead", .wideUnison, depth: 1.0) {
            $0.waveB = saw; $0.tuneB = 0.18; $0.levelB = 0.55; $0.pwA = 0.38; $0.pwB = 0.62
            $0.pwmA = 0.4; $0.pwmB = 0.4; $0.lfoRate = 1.4
        })
        list.append(make(b, "Hypno Lead", .resonanceDance, depth: 0.6) {
            $0.waveA = square; $0.pwA = 0.3; $0.pwmA = 0.5; $0.lfoRate = 2.4; $0.resonance = 0.35
        })
        list.append(make(b, "Night Saw", .filterSweep, depth: 0.8) {
            $0.waveB = saw; $0.octaveB = -1; $0.pwA = 0.24; $0.pwmA = 0.3; $0.pwmSourceA = 2
            $0.cutoff = 1900; $0.envAmount = 0.45
        })
        return list
    }

    private static func trapBells() -> [MS26FactorySound] {
        let b = trapBellBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Dark Bell", .fmBell, depth: 0.6) {
            $0.cutoff = 3800
        })
        list.append(make(b, "Music Box", .keyBright, depth: 0.5) {
            $0.octaveA = 2; $0.pwA = 0.3; $0.amp = Env(0.001, 1.4, 0.0, 1.2)
        })
        list.append(make(b, "Horror Chime", .stereoDrift, depth: 0.7) {
            $0.ring = 0.45; $0.tuneB = 0.3; $0.pwmA = 0.6; $0.lfoRate = 0.8
        })
        list.append(make(b, "Glock Trap", .velocityBite, depth: 0.5) {
            $0.waveA = edge; $0.pwA = 0.4; $0.octaveA = 2; $0.amp = Env(0.001, 0.9, 0.0, 0.8)
        })
        list.append(make(b, "Crystal Pluck Bell", .fmBell, depth: 0.9) {
            $0.waveB = square; $0.pwB = 0.2; $0.ring = 0.2; $0.cutoff = 7500
        })
        list.append(make(b, "Lo-Fi Bell", .noiseGrit, depth: 0.6) {
            $0.cutoff = 2600; $0.noise = 0.05; $0.drive = 0.2; $0.pwA = 0.35
        })
        list.append(make(b, "Toy Bell", .keyBright, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.18; $0.pwmA = 0.3; $0.octaveA = 2; $0.amp = Env(0.001, 0.6, 0.0, 0.5)
        })
        list.append(make(b, "Ghost Bell", .wideUnison, depth: 0.9) {
            $0.amp = Env(0.002, 3.0, 0.0, 2.5); $0.pwmA = 0.5; $0.ring = 0.15; $0.cutoff = 4400
        })
        list.append(make(b, "Ice Bell", .dualEnvelope, depth: 0.6) {
            $0.waveA = saw; $0.pwA = 0.2; $0.octaveA = 1; $0.cutoff = 5200; $0.mod = Env(0.001, 0.3, 0.0, 0.3)
        })
        list.append(make(b, "Minor Bell", .fmBell, depth: 0.4) {
            $0.tuneB = 3; $0.levelB = 0.25; $0.pwmA = 0.3; $0.amp = Env(0.001, 2.6, 0.0, 2.0)
        })
        return list
    }

    private static func trapPads() -> [MS26FactorySound] {
        let b = trapPadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Cold Pad", .pwmChorus, depth: 0.7) {
            $0.cutoff = 1300
        })
        list.append(make(b, "Choir Dark", .wideUnison, depth: 1.0) {
            $0.waveB = arc; $0.pwB = 0.4; $0.cutoff = 1500; $0.noise = 0.04
        })
        list.append(make(b, "Haze Pad", .stereoDrift, depth: 0.6) {
            $0.pwA = 0.3; $0.pwmA = 0.6; $0.lfoRate = 0.15; $0.cutoff = 900
        })
        list.append(make(b, "Opium Pad", .resonanceDance, depth: 0.5) {
            $0.waveA = edge; $0.pwA = 0.36; $0.cutoff = 1200; $0.resonance = 0.28
        })
        list.append(make(b, "Fog Strings", .aftertouchSwell, depth: 0.6) {
            $0.tuneB = 0.16; $0.pwmA = 0.55; $0.pwmB = 0.5; $0.lfoRate = 0.5; $0.cutoff = 1700
        })
        list.append(make(b, "Minor Swell", .filterSweep, depth: 0.6) {
            $0.amp = Env(2.0, 2.0, 0.9, 3.0); $0.mod = Env(2.5, 2.0, 0.6, 3.0); $0.pwmSourceA = 2
        })
        list.append(make(b, "Space Trap", .wideUnison, depth: 1.2) {
            $0.waveB = saw; $0.octaveB = 1; $0.levelB = 0.35; $0.pwB = 0.3; $0.cutoff = 2100
        })
        list.append(make(b, "Velvet Dark", .pwmChorus, depth: 1.0) {
            $0.waveB = square; $0.pwB = 0.35; $0.cutoff = 850; $0.resonance = 0.1
        })
        list.append(make(b, "Abyss Pad", .noiseGrit, depth: 0.5) {
            $0.octaveA = -1; $0.octaveB = -1; $0.cutoff = 700; $0.noise = 0.06; $0.pwmA = 0.7
        })
        list.append(make(b, "Neon Rain", .randomSampleHold, depth: 0.4) {
            $0.waveA = arc; $0.pwA = 0.45; $0.lfoRate = 2.5; $0.cutoff = 1900; $0.resonance = 0.3
        })
        return list
    }

    private static func trapPlucks() -> [MS26FactorySound] {
        let b = trapPluckBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Trap Pluck", .filterSweep, depth: 0.7) {
            $0.cutoff = 1000
        })
        list.append(make(b, "Arp Zap", .envelopePitchZap, depth: 0.3) {
            $0.amp = Env(0.001, 0.25, 0.0, 0.2); $0.pwA = 0.15
        })
        list.append(make(b, "Harp Trap", .keyBright, depth: 0.6) {
            $0.waveA = tri; $0.pwA = 0.3; $0.waveB = saw; $0.tuneB = 7; $0.amp = Env(0.001, 0.9, 0.0, 0.6)
        })
        list.append(make(b, "Kalimba Cut", .velocityBite, depth: 0.5) {
            $0.waveA = arc; $0.pwA = 0.32; $0.octaveA = 1; $0.levelB = 0; $0.amp = Env(0.001, 0.5, 0.0, 0.35)
        })
        list.append(make(b, "Guitar Loop", .dualEnvelope, depth: 0.7) {
            $0.waveB = saw; $0.tuneB = 0.08; $0.pwmA = 0.6; $0.amp = Env(0.001, 0.8, 0.0, 0.5)
        })
        list.append(make(b, "Synth Koto", .resonanceDance, depth: 0.4) {
            $0.waveA = edge; $0.pwA = 0.28; $0.resonance = 0.4; $0.cutoff = 1300
        })
        list.append(make(b, "Pizz Trap", .keyBright, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.22; $0.amp = Env(0.001, 0.18, 0.0, 0.12); $0.cutoff = 1400
        })
        list.append(make(b, "Bounce Pluck", .envelopeRhythm, depth: 0.5) {
            $0.lfoRate = 4; $0.amp = Env(0.001, 1.2, 0.2, 0.4)
        })
        list.append(make(b, "Flip Pluck", .crossMod, depth: 0.5) {
            $0.waveB = square; $0.pwB = 0.3; $0.tuneB = 12; $0.levelB = 0.35
        })
        list.append(make(b, "Late Pluck", .stereoDrift, depth: 0.6) {
            $0.pwA = 0.4; $0.pwmA = 0.7; $0.amp = Env(0.001, 0.6, 0.0, 0.8); $0.cutoff = 800
        })
        return list
    }

    // MARK: R&B bank

    private static func rnbBank() -> [(String, [MS26FactorySound])] {
        [("KEYS", rnbKeys() + rnbKeys2()), ("PADS", rnbPads() + rnbPads2()), ("BASS", rnbBass() + rnbBass2()),
         ("LEADS", rnbLeads() + rnbLeads2()), ("PLUCKS", rnbPlucks() + rnbPlucks2())]
    }

    private static func rnbKeys() -> [MS26FactorySound] {
        let b = rnbKeysBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Velvet Keys", .velocityBite, depth: 0.4) {
            $0.cutoff = 2400
        })
        list.append(make(b, "Tine Keys", .keyBright, depth: 0.5) {
            $0.waveB = arc; $0.octaveB = 2; $0.levelB = 0.2; $0.pwB = 0.36; $0.pwmB = 0.4
        })
        list.append(make(b, "Late Night EP", .stereoDrift, depth: 0.4) {
            $0.lfoRate = 3.5; $0.cutoff = 2000; $0.amp = Env(0.003, 1.8, 0.45, 0.9)
        })
        list.append(make(b, "Soul Organ", .wheelMorph, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.45; $0.waveB = saw; $0.octaveB = 1; $0.pwB = 0.4
            $0.amp = Env(0.005, 0.2, 1.0, 0.12); $0.cutoff = 3000
        })
        list.append(make(b, "Neo Clav", .velocityBite, depth: 0.6) {
            $0.waveA = saw; $0.pwA = 0.18; $0.levelB = 0; $0.cutoff = 1800; $0.resonance = 0.25
            $0.amp = Env(0.001, 0.5, 0.2, 0.2)
        })
        list.append(make(b, "Dusty Keys", .noiseGrit, depth: 0.3) {
            $0.noise = 0.04; $0.drive = 0.15; $0.cutoff = 1900
        })
        list.append(make(b, "Bright EP", .keyBright, depth: 0.7) {
            $0.pwA = 0.35; $0.levelB = 0.35; $0.cutoff = 3400
        })
        list.append(make(b, "Wurly Glow", .aftertouchSwell, depth: 0.4) {
            $0.waveA = square; $0.pwA = 0.4; $0.pwmA = 0.2; $0.pwmSourceA = 2; $0.cutoff = 2100; $0.drive = 0.2
        })
        list.append(make(b, "Silk Chords", .wideUnison, depth: 0.6) {
            $0.waveA = saw; $0.pwA = 0.42; $0.tuneB = 0.07; $0.amp = Env(0.01, 1.6, 0.55, 1.0); $0.cutoff = 1700
        })
        list.append(make(b, "Quiet Storm Keys", .dualEnvelope, depth: 0.4) {
            $0.amp = Env(0.004, 2.2, 0.35, 1.2); $0.cutoff = 2200
        })
        return list
    }

    private static func rnbPads() -> [MS26FactorySound] {
        let b = rnbPadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Warm Bed", .pwmChorus, depth: 0.6) {
            $0.cutoff = 1500
        })
        list.append(make(b, "Satin Strings", .wideUnison, depth: 0.8) {
            $0.waveB = saw; $0.pwB = 0.58; $0.pwmB = 0.4; $0.pwmSourceB = 1; $0.cutoff = 2200
        })
        list.append(make(b, "Sunset Pad", .stereoDrift, depth: 0.5) {
            $0.waveB = arc; $0.pwB = 0.4; $0.lfoRate = 0.2; $0.cutoff = 1300
        })
        list.append(make(b, "Honey Pad", .aftertouchSwell, depth: 0.5) {
            $0.pwA = 0.35; $0.pwmA = 0.5; $0.cutoff = 1200; $0.resonance = 0.08
        })
        list.append(make(b, "Slow Jam Pad", .filterSweep, depth: 0.4) {
            $0.amp = Env(1.5, 2.0, 0.85, 3.0); $0.mod = Env(1.8, 2.0, 0.5, 2.5); $0.cutoff = 1000
        })
        list.append(make(b, "Choir Glow", .wideUnison, depth: 0.7) {
            $0.waveA = arc; $0.pwA = 0.44; $0.noise = 0.03; $0.cutoff = 1800
        })
        list.append(make(b, "Airy Pad", .keyBright, depth: 0.5) {
            $0.highpass = 220; $0.pwmA = 0.6; $0.cutoff = 2800
        })
        list.append(make(b, "Mellow Brass Pad", .dualEnvelope, depth: 0.5) {
            $0.waveB = saw; $0.tuneB = 0.07; $0.amp = Env(0.25, 1.2, 0.8, 1.2); $0.cutoff = 1300
        })
        list.append(make(b, "Velour Pad", .pwmChorus, depth: 0.9) {
            $0.waveB = square; $0.pwB = 0.4; $0.lfoRate = 0.6; $0.cutoff = 1100
        })
        list.append(make(b, "Dream Pad", .resonanceDance, depth: 0.3) {
            $0.waveA = edge; $0.pwA = 0.4; $0.lfoRate = 0.3; $0.cutoff = 1700
        })
        return list
    }

    private static func rnbBass() -> [MS26FactorySound] {
        let b = rnbBassBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Smooth Sub", .filterSweep, depth: 0.4) {
            $0.waveA = tri; $0.pwA = 0.45; $0.cutoff = 400
        })
        list.append(make(b, "Neo Soul Bass", .velocityBite, depth: 0.5) {
            $0.cutoff = 600; $0.resonance = 0.25
        })
        list.append(make(b, "Round Moog", .keyBright, depth: 0.4) {
            $0.waveA = square; $0.pwA = 0.4; $0.pwmA = 0.15; $0.cutoff = 450; $0.drive = 0.15
        })
        list.append(make(b, "Slap Synth", .velocityBite, depth: 0.8) {
            $0.pwA = 0.2; $0.amp = Env(0.001, 0.3, 0.5, 0.1); $0.mod = Env(0.001, 0.12, 0.0, 0.1); $0.envAmount = 0.6
        })
        list.append(make(b, "Velvet Sub", .filterSweep, depth: 0.3) {
            $0.waveA = arc; $0.pwA = 0.42; $0.levelB = 0.6; $0.cutoff = 360
        })
        list.append(make(b, "Funk Glide", .wheelMorph, depth: 0.6) {
            $0.glide = 0.09; $0.cutoff = 700; $0.resonance = 0.3
        })
        list.append(make(b, "Pocket Bass", .keyBright, depth: 0.5) {
            $0.waveB = square; $0.pwB = 0.35; $0.octaveB = -1; $0.levelB = 0.3; $0.cutoff = 550
        })
        list.append(make(b, "Mellow Pick", .dualEnvelope, depth: 0.4) {
            $0.amp = Env(0.001, 0.6, 0.4, 0.15); $0.cutoff = 650
        })
        list.append(make(b, "Warm Fret", .velocityBite, depth: 0.3) {
            $0.waveA = edge; $0.pwA = 0.38; $0.cutoff = 500; $0.drive = 0.1
        })
        list.append(make(b, "Deep Groove", .filterFMGrowl, depth: 0.2) {
            $0.cutoff = 480; $0.levelB = 0.5; $0.drive = 0.2
        })
        return list
    }

    private static func rnbLeads() -> [MS26FactorySound] {
        let b = rnbLeadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Silk Lead", .aftertouchSwell, depth: 0.5) {
            $0.cutoff = 2000
        })
        list.append(make(b, "Talkbox Glide", .wheelMorph, depth: 0.8) {
            $0.waveA = saw; $0.pwA = 0.3; $0.pwmA = 0.35; $0.resonance = 0.35; $0.cutoff = 1400
        })
        list.append(make(b, "Smooth Whistle", .stereoDrift, depth: 0.4) {
            $0.waveA = tri; $0.pwA = 0.42; $0.levelB = 0; $0.octaveA = 1; $0.cutoff = 6000
        })
        list.append(make(b, "Soul Saw", .keyBright, depth: 0.5) {
            $0.waveA = saw; $0.pwA = 0.36; $0.pwmA = 0.3; $0.waveB = saw; $0.tuneB = 0.1; $0.levelB = 0.4
        })
        list.append(make(b, "Mini Lead", .velocityBite, depth: 0.5) {
            $0.pwA = 0.3; $0.waveB = square; $0.pwB = 0.5; $0.octaveB = -1; $0.cutoff = 1800
        })
        list.append(make(b, "Sax Synth", .dualEnvelope, depth: 0.6) {
            $0.waveA = saw; $0.pwA = 0.28; $0.amp = Env(0.04, 0.6, 0.85, 0.3); $0.noise = 0.04; $0.cutoff = 1600
        })
        list.append(make(b, "Croon Lead", .aftertouchSwell, depth: 0.8) {
            $0.waveA = arc; $0.pwA = 0.4; $0.pwmA = 0.3; $0.vibrato = 0.014
        })
        list.append(make(b, "Glass Glide", .pwmChorus, depth: 0.5) {
            $0.waveA = edge; $0.pwA = 0.38; $0.glide = 0.2; $0.cutoff = 3000
        })
        list.append(make(b, "Funk Lead", .velocityBite, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.25; $0.glide = 0.06; $0.resonance = 0.3; $0.cutoff = 2400
        })
        list.append(make(b, "Midnight Lead", .wideUnison, depth: 0.6) {
            $0.waveA = saw; $0.pwA = 0.4; $0.pwmA = 0.4; $0.waveB = saw; $0.tuneB = 12; $0.levelB = 0.2
        })
        return list
    }

    private static func rnbPlucks() -> [MS26FactorySound] {
        let b = rnbPluckBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Soft Pluck", .filterSweep, depth: 0.4) {
            $0.cutoff = 1300
        })
        list.append(make(b, "Neo Harp", .keyBright, depth: 0.5) {
            $0.waveA = tri; $0.pwA = 0.35; $0.amp = Env(0.001, 1.2, 0.0, 0.8)
        })
        list.append(make(b, "Guitar Glow", .velocityBite, depth: 0.5) {
            $0.waveA = saw; $0.pwA = 0.3; $0.tuneB = 12; $0.cutoff = 1800
        })
        list.append(make(b, "Marimba Silk", .keyBright, depth: 0.4) {
            $0.waveA = tri; $0.pwA = 0.4; $0.levelB = 0; $0.amp = Env(0.001, 0.4, 0.0, 0.3); $0.cutoff = 2500
        })
        list.append(make(b, "Vibe Pluck", .stereoDrift, depth: 0.4) {
            $0.lfoRate = 4.5; $0.amp = Env(0.001, 1.4, 0.0, 1.0); $0.cutoff = 2200
        })
        list.append(make(b, "Kalimba Soul", .fmBell, depth: 0.3) {
            $0.waveB = tri; $0.tuneB = 12; $0.amp = Env(0.001, 0.8, 0.0, 0.5)
        })
        list.append(make(b, "Chord Stab", .velocityBite, depth: 0.6) {
            $0.waveA = saw; $0.pwA = 0.35; $0.waveB = saw; $0.tuneB = 7; $0.levelB = 0.55
            $0.amp = Env(0.002, 0.35, 0.0, 0.25)
        })
        list.append(make(b, "Dew Drop", .dualEnvelope, depth: 0.4) {
            $0.octaveA = 1; $0.pwA = 0.3; $0.amp = Env(0.001, 0.5, 0.0, 0.6); $0.cutoff = 2000
        })
        list.append(make(b, "Cotton Pluck", .pwmChorus, depth: 0.5) {
            $0.waveB = saw; $0.tuneB = 0.08; $0.levelB = 0.35; $0.cutoff = 1100
        })
        list.append(make(b, "Twilight Pluck", .wideUnison, depth: 0.5) {
            $0.waveA = edge; $0.pwA = 0.36; $0.amp = Env(0.001, 0.9, 0.0, 0.9); $0.cutoff = 1600
        })
        return list
    }
}
