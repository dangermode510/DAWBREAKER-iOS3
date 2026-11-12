// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - 500-series factory presets: FILTER (Catalog/ModuleFactoryPresets.swift has the rules)

extension ModuleFactoryPresets {
    static let filters: [StockFactoryPreset] = autoWah + envFilter + filterC + formant + filterM + filterPhazer + filterR + lfoFilter + wah

    // AUTO WAH: envelope wah. ATTACK soft / fast, DIRECTION down / up.
    static let autoWah = module("danger.autowah", "aw", [
        p("Guitar", "Funk Quack", ["sens": 7, "range": 7, "q": 7, "decay": 6, "attack": 1, "dir": 1]),
        p("Guitar", "Smooth Auto Wah", ["sens": 5, "range": 6, "q": 5, "decay": 8, "attack": 0, "dir": 1]),
        p("Bass", "Bass Envelope", ["sens": 6, "range": 5, "q": 6, "decay": 7, "attack": 1, "dir": 1]),
        p("Keys & Synths", "Clav Bounce", ["sens": 8, "range": 8, "q": 8, "decay": 4, "attack": 1, "dir": 1]),
        p("Keys & Synths", "Downward Sweep", ["sens": 6, "range": 7, "q": 6, "decay": 7, "attack": 1, "dir": 0]),
    ])

    // ENV FILTER: level-following filter. MODE LP / BP / HP.
    static let envFilter = module("danger.envfilter", "ef", [
        p("Bass", "Synth Bass Squelch", ["sens": 7, "attack": 2, "release": 150, "cutoff": 200, "res": 7, "depth": 8, "mode": 0, "dir": 1]),
        p("Guitar", "Funk Filter", ["sens": 6, "attack": 3, "release": 120, "cutoff": 400, "res": 6, "depth": 7, "mode": 1, "dir": 1]),
        p("Keys & Synths", "Keys Bloom", ["sens": 5, "attack": 10, "release": 400, "cutoff": 600, "res": 4, "depth": 6, "mode": 0, "dir": 1]),
        p("Drums", "Drum Filter Bounce", ["sens": 6, "attack": 1, "release": 80, "cutoff": 800, "res": 5, "depth": 6, "mode": 0, "dir": 1]),
        p("Creative", "Reverse Sweep", ["sens": 6, "attack": 5, "release": 300, "cutoff": 5000, "res": 6, "depth": 7, "mode": 0, "dir": 0]),
        p("Creative", "High-Pass Breath", ["sens": 5, "attack": 5, "release": 250, "cutoff": 2000, "res": 3, "depth": 6, "mode": 2, "dir": 0]),
    ])

    // FILTER C: two-pole synth filter, 12 or 24 dB.
    static let filterC = module("danger.filterc", "fc", [
        p("Keys & Synths", "Warm Low-Pass", ["cutoff": 1800, "res": 2, "drive": 2, "slope": 0]),
        p("Keys & Synths", "Resonant Squelch", ["cutoff": 900, "res": 7, "drive": 4, "slope": 1]),
        p("Bass", "Bass Round-Off", ["cutoff": 700, "res": 1, "drive": 3, "slope": 1]),
        p("Drums", "Muffled Drums", ["cutoff": 600, "res": 2, "drive": 1, "slope": 1]),
        p("Creative", "Underwater", ["cutoff": 300, "res": 5, "drive": 2, "slope": 1, "output": 2]),
        p("Creative", "Driven Acid", ["cutoff": 1200, "res": 8.5, "drive": 7, "slope": 0, "output": -3]),
    ])

    // FILTER FORMANT: vowel filter. VOWEL A and B (0 … 10 across the vowels), MORPH between them.
    static let formant = module("danger.formant", "ff", [
        p("Keys & Synths", "Talking Synth", ["vowela": 0, "vowelb": 10, "morph": 5, "res": 6, "output": 3]),
        p("Keys & Synths", "Ah Pad", ["vowela": 0, "vowelb": 2, "morph": 0, "res": 4]),
        p("Keys & Synths", "Ooh Pad", ["vowela": 8, "vowelb": 10, "morph": 10, "res": 4]),
        p("Guitar", "Vowel Guitar", ["vowela": 2, "vowelb": 6, "morph": 4, "res": 6]),
        p("Bass", "Yoi Bass", ["vowela": 4, "vowelb": 9, "morph": 6, "res": 7, "output": 4.5]),
        p("Creative", "Robot Choir", ["vowela": 3, "vowelb": 7, "morph": 5, "res": 9, "output": 3]),
    ])

