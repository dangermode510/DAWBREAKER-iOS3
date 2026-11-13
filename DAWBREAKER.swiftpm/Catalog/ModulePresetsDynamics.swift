// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - 500-series factory presets: DYNAMICS (Catalog/ModuleFactoryPresets.swift has the rules)

extension ModuleFactoryPresets {
    static let dynamics: [StockFactoryPreset] = black76 + press + glue + fast + glow + bandPress + brick + transient + silence + sibil + desk + master

    // BLACK 76: INPUT sets how hard it works, OUTPUT makes the level back up. Ratio steps 4 / 8 / 12 / 20.
    static let black76 = module("danger.black76", "b76", [
        p("Vocals", "Vocal Leveler", ["input": 10, "output": 4, "attack": 0.45, "release": 400, "ratio": 0]),
        p("Vocals", "Rap Vocal Pin", ["input": 16, "output": -0.5, "attack": 0.2, "release": 150, "ratio": 1]),
        p("Vocals", "Peak Catcher", ["input": 5, "output": 4.5, "attack": 0.05, "release": 200, "ratio": 3]),
        p("Drums", "Snare Snap", ["input": 12, "output": 1.5, "attack": 0.8, "release": 90, "ratio": 0]),
        p("Drums", "Room Crush", ["input": 26, "output": 0.5, "attack": 0.02, "release": 60, "ratio": 3]),
        p("Drums", "Kick Attack", ["input": 10, "output": 2.5, "attack": 0.8, "release": 120, "ratio": 1]),
        p("Bass", "Bass Grip", ["input": 12, "output": 4.5, "attack": 0.5, "release": 450, "ratio": 1]),
        p("Guitar", "Clean Guitar Sustain", ["input": 14, "output": 3.5, "attack": 0.3, "release": 700, "ratio": 0]),
        p("Keys & Synths", "Piano Even", ["input": 7, "output": 5, "attack": 0.6, "release": 600, "ratio": 0]),
    ])

    // PRESS: VCA. INPUT drives it into the ratio; MIX blends the dry signal back (parallel).
    static let press = module("danger.press", "press", ownMix: true, [
        p("Drums", "Drum Bus Snap", ["input": 6, "output": 1, "attack": 3, "release": 100, "ratio": 1]),
        p("Drums", "Parallel Drum Smash", ["input": 14, "output": -4, "attack": 0.5, "release": 60, "ratio": 3, "mix": 40]),
        p("Drums", "Kick Tight", ["input": 8, "output": 0.5, "attack": 6, "release": 80, "ratio": 2]),
        p("Bass", "Bass Even", ["input": 8, "output": 2, "attack": 2, "release": 200, "ratio": 1]),
        p("Vocals", "Vocal Control", ["input": 6, "output": 3, "attack": 1, "release": 180, "ratio": 1]),
        p("Mix Bus", "Gentle Bus", ["input": 3, "output": -1, "attack": 10, "release": 300, "ratio": 0]),
        p("Keys & Synths", "Synth Pump", ["input": 12, "output": 5, "attack": 0.3, "release": 250, "ratio": 2]),
    ])

    // GLUE: bus compressor. AUTO release follows the music; off, RELEASE (s) holds.
    static let glue = module("danger.glue", "glue", ownMix: true, [
        p("Mix Bus", "Mix Bus Glue", ["threshold": -8, "ratio": 2, "attack": 30, "release": 0.6, "schpf": 90, "makeup": 2, "auto": 1]),
        p("Mix Bus", "Tight Bus", ["threshold": -10, "ratio": 4, "attack": 10, "release": 0.3, "schpf": 60, "makeup": 0, "auto": 0]),
        p("Drums", "Drum Bus Glue", ["threshold": -12, "ratio": 4, "attack": 10, "release": 0.1, "schpf": 60, "makeup": 0, "auto": 0]),
        p("Drums", "Parallel Drum Squash", ["threshold": -18, "ratio": 10, "attack": 0.1, "release": 0.1, "makeup": 8, "mix": 35, "auto": 0]),
        p("Vocals", "Vocal Bus Glue", ["threshold": -10, "ratio": 2, "attack": 30, "release": 0.3, "schpf": 120, "makeup": 2, "auto": 1]),
        p("Keys & Synths", "Pad Smooth", ["threshold": -12, "ratio": 1.5, "attack": 30, "release": 1.2, "makeup": 2, "auto": 0]),
        p("Master", "Master Touch", ["threshold": -6, "ratio": 1.5, "attack": 30, "release": 0.6, "schpf": 120, "makeup": 1, "auto": 1]),
    ])

