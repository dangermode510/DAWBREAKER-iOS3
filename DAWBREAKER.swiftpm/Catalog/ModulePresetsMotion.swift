// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - 500-series factory presets: MODULATION (Catalog/ModuleFactoryPresets.swift has the rules)

extension ModuleFactoryPresets {
    static let motion: [StockFactoryPreset] = amMod + autoPan + chorus + chorusOne + ensemble + flanger + fmMod + multiChorus
        + optoTremolo + phazer90 + phazer10 + rotary + smallPhazer + slicer + tremolo

    // AM MODULATION: AM = tremolo-like level movement at RATE; RING = ring modulation at CARRIER.
    static let amMod = module("danger.ammod", "am", [
        p("Keys & Synths", "Shimmer Tremble", ["mode": 0, "rate": 6, "depth": 40, "spread": 50]),
        p("Guitar", "Choppy AM", ["mode": 0, "rate": 8, "depth": 80, "spread": 0]),
        p("Keys & Synths", "Bell Ring", ["mode": 1, "carrier": 1200, "depth": 45, "spread": 30, "output": 4]),
        p("Creative", "Ring Metal", ["mode": 1, "carrier": 440, "depth": 70, "spread": 20, "output": 5]),
        p("Creative", "Robot Voice", ["mode": 1, "carrier": 90, "depth": 100, "spread": 0, "output": 3]),
        p("Creative", "Slow Pulse", ["mode": 0, "rate": 2, "depth": 60, "spread": 80]),
    ])

    // AUTO PAN: RATE in Hz, SHAPE from sine to square, PHASE between sides.
    static let autoPan = module("danger.autopan", "ap", [
        p("Keys & Synths", "Gentle Swirl", ["rate": 0.3, "depth": 40, "shape": 0]),
        p("Keys & Synths", "Wide Ping Pong", ["rate": 2, "depth": 100, "shape": 80]),
        p("Guitar", "Slow Drift", ["rate": 0.12, "depth": 60, "shape": 0]),
        p("Drums", "Hat Motion", ["rate": 1.5, "depth": 50, "shape": 20]),
        p("Vocals", "Backing Vocal Spread", ["rate": 0.2, "depth": 35, "shape": 0]),
        p("Creative", "Spinning Rotor", ["rate": 8, "depth": 100, "shape": 50]),
    ])

    // CHORUS: stereo digital chorus.
    static let chorus = module("danger.chorus", "ch", [
        p("Guitar", "Clean Shimmer", ["rate": 0.8, "depth": 45, "delay": 8, "feedback": 0, "width": 100]),
        p("Vocals", "Vocal Double", ["rate": 0.3, "depth": 20, "delay": 18, "feedback": 0, "width": 100]),
        p("Bass", "Bass Chorus", ["rate": 0.6, "depth": 35, "delay": 6, "feedback": 0, "width": 60]),
        p("Keys & Synths", "Pad Wide", ["rate": 0.4, "depth": 60, "delay": 12, "feedback": 10, "width": 100]),
        p("Keys & Synths", "Lush Eighties", ["rate": 1.2, "depth": 70, "delay": 10, "feedback": 20, "width": 100]),
        p("Creative", "Seasick", ["rate": 4, "depth": 90, "delay": 15, "feedback": 40, "width": 100]),
    ])

    // CHORUS-1: the 70s ensemble. LEVEL high = louder, brighter.
    static let chorusOne = module("danger.chorus1", "c1", [
        p("Guitar", "Classic Chorus", ["input": 5, "intensity": 5, "vibrate": 3, "vibdepth": 4, "mode": 0]),
        p("Guitar", "Deep Chorus", ["input": 5, "intensity": 8, "vibrate": 2, "vibdepth": 7, "mode": 0]),
        p("Guitar", "Vibrato Warble", ["input": 5, "intensity": 6, "vibrate": 6, "vibdepth": 5, "mode": 1]),
        p("Keys & Synths", "Subtle Keys", ["input": 5, "intensity": 3, "vibrate": 3, "vibdepth": 3, "mode": 0]),
        p("Bass", "Fretless Chorus", ["input": 5, "intensity": 4, "vibrate": 2, "vibdepth": 4, "mode": 0]),
        p("Vocals", "Vocal Width", ["input": 5, "intensity": 3, "vibrate": 1.5, "vibdepth": 2.5, "mode": 0]),
    ])

    // ENSEMBLE: string-machine ensemble.
    static let ensemble = module("danger.stringensemble", "ens", [
        p("Keys & Synths", "String Machine", ["rate": 5, "depth": 6, "voice": 7, "drive": 2, "presence": 5, "mode": 0]),
        p("Keys & Synths", "Lush Pad", ["rate": 4, "depth": 8, "voice": 8, "drive": 1, "presence": 4, "mode": 0]),
        p("Keys & Synths", "Organ Wash", ["rate": 6, "depth": 5, "voice": 6, "drive": 3, "presence": 6, "mode": 0]),
        p("Keys & Synths", "Bright Chorus", ["rate": 4, "depth": 5, "voice": 5, "drive": 1, "presence": 7, "mode": 1]),
        p("Guitar", "Subtle Width", ["rate": 3, "depth": 3, "voice": 4, "drive": 0, "presence": 5, "mode": 1]),
        p("Vocals", "Ensemble Backing", ["rate": 3, "depth": 4, "voice": 6, "drive": 0, "presence": 6, "mode": 0]),
    ])

