// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - 500-series factory presets: AMPS, SATURATION, DISTORTION (Catalog/ModuleFactoryPresets.swift has the rules)

extension ModuleFactoryPresets {
    static let color: [StockFactoryPreset] = britishLead + cabinet + flexiAmp + jazzAmp + preAmp + bassHead
        + digitalDistortion + phonograph + tapeCassette + distortion + loFi + satX + edge + over + crush + reel

    // BRITISH TUBE LEAD: INPUT LOW is the cleaner, quieter input.
    static let britishLead = module("danger.britishlead", "btl", [
        p("Guitar", "Edge of Breakup", ["gain": 2.5, "treble": 6, "middle": 5, "bass": 5, "presence": 5, "master": 3, "input": 0]),
        p("Guitar", "Crunch Rhythm", ["gain": 4.5, "treble": 6, "middle": 6, "bass": 5, "presence": 5, "master": 3]),
        p("Guitar", "Classic Rock Lead", ["gain": 7.5, "treble": 6.5, "middle": 7, "bass": 4.5, "presence": 6, "master": 2.5]),
        p("Guitar", "Hot Lead", ["gain": 10, "treble": 6, "middle": 7.5, "bass": 4, "presence": 7, "master": 2.5]),
        p("Guitar", "Scooped Rhythm", ["gain": 8, "treble": 7, "middle": 2.5, "bass": 7, "presence": 6, "master": 3]),
        p("Bass", "Driven Bass", ["gain": 5, "treble": 4, "middle": 6, "bass": 7, "presence": 3, "master": 3, "input": 0]),
        p("Keys & Synths", "Dirty Keys", ["gain": 3.5, "treble": 5, "middle": 6, "bass": 4, "presence": 4, "master": 3, "input": 0]),
    ])

    // CABINET: CAB 1×12 open / 2×12 open / 4×12 closed / 1×15 bass; MIC dynamic / condenser / ribbon.
    static let cabinet = module("danger.cabinet", "cab", [
        p("Guitar", "4x12 Tight Dynamic", ["cab": 2, "mic": 0, "position": 25, "distance": 0.8, "lowcut": 80, "highcut": 9000, "room": 10]),
        p("Guitar", "4x12 Ribbon Dark", ["cab": 2, "mic": 2, "position": 40, "distance": 1.2, "lowcut": 70, "highcut": 8000, "room": 15]),
        p("Guitar", "2x12 Open Clean", ["cab": 1, "mic": 1, "position": 35, "distance": 1.5, "lowcut": 70, "highcut": 12000, "room": 25, "stereo": 1]),
        p("Guitar", "1x12 Small Combo", ["cab": 0, "mic": 0, "position": 20, "distance": 0.7, "lowcut": 90, "highcut": 8000, "room": 20]),
        p("Guitar", "Wide Room Mic", ["cab": 1, "mic": 1, "position": 50, "distance": 4, "lowcut": 80, "highcut": 11000, "room": 60, "stereo": 1]),
        p("Bass", "1x15 Bass Cab", ["cab": 3, "mic": 0, "position": 30, "distance": 1, "lowcut": 35, "highcut": 6000, "room": 10, "level": -6]),
        p("Creative", "Small Radio Speaker", ["cab": 0, "mic": 0, "position": 80, "distance": 0.5, "lowcut": 200, "highcut": 5000, "room": 5, "level": 3.5]),
    ])

    // FLEXI AMP: VOICE clean / crunch / lead.
    static let flexiAmp = module("danger.flexiamp", "flexi", [
        p("Guitar", "Sparkle Clean", ["voice": 0, "gain": 7, "bass": 5, "mid": 4.5, "treble": 7, "presence": 6, "master": 10]),
        p("Guitar", "Funk Clean", ["voice": 0, "gain": 8, "bass": 4, "mid": 6, "treble": 7.5, "presence": 6.5, "master": 10]),
        p("Guitar", "Blues Crunch", ["voice": 1, "gain": 5, "bass": 5, "mid": 6.5, "treble": 6, "presence": 5, "master": 5]),
        p("Guitar", "Indie Crunch", ["voice": 1, "gain": 7, "bass": 4.5, "mid": 5.5, "treble": 6.5, "presence": 6, "master": 3]),
        p("Guitar", "Smooth Lead", ["voice": 2, "gain": 6, "bass": 5, "mid": 7, "treble": 5, "presence": 4.5, "master": 3]),
        p("Guitar", "High Gain Lead", ["voice": 2, "gain": 9, "bass": 6, "mid": 4, "treble": 6.5, "presence": 6.5, "master": 3]),
        p("Keys & Synths", "Keys Grit", ["voice": 1, "gain": 3.5, "bass": 5, "mid": 5, "treble": 5, "presence": 4, "master": 5]),
    ])