    // FAST: FET. INPUT drives it, OUTPUT makes up, HPF keeps lows out of the detector.
    static let fast = module("danger.fast", "fast", ownMix: true, [
        p("Vocals", "Vocal Bite", ["input": 10, "output": -6, "attack": 0.8, "release": 2, "ratio": 0, "hpf": 120]),
        p("Vocals", "Aggressive Vocal", ["input": 16, "output": -9, "attack": 0.3, "release": 1.2, "ratio": 1, "hpf": 150]),
        p("Drums", "Room Smash", ["input": 20, "output": -10, "attack": 0.1, "release": 0.5, "ratio": 3, "hpf": 60, "mix": 50]),
        p("Drums", "Snare Crack", ["input": 10, "output": -8.5, "attack": 4, "release": 0.8, "ratio": 1, "hpf": 100]),
        p("Bass", "Bass Lock", ["input": 12, "output": -6, "attack": 1.5, "release": 3, "ratio": 1, "hpf": 60]),
        p("Guitar", "Acoustic Strum", ["input": 8, "output": -4, "attack": 2, "release": 2.5, "ratio": 0, "hpf": 100]),
        p("Mix Bus", "Parallel Bus Punch", ["input": 14, "output": -6, "attack": 3, "release": 1, "ratio": 2, "hpf": 120, "mix": 30]),
    ])

    // GLOW: optical. PEAK REDUCTION is how far it pulls down, GAIN brings it back.
    static let glow = module("danger.glow", "glow", ownMix: true, [
        p("Vocals", "Smooth Vocal", ["peak": 18, "gain": 12, "mode": 0]),
        p("Vocals", "Velvet Leveler", ["peak": 25, "gain": 16, "mode": 0]),
        p("Bass", "Round Bass", ["peak": 22, "gain": 14, "mode": 0]),
        p("Bass", "Bass Limit", ["peak": 20, "gain": 13, "mode": 1]),
        p("Keys & Synths", "Piano Glow", ["peak": 14, "gain": 9, "mode": 0]),
        p("Mix Bus", "Gentle Leveling", ["peak": 10, "gain": 10, "mode": 0]),
        p("Drums", "Parallel Drum Glow", ["peak": 32, "gain": 22, "mode": 1, "mix": 40]),
    ])

    // BANDPRESS: three bands, each with its own threshold.
    static let bandPress = module("danger.bandpress", "bandpress", [
        p("Master", "Master Three Band", ["lowx": 120, "highx": 4000, "lowt": -12, "midt": -14, "hight": -16, "ratio": 2, "release": 200, "output": 1.5]),
        p("Mix Bus", "Tame The Lows", ["lowx": 150, "highx": 6000, "lowt": -20, "midt": -6, "hight": -6, "ratio": 3, "release": 150, "output": 1]),
        p("Vocals", "Vocal De-Mud", ["lowx": 300, "highx": 5000, "lowt": -22, "midt": -10, "hight": -18, "ratio": 3, "release": 120, "output": 1]),
        p("Drums", "Drum Bus Even", ["lowx": 100, "highx": 3000, "lowt": -14, "midt": -16, "hight": -14, "ratio": 3, "release": 100, "output": 2]),
        p("Bass", "Bass Tighten", ["lowx": 80, "highx": 1500, "lowt": -18, "midt": -12, "hight": -8, "ratio": 4, "release": 150, "output": 1.5]),
        p("Keys & Synths", "Harsh Top Control", ["lowx": 200, "highx": 3000, "lowt": -4, "midt": -6, "hight": -22, "ratio": 3, "release": 80, "output": 0.5]),
    ])