    // FLANGER: FEEDBACK sign and POLARITY set hollow (−) or metallic (+).
    static let flanger = module("danger.flanger", "fl", [
        p("Guitar", "Jet Sweep", ["rate": 0.2, "depth": 80, "delay": 3, "feedback": 70, "polarity": 1]),
        p("Guitar", "Subtle Flange", ["rate": 0.4, "depth": 35, "delay": 2, "feedback": 20, "polarity": 1]),
        p("Keys & Synths", "Hollow Sweep", ["rate": 0.3, "depth": 60, "delay": 2.5, "feedback": -60, "polarity": 0, "output": 4]),
        p("Drums", "Drum Bus Flange", ["rate": 0.15, "depth": 50, "delay": 1.5, "feedback": 40, "polarity": 1]),
        p("Vocals", "Vocal Through-Zero", ["rate": 0.25, "depth": 40, "delay": 0.5, "feedback": 10, "polarity": 0, "output": 5.5]),
        p("Creative", "Metallic Comb", ["rate": 0.1, "depth": 20, "delay": 8, "feedback": 90, "polarity": 1, "output": 1.5]),
    ])

    // FM MODULATION: pitch moved at MOD RATE by INDEX.
    static let fmMod = module("danger.fmmod", "fm", [
        p("Keys & Synths", "Light Vibrato", ["modrate": 5, "index": 0.5, "spread": 20, "wave": 0]),
        p("Keys & Synths", "Wide Warble", ["modrate": 3, "index": 1.5, "spread": 70, "wave": 1]),
        p("Guitar", "Tape Wobble", ["modrate": 0.8, "index": 1, "spread": 30, "wave": 0]),
        p("Creative", "Sci-Fi Warble", ["modrate": 12, "index": 4, "spread": 50, "wave": 0]),
        p("Creative", "Square Trill", ["modrate": 6, "index": 3, "spread": 0, "wave": 2]),
        p("Creative", "Ramp Siren", ["modrate": 1.5, "index": 6, "spread": 40, "wave": 3]),
    ])

    // MULTI CHORUS: up to sixteen voices.
    static let multiChorus = module("danger.multichorus", "mc", [
        p("Keys & Synths", "Unison Thickener", ["voices": 8, "rate": 0.5, "depth": 30, "delay": 10, "detune": 20, "width": 100]),
        p("Keys & Synths", "Pad Ocean", ["voices": 12, "rate": 0.3, "depth": 60, "delay": 20, "detune": 25, "width": 100, "output": -4.5]),
        p("Keys & Synths", "Massive Unison", ["voices": 16, "rate": 0.6, "depth": 45, "delay": 15, "detune": 40, "width": 100, "output": -3]),
        p("Vocals", "Vocal Choir", ["voices": 6, "rate": 0.4, "depth": 25, "delay": 22, "detune": 12, "width": 100]),
        p("Guitar", "Twelve-String Shimmer", ["voices": 2, "rate": 0.5, "depth": 15, "delay": 8, "detune": 8, "width": 80]),
        p("Bass", "Bass Width (Mono Lows)", ["voices": 2, "rate": 0.4, "depth": 20, "delay": 6, "detune": 6, "width": 50]),
    ])

    // OPTO TREMOLO: photocell tremolo. SHAPE from smooth to choppy.
    static let optoTremolo = module("danger.optotremolo", "ot", [
        p("Guitar", "Surf Shimmer", ["rate": 7, "depth": 60, "shape": 2]),
        p("Guitar", "Slow Swell", ["rate": 2, "depth": 50, "shape": 0]),
        p("Guitar", "Fast Throb", ["rate": 12, "depth": 70, "shape": 3]),
        p("Keys & Synths", "Keys Pulse", ["rate": 5, "depth": 40, "shape": 1]),
        p("Keys & Synths", "Choppy Square", ["rate": 6, "depth": 90, "shape": 10, "output": 4]),
        p("Vocals", "Gentle Wave", ["rate": 3, "depth": 25, "shape": 0]),
    ])

    // PHAZER 90: one-knob phaser. SCRIPT is the smoother, BLOCK the deeper.
    static let phazer90 = module("danger.phazer90", "p90", [
        p("Guitar", "Slow Swirl", ["speed": 2, "script": 0]),
        p("Guitar", "Funk Phase", ["speed": 5, "script": 0]),
        p("Guitar", "Fast Warble", ["speed": 8, "script": 1]),
        p("Guitar", "Deep Block", ["speed": 3, "script": 1]),
        p("Keys & Synths", "Ambient Keys", ["speed": 1.5, "script": 0]),
        p("Vocals", "Vocal Sweep", ["speed": 3, "script": 0]),
    ])

