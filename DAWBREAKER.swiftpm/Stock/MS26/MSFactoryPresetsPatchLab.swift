// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// MARK: - PATCH LAB bank (1.0): 100 sounds built around the Patch Router
//
// Here the cords are the instrument. Every sound is built on one of the 50 MULTI CORD setups
// (each setup is used exactly twice, so the bank doubles as a tour of ROUTER MEMORY), and the
// knobs are voiced to make that setup the star: stacked cords in one jack, one source split to
// many, triggers fed from more than one place. Open the expanded PATCH ROUTER on any of them to
// see the patch, then turn the MOD AMOUNT knobs to play with it.
//
// Ideas drawn from the MS-20's patch-bay tricks (audio-rate filter FM, S&H, trigger games), the
// layered, motion-heavy textures Omnisphere is known for and ZENOLOGY's analog-modelled classics.
// Made for PW on every wave, like TRAP and R&B.

extension MS26FactoryBank {
    static func patchLabBank() -> [(String, [MS26FactorySound])] {
        [("STACKED BASS", labBass()), ("WEB LEADS", labLeads()), ("MULT PADS", labPads()),
         ("TRIGGER GAMES", labTriggers()), ("FM WEBS", labFM()), ("PRESSURE", labPressure()),
         ("STEREO FIELD", labStereo()), ("SEQ PATCHES", labSequences()), ("DRUM PATCHES", labDrums()),
         ("EVOLVERS", labEvolvers())]
    }

