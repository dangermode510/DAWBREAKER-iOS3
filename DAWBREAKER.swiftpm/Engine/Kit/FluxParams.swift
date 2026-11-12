// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DANGER FLUX: the parameter map
//
// DANGER FLUX is Danger Audio's stock stereo multi-effect: eight pedals (SATURATION, RESAMPLER,
// TAPE, CHORUS, TREMOLO, REVERSE, DELAY, REVERB) in an order of your choosing, five macros
// (WARMTH, MOVEMENT, AGE, SPACE, CHAOS), a rule-based preset generator and global input,
// output, Dry/Wet and bypass. It is one Audio FX insert (type ID `danger.fluxrack`) on the stock
// plug-in kit: this list is its one parameter map (face, automation, undo, saving, presets and
// Learn MIDI all read it). DSP in Engine/Kit/FluxDSP.swift, the generator in
// Engine/Kit/FluxGenerator.swift, the face in UI/FluxFace.swift.
//
// The pedal order is eight parameters (SLOT 1 … SLOT 8, each a pedal number), so it saves,
// undoes and loads with presets like any knob; it is not automatable. The generator's
// CATEGORY, INTENSITY and SEED, and the factory preset loaded (PRESET, 0 = none) are saved the
// same way.

enum Flux {
    static let typeID = "danger.fluxrack"
    static let pedalCount = 8

    /// Pedal numbers (the values SLOT 1 … SLOT 8 hold).
    static let saturation = 0, resampler = 1, tape = 2, chorus = 3, tremolo = 4, reverse = 5, delay = 6, reverb = 7
    static let pedalNames = ["SATURATION", "RESAMPLER", "TAPE", "CHORUS", "TREMOLO", "REVERSE", "DELAY", "REVERB"]
    /// The id prefix of each pedal's parameters ("flux.sat.drive").
    static let pedalKeys = ["sat", "lofi", "tape", "chorus", "trem", "rev", "delay", "verb"]

    static let categories = ["TRAP", "R&B", "TRAP SOUL", "WEST COAST", "LO-FI", "VINTAGE SOUL", "HIP-HOP", "AMBIENT",
                             "CINEMATIC", "EXPERIMENTAL", "VOCAL TEXTURES", "SYNTH TEXTURES", "DRUM PROCESSING", "MASTER COLOR"]

    /// Tempo-synced lengths (TREMOLO, REVERSE, DELAY).
    static let divisions = ["1/32", "1/16T", "1/16", "1/16D", "1/8T", "1/8", "1/8D", "1/4T", "1/4", "1/4D", "1/2", "1/2D", "1 BAR", "2 BARS"]
    /// A division's length in quarter notes (audio thread: a switch, no array).
    @inline(__always) static func divisionBeats(_ i: Int) -> Double {
        switch i {
        case ...0: return 0.125
        case 1: return 1.0 / 6
        case 2: return 0.25
        case 3: return 0.375
        case 4: return 1.0 / 3
        case 5: return 0.5
        case 6: return 0.75
        case 7: return 2.0 / 3
        case 8: return 1
        case 9: return 1.5
        case 10: return 2
        case 11: return 3
        case 12: return 4
        default: return 8
        }
    }

    static let maxDelayMs = 2000.0
    static let maxReverseMs = 2000.0
    static let maxPredelayMs = 250.0
    /// The longest silence the effect can put out while it still holds sound (a full delay
    /// time, or a reverse grain still to play back): the slot waits this long before it sleeps.
    static let tailSeconds = (maxDelayMs + 2 * maxReverseMs) / 1000 + 0.5
    /// Factory presets are numbered from 1 in PRESET (0 = none loaded).
    static let maxPresets = 999

    // MARK: The list

