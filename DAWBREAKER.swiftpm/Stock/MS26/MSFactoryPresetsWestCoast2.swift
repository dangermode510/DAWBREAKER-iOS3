// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// MARK: - WEST COAST, the second ten of every category (1.0)
//
// G-funk and West Coast palette: portamento sine-ish whistles, round mono subs, talk-box style
// leads, electric-piano keys and bouncy funk bass, each one patched through the Patch Router (about
// half on the MULTI CORD setups). Same recipe rules as FactoryPresets.swift.

extension MS26FactoryBank {
    static func westSubs2() -> [MS26FactorySound] {
        let b = subBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Compton Floor", .punch, depth: 0.5) {
            $0.levelB = 0.15; $0.cutoff = 280; $0.drive = 0.15
        })
        list.append(make(b, "Velvet Rumble", .velocityWeb, depth: 0.4) {
            $0.waveB = tri; $0.levelB = 0.35; $0.cutoff = 340
        })
        list.append(make(b, "Ocean Floor", .pressureBend, depth: 0.5) {
            $0.waveA = tri; $0.levelB = 0; $0.cutoff = 300; $0.glide = 0.05
        })
        list.append(make(b, "Hydraulic Sub", .kickDrop, depth: 0.15) {
            $0.waveB = square; $0.pwB = 0.35; $0.levelB = 0.2; $0.cutoff = 360; $0.resonance = 0.2
        })
        list.append(make(b, "Slow Ride Sub", .stackedSweep, depth: 0.4) {
            $0.octaveB = -2; $0.levelB = 0.4; $0.cutoff = 260; $0.glide = 0.12
        })
        list.append(make(b, "Gold Chain Low", .driveStack, depth: 0.4) {
            $0.waveB = saw; $0.levelB = 0.15; $0.cutoff = 320; $0.drive = 0.2
        })
        list.append(make(b, "Bounce Sub", .gatePing, depth: 0.4) {
            $0.cutoff = 300; $0.resonance = 0.25; $0.amp = Env(0.002, 0.35, 0.6, 0.12)
        })
        list.append(make(b, "Trunk Pressure", .driveStack, depth: 0.6) {
            $0.waveA = square; $0.pwA = 0.45; $0.levelB = 0; $0.cutoff = 240; $0.drive = 0.3
        })
        list.append(make(b, "Pacific Swell Sub", .ampEnvelopeMult, depth: 0.3) {
            $0.waveB = tri; $0.octaveB = -2; $0.levelB = 0.3; $0.cutoff = 380; $0.amp = Env(0.03, 0.8, 0.9, 0.3)
        })
        list.append(make(b, "Lowrider Sub", .wheelGrowl, depth: 0.4) {
            $0.waveB = saw; $0.octaveB = -2; $0.levelB = 0.2; $0.cutoff = 300
        })
        return list
    }

    static func westGlideLeads2() -> [MS26FactorySound] {
        let b = glideBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Talkbox Cruise", .talkFilter, depth: 0.7) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = -1; $0.glide = 0.15; $0.cutoff = 1500; $0.resonance = 0.45
            $0.lfoRate = 3
        })
        list.append(make(b, "Pressure Slide", .pressureBend, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.35; $0.glide = 0.28
        })
        list.append(make(b, "Double Glide", .vibratoStack, depth: 0.8) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 12; $0.levelB = 0.25; $0.glide = 0.22; $0.cutoff = 2400
        })
        list.append(make(b, "Hydraulic Lead", .wheelWeb, depth: 0.7) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 7; $0.levelB = 0.25; $0.glide = 0.2
        })
        list.append(make(b, "Venice Saw", .stackedSweep, depth: 0.7) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.1; $0.levelB = 0.4; $0.glide = 0.16; $0.cutoff = 2000
        })
        list.append(make(b, "Mob Lead", .pressureWeb, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.28; $0.waveB = saw; $0.octaveB = -1; $0.levelB = 0.2; $0.glide = 0.24
        })
        list.append(make(b, "Bounce Glide", .velocityWeb, depth: 0.6) {
            $0.waveA = saw; $0.glide = 0.08; $0.cutoff = 2200; $0.resonance = 0.3
        })
        list.append(make(b, "Dusk Portamento", .tapeWarble, depth: 0.8) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveB = 1; $0.levelB = 0.2; $0.glide = 0.32
        })
        list.append(make(b, "Gangsta Mini", .envelopeCrossover, depth: 0.6) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = -12; $0.levelB = 0.35; $0.glide = 0.18; $0.cutoff = 1800
        })
        list.append(make(b, "Hollow Glide", .pwmQuad, depth: 0.6) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.07; $0.glide = 0.26; $0.cutoff = 2600
        })
        return list
    }

    static func westWhistles2() -> [MS26FactorySound] {
        let b = whistleBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Pressure Whistle", .pressureBend, depth: 0.4) {
            $0.glide = 0.16
        })
        list.append(make(b, "Twin Whistle", .vibratoStack, depth: 0.6) {
            $0.levelB = 0.3; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 0
        })
        list.append(make(b, "Breathy Whistle", .breath, depth: 0.3) {
            $0.noise = 0.04; $0.cutoff = 7000
        })
        list.append(make(b, "Wheel Whistle", .wheelVibrato, depth: 0.8) {
            $0.vibrato = 0.004; $0.glide = 0.2
        })
        list.append(make(b, "Slow Siren Whistle", .tapeWarble, depth: 0.6) {
            $0.octaveA = 2; $0.glide = 0.4; $0.amp = Env(0.1, 0.5, 1, 0.8)
        })
        list.append(make(b, "Velvet Whistle", .velocityWeb, depth: 0.2) {
            $0.waveA = arc; $0.cutoff = 5500
        })
        list.append(make(b, "Spread Whistle", .stereoSpread, depth: 0.6) {
            $0.glide = 0.14; $0.vibrato = 0.01
        })
        list.append(make(b, "Ghost Whistle", .detuneCloud, depth: 0.5) {
            $0.octaveA = 2; $0.levelB = 0.2; $0.waveB = tri; $0.octaveB = 2; $0.tuneB = 0.05
            $0.amp = Env(0.25, 0.5, 1, 1.2)
        })
        list.append(make(b, "Pulse Whistle", .pwmQuad, depth: 0.3) {
            $0.waveA = square; $0.pwA = 0.12; $0.cutoff = 4000
        })
        list.append(make(b, "Funky Worm", .envelopeSnap, depth: 0.15) {
            $0.octaveA = 2; $0.glide = 0.1; $0.amp = Env(0.01, 0.4, 0.9, 0.3)
        })
        return list
    }

    static func westKeys2() -> [MS26FactorySound] {
        let b = keysBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Laid Back EP", .velocityFM, depth: 0.4) {
            $0.waveB = tri; $0.octaveB = 1; $0.cutoff = 2200
        })
        list.append(make(b, "Pacific Tines", .bellStack, depth: 0.35) {
            $0.octaveB = 2; $0.levelB = 0.15; $0.amp = Env(0.002, 1.6, 0.25, 0.7)
        })
        list.append(make(b, "Chrome Organ", .stereoSpread, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.5; $0.waveB = tri; $0.amp = Env(0.003, 0.2, 1, 0.1); $0.lfoRate = 5.5
        })
        list.append(make(b, "Sunday Keys", .keyMap, depth: 0.5) {
            $0.waveA = tri; $0.waveB = square; $0.pwB = 0.4; $0.levelB = 0.2; $0.cutoff = 2000
        })
        list.append(make(b, "Lowdown Wurly", .driveStack, depth: 0.4) {
            $0.waveA = square; $0.pwA = 0.38; $0.drive = 0.25; $0.cutoff = 1800; $0.amp = Env(0.002, 1, 0.35, 0.4)
        })
        list.append(make(b, "Warm Funk Keys", .velocityWeb, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.15; $0.levelB = 0.1; $0.cutoff = 1700; $0.resonance = 0.25
            $0.amp = Env(0.001, 0.45, 0.15, 0.12)
        })
        list.append(make(b, "Haze Keys", .tapeWarble, depth: 0.6) {
            $0.waveB = arc; $0.levelB = 0.2; $0.cutoff = 1700; $0.lfoRate = 0.7
        })
        list.append(make(b, "Gold Vibes", .ampEnvelopeMult, depth: 0.4) {
            $0.waveA = arc; $0.waveB = tri; $0.octaveB = 2; $0.levelB = 0.12; $0.amp = Env(0.001, 1.5, 0.0, 1.1)
        })
        list.append(make(b, "Pressure Organ", .pressureWah, depth: 0.5) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 7; $0.levelB = 0.35; $0.amp = Env(0.003, 0.2, 1, 0.1)
            $0.cutoff = 1300
        })
        list.append(make(b, "Boulevard Grand", .airLift, depth: 0.5) {
            $0.waveB = saw; $0.levelB = 0.12; $0.cutoff = 2600; $0.amp = Env(0.002, 2.2, 0.15, 0.8)
        })
        return list
    }

    static func westBells2() -> [MS26FactorySound] {
        let b = bellBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Palm FM Bell", .bellStack, depth: 0.5) { _ in })
        list.append(make(b, "Chrome Chimes", .dualFM, depth: 0.5) {
            $0.tuneB = 5; $0.amp = Env(0.001, 3, 0.0, 2.5)
        })
        list.append(make(b, "Velvet Bell", .velocityFM, depth: 0.5) {
            $0.waveA = tri; $0.ring = 0.15
        })
        list.append(make(b, "Sunset Glock", .gatePing, depth: 0.5) {
            $0.octaveA = 2; $0.amp = Env(0.001, 1.2, 0.0, 1)
        })
        list.append(make(b, "Pressure Bell", .pressureWeb, depth: 0.4) {
            $0.ring = 0.4; $0.cutoff = 5000
        })
        list.append(make(b, "Spread Bells", .stereoSpread, depth: 0.7) {
            $0.tuneB = 7; $0.ring = 0.2
        })
        list.append(make(b, "Ring Tower", .audioFilter, depth: 0.4) {
            $0.ring = 0.6; $0.cutoff = 4000; $0.resonance = 0.3
        })
        list.append(make(b, "Drifting Chime", .tapeWarble, depth: 0.7) {
            $0.waveA = tri; $0.amp = Env(0.001, 3.5, 0.0, 3)
        })
        list.append(make(b, "Hammer Bell", .envelopeSnap, depth: 0.3) {
            $0.waveB = square; $0.ring = 0.35; $0.amp = Env(0.001, 1.8, 0.0, 1.5)
        })
        list.append(make(b, "Cross Bell", .crossFMWeb, depth: 0.4) {
            $0.waveB = square; $0.tuneB = 3; $0.ring = 0.2
        })
        return list
    }

    static func westPlucks2() -> [MS26FactorySound] {
        let b = pluckBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Palm Arp", .pulseTrain, depth: 0.4) {
            $0.waveA = square; $0.pwA = 0.3; $0.lfoRate = 6; $0.lfoShape = squareLFO; $0.amp = Env(0.001, 0.6, 0.2, 0.4)
        })
        list.append(make(b, "Cruise Pick", .velocityWeb, depth: 0.5) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 12; $0.levelB = 0.2; $0.cutoff = 1000
        })
        list.append(make(b, "Gold Harp", .keyMap, depth: 0.6) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 7; $0.levelB = 0.3; $0.amp = Env(0.001, 1, 0.0, 0.8)
        })
        list.append(make(b, "Funk Pluck", .gatePing, depth: 0.6) {
            $0.waveA = square; $0.pwA = 0.25; $0.cutoff = 700; $0.resonance = 0.5
        })
        list.append(make(b, "Bounce Pick", .punch, depth: 0.5) {
            $0.waveA = saw; $0.levelB = 0; $0.cutoff = 800
        })
        list.append(make(b, "Coastal Koto", .bellStack, depth: 0.4) {
            $0.waveA = square; $0.pwA = 0.2; $0.waveB = tri; $0.octaveB = 1; $0.amp = Env(0.001, 0.8, 0.0, 0.5)
        })
        list.append(make(b, "Twin Pick", .envelopeMult, depth: 0.5) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.1; $0.cutoff = 900
        })
        list.append(make(b, "Hazy Pluck", .tapeWarble, depth: 0.6) {
            $0.waveA = tri; $0.waveB = saw; $0.levelB = 0.2; $0.cutoff = 1300; $0.amp = Env(0.001, 0.9, 0.0, 0.9)
        })
        list.append(make(b, "Spread Pick", .stereoSpread, depth: 0.6) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 7; $0.cutoff = 1100
        })
        list.append(make(b, "Pressure Pluck", .resonanceStack, depth: 0.5) {
            $0.waveA = saw; $0.cutoff = 600; $0.resonance = 0.4; $0.amp = Env(0.001, 0.5, 0.3, 0.3)
        })
        return list
    }

    static func westPads2() -> [MS26FactorySound] {
        let b = padBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Sunset Evolve", .evolver, depth: 0.6) {
            $0.waveB = square; $0.tuneB = 7; $0.levelB = 0.4; $0.cutoff = 1400; $0.lfoRate = 0.2
        })
        list.append(make(b, "Venice Air", .breath, depth: 0.5) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 12; $0.noise = 0.05; $0.cutoff = 2200
        })
        list.append(make(b, "Palm Strings", .pwmQuad, depth: 0.6) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.1; $0.cutoff = 2000; $0.amp = Env(0.5, 1.2, 0.9, 2)
        })
        list.append(make(b, "Pressure Haze", .quadFilter, depth: 0.5) {
            $0.tuneB = 0.14; $0.cutoff = 1000; $0.lfoRate = 0.3
        })
        list.append(make(b, "Ocean Spread", .stereoSpread, depth: 0.8) {
            $0.tuneB = 0.16; $0.cutoff = 1600; $0.lfoRate = 0.15
        })
        list.append(make(b, "Chrome Choir", .talkFilter, depth: 0.4) {
            $0.waveA = arc; $0.waveB = saw; $0.tuneB = 12; $0.levelB = 0.3; $0.lfoRate = 0.4; $0.cutoff = 1500
        })
        list.append(make(b, "Golden Hour", .envelopeCrossover, depth: 0.5) {
            $0.cutoff = 900; $0.amp = Env(1.2, 1.5, 0.9, 3); $0.mod = Env(2.5, 2, 0.6, 3)
        })
        list.append(make(b, "Lazy Detune", .detuneCloud, depth: 0.8) {
            $0.waveB = square; $0.tuneB = 0.2; $0.cutoff = 1300
        })
        list.append(make(b, "Night Bloom", .wheelWeb, depth: 0.5) {
            $0.cutoff = 900; $0.lfoRate = 0.3
        })
        list.append(make(b, "Hills Pad", .lfoMult, depth: 0.4) {
            $0.waveA = tri; $0.waveB = saw; $0.tuneB = 5; $0.levelB = 0.4; $0.cutoff = 1800; $0.lfoRate = 0.25
        })
        return list
    }

    static func westChords2() -> [MS26FactorySound] {
        let b = chordBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Minor Seventh Hit", .velocityWeb, depth: 0.5) {
            $0.tuneB = 10; $0.cutoff = 2000
        })
        list.append(make(b, "Fourth Stack", .stackedSweep, depth: 0.5) {
            $0.tuneB = 5; $0.cutoff = 1800
        })
        list.append(make(b, "Pressure Chord", .pressureWah, depth: 0.5) {
            $0.tuneB = 7; $0.cutoff = 1200; $0.amp = Env(0.005, 0.7, 0.7, 0.4)
        })
        list.append(make(b, "Organ Fifths", .stereoSpread, depth: 0.5) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 7; $0.amp = Env(0.003, 0.2, 1, 0.12)
        })
        list.append(make(b, "Major Ninth Pad", .evolver, depth: 0.5) {
            $0.tuneB = 2; $0.amp = Env(0.4, 1.2, 0.85, 1.6); $0.cutoff = 1600
        })
        list.append(make(b, "Stab Machine", .punch, depth: 0.6) {
            $0.tuneB = 7; $0.amp = Env(0.002, 0.3, 0.0, 0.2)
        })
        list.append(make(b, "Detuned Sixth", .detuneCloud, depth: 0.5) {
            $0.tuneB = 9; $0.cutoff = 1900
        })
        list.append(make(b, "Gate Chord", .doubleTrigger, depth: 0.6) {
            $0.tuneB = 7; $0.lfoRate = 4; $0.lfoShape = squareLFO; $0.cutoff = 1200
        })
        list.append(make(b, "Pulse Fifth Stab", .pwmQuad, depth: 0.5) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 7
        })
        list.append(make(b, "Talking Chord", .talkFilter, depth: 0.5) {
            $0.tuneB = 3; $0.cutoff = 1500; $0.lfoRate = 1.5
        })
        return list
    }

    static func westFunkBass2() -> [MS26FactorySound] {
        let b = funkBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Rubber Funk", .velocityWeb, depth: 0.6) {
            $0.cutoff = 450
        })
        list.append(make(b, "Zapp Bass", .talkFilter, depth: 0.6) {
            $0.waveA = saw; $0.lfoRate = 2.5; $0.cutoff = 500
        })
        list.append(make(b, "Pressure Funk", .pressureWah, depth: 0.7) {
            $0.waveB = saw; $0.levelB = 0.25
        })
        list.append(make(b, "Pop Bass", .gatePing, depth: 0.6) {
            $0.pwA = 0.3; $0.amp = Env(0.001, 0.25, 0.5, 0.08)
        })
        list.append(make(b, "Slide Funk", .stackedSweep, depth: 0.7) {
            $0.waveA = saw; $0.glide = 0.08; $0.resonance = 0.6
        })
        list.append(make(b, "Envelope Funk Bass", .envelopeMult, depth: 0.7) {
            $0.resonance = 0.7; $0.mod = Env(0.002, 0.25, 0.1, 0.1)
        })
        list.append(make(b, "Fat Pocket", .detuneCloud, depth: 0.4) {
            $0.waveB = square; $0.tuneB = 0.14; $0.levelB = 0.55; $0.resonance = 0.4
        })
        list.append(make(b, "Bounce Sequencer", .seqWeb, depth: 0.6) {
            $0.sequence = pattern(98, base: 36, pitch: [0, 0, 12, 0, 10, 0, 7, 5, 0, 0, 12, 3],
                                  filter: [0.4, 0, 0.6, 0, 0.3, 0, 0.5, 0.2, 0.4, 0, 0.7, 0.1],
                                  motion: [0.3, 0, -0.3, 0, 0.3, 0, -0.3, 0, 0.3, 0, -0.3, 0],
                                  gates: "x.xx.x.xxx.x")
        })
        list.append(make(b, "Growl Funk", .growlStack, depth: 0.5) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 7; $0.levelB = 0.2; $0.drive = 0.3
        })
        list.append(make(b, "Wheel Funk", .wheelGrowl, depth: 0.6) {
            $0.pwA = 0.4; $0.glide = 0.05
        })
        return list
    }

    static func westFX2() -> [MS26FactorySound] {
        let b = fxBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Hydraulic Hiss", .breath, depth: 1.0) {
            $0.levelA = 0.1; $0.noise = 0.7; $0.cutoff = 3000; $0.amp = Env(0.01, 0.6, 0.0, 0.5)
        })
        list.append(make(b, "Police Scan", .randomWeb, depth: 0.8) {
            $0.lfoRate = 8; $0.waveA = square; $0.cutoff = 3500
        })
        list.append(make(b, "Talkbox Siren", .talkFilter, depth: 1.2) {
            $0.waveA = saw; $0.lfoRate = 0.8; $0.vibrato = 0.1; $0.lfoShape = sine
        })
        list.append(make(b, "Radio Static", .driveStack, depth: 0.8) {
            $0.waveA = edge; $0.noise = 0.4; $0.highpass = 800; $0.cutoff = 3000
        })
        list.append(make(b, "Laser Sweep", .kickDrop, depth: 1.0) {
            $0.waveA = square; $0.mod = Env(0.001, 1.2, 0.0, 0.8); $0.cutoff = 3000
        })
        list.append(make(b, "Street Echo", .panChase, depth: 1.0) {
            $0.waveA = tri; $0.waveB = square; $0.tuneB = 12; $0.lfoRate = 2
        })
        list.append(make(b, "Drop Top", .envelopeSnap, depth: 1.2) {
            $0.waveA = saw; $0.mod = Env(0.001, 1.5, 0.0, 1); $0.resonance = 0.7
        })
        list.append(make(b, "Low Rider Hop", .pulseTrain, depth: 0.9) {
            $0.lfoRate = 3; $0.lfoShape = squareLFO; $0.waveA = tri; $0.octaveA = -1; $0.pitchEnv = 0.15
        })
        list.append(make(b, "Neon Glitch", .randomTrigger, depth: 1.0) {
            $0.lfoRate = 15; $0.waveA = square; $0.waveB = saw; $0.tuneB = 6
        })
        list.append(make(b, "Pacific Wash", .evolver, depth: 1.2) {
            $0.levelA = 0.3; $0.noise = 0.6; $0.lfoRate = 0.15; $0.amp = Env(1.5, 2, 1, 3)
        })
        return list
    }
}
