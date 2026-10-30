// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// MARK: - TRAP and R&B, the second ten of every category (1.0)
//
// Same starting sounds as the 0.8.2 banks (PW on every wave), every one patched through the Patch
// Router, about half on the MULTI CORD setups. 808s keep their low end in the middle: no pan or
// random-pitch cords on them.

extension MS26FactoryBank {
    // MARK: TRAP

    static func trap808s2() -> [MS26FactorySound] {
        let b = trap808Base
        var list: [MS26FactorySound] = []
        list.append(make(b, "Kick Drop 808", .kickDrop, depth: 0.12) {
            $0.amp = Env(0.001, 2.0, 0.0, 0.4); $0.drive = 0.4
        })
        list.append(make(b, "Velocity 808", .velocityWeb, depth: 0.3) {
            $0.amp = Env(0.001, 2.4, 0.0, 0.5); $0.cutoff = 300
        })
        list.append(make(b, "Distorted Glide 808", .driveStack, depth: 0.5) {
            $0.waveA = saw; $0.pwA = 0.22; $0.glide = 0.18; $0.cutoff = 320; $0.drive = 0.6
        })
        list.append(make(b, "Pressure 808", .pressureBend, depth: 0.4) {
            $0.amp = Env(0.001, 3.0, 0.0, 0.6); $0.glide = 0.1
        })
        list.append(make(b, "Clipped 808", .punch, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.5; $0.cutoff = 240; $0.drive = 0.85; $0.amp = Env(0.001, 1.6, 0.0, 0.3)
        })
        list.append(make(b, "Snap 808", .envelopeSnap, depth: 0.2) {
            $0.amp = Env(0.001, 1.4, 0.0, 0.3); $0.pitchEnv = 0.06
        })
        list.append(make(b, "Growl Stack 808", .growlStack, depth: 0.35) {
            $0.waveB = saw; $0.levelB = 0.2; $0.octaveB = -1; $0.drive = 0.55; $0.cutoff = 300
        })
        list.append(make(b, "Wheel 808", .wheelGrowl, depth: 0.5) {
            $0.waveA = arc; $0.pwA = 0.4; $0.amp = Env(0.001, 2.4, 0.0, 0.4)
        })
        list.append(make(b, "Sub Thump 808", .stackedSweep, depth: 0.25) {
            $0.amp = Env(0.001, 0.7, 0.0, 0.15); $0.pitchEnv = 0.12; $0.drive = 0.35
        })
        list.append(make(b, "Ringing 808", .gatePing, depth: 0.3) {
            $0.waveA = tri; $0.resonance = 0.3; $0.cutoff = 280; $0.amp = Env(0.001, 2.8, 0.0, 0.6)
        })
        return list
    }