    static let params: [KitParam] = {
        var p: [KitParam] = [
            .knob("flux.input", "INPUT", -24, 24, 0, .decibels),
            .knob("flux.output", "OUTPUT", -24, 24, 0, .decibels),
            .knob("flux.mix", "DRY/WET", 0, 100, 100, .percent),
            .toggle("flux.bypass", "BYPASS"),
            .knob("flux.warmth", "WARMTH", 0, 100, 0, .percent),
            .knob("flux.movement", "MOVEMENT", 0, 100, 0, .percent),
            .knob("flux.age", "AGE", 0, 100, 0, .percent),
            .knob("flux.space", "SPACE", 0, 100, 0, .percent),
            .knob("flux.chaos", "CHAOS", 0, 100, 0, .percent),
        ]
        for s in 0..<pedalCount { p.append(.count("flux.slot\(s + 1)", "SLOT \(s + 1)", 0, pedalCount - 1, s, auto: false)) }
        p += [
            .steps("flux.gencat", "CATEGORY", categories, 0, auto: false),
            .knob("flux.intensity", "INTENSITY", 0, 100, 50, .percent, auto: false),
            .count("flux.seed", "SEED", 0, 99_999, 0, auto: false),
            .count("flux.preset", "PRESET", 0, maxPresets, 0, auto: false),
            // SATURATION
            .toggle("flux.sat.on", "SATURATION", on: true),
            .knob("flux.sat.drive", "DRIVE", 0, 36, 6, .decibels),
            .steps("flux.sat.type", "TYPE", ["TUBE", "TAPE", "SOFT", "HARD"], 0),
            .knob("flux.sat.tone", "TONE", -100, 100, 0, .percent),
            .knob("flux.sat.bias", "BIAS", 0, 100, 10, .percent),
            .knob("flux.sat.output", "TRIM", -24, 12, 0, .decibels),
            .knob("flux.sat.mix", "MIX", 0, 100, 100, .percent),
            // RESAMPLER
            .toggle("flux.lofi.on", "RESAMPLER"),
            .knob("flux.lofi.rate", "RATE", 1000, 48_000, 16_000, .hertz, log: true),
            .knob("flux.lofi.bits", "BITS", 2, 16, 10),
            .knob("flux.lofi.filter", "FILTER", 0, 100, 60, .percent),
            .steps("flux.lofi.char", "CHARACTER", ["CLEAN", "VINTAGE", "DITHER"], 1),
            .knob("flux.lofi.noise", "NOISE", 0, 100, 0, .percent),
            .knob("flux.lofi.jitter", "JITTER", 0, 100, 0, .percent),
            .knob("flux.lofi.mix", "MIX", 0, 100, 100, .percent),
            // TAPE
            .toggle("flux.tape.on", "TAPE", on: true),
            .knob("flux.tape.drive", "DRIVE", 0, 24, 3, .decibels),
            .steps("flux.tape.speed", "SPEED", ["7.5 IPS", "15 IPS", "30 IPS"], 1),
            .knob("flux.tape.sat", "SATURATION", 0, 100, 30, .percent),
            .knob("flux.tape.wow", "WOW", 0, 100, 10, .percent),
            .knob("flux.tape.flutter", "FLUTTER", 0, 100, 10, .percent),
            .knob("flux.tape.hiss", "HISS", 0, 100, 0, .percent),
            .knob("flux.tape.dropouts", "DROPOUTS", 0, 100, 0, .percent),
            .knob("flux.tape.bump", "HEAD BUMP", 0, 100, 40, .percent),
            .knob("flux.tape.mix", "MIX", 0, 100, 100, .percent),
            // CHORUS
            .toggle("flux.chorus.on", "CHORUS"),
            .knob("flux.chorus.rate", "RATE", 0.05, 8, 0.6, .hertz, log: true),
            .knob("flux.chorus.depth", "DEPTH", 0, 100, 40, .percent),
            .count("flux.chorus.voices", "VOICES", 1, 4, 2),
            .knob("flux.chorus.spread", "SPREAD", 0, 100, 70, .percent),
            .knob("flux.chorus.delay", "DELAY", 2, 30, 9, .milliseconds),
            .knob("flux.chorus.feedback", "FEEDBACK", -90, 90, 0, .percent),
            .knob("flux.chorus.tone", "TONE", 1000, 18_000, 9000, .hertz, log: true),
            .knob("flux.chorus.mix", "MIX", 0, 100, 50, .percent),
            // TREMOLO
            .toggle("flux.trem.on", "TREMOLO"),
            .knob("flux.trem.rate", "RATE", 0.1, 20, 4, .hertz, log: true),
            .knob("flux.trem.depth", "DEPTH", 0, 100, 50, .percent),
            .steps("flux.trem.wave", "WAVE", ["SINE", "TRIANGLE", "SQUARE", "SAW", "RANDOM"], 0),
            .knob("flux.trem.phase", "STEREO PHASE", 0, 180, 0),
            .knob("flux.trem.pan", "AUTO-PAN", 0, 100, 0, .percent),
            .toggle("flux.trem.sync", "SYNC"),
            .steps("flux.trem.div", "DIVISION", divisions, 5),
            .knob("flux.trem.mix", "MIX", 0, 100, 100, .percent),
            // REVERSE
            .toggle("flux.rev.on", "REVERSE"),
            .knob("flux.rev.length", "LENGTH", 50, maxReverseMs, 400, .milliseconds, log: true),
            .toggle("flux.rev.sync", "SYNC"),
            .steps("flux.rev.div", "DIVISION", divisions, 8),
            .steps("flux.rev.play", "PLAYBACK", ["REVERSE", "REV / FWD"], 0),
            .knob("flux.rev.xfade", "CROSSFADE", 5, 100, 30, .percent),
            .knob("flux.rev.feedback", "FEEDBACK", 0, 90, 0, .percent),
            .knob("flux.rev.texture", "TEXTURE", 0, 100, 0, .percent),
            .knob("flux.rev.mix", "MIX", 0, 100, 50, .percent),
            // DELAY
            .toggle("flux.delay.on", "DELAY"),
            .knob("flux.delay.timeL", "TIME L", 10, maxDelayMs, 375, .milliseconds, log: true),
            .knob("flux.delay.timeR", "TIME R", 10, maxDelayMs, 500, .milliseconds, log: true),
            .toggle("flux.delay.sync", "SYNC"),
            .steps("flux.delay.divL", "DIV L", divisions, 6),
            .steps("flux.delay.divR", "DIV R", divisions, 8),
            .knob("flux.delay.feedback", "FEEDBACK", 0, 95, 35, .percent),
            .toggle("flux.delay.pingpong", "PING-PONG"),
            .knob("flux.delay.lowcut", "LOW CUT", 20, 2000, 120, .hertz, log: true),
            .knob("flux.delay.highcut", "HIGH CUT", 1000, 20_000, 6500, .hertz, log: true),
            .knob("flux.delay.mod", "MOD", 0, 100, 10, .percent),
            .knob("flux.delay.width", "WIDTH", 0, 100, 100, .percent),
            .knob("flux.delay.mix", "MIX", 0, 100, 30, .percent),
            // REVERB
            .toggle("flux.verb.on", "REVERB", on: true),
            .steps("flux.verb.mode", "MODE", ["ROOM", "PLATE", "HALL", "ATMOS"], 1),
            .knob("flux.verb.decay", "DECAY", 0.2, 20, 2, .none, log: true),
            .knob("flux.verb.predelay", "PRE-DELAY", 0, maxPredelayMs, 20, .milliseconds),
            .knob("flux.verb.damping", "DAMPING", 0, 100, 40, .percent),
            .knob("flux.verb.size", "SIZE", 0, 100, 60, .percent),
            .knob("flux.verb.diffusion", "DIFFUSION", 0, 100, 70, .percent),
            .knob("flux.verb.mod", "MOD", 0, 100, 25, .percent),
            .knob("flux.verb.width", "WIDTH", 0, 100, 100, .percent),
            .knob("flux.verb.mix", "MIX", 0, 100, 15, .percent),
        ]
        return p
    }()