    // JAZZ AMP 120: clean combo with chorus / vibrato and reverb.
    static let jazzAmp = module("danger.jazzamp", "jazz", [
        p("Guitar", "Jazz Clean", ["volume": 6, "treble": 4, "middle": 5, "bass": 6, "depth": 0, "reverb": 2]),
        p("Guitar", "Chorus Clean", ["volume": 5, "treble": 6, "middle": 5, "bass": 5, "rate": 3, "depth": 6, "reverb": 3, "bright": 1]),
        p("Guitar", "Vibrato Clean", ["volume": 6, "treble": 5.5, "middle": 5, "bass": 5, "rate": 5, "depth": 5, "reverb": 2, "mode": 1]),
        p("Guitar", "Shimmer Arpeggio", ["volume": 5, "treble": 7, "middle": 4.5, "bass": 4.5, "rate": 4, "depth": 7, "reverb": 5, "bright": 1]),
        p("Keys & Synths", "Electric Piano Chorus", ["volume": 6, "treble": 5, "middle": 4.5, "bass": 5.5, "rate": 2.5, "depth": 7, "reverb": 2.5]),
        p("Keys & Synths", "Synth Pad Width", ["volume": 6, "treble": 5.5, "middle": 5, "bass": 5, "rate": 2, "depth": 8, "reverb": 4]),
    ])

    // PRE AMP: HIGH PASS steps 20 / 40 / 80 / 160 / 250 Hz; SOURCE mic / line / inst; IMPEDANCE 150 … 5k.
    static let preAmp = module("danger.preamp", "pre", [
        p("Vocals", "Vocal Warmth", ["source": 1, "gain": 6, "output": -2.5, "hpf": 2, "drive": 3]),
        p("Vocals", "Vocal Grit", ["source": 1, "gain": 12, "output": -7, "hpf": 2, "drive": 7]),
        p("Drums", "Drum Drive", ["source": 1, "gain": 10, "output": -6.5, "hpf": 0, "drive": 6]),
        p("Bass", "Bass DI Warmth", ["source": 2, "impedance": 4, "gain": 6, "output": -10, "hpf": 0, "drive": 4]),
        p("Guitar", "Acoustic Clean", ["source": 1, "gain": 4, "output": -1, "hpf": 2, "drive": 1.5]),
        p("Mix Bus", "Line Color", ["source": 1, "gain": 3, "output": -3, "hpf": 0, "drive": 2.5]),
        p("Creative", "Tube Overload", ["source": 1, "gain": 24, "output": -12, "hpf": 3, "drive": 10]),
    ])

    // SVT CLASSIC: bass head. MID FREQ steps 220 / 450 / 800 / 1.6k / 3k Hz.
    static let bassHead = module("danger.svt", "svt", [
        p("Bass", "Clean Round", ["gain": 3, "bass": 6, "midfreq": 1, "midlevel": 0, "treble": 4.5, "master": 5]),
        p("Bass", "Vintage Thump", ["gain": 4, "bass": 7, "midfreq": 0, "midlevel": 2, "treble": 3, "master": 5]),
        p("Bass", "Rock Growl", ["gain": 7, "bass": 6, "midfreq": 2, "midlevel": 4, "treble": 6, "master": 1.5]),
        p("Bass", "Bright Pick", ["gain": 5, "bass": 5, "midfreq": 3, "midlevel": 3, "treble": 7, "master": 5, "ultrahi": 1]),
        p("Bass", "Sub Heavy", ["gain": 4, "bass": 7, "midfreq": 1, "midlevel": -4, "treble": 4, "master": 5, "ultralo": 1]),
        p("Bass", "Overdriven Bass", ["gain": 10, "bass": 6, "midfreq": 2, "midlevel": 5, "treble": 6, "master": 1.5]),
        p("Keys & Synths", "Synth Bass Push", ["gain": 5, "bass": 6, "midfreq": 3, "midlevel": 3, "treble": 5, "master": 2]),
    ])

    // DIGITAL DISTORTION: clipping and bit reduction. MODE soft / hard.
    static let digitalDistortion = module("danger.digitaldist", "dd", [
        p("Drums", "Drum Crunch", ["drive": 5, "clip": 6, "bits": 12, "rate": 32000, "tone": 2, "output": -21.5]),
        p("Bass", "Digital Bass Bite", ["drive": 6, "clip": 5, "bits": 16, "rate": 48000, "tone": 1, "mode": 1, "output": -23.5]),
        p("Keys & Synths", "Hard Synth Clip", ["drive": 7, "clip": 4, "mode": 1, "output": -24]),
        p("Vocals", "Broken Radio Vocal", ["drive": 6, "clip": 6, "bits": 8, "rate": 8000, "tone": 4, "output": -22]),
        p("Creative", "8-Bit Game", ["drive": 3, "clip": 8, "bits": 6, "rate": 11025, "output": -14.5]),
        p("Creative", "Destroyed", ["drive": 10, "clip": 2, "bits": 5, "rate": 4000, "mode": 1, "output": -24.5]),
    ])

