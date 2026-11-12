// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - 500-series factory presets: EQ and CHANNEL STRIP (Catalog/ModuleFactoryPresets.swift has the rules)

extension ModuleFactoryPresets {
    static let toneShaping: [StockFactoryPreset] = eqComp + programEQ + soundImproved + toneControl + sculpt

    // EQ COMP: three-band EQ into a soft compressor. RELEASE in seconds.
    static let eqComp = module("danger.eqcomp", "eqc", [
        p("Vocals", "Vocal Polish", ["low": -2, "high": 3, "midfreq": 3000, "midgain": 1.5, "threshold": -18, "ratio": 3, "release": 0.4, "output": 2]),
        p("Vocals", "Smooth Vocal", ["low": -1, "high": 1.5, "midfreq": 400, "midgain": -2, "threshold": -20, "ratio": 2.5, "release": 0.8, "output": 2]),
        p("Drums", "Drum Punch", ["low": 3, "high": 2, "midfreq": 500, "midgain": -3, "threshold": -14, "ratio": 4, "release": 0.15, "output": -1.5]),
        p("Bass", "Bass Even", ["low": 2, "high": -1, "midfreq": 800, "midgain": 2, "threshold": -20, "ratio": 4, "release": 0.3, "output": -2]),
        p("Guitar", "Acoustic Sheen", ["low": -3, "high": 3, "midfreq": 2500, "midgain": 1, "threshold": -16, "ratio": 2.5, "release": 0.5, "output": 2]),
        p("Keys & Synths", "Piano Body", ["low": 1, "high": 1, "midfreq": 300, "midgain": -1.5, "threshold": -16, "ratio": 2.5, "release": 0.6, "output": 1.5]),
        p("Mix Bus", "Bus Glue", ["low": 1, "high": 1.5, "threshold": -10, "ratio": 2, "release": 0.6, "output": 1]),
    ])

    // PROGRAM EQ: passive program EQ. Boost and cut at the same low frequency for the tight-bottom trick.
    // LOW FREQ steps 20 / 30 / 60 / 100 Hz, HIGH FREQ and ATTEN FREQ 5k / 10k / 20k.
    static let programEQ = module("danger.programeq", "peq", [
        p("Vocals", "Vocal Air", ["highfreq": 1, "highboost": 4, "bandwidth": 3, "lowfreq": 3, "lowatten": 2]),
        p("Vocals", "Warm Vocal", ["lowfreq": 3, "lowboost": 2, "highfreq": 0, "highboost": 1.5, "bandwidth": 2, "attenfreq": 2, "highatten": 2]),
        p("Drums", "Kick Thump", ["lowfreq": 2, "lowboost": 5, "lowatten": 3, "highfreq": 0, "highboost": 2, "bandwidth": 2]),
        p("Bass", "Bass Weight", ["lowfreq": 1, "lowboost": 4, "lowatten": 2, "highfreq": 0, "highboost": 1]),
        p("Guitar", "Acoustic Open", ["lowfreq": 3, "lowatten": 2, "highfreq": 1, "highboost": 3, "bandwidth": 2]),
        p("Keys & Synths", "Dark Vintage Keys", ["lowfreq": 3, "lowboost": 2, "attenfreq": 0, "highatten": 4]),
        p("Mix Bus", "Bus Sheen", ["lowfreq": 2, "lowboost": 1.5, "highfreq": 1, "highboost": 2, "bandwidth": 3]),
        p("Master", "Master Air", ["lowfreq": 1, "lowboost": 1, "highfreq": 2, "highboost": 2.5, "bandwidth": 3.5]),
    ])

    // SOUND IMPROVED: exciter. PROCESS adds top detail, LO CONTOUR adds low definition.
    static let soundImproved = module("danger.soundimproved", "si", [
        p("Vocals", "Vocal Clarity", ["process": 5, "locontour": 1, "tune": 6, "output": -1]),
        p("Drums", "Drum Snap", ["process": 6, "locontour": 5, "tune": 4, "output": -2]),
        p("Bass", "Bass Definition", ["process": 3, "locontour": 7, "tune": 3, "output": -2]),
        p("Guitar", "Acoustic Detail", ["process": 5, "locontour": 1, "tune": 7, "output": -1]),
        p("Mix Bus", "Mix Brighten", ["process": 3, "locontour": 3, "tune": 5, "output": -1]),
        p("Podcast & Voice", "Voice Intelligibility", ["process": 6, "locontour": 2, "tune": 7, "output": -1]),
    ])

    // TONE CONTROL: clean bass / mid / treble.
    static let toneControl = module("danger.tonecontrol", "tone", [
        p("Mix Bus", "Smile Curve", ["bass": 3, "mid": -2, "treble": 3, "output": -2]),
        p("Mix Bus", "Warm Up", ["bass": 2, "mid": 1, "treble": -2, "output": -1]),
        p("Vocals", "Presence Lift", ["bass": -2, "mid": 2, "treble": 2, "output": -1]),
        p("Drums", "Drum Sparkle", ["bass": 1, "mid": -2, "treble": 4, "output": -1]),
        p("Bass", "Bass Body", ["bass": 4, "mid": 1, "treble": -3, "output": -2]),
        p("Keys & Synths", "Thin Out Pad", ["bass": -6, "mid": -1, "treble": 1, "output": 1]),
        p("Creative", "Telephone Band", ["bass": -12, "mid": 6, "treble": -10, "output": 0]),
    ])

    // SCULPT: four-band EQ. HF / LF switch between shelf and bell.
    static let sculpt = module("danger.sculpt", "sculpt", [
        p("Vocals", "Vocal Presence", ["lf.freq": 80, "lf.gain": -4, "lm.freq": 300, "lm.gain": -2.5, "hm.freq": 2800, "hm.gain": 2.5, "hf.freq": 10000, "hf.gain": 3]),
        p("Vocals", "Rap Vocal Forward", ["lf.freq": 100, "lf.gain": -5, "lm.freq": 400, "lm.gain": -3, "hm.freq": 2200, "hm.gain": 3.5, "hf.freq": 8000, "hf.gain": 2]),
        p("Drums", "Kick Shape", ["lf.freq": 60, "lf.gain": 4, "lf.shelf": 0, "lm.freq": 350, "lm.gain": -5, "hm.freq": 2800, "hm.gain": 4]),
        p("Drums", "Snare Body & Crack", ["lf.freq": 80, "lf.gain": -3, "lm.freq": 220, "lm.gain": 3, "hm.freq": 1000, "hm.gain": -2, "hf.freq": 6000, "hf.gain": 3, "hf.shelf": 0]),
        p("Drums", "Overhead Shine", ["lf.freq": 120, "lf.gain": -6, "lm.freq": 500, "lm.gain": -2, "hf.freq": 10000, "hf.gain": 3]),
        p("Bass", "Bass Growl", ["lf.freq": 60, "lf.gain": 2, "lm.freq": 250, "lm.gain": -2, "hm.freq": 900, "hm.gain": 3]),
        p("Guitar", "Guitar Cut Through", ["lf.freq": 100, "lf.gain": -4, "lm.freq": 400, "lm.gain": -2, "hm.freq": 2000, "hm.gain": 2.5, "hf.freq": 7000, "hf.gain": -1.5]),
        p("Keys & Synths", "Synth Bass Weight", ["lf.freq": 50, "lf.gain": 3, "lm.freq": 300, "lm.gain": -2, "hm.freq": 1200, "hm.gain": 1.5]),
        p("Mix Bus", "Bus Mud Cut", ["lm.freq": 300, "lm.gain": -2, "hf.freq": 12000, "hf.gain": 1.5]),
    ])
}