    static let ix = KitIndex(params)

    // MARK: Indices the DSP reads

    static let input = ix["flux.input"], output = ix["flux.output"], mix = ix["flux.mix"], bypass = ix["flux.bypass"]
    static let warmth = ix["flux.warmth"], movement = ix["flux.movement"], age = ix["flux.age"]
    static let space = ix["flux.space"], chaos = ix["flux.chaos"]
    static let slot1 = ix["flux.slot1"]
    static let category = ix["flux.gencat"], intensity = ix["flux.intensity"], seed = ix["flux.seed"], preset = ix["flux.preset"]

    static let satOn = ix["flux.sat.on"], satDrive = ix["flux.sat.drive"], satType = ix["flux.sat.type"], satTone = ix["flux.sat.tone"]
    static let satBias = ix["flux.sat.bias"], satOut = ix["flux.sat.output"], satMix = ix["flux.sat.mix"]

    static let lofiOn = ix["flux.lofi.on"], lofiRate = ix["flux.lofi.rate"], lofiBits = ix["flux.lofi.bits"], lofiFilter = ix["flux.lofi.filter"]
    static let lofiChar = ix["flux.lofi.char"], lofiNoise = ix["flux.lofi.noise"], lofiJitter = ix["flux.lofi.jitter"], lofiMix = ix["flux.lofi.mix"]