    // PHONOGRAPH: RPM 33 / 45 / 78.
    static let phonograph = module("danger.phonograph", "phono", [
        p("Creative", "Dusty 45", ["age": 4, "crackle": 3, "noise": 2, "wobble": 2, "rpm": 1]),
        p("Creative", "Old 78", ["age": 9, "crackle": 7, "noise": 5, "wobble": 3, "rpm": 2, "tone": -4, "output": 4]),
        p("Creative", "Clean Vinyl Warmth", ["age": 2, "crackle": 1, "noise": 1, "wobble": 1, "rpm": 0]),
        p("Drums", "Sampled Breaks", ["age": 3, "crackle": 2, "noise": 1, "wobble": 1, "rpm": 0, "tone": 1]),
        p("Keys & Synths", "Lo-Fi Keys Record", ["age": 5, "crackle": 4, "noise": 2, "wobble": 3, "rpm": 0]),
        p("Vocals", "Gramophone Vocal", ["age": 8, "crackle": 5, "noise": 3, "wobble": 2, "rpm": 2]),
    ])

    // TAPE CASSETTE: TYPE I / II / IV (IV is the cleanest, I the darkest).
    static let tapeCassette = module("danger.tapecassette", "tc", [
        p("Mix Bus", "Tape Glue", ["type": 2, "saturation": 3, "wow": 0.5, "flutter": 0.5, "noise": 0.5]),
        p("Drums", "Drum Tape Smash", ["type": 1, "input": 6, "saturation": 7, "wow": 0, "flutter": 0, "noise": 0.5, "output": -5]),
        p("Vocals", "Warm Vocal Tape", ["type": 2, "saturation": 3, "wow": 0.5, "flutter": 0.5, "noise": 0]),
        p("Bass", "Bass Tape Round", ["type": 1, "saturation": 5, "wow": 0.5, "flutter": 0.5, "noise": 0.5]),
        p("Keys & Synths", "Lo-Fi Keys Wobble", ["type": 0, "saturation": 4, "wow": 5, "flutter": 3, "noise": 3]),
        p("Creative", "Worn Pocket Player", ["type": 0, "saturation": 6, "wow": 8, "flutter": 6, "noise": 6]),
    ])

    // DISTORTION: solid-state pedal. CLIP soft / hard.
    static let distortion = module("danger.distortion", "dist", [
        p("Guitar", "Classic Distortion", ["drive": 6, "tone": 5.5, "lowcut": 80, "highcut": 9000, "mode": 1, "output": -17.5]),
        p("Guitar", "Soft Clip Crunch", ["drive": 4, "tone": 5, "lowcut": 70, "highcut": 10000, "mode": 0, "output": -20]),
        p("Bass", "Bass Fuzz", ["drive": 7, "tone": 4.5, "lowcut": 30, "highcut": 6000, "bias": 0.3, "mode": 1, "output": -18.5]),
        p("Keys & Synths", "Synth Grit", ["drive": 5, "tone": 6, "lowcut": 60, "highcut": 14000, "mode": 1, "output": -17.5]),
        p("Drums", "Drum Dirt", ["drive": 4, "tone": 6, "lowcut": 40, "highcut": 12000, "mode": 0, "output": -21]),
        p("Creative", "Gated Fuzz", ["drive": 10, "tone": 6, "bias": 0.8, "mode": 1, "output": -18.5]),
    ])

    // LO-FI: retro sampler.
    static let loFi = module("danger.lofi", "lofi", [
        p("Drums", "Vintage Sampler Drums", ["bits": 12, "rate": 26000, "wow": 0, "flutter": 0, "noise": 1, "tone": 6, "drive": 3, "output": -7]),
        p("Drums", "Cassette Beat", ["bits": 12, "rate": 22000, "wow": 5, "flutter": 4, "noise": 3, "tone": 5, "drive": 3, "output": -7]),
        p("Keys & Synths", "Dusty Keys", ["bits": 10, "rate": 16000, "wow": 4, "flutter": 3, "noise": 3, "tone": 4, "drive": 2, "output": -5.5]),
        p("Vocals", "Lo-Fi Vocal", ["bits": 10, "rate": 12000, "wow": 2, "flutter": 2, "noise": 2, "tone": 3, "drive": 4, "mono": 1, "output": -8.5]),
        p("Creative", "Telephone", ["bits": 8, "rate": 8000, "wow": 0, "flutter": 0, "noise": 2, "tone": 2, "drive": 5, "mono": 1, "output": -9.5]),
        p("Creative", "Crushed", ["bits": 6, "rate": 6000, "wow": 1, "flutter": 1, "noise": 4, "tone": 3, "drive": 6, "output": -10.5]),
    ])