    // BRICK: brickwall limiter. GAIN pushes into the CEILING.
    static let brick = module("danger.brick", "brick", [
        p("Master", "Streaming Safe", ["ceiling": -1, "gain": 4, "release": 120]),
        p("Master", "Loud Master", ["ceiling": -0.3, "gain": 8, "release": 60]),
        p("Master", "Transparent Peak Catch", ["ceiling": -0.5, "gain": 2, "release": 200]),
        p("Drums", "Drum Bus Limit", ["ceiling": -1, "gain": 6, "release": 30]),
        p("Mix Bus", "Safety Ceiling", ["ceiling": -3, "gain": 0, "release": 150]),
        p("Bass", "808 Level Lock", ["ceiling": -2, "gain": 5, "release": 80]),
    ])

    // TRANSIENT: attack and sustain, ±100 %.
    static let transient = module("danger.transient", "transient", [
        p("Drums", "Punchy Kick", ["attack": 45, "sustain": -15]),
        p("Drums", "Snare Crack", ["attack": 60, "sustain": 0]),
        p("Drums", "Tight Room", ["attack": 10, "sustain": -50]),
        p("Drums", "Big Room Sustain", ["attack": -10, "sustain": 50, "output": -2]),
        p("Bass", "Bass Pluck", ["attack": 35, "sustain": -10]),
        p("Guitar", "Soften Pick", ["attack": -40, "sustain": 10]),
        p("Keys & Synths", "Piano Hammer", ["attack": 30, "sustain": 5]),
    ])

    // SILENCE: gate / expander.
    static let silence = module("danger.silence", "silence", [
        p("Drums", "Tom Gate", ["threshold": -32, "range": -40, "attack": 0.5, "hold": 80, "release": 200]),
        p("Drums", "Kick Gate Tight", ["threshold": -28, "range": -60, "attack": 0.2, "hold": 30, "release": 60]),
        p("Drums", "Snare Gate", ["threshold": -26, "range": -30, "attack": 0.3, "hold": 50, "release": 120]),
        p("Vocals", "Vocal Breath Duck", ["threshold": -48, "range": -12, "attack": 2, "hold": 60, "release": 250]),
        p("Guitar", "Amp Hiss Gate", ["threshold": -55, "range": -40, "attack": 1, "hold": 40, "release": 150]),
        p("Podcast & Voice", "Room Noise Expander", ["threshold": -50, "range": -18, "attack": 3, "hold": 120, "release": 400]),
        p("Creative", "Hard Chop", ["threshold": -20, "range": -80, "attack": 0.1, "hold": 10, "release": 10]),
    ])

    // SIBIL: de-esser.
    static let sibil = module("danger.sibil", "sibil", [
        p("Vocals", "Female Vocal De-Ess", ["frequency": 7500, "threshold": -24, "range": 8]),
        p("Vocals", "Male Vocal De-Ess", ["frequency": 5500, "threshold": -24, "range": 8]),
        p("Vocals", "Hard De-Ess", ["frequency": 6500, "threshold": -30, "range": 14]),
        p("Vocals", "Air Safe Split", ["frequency": 8000, "threshold": -26, "range": 6, "split": 1]),
        p("Drums", "Cymbal Tamer", ["frequency": 9000, "threshold": -26, "range": 6, "split": 1]),
        p("Podcast & Voice", "Spoken Word", ["frequency": 6000, "threshold": -22, "range": 10]),
    ])