    static let tapeOn = ix["flux.tape.on"], tapeDrive = ix["flux.tape.drive"], tapeSpeed = ix["flux.tape.speed"], tapeSat = ix["flux.tape.sat"]
    static let tapeWow = ix["flux.tape.wow"], tapeFlutter = ix["flux.tape.flutter"], tapeHiss = ix["flux.tape.hiss"]
    static let tapeDropouts = ix["flux.tape.dropouts"], tapeBump = ix["flux.tape.bump"], tapeMix = ix["flux.tape.mix"]

    static let chorusOn = ix["flux.chorus.on"], chorusRate = ix["flux.chorus.rate"], chorusDepth = ix["flux.chorus.depth"]
    static let chorusVoices = ix["flux.chorus.voices"], chorusSpread = ix["flux.chorus.spread"], chorusDelay = ix["flux.chorus.delay"]
    static let chorusFeedback = ix["flux.chorus.feedback"], chorusTone = ix["flux.chorus.tone"], chorusMix = ix["flux.chorus.mix"]

    static let tremOn = ix["flux.trem.on"], tremRate = ix["flux.trem.rate"], tremDepth = ix["flux.trem.depth"], tremWave = ix["flux.trem.wave"]
    static let tremPhase = ix["flux.trem.phase"], tremPan = ix["flux.trem.pan"], tremSync = ix["flux.trem.sync"]
    static let tremDiv = ix["flux.trem.div"], tremMix = ix["flux.trem.mix"]

    static let revOn = ix["flux.rev.on"], revLength = ix["flux.rev.length"], revSync = ix["flux.rev.sync"], revDiv = ix["flux.rev.div"]
    static let revPlay = ix["flux.rev.play"], revXfade = ix["flux.rev.xfade"], revFeedback = ix["flux.rev.feedback"]
    static let revTexture = ix["flux.rev.texture"], revMix = ix["flux.rev.mix"]

    static let delayOn = ix["flux.delay.on"], delayTimeL = ix["flux.delay.timeL"], delayTimeR = ix["flux.delay.timeR"]
    static let delaySync = ix["flux.delay.sync"], delayDivL = ix["flux.delay.divL"], delayDivR = ix["flux.delay.divR"]
    static let delayFeedback = ix["flux.delay.feedback"], delayPingPong = ix["flux.delay.pingpong"], delayLowCut = ix["flux.delay.lowcut"]
    static let delayHighCut = ix["flux.delay.highcut"], delayMod = ix["flux.delay.mod"], delayWidth = ix["flux.delay.width"]
    static let delayMix = ix["flux.delay.mix"]

    static let verbOn = ix["flux.verb.on"], verbMode = ix["flux.verb.mode"], verbDecay = ix["flux.verb.decay"]
    static let verbPredelay = ix["flux.verb.predelay"], verbDamping = ix["flux.verb.damping"], verbSize = ix["flux.verb.size"]
    static let verbDiffusion = ix["flux.verb.diffusion"], verbMod = ix["flux.verb.mod"], verbWidth = ix["flux.verb.width"]
    static let verbMix = ix["flux.verb.mix"]

    /// Each pedal's ON switch, by pedal number.
    static let onIndex = [satOn, lofiOn, tapeOn, chorusOn, tremOn, revOn, delayOn, verbOn]

    /// A pedal's parameter ids (its ON switch first), in face order.
    static func ids(of pedal: Int) -> [String] {
        let prefix = "flux.\(pedalKeys[pedal])."
        return params.map(\.spec.id.rawValue).filter { $0.hasPrefix(prefix) }
    }

    /// The order the eight SLOT values describe; nil when they are not each pedal once.
    static func order(from values: [Double]) -> [Int]? {
        guard values.count > slot1 + pedalCount - 1 else { return nil }
        var seen = 0
        var out: [Int] = []
        for s in 0..<pedalCount {
            let p = Int(values[slot1 + s].rounded())
            guard p >= 0, p < pedalCount, seen & (1 << p) == 0 else { return nil }
            seen |= 1 << p
            out.append(p)
        }
        return out
    }

    /// The pedal order as values to set (SLOT 1 … SLOT 8).
    static func setOrder(_ order: [Int], into values: inout [Double]) {
        for (s, p) in order.prefix(pedalCount).enumerated() { values[slot1 + s] = Double(p) }
    }

    /// `order` with the pedal at slot `from` moved to slot `to` (drag-and-drop).
    static func moved(_ order: [Int], from: Int, to: Int) -> [Int] {
        guard order.indices.contains(from), to >= 0, to < order.count, from != to else { return order }
        var o = order
        let p = o.remove(at: from)
        o.insert(p, at: to)
        return o
    }
}