    // FILTER M: transistor-ladder filter. POLES 6 / 12 / 18 / 24 dB.
    static let filterM = module("danger.filterm", "fm2", [
        p("Keys & Synths", "Ladder Warmth", ["cutoff": 2500, "emphasis": 2, "drive": 3, "poles": 3, "output": 6]),
        p("Keys & Synths", "Fat Resonance", ["cutoff": 1000, "emphasis": 7, "drive": 4, "poles": 3, "output": -4.5]),
        p("Bass", "Bass Ladder", ["cutoff": 500, "emphasis": 3, "drive": 5, "poles": 3, "output": 4.5]),
        p("Drums", "Drum Bus Darken", ["cutoff": 4000, "emphasis": 1, "drive": 3, "poles": 1, "output": 5.5]),
        p("Keys & Synths", "Gentle 6 dB Roll-Off", ["cutoff": 5000, "emphasis": 0, "drive": 2, "poles": 0]),
        p("Creative", "Screaming Peak", ["cutoff": 1400, "emphasis": 9.5, "drive": 6, "poles": 3, "output": -4]),
    ])

    // FILTER PHAZER: FILTER sweeps a resonant filter, PHASER runs eight stages.
    static let filterPhazer = module("danger.filterphazer", "fp", [
        p("Keys & Synths", "Eight-Stage Phase", ["mode": 1, "rate": 3, "feedback": 5, "depth": 6]),
        p("Keys & Synths", "Deep Resonant Phase", ["mode": 1, "rate": 2, "feedback": 8, "depth": 8]),
        p("Keys & Synths", "Swept Filter", ["mode": 0, "cutoff": 5, "res": 6, "rate": 3, "depth": 7]),
        p("Guitar", "Guitar Phase", ["mode": 1, "rate": 4, "feedback": 4, "depth": 5]),
        p("Drums", "Break Filter Sweep", ["mode": 0, "cutoff": 6, "res": 4, "rate": 1.5, "depth": 6]),
        p("Creative", "Slow Liquid", ["mode": 1, "rate": 1, "feedback": 9, "depth": 10]),
    ])

    // FILTER R: four-pole synth filter with a high pass.
    static let filterR = module("danger.filterr", "fr", [
        p("Keys & Synths", "Smooth Four Pole", ["cutoff": 2200, "res": 2, "slope": 1, "output": 5]),
        p("Keys & Synths", "Resonant Pluck", ["cutoff": 1200, "res": 7, "slope": 1, "output": 6]),
        p("Keys & Synths", "Band Squeeze", ["cutoff": 4500, "res": 4, "highpass": 220, "slope": 0, "output": 6]),
        p("Bass", "Sub Focus", ["cutoff": 400, "res": 2, "highpass": 30, "slope": 1, "output": 6]),
        p("Drums", "Lo-Fi Drum Band", ["cutoff": 3500, "res": 3, "highpass": 200, "slope": 0, "output": 6]),
        p("Creative", "Radio Band", ["cutoff": 3500, "res": 4, "highpass": 450, "slope": 0, "output": 6]),
    ])

    // LFO FILTER: resonant filter swept by an LFO. WAVE triangle / sine / square / saw.
    static let lfoFilter = module("danger.lfofilter", "lf", [
        p("Keys & Synths", "Slow Pad Sweep", ["cutoff": 1200, "res": 4, "rate": 0.15, "depth": 60, "wave": 1]),
        p("Keys & Synths", "Wobble Bass", ["cutoff": 500, "res": 6, "rate": 3, "depth": 80, "wave": 1]),
        p("Keys & Synths", "Stepped Filter", ["cutoff": 900, "res": 5, "rate": 4, "depth": 70, "wave": 2]),
        p("Guitar", "Auto Filter Strum", ["cutoff": 1500, "res": 5, "rate": 1, "depth": 50, "wave": 0]),
        p("Drums", "Hat Filter Drift", ["cutoff": 4000, "res": 3, "rate": 0.5, "depth": 40, "wave": 1]),
        p("Creative", "Saw Rise", ["cutoff": 700, "res": 7, "rate": 2, "depth": 90, "wave": 3]),
    ])

    // WAH: inductor wah. MODE manual (POSITION is the pedal) / auto.
    static let wah = module("danger.wah", "wah", [
        p("Guitar", "Cocked Wah Mid", ["range": 5, "q": 6, "position": 5, "auto": 0, "output": 9]),
        p("Guitar", "Cocked Wah Bright", ["range": 5, "q": 6, "position": 7.5, "auto": 0]),
        p("Guitar", "Cocked Wah Dark", ["range": 5, "q": 7, "position": 2.5, "auto": 0]),
        p("Guitar", "Auto Wah Funk", ["range": 6, "q": 6, "position": 5, "auto": 1]),
        p("Keys & Synths", "Keys Nasal", ["range": 5, "q": 4, "position": 6, "auto": 0]),
        p("Bass", "Bass Wah", ["range": 3, "q": 5, "position": 4, "auto": 1]),
    ])
}