    private static func labBass() -> [MS26FactorySound] {
        let b = modern(bassBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Four Cord Floor", .quadFilter, depth: 0.7) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = -2; $0.cutoff = 360; $0.resonance = 0.45
        })
        list.append(make(b, "Stack Acid", .stackedSweep, depth: 1.1) {
            $0.waveA = saw; $0.pwA = 0.4; $0.levelB = 0; $0.cutoff = 300; $0.resonance = 0.76; $0.glide = 0.05
            $0.mod = Env(0.001, 0.18, 0.0, 0.1)
        })
        list.append(make(b, "Mult Reese", .envelopeMult, depth: 0.6) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.2; $0.levelB = 0.75; $0.cutoff = 700; $0.drive = 0.3
        })
        list.append(make(b, "Velocity Monster", .velocityWeb, depth: 1.0) {
            $0.waveA = edge; $0.pwA = 0.3; $0.waveB = saw; $0.octaveB = -2; $0.cutoff = 420; $0.resonance = 0.35
        })
        list.append(make(b, "Drive Ladder", .driveStack, depth: 0.9) {
            $0.waveA = square; $0.pwA = 0.3; $0.waveB = square; $0.tuneB = 7; $0.levelB = 0.25; $0.cutoff = 500
        })
        list.append(make(b, "Growl Web Bass", .growlStack, depth: 0.9) {
            $0.waveA = saw; $0.waveB = tri; $0.tuneB = -12; $0.cutoff = 460; $0.resonance = 0.4; $0.drive = 0.35
        })
        list.append(make(b, "Punch Line Bass", .punch, depth: 0.9) {
            $0.waveA = tri; $0.pwA = 0.3; $0.waveB = square; $0.octaveB = -2; $0.cutoff = 340
        })
        list.append(make(b, "Wheel Beast", .wheelGrowl, depth: 1.0) {
            $0.waveA = saw; $0.pwA = 0.25; $0.waveB = saw; $0.tuneB = 0.1; $0.cutoff = 480; $0.resonance = 0.3
        })
        list.append(make(b, "Key Mapped Low", .keyMap, depth: 0.7) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = -2; $0.cutoff = 500; $0.resonance = 0.4
        })
        list.append(make(b, "Kick Bass", .kickDrop, depth: 0.25) {
            $0.waveA = tri; $0.octaveA = -2; $0.levelB = 0.2; $0.cutoff = 380; $0.drive = 0.35
            $0.amp = Env(0.001, 0.6, 0.5, 0.15)
        })
        return list
    }

    private static func labLeads() -> [MS26FactorySound] {
        let b = modern(leadBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Full Web Lead", .fullWeb, depth: 0.8) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.12; $0.levelB = 0.45; $0.cutoff = 2000; $0.resonance = 0.35
        })
        list.append(make(b, "Res Stack Scream", .resonanceStack, depth: 1.1) {
            $0.waveA = saw; $0.pwA = 0.35; $0.waveB = square; $0.tuneB = 12; $0.cutoff = 1800; $0.resonance = 0.6
            $0.highpass = 220; $0.highpassRes = 0.35; $0.drive = 0.35
        })
        list.append(make(b, "Vibrato Sync Lead", .vibratoStack, depth: 0.9) {
            $0.waveA = square; $0.pwA = 0.3; $0.waveB = saw; $0.tuneB = 7; $0.cutoff = 2600
        })
        list.append(make(b, "Velocity Clang Lead", .velocityFM, depth: 0.8) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 7; $0.levelB = 0.12; $0.cutoff = 3500
        })
        list.append(make(b, "Highpass Wire", .highpassWeb, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = 1; $0.levelB = 0.3; $0.cutoff = 3200; $0.highpassRes = 0.3
        })
        list.append(make(b, "LFO Mult Lead", .lfoMult, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.4; $0.waveB = square; $0.tuneB = -0.08; $0.cutoff = 2400; $0.lfoRate = 5
        })
        list.append(make(b, "Wheel Wail", .wheelVibrato, depth: 1.2) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.05; $0.glide = 0.1; $0.cutoff = 2200
        })
        list.append(make(b, "Talk Web Lead", .talkFilter, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = -1; $0.cutoff = 1300; $0.resonance = 0.5; $0.lfoRate = 3.2
        })
        list.append(make(b, "Crossfire Lead", .pulseCrossfire, depth: 0.7) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 7; $0.levelB = 0.35; $0.cutoff = 2800
        })
        list.append(make(b, "Gate Ping Lead", .gatePing, depth: 0.8) {
            $0.waveA = saw; $0.waveB = tri; $0.octaveB = 1; $0.cutoff = 2000; $0.resonance = 0.45; $0.glide = 0.04
        })
        return list
    }

    private static func labPads() -> [MS26FactorySound] {
        let b = modern(padBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Quad Bloom", .quadFilter, depth: 0.5) {
            $0.tuneB = 0.14; $0.cutoff = 800; $0.lfoRate = 0.2; $0.pwmA = 0.3
        })
        list.append(make(b, "ENV Mult Strings", .envelopeMult, depth: 0.5) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.1; $0.cutoff = 1200; $0.mod = Env(1.5, 2, 0.6, 2.5)
        })
        list.append(make(b, "Amp Mult Halo", .ampEnvelopeMult, depth: 0.5) {
            $0.waveA = arc; $0.waveB = saw; $0.octaveB = 1; $0.tuneB = 0.06; $0.levelB = 0.35; $0.cutoff = 1300
        })
        list.append(make(b, "Crossover Choir", .envelopeCrossover, depth: 0.6) {
            $0.waveA = tri; $0.waveB = arc; $0.tuneB = 7; $0.cutoff = 900; $0.mod = Env(2.5, 2.5, 0.6, 3)
        })
        list.append(make(b, "PWM Quad Strings", .pwmQuad, depth: 0.8) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.11; $0.cutoff = 2000; $0.lfoRate = 0.5
        })
        list.append(make(b, "Air Lift Pad", .airLift, depth: 0.7) {
            $0.waveA = saw; $0.waveB = tri; $0.octaveB = 1; $0.levelB = 0.4; $0.cutoff = 2200
        })
        list.append(make(b, "Breath Cathedral", .breath, depth: 0.7) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 7; $0.noise = 0.08; $0.cutoff = 1100; $0.resonance = 0.3
            $0.amp = Env(1.5, 2, 0.9, 4)
        })
        list.append(make(b, "Highpass Mist", .highpassWeb, depth: 0.5) {
            $0.tuneB = 0.16; $0.cutoff = 2500; $0.lfoRate = 0.25
        })
        list.append(make(b, "Velocity Strings", .velocityWeb, depth: 0.4) {
            $0.waveB = square; $0.tuneB = 0.08; $0.cutoff = 1300; $0.amp = Env(0.4, 1.2, 0.9, 1.8)
        })
        list.append(make(b, "Wheel Web Pad", .wheelWeb, depth: 0.6) {
            $0.waveA = square; $0.waveB = saw; $0.tuneB = 0.1; $0.cutoff = 800
        })
        return list
    }

    private static func labTriggers() -> [MS26FactorySound] {
        let b = modern(motionBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Double Tap", .doubleTrigger, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 12; $0.lfoRate = 6; $0.lfoShape = squareLFO
            $0.amp = Env(0.002, 0.3, 0.85, 0.25)
        })
        list.append(make(b, "Random Fire", .randomTrigger, depth: 0.9) {
            $0.waveA = square; $0.pwA = 0.3; $0.lfoRate = 7; $0.resonance = 0.55; $0.amp = Env(0.002, 0.3, 0.85, 0.3)
        })
        list.append(make(b, "Pulse Train Lab", .pulseTrain, depth: 0.9) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 7; $0.lfoRate = 5; $0.lfoShape = squareLFO
            $0.amp = Env(0.002, 0.3, 0.85, 0.3)
        })
        list.append(make(b, "S&H Chatter Box", .sampleHoldRhythm, depth: 1.0) {
            $0.waveA = square; $0.waveB = tri; $0.tuneB = 7; $0.lfoRate = 9; $0.resonance = 0.65
            $0.amp = Env(0.002, 0.3, 0.85, 0.25)
        })
        list.append(make(b, "Gate Stutter", .doubleTrigger, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.2; $0.octaveA = -1; $0.lfoRate = 12; $0.lfoShape = squareLFO
            $0.amp = Env(0.002, 0.3, 0.85, 0.2); $0.cutoff = 900
        })
        list.append(make(b, "Random Stepper", .randomTrigger, depth: 0.7) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 5; $0.lfoRate = 3; $0.amp = Env(0.002, 0.3, 0.85, 0.5)
            $0.cutoff = 1100
        })
        list.append(make(b, "Pulse Chain", .pulseTrain, depth: 0.6) {
            $0.waveA = arc; $0.waveB = square; $0.octaveB = 1; $0.lfoRate = 8; $0.lfoShape = sawLFO
            $0.amp = Env(0.002, 0.3, 0.85, 0.3)
        })
        list.append(make(b, "Robot Choir", .sampleHoldRhythm, depth: 0.7) {
            $0.waveA = tri; $0.waveB = saw; $0.tuneB = 12; $0.lfoRate = 4; $0.amp = Env(0.3, 0.6, 0.9, 0.8)
        })
        list.append(make(b, "Seq Trigger Lab", .seqTrigger, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 7; $0.resonance = 0.5
            $0.sequence = pattern(128, base: 45, pitch: [0, 12, 0, 7, 12, 0, 3, 12, 0, 10, 7, 12],
                                  filter: [0.8, -0.3, 0.5, -0.2, 0.9, -0.4, 0.3, 0.7, -0.1, 0.6, -0.3, 0.9],
                                  motion: Array(repeating: 0, count: 12), gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Growl Bounce", .wheelGrowl, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.3; $0.octaveA = -1; $0.levelB = 0.2
            $0.sequence = pattern(100, base: 36, pitch: [0, 0, 7, 0, 12, 0, 10, 0, 7, 0, 3, 5],
                                  filter: [0.5, -0.5, 0.3, -0.5, 0.7, -0.5, 0.4, -0.5, 0.6, -0.5, 0.2, 0.4],
                                  motion: Array(repeating: 0, count: 12), gates: "x.xxx.xxx.xx")
        })
        return list
    }

    private static func labFM() -> [MS26FactorySound] {
        let b = modern(keysBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "FM Stack Piano", .fmStack, depth: 0.5) {
            $0.waveB = tri; $0.octaveB = 1; $0.levelB = 0.15; $0.amp = Env(0.002, 1.8, 0.2, 0.7)
        })
        list.append(make(b, "Dual FM Clang", .dualFM, depth: 0.7) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 6; $0.levelB = 0.3; $0.amp = Env(0.001, 1.2, 0.0, 1)
        })
        list.append(make(b, "Cross FM Organ", .crossFMWeb, depth: 0.5) {
            $0.waveA = tri; $0.waveB = square; $0.tuneB = 7; $0.amp = Env(0.003, 0.2, 1, 0.12)
        })
        list.append(make(b, "Bell Stack Glass", .bellStack, depth: 0.7) {
            $0.waveA = arc; $0.waveB = tri; $0.octaveA = 1; $0.octaveB = 2; $0.amp = Env(0.001, 2.4, 0.0, 2)
        })
        list.append(make(b, "Audio Filter Keys", .audioFilter, depth: 0.5) {
            $0.waveA = saw; $0.waveB = tri; $0.tuneB = 12; $0.cutoff = 1500; $0.resonance = 0.35
        })
        list.append(make(b, "Air Lift Tines", .airLift, depth: 0.7) {
            $0.waveB = tri; $0.octaveB = 2; $0.amp = Env(0.002, 1.5, 0.25, 0.7)
        })
        list.append(make(b, "Metal Web", .dualFM, depth: 1.0) {
            $0.waveA = edge; $0.waveB = square; $0.tuneB = 11; $0.ring = 0.3; $0.amp = Env(0.001, 0.8, 0.0, 0.6)
        })
        list.append(make(b, "FM Marimba", .fmStack, depth: 0.4) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveB = 2; $0.levelB = 0; $0.amp = Env(0.001, 0.5, 0.0, 0.35)
        })
        list.append(make(b, "Cross FM Bell", .crossFMWeb, depth: 0.8) {
            $0.waveA = arc; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 3; $0.amp = Env(0.001, 2.2, 0.0, 1.8)
        })
        list.append(make(b, "Buzz Filter Clav", .audioFilter, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.18; $0.waveB = square; $0.tuneB = 7; $0.cutoff = 1200
            $0.amp = Env(0.001, 0.5, 0.2, 0.15)
        })
        return list
    }

    private static func labPressure() -> [MS26FactorySound] {
        let b = modern(leadBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Pressure Web Lead", .pressureWeb, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 0.1; $0.cutoff = 1500
        })
        list.append(make(b, "Pressure Bend Horn", .pressureBend, depth: 0.8) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.08; $0.cutoff = 1200; $0.amp = Env(0.05, 0.5, 0.85, 0.25)
        })
        list.append(make(b, "Wah Pedal", .pressureWah, depth: 1.0) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = -1; $0.cutoff = 700; $0.resonance = 0.5
        })
        list.append(make(b, "Breath Controller", .breath, depth: 1.0) {
            $0.waveA = saw; $0.levelB = 0.2; $0.noise = 0.05; $0.cutoff = 900; $0.amp = Env(0.03, 0.5, 0.9, 0.3)
        })
        list.append(make(b, "Squeeze Box", .pressureWeb, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.3; $0.waveB = square; $0.tuneB = 12; $0.levelB = 0.3; $0.cutoff = 1300
            $0.vibrato = 0
        })
        list.append(make(b, "Pressure Cello", .pressureBend, depth: 0.5) {
            $0.waveA = saw; $0.octaveA = -1; $0.octaveB = -1; $0.cutoff = 900; $0.amp = Env(0.12, 0.6, 0.9, 0.4)
        })
        list.append(make(b, "Pressure Talker", .pressureWah, depth: 0.7) {
            $0.waveA = edge; $0.waveB = saw; $0.tuneB = 7; $0.cutoff = 600; $0.resonance = 0.55
        })
        list.append(make(b, "Blown Bottle", .wheelVibrato, depth: 0.8) {
            $0.waveA = tri; $0.levelB = 0; $0.noise = 0.1; $0.cutoff = 2000; $0.octaveA = 1
        })
        list.append(make(b, "Vibrato Singer", .vibratoStack, depth: 1.0) {
            $0.waveA = tri; $0.waveB = saw; $0.levelB = 0.2; $0.cutoff = 2400; $0.glide = 0.08
        })
        list.append(make(b, "Res Pressure Lead", .resonanceStack, depth: 0.8) {
            $0.waveA = saw; $0.levelB = 0.2; $0.cutoff = 1400; $0.resonance = 0.45
        })
        return list
    }

    private static func labStereo() -> [MS26FactorySound] {
        let b = modern(padBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Stereo Spread Pad", .stereoSpread, depth: 0.9) {
            $0.tuneB = 0.12; $0.cutoff = 1600; $0.lfoRate = 0.3
        })
        list.append(make(b, "Random Field", .randomWeb, depth: 0.6) {
            $0.waveA = square; $0.waveB = saw; $0.tuneB = 7; $0.lfoRate = 2; $0.cutoff = 1500
        })
        list.append(make(b, "Detune Galaxy", .detuneCloud, depth: 1.0) {
            $0.tuneB = 0.22; $0.cutoff = 1400; $0.lfoRate = 0.25
        })
        list.append(make(b, "Pan Chase Keys", .panChase, depth: 0.9) {
            $0.waveA = tri; $0.waveB = square; $0.octaveB = 1; $0.lfoRate = 1.2; $0.amp = Env(0.003, 1, 0.5, 0.6)
            $0.cutoff = 2200
        })
        list.append(make(b, "Key Spread Strings", .keyMap, depth: 0.6) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 0.1; $0.cutoff = 1500; $0.amp = Env(0.3, 1, 0.9, 1.5)
        })
        list.append(make(b, "Wide Random Bells", .randomWeb, depth: 0.4) {
            $0.waveA = arc; $0.waveB = tri; $0.octaveA = 1; $0.octaveB = 2; $0.lfoRate = 3
            $0.amp = Env(0.001, 1.8, 0.0, 1.6); $0.cutoff = 5000
        })
        list.append(make(b, "Stereo Dust", .stereoSpread, depth: 1.1) {
            $0.waveA = tri; $0.levelB = 0.3; $0.noise = 0.1; $0.cutoff = 2400; $0.lfoRate = 0.6
        })
        list.append(make(b, "Cloud Choir", .detuneCloud, depth: 0.8) {
            $0.waveA = arc; $0.waveB = arc; $0.tuneB = 12; $0.cutoff = 1800
        })
        list.append(make(b, "Wheel Sequence Pad", .wheelWeb, depth: 1.0) {
            $0.tuneB = 7; $0.cutoff = 1400; $0.lfoRate = 0.5
            $0.sequence = pattern(90, base: 48, pitch: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
                                  filter: [0.6, 0.2, -0.2, 0.4, 0.8, 0, -0.4, 0.2, 0.6, 0.1, -0.3, 0.5],
                                  motion: [0.9, -0.9, 0.6, -0.6, 0.3, -0.3, 0.9, -0.9, 0.6, -0.6, 0.3, -0.3],
                                  gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Spread Amp Mult", .ampEnvelopeMult, depth: 0.8) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.1; $0.cutoff = 1200; $0.amp = Env(0.6, 1, 0.9, 2)
        })
        return list
    }

    private static func labSequences() -> [MS26FactorySound] {
        let b = modern(motionBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Seq Web Machine", .seqWeb, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 12; $0.levelB = 0.25
            $0.sequence = pattern(124, base: 40, pitch: [0, 0, 12, 0, 7, 0, 10, 0, 12, 7, 3, 0],
                                  filter: [0.7, -0.3, 0.4, -0.5, 0.8, -0.2, 0.5, -0.4, 0.9, 0.1, -0.3, 0.4],
                                  motion: [0.6, -0.6, 0.6, -0.6, 0.6, -0.6, 0.6, -0.6, 0.6, -0.6, 0.6, -0.6],
                                  gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Seq Drive Bass", .seqDrive, depth: 0.9) {
            $0.waveA = saw; $0.octaveA = -1; $0.octaveB = -1; $0.levelB = 0.3; $0.resonance = 0.5
            $0.sequence = pattern(120, base: 33, pitch: [0, 0, 0, 12, 0, 0, 10, 0, 0, 7, 0, 3],
                                  filter: [0.3, 0.6, -0.3, 0.9, 0.2, 0.5, -0.4, 0.8, 0.1, 0.6, -0.2, 0.7],
                                  motion: Array(repeating: 0, count: 12), gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Seq Web Arp", .seqWeb, depth: 0.6) {
            $0.waveA = square; $0.pwA = 0.3; $0.waveB = tri; $0.octaveB = 1; $0.amp = Env(0.002, 0.25, 0.3, 0.2)
            $0.sequence = pattern(136, base: 52, pitch: [0, 3, 7, 12, 12, 7, 3, 0, -5, 0, 7, 10],
                                  filter: [0.2, 0.4, 0.6, 0.8, 0.6, 0.4, 0.2, 0, -0.2, 0, 0.4, 0.6],
                                  motion: [0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, -0.5, 0.5, -0.5],
                                  gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Seq Drive Lead", .seqDrive, depth: 0.7) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 7; $0.levelB = 0.3; $0.cutoff = 1800
            $0.sequence = pattern(112, base: 57, pitch: [0, 0, 3, 5, 7, 7, 10, 12, 10, 7, 5, 3],
                                  filter: [0, 0.3, 0.5, 0.2, 0.7, 0.4, 0.9, 0.6, 0.3, 0.1, -0.2, -0.4],
                                  motion: Array(repeating: 0, count: 12), gates: "x.xx.xx.xxxx")
        })
        list.append(make(b, "Pan Chase Seq", .panChase, depth: 0.8) {
            $0.waveA = tri; $0.waveB = square; $0.tuneB = 12; $0.levelB = 0.3; $0.lfoRate = 0.7
            $0.sequence = pattern(118, base: 48, pitch: [0, 7, 3, 10, 0, 7, 5, 12, 0, 7, 3, 10],
                                  filter: [0.3, 0.6, 0.1, 0.7, 0.3, 0.5, 0.2, 0.9, 0.3, 0.6, 0.1, 0.7],
                                  motion: [0.9, -0.9, 0.9, -0.9, 0.9, -0.9, 0.9, -0.9, 0.9, -0.9, 0.9, -0.9],
                                  gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Crossfire Sequencer", .pulseCrossfire, depth: 0.6) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 7; $0.lfoRate = 6.5
            $0.sequence = pattern(130, base: 43, pitch: [0, 12, 0, 12, 3, 12, 0, 12, 5, 12, 7, 12],
                                  filter: Array(repeating: 0, count: 12),
                                  motion: Array(repeating: 0, count: 12), gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Step Ringer", .seqTrigger, depth: 0.6) {
            $0.waveA = tri; $0.waveB = square; $0.ring = 0.3; $0.tuneB = 5
            $0.sequence = pattern(104, base: 50, pitch: [0, 0, 7, 0, 0, 12, 0, 5, 0, 0, 10, 0],
                                  filter: [0.9, -0.5, 0.6, -0.5, 0.9, -0.5, 0.4, -0.5, 0.8, -0.5, 0.5, -0.5],
                                  motion: Array(repeating: 0, count: 12), gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Crossover Sequence", .envelopeCrossover, depth: 0.7) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = -12; $0.amp = Env(0.002, 0.3, 0.4, 0.15)
            $0.sequence = pattern(122, base: 38, pitch: [0, 12, 0, 10, 0, 7, 0, 12, 0, 5, 3, 0],
                                  filter: [0.4, 0, 0.6, 0, 0.3, 0, 0.7, 0, 0.5, 0, 0.2, 0],
                                  motion: Array(repeating: 0, count: 12), gates: "xx.xx.xx.xx.")
        })
        list.append(make(b, "Stacked Sequence", .stackedSweep, depth: 0.7) {
            $0.waveA = saw; $0.levelB = 0.2; $0.amp = Env(0.002, 0.25, 0.5, 0.15)
            $0.sequence = pattern(126, base: 45, pitch: [0, 0, 12, 0, 3, 0, 7, 0, 10, 0, 12, 0],
                                  filter: [0.3, -0.2, 0.5, -0.2, 0.3, -0.2, 0.6, -0.2, 0.4, -0.2, 0.7, -0.2],
                                  motion: Array(repeating: 0, count: 12), gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "LFO Mult Sequence", .lfoMult, depth: 0.5) {
            $0.waveA = tri; $0.waveB = saw; $0.tuneB = 12; $0.levelB = 0.3; $0.lfoRate = 4
            $0.sequence = pattern(116, base: 48, pitch: [0, 3, 0, 7, 0, 10, 0, 12, 0, 7, 0, 3],
                                  filter: [0.2, 0.5, 0.1, 0.6, 0.2, 0.7, 0.1, 0.8, 0.2, 0.6, 0.1, 0.5],
                                  motion: Array(repeating: 0, count: 12), gates: "xxxxxxxxxxxx")
        })
        return list
    }

    private static func labDrums() -> [MS26FactorySound] {
        let b = modern(percBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Lab Kick", .kickDrop, depth: 1.1) {
            $0.waveA = tri; $0.octaveA = -1; $0.cutoff = 500; $0.drive = 0.3; $0.amp = Env(0.001, 0.4, 0.0, 0.15)
        })
        list.append(make(b, "Lab Snare", .noiseHat, depth: 0.8) {
            $0.waveA = tri; $0.noise = 0.55; $0.cutoff = 2800; $0.resonance = 0.25; $0.pitchEnv = 0.1
            $0.amp = Env(0.001, 0.18, 0.0, 0.12)
        })
        list.append(make(b, "Lab Hat", .noiseHat, depth: 1.3) {
            $0.levelA = 0; $0.noise = 0.9; $0.highpass = 5000; $0.cutoff = 12000; $0.amp = Env(0.001, 0.04, 0.0, 0.03)
        })
        list.append(make(b, "Lab Clap", .punch, depth: 0.9) {
            $0.levelA = 0.1; $0.noise = 0.75; $0.highpass = 900; $0.cutoff = 2500; $0.resonance = 0.3
            $0.amp = Env(0.001, 0.2, 0.0, 0.15)
        })
        list.append(make(b, "Lab Tom", .envelopeSnap, depth: 0.7) {
            $0.waveA = tri; $0.cutoff = 1200; $0.amp = Env(0.001, 0.4, 0.0, 0.25)
        })
        list.append(make(b, "Lab Rim", .gatePing, depth: 1.0) {
            $0.waveA = square; $0.pwA = 0.15; $0.cutoff = 1800; $0.resonance = 0.6; $0.amp = Env(0.001, 0.05, 0.0, 0.04)
        })
        list.append(make(b, "Lab Cowbell", .bellStack, depth: 0.6) {
            $0.waveA = square; $0.waveB = square; $0.levelB = 0.6; $0.tuneB = 7.3; $0.cutoff = 2600
            $0.amp = Env(0.001, 0.3, 0.0, 0.2)
        })
        list.append(make(b, "Lab Zap", .envelopeSnap, depth: 1.2) {
            $0.waveA = saw; $0.cutoff = 2500; $0.resonance = 0.5; $0.amp = Env(0.001, 0.15, 0.0, 0.1)
        })
        list.append(make(b, "Lab Clank", .velocityFM, depth: 1.0) {
            $0.waveA = square; $0.levelB = 0.3; $0.tuneB = 6.5; $0.cutoff = 3500; $0.amp = Env(0.001, 0.3, 0.0, 0.25)
        })
        list.append(make(b, "Lab Growl Thump", .growlStack, depth: 0.7) {
            $0.waveA = tri; $0.octaveA = -2; $0.cutoff = 300; $0.pitchEnv = 0.18; $0.amp = Env(0.001, 0.3, 0.0, 0.12)
        })
        return list
    }

    private static func labEvolvers() -> [MS26FactorySound] {
        let b = modern(droneBase)
        var list: [MS26FactorySound] = []
        list.append(make(b, "Evolver One", .evolver, depth: 1.0) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 7.02; $0.lfoRate = 0.12; $0.cutoff = 800
        })
        list.append(make(b, "Full Web Drone", .fullWeb, depth: 0.7) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.15; $0.lfoRate = 0.2; $0.cutoff = 700
        })
        list.append(make(b, "Tape Planet", .tapeWarble, depth: 1.2) {
            $0.waveA = tri; $0.waveB = arc; $0.tuneB = 12; $0.lfoRate = 0.3; $0.cutoff = 1300
        })
        list.append(make(b, "Talking Planet", .talkFilter, depth: 0.8) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 5; $0.lfoRate = 0.15; $0.cutoff = 900; $0.resonance = 0.45
        })
        list.append(make(b, "Wobble Planet", .wobbleStack, depth: 0.7) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = -12; $0.lfoRate = 0.25; $0.cutoff = 600
        })
        list.append(make(b, "Growing Static", .driveStack, depth: 0.7) {
            $0.waveA = edge; $0.levelB = 0.3; $0.noise = 0.15; $0.lfoRate = 0.2; $0.cutoff = 900; $0.drive = 0.3
        })
        list.append(make(b, "Tape Ghosts", .tapeWarble, depth: 0.9) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.1; $0.lfoRate = 0.18; $0.cutoff = 1000
            $0.amp = Env(2, 3, 1, 5)
        })
        list.append(make(b, "Wobble Ocean", .wobbleStack, depth: 0.5) {
            $0.waveA = tri; $0.waveB = saw; $0.tuneB = 7; $0.lfoRate = 0.1; $0.cutoff = 900; $0.noise = 0.1
        })
        list.append(make(b, "PWM Quad Nebula", .pwmQuad, depth: 0.5) {
            $0.waveA = arc; $0.waveB = square; $0.tuneB = 12; $0.lfoRate = 0.15; $0.cutoff = 1100
        })
        list.append(make(b, "Evolver Two", .evolver, depth: 0.7) {
            $0.waveA = square; $0.waveB = tri; $0.tuneB = 3.02; $0.lfoRate = 0.2; $0.ring = 0.2; $0.cutoff = 1000
        })
        return list
    }
}