    static func trapLeads2() -> [MS26FactorySound] {
        let b = trapLeadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Rage Web", .fullWeb, depth: 0.7) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.15; $0.levelB = 0.5; $0.drive = 0.35; $0.cutoff = 2400
        })
        list.append(make(b, "Pluto Whistle", .vibratoStack, depth: 0.7) {
            $0.waveA = tri; $0.pwA = 0.4; $0.levelB = 0; $0.octaveA = 1; $0.glide = 0.12; $0.cutoff = 6000
        })
        list.append(make(b, "Dark Flute Lead", .breath, depth: 0.6) {
            $0.waveA = tri; $0.pwA = 0.45; $0.levelB = 0.1; $0.noise = 0.07; $0.cutoff = 3200
        })
        list.append(make(b, "Siren Stack", .wheelVibrato, depth: 1.0) {
            $0.waveA = saw; $0.pwA = 0.3; $0.glide = 0.2; $0.cutoff = 2800
        })
        list.append(make(b, "Hypnotic Pulse", .pwmQuad, depth: 0.7) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 12; $0.levelB = 0.25; $0.lfoRate = 3
        })
        list.append(make(b, "Ice Glide", .pressureBend, depth: 0.6) {
            $0.waveA = arc; $0.pwA = 0.3; $0.glide = 0.22; $0.cutoff = 4000
        })
        list.append(make(b, "Plugg Bell Lead", .bellStack, depth: 0.4) {
            $0.waveA = tri; $0.pwA = 0.36; $0.waveB = tri; $0.octaveB = 1; $0.amp = Env(0.002, 0.8, 0.5, 0.3)
        })
        list.append(make(b, "Evil Saw", .detuneCloud, depth: 0.6) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = -12; $0.levelB = 0.3; $0.cutoff = 2000; $0.resonance = 0.35
        })
        list.append(make(b, "Synth Brass Trap", .stackedSweep, depth: 0.6) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.1; $0.cutoff = 1300; $0.amp = Env(0.04, 0.5, 0.85, 0.3)
        })
        list.append(make(b, "Talk Lead Trap", .talkFilter, depth: 0.6) {
            $0.waveA = saw; $0.pwA = 0.28; $0.lfoRate = 2; $0.cutoff = 1800; $0.resonance = 0.45
        })
        return list
    }

    static func trapBells2() -> [MS26FactorySound] {
        let b = trapBellBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Haunted Chime", .bellStack, depth: 0.5) {
            $0.tuneB = 6; $0.amp = Env(0.001, 3, 0.0, 2.5)
        })
        list.append(make(b, "Velvet Glock", .velocityFM, depth: 0.4) {
            $0.octaveA = 2; $0.amp = Env(0.001, 1.2, 0.0, 1)
        })
        list.append(make(b, "Minor Music Box", .gatePing, depth: 0.4) {
            $0.waveA = tri; $0.octaveA = 2; $0.amp = Env(0.001, 1.6, 0.0, 1.3)
        })
        list.append(make(b, "Wobble Bell", .tapeWarble, depth: 0.8) {
            $0.amp = Env(0.001, 2.6, 0.0, 2)
        })
        list.append(make(b, "Ring Ghost", .audioFilter, depth: 0.3) {
            $0.ring = 0.5; $0.cutoff = 5000
        })
        list.append(make(b, "Spread Celesta", .stereoSpread, depth: 0.6) {
            $0.waveA = tri; $0.pwA = 0.4; $0.amp = Env(0.001, 1.8, 0.0, 1.5)
        })
        list.append(make(b, "Dual FM Bell", .dualFM, depth: 0.4) {
            $0.tuneB = 5; $0.amp = Env(0.001, 2.0, 0.0, 1.6)
        })
        list.append(make(b, "Pressure Chime", .pressureWeb, depth: 0.4) {
            $0.amp = Env(0.001, 2.4, 0.2, 1.8)
        })
        list.append(make(b, "Cross Bell Trap", .crossFMWeb, depth: 0.35) {
            $0.waveB = square; $0.tuneB = 7
        })
        list.append(make(b, "Cold Steel Bell", .envelopeSnap, depth: 0.25) {
            $0.waveA = edge; $0.pwA = 0.4; $0.amp = Env(0.001, 1.6, 0.0, 1.2)
        })
        return list
    }

    static func trapPads2() -> [MS26FactorySound] {
        let b = trapPadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Dark Evolve", .evolver, depth: 0.7) {
            $0.tuneB = 7; $0.cutoff = 900; $0.lfoRate = 0.15
        })
        list.append(make(b, "Choir Of Ghosts", .breath, depth: 0.6) {
            $0.waveA = tri; $0.waveB = arc; $0.noise = 0.06; $0.cutoff = 1300
        })
        list.append(make(b, "Minor Cloud", .detuneCloud, depth: 0.9) {
            $0.tuneB = 3; $0.levelB = 0.5; $0.cutoff = 1000
        })
        list.append(make(b, "Pressure Fog", .quadFilter, depth: 0.5) {
            $0.cutoff = 800
        })
        list.append(make(b, "Spread Void", .stereoSpread, depth: 0.8) {
            $0.waveB = square; $0.tuneB = 0.12; $0.cutoff = 1200
        })
        list.append(make(b, "Talking Shadows", .talkFilter, depth: 0.4) {
            $0.lfoRate = 0.3; $0.cutoff = 1000; $0.resonance = 0.35
        })
        list.append(make(b, "Slow Sweep Dark", .envelopeCrossover, depth: 0.5) {
            $0.cutoff = 600; $0.mod = Env(3, 3, 0.6, 3)
        })
        list.append(make(b, "Tape Dream Trap", .tapeWarble, depth: 0.9) {
            $0.tuneB = 12; $0.levelB = 0.35; $0.cutoff = 1400
        })
        list.append(make(b, "Wheel Abyss", .wheelWeb, depth: 0.5) {
            $0.waveA = arc; $0.cutoff = 700
        })
        list.append(make(b, "Lunar Strings", .pwmQuad, depth: 0.7) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.1; $0.cutoff = 1500
        })
        return list
    }

    static func trapPlucks2() -> [MS26FactorySound] {
        let b = trapPluckBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Gate Arp Trap", .pulseTrain, depth: 0.4) {
            $0.lfoRate = 7; $0.lfoShape = squareLFO; $0.amp = Env(0.001, 0.7, 0.2, 0.4)
        })
        list.append(make(b, "Dark Harp", .keyMap, depth: 0.5) {
            $0.waveA = tri; $0.tuneB = 7; $0.amp = Env(0.001, 1.1, 0.0, 0.8)
        })
        list.append(make(b, "Velocity Koto", .velocityWeb, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.2; $0.amp = Env(0.001, 0.6, 0.0, 0.4)
        })
        list.append(make(b, "Ping Pluck", .gatePing, depth: 0.5) {
            $0.resonance = 0.45; $0.cutoff = 800
        })
        list.append(make(b, "Kalimba Ghost", .bellStack, depth: 0.35) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 12; $0.amp = Env(0.001, 0.7, 0.0, 0.5)
        })
        list.append(make(b, "Random Pluck", .randomWeb, depth: 0.4) {
            $0.lfoRate = 5; $0.amp = Env(0.001, 0.5, 0.0, 0.4)
        })
        list.append(make(b, "Detuned Guitar", .detuneCloud, depth: 0.5) {
            $0.waveB = saw; $0.tuneB = 0.12; $0.levelB = 0.4; $0.cutoff = 1100
        })
        list.append(make(b, "Snap Pizz", .punch, depth: 0.5) {
            $0.waveA = saw; $0.levelB = 0; $0.amp = Env(0.001, 0.25, 0.0, 0.2); $0.cutoff = 700
        })
        list.append(make(b, "Stereo Flip", .stereoSpread, depth: 0.6) {
            $0.waveB = square; $0.tuneB = 7; $0.cutoff = 1000
        })
        list.append(make(b, "Res Pluck Trap", .resonanceStack, depth: 0.5) {
            $0.resonance = 0.4; $0.cutoff = 650
        })
        return list
    }

    // MARK: R&B

    static func rnbKeys2() -> [MS26FactorySound] {
        let b = rnbKeysBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Neo Rhodes", .velocityFM, depth: 0.4) {
            $0.waveB = tri; $0.cutoff = 2400
        })
        list.append(make(b, "Satin Tines", .bellStack, depth: 0.3) {
            $0.octaveB = 2; $0.levelB = 0.15; $0.amp = Env(0.003, 1.8, 0.3, 0.8)
        })
        list.append(make(b, "Gospel Organ", .stereoSpread, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.5; $0.waveB = tri; $0.tuneB = 7; $0.amp = Env(0.003, 0.2, 1, 0.1); $0.lfoRate = 6
        })
        list.append(make(b, "Smoky Wurly", .driveStack, depth: 0.4) {
            $0.waveA = square; $0.pwA = 0.4; $0.drive = 0.2; $0.cutoff = 1900
        })
        list.append(make(b, "Pressure Keys Soul", .pressureWeb, depth: 0.4) {
            $0.cutoff = 1800
        })
        list.append(make(b, "Lo-Fi EP", .tapeWarble, depth: 0.7) {
            $0.cutoff = 1600; $0.lfoRate = 0.6
        })
        list.append(make(b, "Glass Clav", .velocityWeb, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.16; $0.amp = Env(0.001, 0.5, 0.2, 0.12); $0.cutoff = 1700
        })
        list.append(make(b, "Mellow Grand", .airLift, depth: 0.5) {
            $0.waveB = saw; $0.levelB = 0.12; $0.amp = Env(0.002, 2.4, 0.2, 0.9)
        })
        list.append(make(b, "Vibe Keys", .ampEnvelopeMult, depth: 0.4) {
            $0.waveA = arc; $0.octaveB = 2; $0.levelB = 0.15; $0.amp = Env(0.001, 1.6, 0.0, 1.2)
        })
        list.append(make(b, "Ninth Chord Keys", .keyMap, depth: 0.4) {
            $0.waveB = tri; $0.octaveB = 0; $0.tuneB = 2; $0.levelB = 0.35
        })
        return list
    }

    static func rnbPads2() -> [MS26FactorySound] {
        let b = rnbPadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Silk Evolve", .evolver, depth: 0.5) {
            $0.tuneB = 7; $0.cutoff = 1400; $0.lfoRate = 0.2
        })
        list.append(make(b, "Breathy Choir", .breath, depth: 0.5) {
            $0.waveA = tri; $0.waveB = arc; $0.noise = 0.05; $0.cutoff = 1900
        })
        list.append(make(b, "Velvet Strings", .pwmQuad, depth: 0.6) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.09; $0.cutoff = 2000
        })
        list.append(make(b, "Pressure Swell", .quadFilter, depth: 0.5) {
            $0.cutoff = 1000
        })
        list.append(make(b, "Wide Satin", .stereoSpread, depth: 0.7) {
            $0.waveB = saw; $0.tuneB = 0.14; $0.cutoff = 1700
        })
        list.append(make(b, "Major Seven Glow", .lfoMult, depth: 0.35) {
            $0.tuneB = 11; $0.levelB = 0.35; $0.cutoff = 1800
        })
        list.append(make(b, "Late Night Haze", .tapeWarble, depth: 0.8) {
            $0.cutoff = 1300
        })
        list.append(make(b, "Soft Detune Pad", .detuneCloud, depth: 0.7) {
            $0.waveB = saw; $0.tuneB = 0.18; $0.cutoff = 1500
        })
        list.append(make(b, "Bloom Pad", .envelopeCrossover, depth: 0.5) {
            $0.cutoff = 800; $0.mod = Env(2.2, 2, 0.6, 2.5)
        })
        list.append(make(b, "Wheel Velvet", .wheelWeb, depth: 0.4) {
            $0.cutoff = 1100
        })
        return list
    }

    static func rnbBass2() -> [MS26FactorySound] {
        let b = rnbBassBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Pocket Velocity", .velocityWeb, depth: 0.5) {
            $0.cutoff = 480
        })
        list.append(make(b, "Neo Moog Glide", .stackedSweep, depth: 0.5) {
            $0.glide = 0.1; $0.resonance = 0.3
        })
        list.append(make(b, "Pressure Low", .pressureWah, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.35; $0.cutoff = 420
        })
        list.append(make(b, "Thumb Bass", .gatePing, depth: 0.4) {
            $0.waveA = tri; $0.amp = Env(0.002, 0.4, 0.5, 0.1)
        })
        list.append(make(b, "Warm Sub Soul", .punch, depth: 0.4) {
            $0.waveA = tri; $0.octaveB = -2; $0.levelB = 0.4; $0.cutoff = 360
        })
        list.append(make(b, "Fretless Glide", .pressureBend, depth: 0.5) {
            $0.waveA = tri; $0.waveB = saw; $0.levelB = 0.25; $0.glide = 0.14; $0.cutoff = 700
        })
        list.append(make(b, "Round Pocket", .envelopeMult, depth: 0.5) {
            $0.cutoff = 460; $0.resonance = 0.3
        })
        list.append(make(b, "Velvet Drive Bass", .driveStack, depth: 0.4) {
            $0.drive = 0.2; $0.cutoff = 500
        })
        list.append(make(b, "Slow Jam Bass", .ampEnvelopeMult, depth: 0.3) {
            $0.amp = Env(0.02, 0.7, 0.85, 0.25); $0.cutoff = 560
        })
        list.append(make(b, "Wheel Soul Bass", .wheelGrowl, depth: 0.4) {
            $0.waveB = square; $0.pwB = 0.4
        })
        return list
    }

    static func rnbLeads2() -> [MS26FactorySound] {
        let b = rnbLeadBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Soul Talkbox", .talkFilter, depth: 0.6) {
            $0.waveA = saw; $0.pwA = 0.3; $0.lfoRate = 2.2; $0.cutoff = 1400; $0.resonance = 0.4
        })
        list.append(make(b, "Pressure Croon", .pressureBend, depth: 0.5) {
            $0.waveA = arc; $0.pwA = 0.4
        })
        list.append(make(b, "Velvet Vibrato", .vibratoStack, depth: 0.6) {
            $0.waveA = tri; $0.pwA = 0.42; $0.cutoff = 4000
        })
        list.append(make(b, "Breathy Flute", .breath, depth: 0.5) {
            $0.waveA = tri; $0.levelB = 0; $0.noise = 0.05; $0.octaveA = 1; $0.cutoff = 5000
        })
        list.append(make(b, "Wheel Soul Lead", .wheelVibrato, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.3; $0.cutoff = 2000
        })
        list.append(make(b, "Mini Soul Stack", .stackedSweep, depth: 0.5) {
            $0.waveA = saw; $0.pwA = 0.32; $0.waveB = saw; $0.tuneB = 0.08; $0.levelB = 0.35
        })
        list.append(make(b, "Satin Sync", .envelopeSnap, depth: 0.25) {
            $0.waveA = square; $0.pwA = 0.36; $0.tuneB = 7; $0.cutoff = 2400
        })
        list.append(make(b, "Golden Glide", .tapeWarble, depth: 0.6) {
            $0.waveA = tri; $0.glide = 0.22; $0.cutoff = 3500
        })
        list.append(make(b, "Pulse Serenade", .pwmQuad, depth: 0.5) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 12; $0.levelB = 0.2
        })
        list.append(make(b, "Res Soul Lead", .resonanceStack, depth: 0.5) {
            $0.waveA = saw; $0.pwA = 0.3; $0.cutoff = 1600; $0.resonance = 0.3
        })
        return list
    }

    static func rnbPlucks2() -> [MS26FactorySound] {
        let b = rnbPluckBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Silk Arp", .pulseTrain, depth: 0.35) {
            $0.lfoRate = 6; $0.lfoShape = squareLFO; $0.amp = Env(0.001, 0.8, 0.2, 0.5)
        })
        list.append(make(b, "Neo Koto", .velocityWeb, depth: 0.4) {
            $0.waveA = square; $0.pwA = 0.2; $0.amp = Env(0.001, 0.7, 0.0, 0.5)
        })
        list.append(make(b, "Soft Ping", .gatePing, depth: 0.4) {
            $0.cutoff = 1300; $0.resonance = 0.3
        })
        list.append(make(b, "Glass Harp", .keyMap, depth: 0.4) {
            $0.waveA = tri; $0.amp = Env(0.001, 1.3, 0.0, 1)
        })
        list.append(make(b, "Bell Pluck Soul", .bellStack, depth: 0.3) {
            $0.waveB = tri; $0.tuneB = 12; $0.amp = Env(0.001, 0.9, 0.0, 0.7)
        })
        list.append(make(b, "Warm Guitar Pick", .stackedSweep, depth: 0.4) {
            $0.waveA = saw; $0.pwA = 0.32; $0.tuneB = 12; $0.cutoff = 1400
        })
        list.append(make(b, "Hazy Pluck Soul", .tapeWarble, depth: 0.6) {
            $0.amp = Env(0.001, 1.0, 0.0, 0.9)
        })
        list.append(make(b, "Stereo Stab", .stereoSpread, depth: 0.5) {
            $0.waveA = saw; $0.pwA = 0.35; $0.waveB = saw; $0.tuneB = 7; $0.levelB = 0.5
            $0.amp = Env(0.002, 0.35, 0.0, 0.25)
        })
        list.append(make(b, "Muted Pick", .punch, depth: 0.4) {
            $0.waveA = tri; $0.amp = Env(0.001, 0.25, 0.0, 0.18); $0.cutoff = 1100
        })
        list.append(make(b, "Pressure Harp", .pressureWeb, depth: 0.4) {
            $0.waveA = tri; $0.amp = Env(0.001, 1.2, 0.3, 0.9)
        })
        return list
    }
}