    // SAT-X: three-band saturation. MODE tube / tape / transistor.
    static let satX = module("danger.satx", "satx", [
        p("Bass", "808 Heat", ["low": 6, "mid": 3, "high": 1, "mode": 1, "lowx": 150, "output": -4]),
        p("Drums", "Drum Bus Saturation", ["low": 4, "mid": 4, "high": 3, "mode": 2, "output": -3]),
        p("Vocals", "Vocal Presence Sat", ["low": 1, "mid": 4, "high": 3, "mode": 0, "highx": 5000, "output": -2]),
        p("Keys & Synths", "Synth Bite", ["low": 2, "mid": 6, "high": 5, "mode": 2, "output": -4]),
        p("Mix Bus", "Bus Warmth", ["low": 2, "mid": 2, "high": 1, "mode": 1, "output": -1]),
        p("Master", "Master Density", ["low": 1.5, "mid": 1.5, "high": 1, "mode": 0, "output": -1]),
    ])

    // EDGE: clipper. SOFT rounds the corner.
    static let edge = module("danger.edge", "edge", [
        p("Drums", "Drum Peak Shave", ["drive": 4, "shape": 20, "output": -4]),
        p("Drums", "Hard Clip Drums", ["drive": 9, "shape": 5, "output": -8]),
        p("Bass", "808 Clip", ["drive": 8, "shape": 40, "output": -7]),
        p("Master", "Transparent Master Clip", ["drive": 2, "shape": 60, "output": -2]),
        p("Keys & Synths", "Synth Edge", ["drive": 10, "shape": 30, "output": -9]),
        p("Creative", "Square Fuzz", ["drive": 24, "shape": 0, "output": -18]),
    ])

    // OVER: overdrive. CIRCUIT tube / diode.
    static let over = module("danger.over", "over", ownMix: true, [
        p("Guitar", "Light Overdrive", ["drive": 3, "tone": 5.5, "level": 2.5, "circuit": 0]),
        p("Guitar", "Lead Boost", ["drive": 6, "tone": 6.5, "level": 1.5, "circuit": 1]),
        p("Bass", "Bass Grit Blend", ["drive": 6, "tone": 4, "level": 2, "circuit": 0, "mix": 45]),
        p("Vocals", "Vocal Edge Blend", ["drive": 5, "tone": 6, "level": 5, "circuit": 0, "mix": 30]),
        p("Drums", "Drum Grit", ["drive": 5, "tone": 5, "level": 5, "circuit": 1, "mix": 40]),
        p("Keys & Synths", "Driven Keys", ["drive": 4, "tone": 5, "level": 2, "circuit": 0]),
    ])

    // CRUSH: bitcrusher with its own MIX.
    static let crush = module("danger.crush", "crush", ownMix: true, [
        p("Drums", "Gritty Drums", ["bits": 10, "rate": 22000, "drive": 3, "mix": 50, "mode": 1]),
        p("Drums", "Classic Sampler Rate", ["bits": 12, "rate": 26000, "drive": 2, "mix": 100, "mode": 0, "lowpass": 14000]),
        p("Keys & Synths", "Dusty Synth", ["bits": 12, "rate": 16000, "drive": 1, "mix": 60, "lowpass": 9000]),
        p("Vocals", "Crushed Vocal Blend", ["bits": 8, "rate": 11000, "drive": 3, "mix": 30]),
        p("Creative", "Retro Console", ["bits": 4, "rate": 8000, "drive": 2, "mix": 100, "antialias": 0]),
        p("Creative", "Bit Noise", ["bits": 2, "rate": 4000, "drive": 6, "mix": 70, "mode": 1, "antialias": 0]),
    ])

    // REEL: tape machine. IPS 7.5 / 15 / 30; TYPE tape / vinyl.
    static let reel = module("danger.reel", "reel", [
        p("Mix Bus", "15 IPS Bus", ["speed": 1, "drive": 3, "wow": 10, "hiss": 5, "type": 0]),
        p("Master", "30 IPS Master", ["speed": 2, "drive": 2, "wow": 5, "hiss": 0, "type": 0]),
        p("Drums", "7.5 IPS Drum Fatten", ["speed": 0, "drive": 8, "wow": 15, "hiss": 10, "type": 0, "output": 0.5]),
        p("Vocals", "Tape Vocal Warmth", ["speed": 1, "drive": 4, "wow": 10, "hiss": 0, "type": 0]),
        p("Keys & Synths", "Warped Keys", ["speed": 0, "drive": 4, "wow": 70, "hiss": 25, "type": 0]),
        p("Creative", "Vinyl Pressing", ["speed": 1, "drive": 2, "wow": 30, "hiss": 30, "type": 1]),
    ])
}
