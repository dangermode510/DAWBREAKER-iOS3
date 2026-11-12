// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - 500-series factory presets: PITCH, METERING, UTILITY (Catalog/ModuleFactoryPresets.swift has the rules)
//
// TUNE's key, scale and SONG KEY switch stay as they are (a preset never moves the module out of
// the song's key); its presets set how hard and how fast it corrects.

extension ModuleFactoryPresets {
    static let utility: [StockFactoryPreset] = tune + note + shift + voxform + tuner + scope + trim + split + testTone + restore

    // TUNE: SPEED in ms (0 = instant), AMOUNT how far each note is pulled.
    static let tune = module("danger.tune", "tune", ownMix: true, [
        p("Vocals", "Natural Correction", ["speed": 45, "amount": 80, "mix": 100]),
        p("Vocals", "Pop Tight", ["speed": 15, "amount": 100, "mix": 100]),
        p("Vocals", "Hard Tune Effect", ["speed": 0, "amount": 100, "mix": 100]),
        p("Vocals", "Gentle Touch", ["speed": 90, "amount": 55, "mix": 100]),
        p("Vocals", "Hard Tune Blend", ["speed": 0, "amount": 100, "mix": 50]),
        p("Keys & Synths", "Instrument Lock", ["speed": 25, "amount": 100, "mix": 100]),
    ])

    // NOTE: pitch shifter.
    static let note = module("danger.note", "note", ownMix: true, [
        p("Vocals", "Octave Down Double", ["semitones": -12, "cents": 0, "mix": 35]),
        p("Vocals", "Octave Up Sparkle", ["semitones": 12, "cents": 0, "mix": 25]),
        p("Guitar", "Fifth Above", ["semitones": 7, "cents": 0, "mix": 35]),
        p("Bass", "Sub Octave", ["semitones": -12, "cents": 0, "mix": 45]),
        p("Keys & Synths", "Slight Detune", ["semitones": 0, "cents": 12, "mix": 50]),
        p("Creative", "Chipmunk", ["semitones": 9, "cents": 0, "mix": 100]),
        p("Creative", "Monster", ["semitones": -7, "cents": 0, "mix": 100]),
    ])

    // SHIFT: micro-pitch widener.
    static let shift = module("danger.shift", "shift", ownMix: true, [
        p("Vocals", "Vocal Thickener", ["detune": 9, "delay": 12, "mix": 35]),
        p("Vocals", "Wide Backing Vocals", ["detune": 15, "delay": 18, "mix": 50]),
        p("Guitar", "Guitar Double", ["detune": 12, "delay": 22, "mix": 50]),
        p("Keys & Synths", "Synth Spread", ["detune": 20, "delay": 10, "mix": 45]),
        p("Bass", "Subtle Bass Width", ["detune": 5, "delay": 6, "mix": 20]),
        p("Creative", "Chorus Detune", ["detune": 40, "delay": 25, "mix": 50]),
    ])

    // VOXFORM: formant shift, − bigger / darker, + smaller / brighter.
    static let voxform = module("danger.voxform", "voxform", ownMix: true, [
        p("Vocals", "Fuller Voice", ["formant": -2, "mix": 100]),
        p("Vocals", "Brighter Voice", ["formant": 2, "mix": 100]),
        p("Vocals", "Deep Character", ["formant": -6, "mix": 100]),
        p("Vocals", "Small Character", ["formant": 6, "mix": 100]),
        p("Vocals", "Formant Blend Double", ["formant": -4, "mix": 40]),
        p("Creative", "Giant", ["formant": -12, "mix": 100]),
    ])

    // TUNER: MUTE silences the track while tuning.
    static let tuner = module("danger.tuner", "tuner", [
        p("Utility", "Tune Silently", ["mute": 1]),
        p("Utility", "Tune While Playing", ["mute": 0]),
    ])

    // SCOPE: VIEW wave / spectrum / stereo field.
    static let scope = module("danger.scope", "scope", [
        p("Utility", "Waveform", ["mode": 0, "gain": 0]),
        p("Utility", "Spectrum", ["mode": 1, "gain": 0]),
        p("Utility", "Stereo Field", ["mode": 2, "gain": 0]),
        p("Utility", "Quiet Signal Zoom", ["mode": 0, "gain": 12]),
    ])

    // TRIM: gain, pan, mono, swap, polarity.
    static let trim = module("danger.trim", "trim", [
        p("Utility", "Gain +6 dB", ["input": 6]),
        p("Utility", "Gain −6 dB", ["input": -6]),
        p("Utility", "Mono Check", ["mono": 1]),
        p("Utility", "Swap Left / Right", ["swap": 1]),
        p("Utility", "Flip Polarity", ["phaseL": 1, "phaseR": 1]),
        p("Utility", "Fix Out-Of-Phase Side", ["phaseR": 1]),
    ])

    // SPLIT: mid / side tools.
    static let split = module("danger.split", "split", [
        p("Mix Bus", "Wider Sides", ["mode": 0, "mid": 0, "side": 3]),
        p("Mix Bus", "Focus Center", ["mode": 0, "mid": 2, "side": -3]),
        p("Master", "Gentle Master Width", ["mode": 0, "mid": 0, "side": 1.5]),
        p("Utility", "Listen To Mid", ["mode": 3]),
        p("Utility", "Listen To Sides", ["mode": 4]),
        p("Utility", "Encode To Mid / Side", ["mode": 1]),
        p("Utility", "Decode From Mid / Side", ["mode": 2]),
    ])

    // TEST: line-up tones and noise. REPLACE swaps the track's sound for the test signal.
    static let testTone = module("danger.test", "test", [
        p("Utility", "1 kHz Line-Up −18 dB", ["shape": 0, "frequency": 1000, "level": -18, "replace": 1]),
        p("Utility", "Pink Noise Balance", ["shape": 3, "level": -20, "replace": 1]),
        p("Utility", "Low End Check 50 Hz", ["shape": 0, "frequency": 50, "level": -18, "replace": 1]),
        p("Utility", "Tuning Note A 440", ["shape": 0, "frequency": 440, "level": -24, "replace": 0]),
    ])

    // RESTORE: learn the noise first (LEARN), then REDUCE; a preset never starts a learn.
    static let restore = module("danger.restore", "restore", [
        p("Podcast & Voice", "Light Hiss Clean-Up", ["amount": 8, "floor": -30, "smooth": 40]),
        p("Podcast & Voice", "Room Tone Reduce", ["amount": 14, "floor": -24, "smooth": 55]),
        p("Podcast & Voice", "Heavy Noise Clean-Up", ["amount": 24, "floor": -18, "smooth": 70]),
        p("Guitar", "Amp Hum Clean-Up", ["amount": 12, "floor": -28, "smooth": 50]),
        p("Vocals", "Vocal Take Clean-Up", ["amount": 10, "floor": -30, "smooth": 45]),
    ])
}