    // DESK: channel strip. EQ, gate and compressor in one.
    static let desk = module("danger.desk", "desk", [
        p("Vocals", "Lead Vocal Strip", ["hpf": 90, "lmf.gain": -2.5, "lmf.freq": 300, "hmf.gain": 2, "hmf.freq": 3200, "hf.gain": 3, "hf.freq": 12000,
                                         "comp.in": 1, "comp.thresh": -18, "comp.ratio": 3, "comp.attack": 5, "comp.release": 250, "output": 3]),
        p("Vocals", "Backing Vocal Strip", ["hpf": 150, "lmf.gain": -3, "lmf.freq": 400, "hf.gain": 2, "lpf": 15000,
                                            "comp.in": 1, "comp.thresh": -20, "comp.ratio": 4, "comp.attack": 3, "comp.release": 200, "output": 3]),
        p("Drums", "Kick Strip", ["lf.gain": 4, "lf.freq": 60, "lmf.gain": -5, "lmf.freq": 350, "lmf.q": 1, "hmf.gain": 4, "hmf.freq": 3500,
                                  "gate.in": 1, "gate.thresh": -30, "gate.range": 30, "comp.in": 1, "comp.thresh": -14, "comp.ratio": 4, "comp.attack": 10, "comp.release": 150, "output": -1.5]),
        p("Drums", "Snare Strip", ["hpf": 80, "lmf.gain": 2, "lmf.freq": 200, "hmf.gain": -2, "hmf.freq": 900, "hf.gain": 3, "hf.freq": 8000,
                                   "gate.in": 1, "gate.thresh": -28, "gate.range": 20, "comp.in": 1, "comp.thresh": -16, "comp.ratio": 4, "comp.attack": 5, "comp.release": 150, "output": 2]),
        p("Bass", "Bass Strip", ["hpf": 30, "lf.gain": 2, "lf.freq": 80, "lmf.gain": -2, "lmf.freq": 250, "hmf.gain": 2.5, "hmf.freq": 900,
                                 "comp.in": 1, "comp.thresh": -18, "comp.ratio": 4, "comp.attack": 10, "comp.release": 300, "output": 3]),
        p("Guitar", "Electric Guitar Strip", ["hpf": 90, "lpf": 11000, "lmf.gain": -2, "lmf.freq": 400, "hmf.gain": 2, "hmf.freq": 2500,
                                              "comp.in": 1, "comp.thresh": -12, "comp.ratio": 2, "comp.attack": 10, "comp.release": 300, "output": 4]),
        p("Guitar", "Acoustic Guitar Strip", ["hpf": 80, "lmf.gain": -3, "lmf.freq": 220, "hmf.gain": -1.5, "hmf.freq": 1000, "hf.gain": 3, "hf.freq": 10000,
                                              "comp.in": 1, "comp.thresh": -18, "comp.ratio": 3, "comp.attack": 10, "comp.release": 250, "output": 2]),
        p("Keys & Synths", "Piano Strip", ["hpf": 40, "lmf.gain": -2, "lmf.freq": 300, "hf.gain": 2, "hf.freq": 10000,
                                           "comp.in": 1, "comp.thresh": -14, "comp.ratio": 2, "comp.attack": 15, "comp.release": 400, "output": 1]),
        p("Podcast & Voice", "Broadcast Voice", ["hpf": 80, "lf.gain": 2, "lf.freq": 120, "lmf.gain": -3, "lmf.freq": 400, "hmf.gain": 3, "hmf.freq": 3000,
                                                 "gate.in": 1, "gate.thresh": -50, "gate.range": 12, "comp.in": 1, "comp.thresh": -22, "comp.ratio": 4, "comp.attack": 5, "comp.release": 200, "output": 4]),
    ])

    // MASTER: glue, width, air and a limiter in one module.
    static let master = module("danger.master", "master", [
        p("Master", "Clean Finish", ["glue": 2, "width": 100, "air": 1, "ceiling": -1, "loudness": 2]),
        p("Master", "Streaming Ready", ["glue": 3, "width": 105, "air": 1.5, "ceiling": -1, "loudness": 4]),
        p("Master", "Loud & Wide", ["glue": 5, "width": 125, "air": 2.5, "ceiling": -0.3, "loudness": 7]),
        p("Master", "Warm & Dense", ["glue": 6, "width": 95, "air": 0.5, "ceiling": -0.5, "loudness": 5]),
        p("Master", "Bright Pop", ["glue": 4, "width": 115, "air": 4, "ceiling": -0.5, "loudness": 6]),
        p("Master", "Demo Quick Master", ["glue": 3, "width": 100, "air": 2, "ceiling": -0.5, "loudness": 3]),
        p("Mix Bus", "Bus Polish", ["glue": 3, "width": 110, "air": 1.5, "ceiling": -3, "loudness": 0]),
    ])
}