    // PHAZER 10: two to ten stages. MODE wide / classic / vintage / resonant.
    static let phazer10 = module("danger.phazer10", "p10", [
        p("Keys & Synths", "Electric Piano Phase", ["speed": 3, "intensity": 5, "stages": 4, "mode": 1]),
        p("Keys & Synths", "Pad Wide Phase", ["speed": 1.5, "intensity": 7, "stages": 8, "mode": 0]),
        p("Guitar", "Vintage Four Stage", ["speed": 4, "intensity": 6, "stages": 4, "mode": 2]),
        p("Guitar", "Resonant Ten Stage", ["speed": 2.5, "intensity": 8, "stages": 10, "mode": 3]),
        p("Drums", "Hi-Hat Phase", ["speed": 2, "intensity": 5, "stages": 6, "mode": 1, "output": 7]),
        p("Creative", "Liquid Space", ["speed": 1, "intensity": 10, "stages": 10, "mode": 3]),
    ])

    // ROTARY SPEAKER: SPEED slow / fast / stop, DRIVE on the amp.
    static let rotary = module("danger.rotary", "rot", [
        p("Keys & Synths", "Organ Slow", ["slow": 4, "fast": 6, "accel": 5, "speed": 0, "drive": 0]),
        p("Keys & Synths", "Organ Fast", ["slow": 4, "fast": 6, "accel": 5, "speed": 1, "drive": 0]),
        p("Keys & Synths", "Driven Rock Organ", ["slow": 4, "fast": 7, "accel": 6, "speed": 1, "drive": 1]),
        p("Keys & Synths", "Keys Chorale", ["slow": 3, "fast": 5, "accel": 3, "speed": 0, "drive": 0, "balance": -0.3]),
        p("Guitar", "Guitar Rotary", ["slow": 5, "fast": 7, "accel": 4, "speed": 0, "drive": 0, "balance": 0.3]),
        p("Vocals", "Vocal Rotary", ["slow": 4, "fast": 6, "accel": 4, "speed": 0, "drive": 0, "balance": 0.2]),
    ])

    // SMALL PHAZER: COLOR I is the subtle one, II the deeper.
    static let smallPhazer = module("danger.smallphazer", "sp", [
        p("Guitar", "Slow Phase", ["rate": 0.4, "color": 0]),
        p("Guitar", "Deep Phase", ["rate": 0.8, "color": 1]),
        p("Keys & Synths", "Keys Movement", ["rate": 0.25, "color": 0]),
        p("Keys & Synths", "Fast Swirl", ["rate": 4, "color": 1]),
        p("Drums", "Break Phase", ["rate": 0.15, "color": 1]),
    ])

    // SLICER: rhythmic gate at the song's tempo. PATTERN 1 … 8, RATE 1/1 … 1/64.
    static let slicer = module("danger.slicer", "sl", [
        p("Keys & Synths", "Sixteenth Gate", ["pattern": 0, "rate": 4, "depth": 100, "duty": 50, "attack": 2]),
        p("Keys & Synths", "Eighth Pump", ["pattern": 0, "rate": 3, "depth": 80, "duty": 60, "attack": 20]),
        p("Keys & Synths", "Trance Gate", ["pattern": 3, "rate": 4, "depth": 100, "duty": 45, "attack": 1]),
        p("Vocals", "Vocal Stutter", ["pattern": 5, "rate": 5, "depth": 100, "duty": 50, "attack": 1, "output": 5.5]),
        p("Guitar", "Soft Pulse", ["pattern": 0, "rate": 3, "depth": 50, "duty": 50, "attack": 40]),
        p("Creative", "Half-Time Chop", ["pattern": 2, "rate": 2, "depth": 100, "duty": 70, "attack": 3, "output": 3]),
    ])

    // TREMOLO: STEREO moves the sides against each other.
    static let tremolo = module("danger.tremolo", "tr", [
        p("Guitar", "Classic Tremolo", ["rate": 5, "depth": 55, "shape": 2]),
        p("Guitar", "Slow Throb", ["rate": 2.5, "depth": 70, "shape": 0, "output": 4]),
        p("Keys & Synths", "Stereo Keys Wobble", ["rate": 4, "depth": 45, "shape": 0, "stereo": 1, "phase": 180]),
        p("Keys & Synths", "Square Chop", ["rate": 6, "depth": 90, "shape": 10]),
        p("Vocals", "Vocal Flutter", ["rate": 7, "depth": 25, "shape": 0]),
        p("Creative", "Helicopter", ["rate": 10, "depth": 100, "shape": 7, "stereo": 1, "phase": 90, "output": 3.5]),
    ])
}
