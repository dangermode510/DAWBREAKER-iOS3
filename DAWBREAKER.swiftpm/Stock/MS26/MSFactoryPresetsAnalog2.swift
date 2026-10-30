// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// MARK: - ANALOG, the second ten of every category (1.0)
//
// Written the same way as FactoryPresets.swift (same starting sounds, same units, one recipe per
// sound). Every one is patched: about half use the first 20 router setups, half the MULTI CORD
// setups that stack cords in one jack or split one source to many.
//
// The ideas behind them come from classic semi-modular and workstation sound design: the MS-20's
// screaming high-pass/low-pass pair, audio-rate filter FM and ring mod; Jupiter, Juno and SH
// style brass, strings and basses as heard through Roland's ZENOLOGY; and the slow, layered,
// always-moving pads and textures Omnisphere is known for. The recipes themselves are original.

extension MS26FactoryBank {
    static func analogBass2() -> [MS26FactorySound] {
        let b = bassBase
        var list: [MS26FactorySound] = []
        // MS-20 style: both filters pinched together, the low-pass screaming.
        list.append(make(b, "Twin Peak Bass", .stackedSweep, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.pwB = 0.35; $0.cutoff = 420; $0.resonance = 0.62
            $0.highpass = 120; $0.highpassRes = 0.35; $0.drive = 0.3
        })
        // SH-101 style: one square, sub octave, snappy envelope.
        list.append(make(b, "Mono Pocket", .velocityWeb, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.42; $0.waveB = square; $0.octaveB = -2; $0.levelB = 0.5; $0.tuneB = 0
            $0.cutoff = 480; $0.mod = Env(0.001, 0.18, 0.05, 0.1)
        })
        // Acid line: saw, high peak, glide, the ENV doing the talking.
        list.append(make(b, "Acid Relay", .envelopeMult, depth: 0.8) {
            $0.waveA = saw; $0.levelB = 0; $0.cutoff = 340; $0.resonance = 0.74; $0.envAmount = 0.7
            $0.mod = Env(0.001, 0.2, 0.0, 0.1); $0.glide = 0.06; $0.drive = 0.25
        })
        list.append(make(b, "Rubber Floor", .punch, depth: 0.8) {
            $0.waveA = tri; $0.waveB = square; $0.octaveB = -1; $0.pwB = 0.25; $0.levelB = 0.3
            $0.cutoff = 360; $0.resonance = 0.3
        })
        list.append(make(b, "Grit Engine", .growlStack, depth: 0.7) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 7; $0.levelB = 0.3; $0.cutoff = 520; $0.resonance = 0.4; $0.drive = 0.45
        })
        list.append(make(b, "Wheel Snarl", .wheelGrowl, depth: 0.9) {
            $0.waveA = edge; $0.waveB = saw; $0.octaveB = -2; $0.cutoff = 600; $0.resonance = 0.3
        })
        list.append(make(b, "Fat Unison Low", .detuneCloud, depth: 0.7) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.18; $0.levelB = 0.7; $0.cutoff = 780; $0.resonance = 0.2
        })
        list.append(make(b, "Ring Bottom", .audioFilter, depth: 0.6) {
            $0.waveA = square; $0.waveB = tri; $0.tuneB = 5; $0.ring = 0.35; $0.cutoff = 460; $0.resonance = 0.45
        })
        list.append(make(b, "Sequence Low", .seqDrive, depth: 0.8) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = -2; $0.cutoff = 500; $0.resonance = 0.5
            $0.amp = Env(0.002, 0.25, 0.4, 0.08)
            $0.sequence = pattern(118, base: 33, pitch: [0, 0, 12, 0, 0, 10, 0, 7, 0, 0, 3, 5],
                                  filter: [0.6, -0.2, 0.3, -0.4, 0.8, -0.1, 0.2, -0.3, 0.5, -0.2, 0.4, 0.1],
                                  motion: [0.3, -0.3, 0.3, -0.3, 0.3, -0.3, 0.3, -0.3, 0.3, -0.3, 0.3, -0.3],
                                  gates: "xx.xx.xxx.xx")
        })
        list.append(make(b, "Pressure Bass", .pressureWah, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.3; $0.waveB = saw; $0.levelB = 0.35; $0.cutoff = 380; $0.resonance = 0.4
            $0.amp = Env(0.004, 0.6, 0.9, 0.2)
        })
        return list
    }

    static func analogLeads2() -> [MS26FactorySound] {
        let b = leadBase
        var list: [MS26FactorySound] = []
        // MS-20 lead: high-pass ringing over a driven low-pass.
        list.append(make(b, "Scream Line", .resonanceStack, depth: 0.9) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 12; $0.levelB = 0.25
            $0.cutoff = 2200; $0.resonance = 0.66; $0.highpass = 260; $0.highpassRes = 0.4; $0.drive = 0.4
        })
        list.append(make(b, "Sync Torch", .envelopeSnap, depth: 0.8) {
            $0.waveA = square; $0.waveB = saw; $0.tuneB = 7; $0.cutoff = 3000; $0.resonance = 0.3; $0.drive = 0.3
        })
        list.append(make(b, "Pressure Solo", .pressureWeb, depth: 0.9) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.12; $0.cutoff = 2000; $0.vibrato = 0.006
        })
        list.append(make(b, "Twin Fifth Lead", .vibratoStack, depth: 0.9) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 7; $0.levelB = 0.4; $0.cutoff = 2600; $0.glide = 0.08
        })
        list.append(make(b, "FM Needle", .fmStack, depth: 0.7) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 12; $0.levelB = 0.15; $0.cutoff = 4200; $0.resonance = 0.2
        })
        list.append(make(b, "Mono Wail", .wheelVibrato, depth: 1.0) {
            $0.waveA = square; $0.pwA = 0.32; $0.waveB = square; $0.tuneB = -0.08; $0.cutoff = 2400; $0.resonance = 0.4
            $0.glide = 0.1
        })
        list.append(make(b, "Talk Lead", .talkFilter, depth: 0.8) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = -1; $0.cutoff = 1500; $0.resonance = 0.5; $0.lfoRate = 2.4
        })
        list.append(make(b, "Edge Of Noise", .breath, depth: 0.8) {
            $0.waveA = edge; $0.levelB = 0.2; $0.noise = 0.12; $0.cutoff = 2800; $0.resonance = 0.25
        })
        list.append(make(b, "Velocity Rocket", .velocityBite, depth: 1.1) {
            $0.waveA = saw; $0.waveB = saw; $0.octaveB = 1; $0.levelB = 0.3; $0.tuneB = 0.06
            $0.cutoff = 1800; $0.resonance = 0.35; $0.drive = 0.25; $0.glide = 0.03
        })
        list.append(make(b, "Cross Wire Lead", .crossFMWeb, depth: 0.6) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 5; $0.levelB = 0.3; $0.cutoff = 3200; $0.resonance = 0.3
        })
        return list
    }

    static func analogPlucks2() -> [MS26FactorySound] {
        let b = pluckBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Ping Relay", .gatePing, depth: 0.8) {
            $0.waveA = square; $0.waveB = tri; $0.tuneB = 12; $0.cutoff = 800; $0.resonance = 0.45
        })
        list.append(make(b, "Velvet Pick", .stackedSweep, depth: 0.7) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.1; $0.cutoff = 700
        })
        list.append(make(b, "FM Tine Pluck", .bellStack, depth: 0.6) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 7; $0.levelB = 0.15; $0.cutoff = 2400
            $0.amp = Env(0.001, 0.6, 0.0, 0.4)
        })
        list.append(make(b, "Res Drop Pluck", .filterSweep, depth: 1.2) {
            $0.waveA = saw; $0.levelB = 0; $0.cutoff = 500; $0.resonance = 0.7; $0.mod = Env(0.001, 0.12, 0.0, 0.1)
        })
        list.append(make(b, "Stereo Seed", .stereoSpread, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.3; $0.waveB = square; $0.tuneB = 7; $0.cutoff = 1000
        })
        list.append(make(b, "Snap Harp", .keyMap, depth: 0.8) {
            $0.waveA = tri; $0.waveB = saw; $0.octaveB = 1; $0.levelB = 0.2; $0.cutoff = 1300
            $0.amp = Env(0.001, 0.9, 0.0, 0.7)
        })
        list.append(make(b, "Woody Click", .noiseHat, depth: 0.5) {
            $0.waveA = tri; $0.levelB = 0; $0.noise = 0.06; $0.cutoff = 1100; $0.resonance = 0.35
            $0.amp = Env(0.001, 0.22, 0.0, 0.15)
        })
        list.append(make(b, "Pulse Arp", .pulseTrain, depth: 0.6) {
            $0.waveA = square; $0.pwA = 0.2; $0.levelB = 0.2; $0.lfoRate = 8; $0.lfoShape = squareLFO
            $0.amp = Env(0.001, 0.8, 0.3, 0.4); $0.cutoff = 900
        })
        list.append(make(b, "Bent Wire", .kickDrop, depth: 0.2) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 12; $0.cutoff = 1200; $0.resonance = 0.3
        })
        list.append(make(b, "Mallet Circuit", .ampEnvelopeMult, depth: 0.6) {
            $0.waveA = arc; $0.waveB = tri; $0.octaveB = 2; $0.tuneB = 0; $0.levelB = 0.2; $0.cutoff = 1600
            $0.amp = Env(0.001, 0.5, 0.0, 0.35)
        })
        return list
    }

    static func analogKeys2() -> [MS26FactorySound] {
        let b = keysBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Tine Signal", .velocityFM, depth: 0.5) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 12; $0.levelB = 0.2; $0.cutoff = 2800
        })
        list.append(make(b, "Juno Room", .pwmQuad, depth: 0.6) {
            $0.waveA = square; $0.waveB = square; $0.octaveB = 0; $0.tuneB = 0.08; $0.levelB = 0.5
            $0.cutoff = 1900; $0.lfoRate = 0.6
        })
        list.append(make(b, "Clav Contact", .velocityWeb, depth: 0.7) {
            $0.waveA = square; $0.pwA = 0.18; $0.waveB = saw; $0.octaveB = 1; $0.levelB = 0.2
            $0.cutoff = 1500; $0.resonance = 0.3; $0.amp = Env(0.001, 0.5, 0.2, 0.15)
        })
        list.append(make(b, "Organ Drawbar", .keyBright, depth: 0.4) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveB = 1; $0.tuneB = 7; $0.levelB = 0.4
            $0.amp = Env(0.003, 0.2, 1, 0.08); $0.envAmount = 0
        })
        list.append(make(b, "Felt Piano", .airLift, depth: 0.6) {
            $0.waveA = tri; $0.waveB = arc; $0.levelB = 0.25; $0.cutoff = 1600
            $0.amp = Env(0.002, 1.8, 0.2, 0.6)
        })
        list.append(make(b, "Wurl Circuit", .ampEnvelopeMult, depth: 0.5) {
            $0.waveA = square; $0.pwA = 0.4; $0.waveB = tri; $0.octaveB = 1; $0.drive = 0.2; $0.cutoff = 2000
        })
        list.append(make(b, "Toy Grand", .bellStack, depth: 0.4) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 12; $0.levelB = 0.2; $0.amp = Env(0.001, 1.4, 0.1, 0.8)
        })
        list.append(make(b, "Rotary Keys", .stereoSpread, depth: 0.7) {
            $0.waveA = tri; $0.waveB = square; $0.octaveB = 1; $0.lfoRate = 6; $0.amp = Env(0.003, 0.3, 0.9, 0.15)
        })
        list.append(make(b, "Pressure Keys", .pressureWeb, depth: 0.5) {
            $0.waveA = saw; $0.waveB = tri; $0.levelB = 0.4; $0.cutoff = 1400
        })
        list.append(make(b, "Dusty Vibes", .tapeWarble, depth: 0.8) {
            $0.waveA = arc; $0.waveB = tri; $0.octaveB = 2; $0.levelB = 0.15; $0.lfoRate = 0.8
            $0.amp = Env(0.002, 1.6, 0.0, 1.0)
        })
        return list
    }

    static func analogPads2() -> [MS26FactorySound] {
        let b = padBase
        var list: [MS26FactorySound] = []
        // Omnisphere style: slow, layered, never sitting still.
        list.append(make(b, "Evolving Glass", .evolver, depth: 0.8) {
            $0.waveA = arc; $0.waveB = saw; $0.octaveB = 1; $0.tuneB = 0.08; $0.levelB = 0.4; $0.cutoff = 1500
            $0.lfoRate = 0.15; $0.amp = Env(1.6, 2, 0.9, 3.5)
        })
        list.append(make(b, "Jupiter Strings", .pwmChorus, depth: 0.8) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 0.1; $0.pwmB = 0.3; $0.cutoff = 2100; $0.resonance = 0.1
            $0.amp = Env(0.6, 1.2, 0.9, 1.8)
        })
        list.append(make(b, "Cloud Drift", .detuneCloud, depth: 1.0) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.2; $0.cutoff = 1300; $0.lfoRate = 0.3
        })
        list.append(make(b, "Fifth Horizon", .lfoMult, depth: 0.5) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 7; $0.levelB = 0.45; $0.cutoff = 1700; $0.lfoRate = 0.25
        })
        list.append(make(b, "Breathing Choir", .breath, depth: 0.7) {
            $0.waveA = tri; $0.waveB = arc; $0.tuneB = 12; $0.noise = 0.08; $0.cutoff = 1200; $0.resonance = 0.3
            $0.amp = Env(1.2, 2, 0.9, 3)
        })
        list.append(make(b, "Pressure Bloom", .quadFilter, depth: 0.6) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.15; $0.cutoff = 900; $0.lfoRate = 0.2
        })
        list.append(make(b, "Stereo Ether", .stereoSpread, depth: 0.9) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 0.09; $0.pwmA = 0.3; $0.pwmB = 0.3; $0.cutoff = 1600
            $0.lfoRate = 0.18
        })
        list.append(make(b, "Ring Haze", .tapeWarble, depth: 1.0) {
            $0.waveA = tri; $0.waveB = tri; $0.tuneB = 7.05; $0.ring = 0.25; $0.cutoff = 2200; $0.lfoRate = 0.35
        })
        list.append(make(b, "Slow Sweep Pad", .envelopeCrossover, depth: 0.6) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.11; $0.cutoff = 600; $0.resonance = 0.35
            $0.amp = Env(1.5, 2, 0.9, 3); $0.mod = Env(3.5, 3, 0.6, 3)
        })
        list.append(make(b, "Analog Aurora", .wideUnison, depth: 1.0) {
            $0.waveA = saw; $0.waveB = saw; $0.octaveB = 1; $0.tuneB = 0.1; $0.levelB = 0.35; $0.cutoff = 1900; $0.lfoRate = 0.22
            $0.amp = Env(1.1, 1.5, 0.85, 3.2)
        })
        return list
    }

    static func analogBrass2() -> [MS26FactorySound] {
        let b = brassBase
        var list: [MS26FactorySound] = []
        // Jupiter / OB style brass: the swell is ENV 2, the bite is velocity.
        list.append(make(b, "Swell Section", .stackedSweep, depth: 0.7) {
            $0.cutoff = 900; $0.mod = Env(0.12, 0.6, 0.4, 0.3)
        })
        list.append(make(b, "Bite Brass", .velocityWeb, depth: 0.6) {
            $0.waveB = square; $0.pwB = 0.4; $0.cutoff = 1000; $0.drive = 0.2
        })
        list.append(make(b, "Fanfare Fifths", .envelopeMult, depth: 0.5) {
            $0.tuneB = 7; $0.levelB = 0.45; $0.cutoff = 1300
        })
        list.append(make(b, "Pressure Horns", .pressureWeb, depth: 0.7) {
            $0.cutoff = 1100; $0.amp = Env(0.08, 0.5, 0.85, 0.3)
        })
        list.append(make(b, "Synth Trumpet", .vibratoStack, depth: 0.8) {
            $0.waveA = saw; $0.levelB = 0.2; $0.tuneB = 12; $0.cutoff = 1400; $0.resonance = 0.25
            $0.amp = Env(0.04, 0.4, 0.85, 0.2)
        })
        list.append(make(b, "Low Tuba Stack", .punch, depth: 0.6) {
            $0.octaveA = -1; $0.octaveB = -1; $0.cutoff = 700; $0.resonance = 0.2
        })
        list.append(make(b, "Stab Horn", .ampEnvelopeMult, depth: 0.6) {
            $0.amp = Env(0.01, 0.35, 0.3, 0.2); $0.mod = Env(0.01, 0.3, 0.1, 0.2); $0.cutoff = 1500
        })
        list.append(make(b, "Wheel Brass", .wheelWeb, depth: 0.6) {
            $0.waveB = square; $0.pwB = 0.3; $0.cutoff = 800
        })
        list.append(make(b, "Saw Choir Brass", .detuneCloud, depth: 0.6) {
            $0.tuneB = 0.16; $0.levelB = 0.65; $0.cutoff = 1200; $0.amp = Env(0.15, 0.8, 0.9, 0.6)
        })
        list.append(make(b, "Growl Bone", .growlStack, depth: 0.5) {
            $0.octaveA = -1; $0.cutoff = 900; $0.resonance = 0.3; $0.drive = 0.3
        })
        return list
    }

    static func analogMotion2() -> [MS26FactorySound] {
        let b = motionBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Robot Chatter", .sampleHoldRhythm, depth: 0.9) {
            $0.lfoRate = 7; $0.lfoShape = squareLFO; $0.waveA = saw; $0.waveB = square; $0.tuneB = 12; $0.resonance = 0.6
            $0.amp = Env(0.002, 0.3, 0.8, 0.2)
        })
        list.append(make(b, "Twin Clock", .doubleTrigger, depth: 0.8) {
            $0.lfoRate = 5; $0.lfoShape = squareLFO; $0.waveA = square; $0.pwA = 0.3; $0.amp = Env(0.002, 0.3, 0.8, 0.2)
        })
        list.append(make(b, "Step Web", .seqWeb, depth: 0.8) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 7; $0.levelB = 0.25
            $0.sequence = pattern(126, base: 40, pitch: [0, 7, 12, 7, 0, 3, 10, 3, 0, 5, 12, 5],
                                  filter: [0.4, -0.2, 0.7, -0.3, 0.2, -0.5, 0.6, -0.1, 0.3, -0.4, 0.8, 0],
                                  motion: [0.6, -0.6, 0.3, -0.3, 0.6, -0.6, 0.3, -0.3, 0.6, -0.6, 0.3, -0.3],
                                  gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Gate Machine", .seqTrigger, depth: 0.8) {
            $0.waveA = square; $0.pwA = 0.25; $0.levelB = 0.2; $0.resonance = 0.55
            $0.sequence = pattern(132, base: 43, pitch: [0, 12, 3, 12, 0, 10, 7, 12, 0, 12, 5, 3],
                                  filter: [0.5, 0.1, -0.3, 0.6, 0.2, -0.4, 0.7, 0, 0.4, 0.1, -0.2, 0.8],
                                  motion: Array(repeating: 0, count: 12), gates: "x.xx.xx.xxx.")
        })
        list.append(make(b, "Random Gates", .randomTrigger, depth: 0.9) {
            $0.lfoRate = 6; $0.waveA = edge; $0.waveB = square; $0.tuneB = 7; $0.resonance = 0.5
            $0.amp = Env(0.002, 0.3, 0.8, 0.3)
        })
        list.append(make(b, "Wobble Factory", .wobbleStack, depth: 0.8) {
            $0.lfoRate = 2; $0.lfoShape = sine; $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.1; $0.octaveA = -1
            $0.octaveB = -1; $0.amp = Env(0.002, 0.3, 0.9, 0.2); $0.cutoff = 600
        })
        list.append(make(b, "Pulse Chase", .pulseTrain, depth: 0.8) {
            $0.lfoRate = 4; $0.lfoShape = squareLFO; $0.waveA = square; $0.waveB = saw; $0.tuneB = 12
            $0.amp = Env(0.002, 0.3, 0.8, 0.3)
        })
        list.append(make(b, "Pan Sequencer", .panChase, depth: 0.9) {
            $0.lfoRate = 0.8; $0.waveA = tri; $0.waveB = square; $0.tuneB = 12; $0.levelB = 0.3
            $0.sequence = pattern(110, base: 52, pitch: [0, 3, 7, 12, 7, 3, 0, -5, 0, 5, 7, 10],
                                  filter: [0.2, 0.4, 0.6, 0.8, 0.6, 0.4, 0.2, 0, -0.2, 0, 0.3, 0.5],
                                  motion: [0.8, -0.8, 0.5, -0.5, 0.8, -0.8, 0.5, -0.5, 0.8, -0.8, 0.5, -0.5],
                                  gates: "xxxxxxxxxxxx")
        })
        list.append(make(b, "Evolving Engine", .evolver, depth: 1.0) {
            $0.lfoRate = 0.6; $0.waveA = square; $0.waveB = square; $0.tuneB = 7.03; $0.amp = Env(0.3, 1, 0.9, 1.2)
        })
        list.append(make(b, "Crossfire Loop", .pulseCrossfire, depth: 0.8) {
            $0.lfoRate = 1.2; $0.waveA = square; $0.waveB = square; $0.tuneB = 5; $0.amp = Env(0.01, 0.5, 0.8, 0.5)
        })
        return list
    }

    static func analogDrones2() -> [MS26FactorySound] {
        let b = droneBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Turbine Hum", .growlStack, depth: 0.5) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 0.06; $0.cutoff = 500; $0.resonance = 0.4
        })
        list.append(make(b, "Deep Space Web", .evolver, depth: 0.9) {
            $0.waveA = arc; $0.waveB = saw; $0.tuneB = 7.02; $0.lfoRate = 0.1; $0.cutoff = 700
        })
        list.append(make(b, "Cathedral Sub", .envelopeCrossover, depth: 0.5) {
            $0.waveA = tri; $0.waveB = tri; $0.octaveA = -2; $0.octaveB = 0; $0.tuneB = 0.04; $0.cutoff = 1200
        })
        list.append(make(b, "Ring Monolith", .audioFilter, depth: 0.5) {
            $0.waveA = square; $0.waveB = tri; $0.tuneB = 6; $0.ring = 0.5; $0.cutoff = 800; $0.resonance = 0.5
        })
        list.append(make(b, "Random Reactor", .randomWeb, depth: 0.7) {
            $0.lfoRate = 0.5; $0.waveA = saw; $0.waveB = saw; $0.tuneB = -0.2; $0.resonance = 0.55
        })
        list.append(make(b, "Pressure Abyss", .pressureWah, depth: 0.7) {
            $0.waveA = saw; $0.waveB = square; $0.octaveB = -2; $0.cutoff = 400; $0.resonance = 0.5
        })
        list.append(make(b, "Noise Tide", .breath, depth: 0.9) {
            $0.waveA = tri; $0.levelB = 0.3; $0.noise = 0.25; $0.cutoff = 900; $0.resonance = 0.6; $0.lfoRate = 0.1
        })
        list.append(make(b, "Detuned Monument", .detuneCloud, depth: 1.2) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.25; $0.cutoff = 1000; $0.lfoRate = 0.12
        })
        list.append(make(b, "Talking Void", .talkFilter, depth: 0.7) {
            $0.waveA = saw; $0.waveB = edge; $0.tuneB = 7; $0.lfoRate = 0.3; $0.cutoff = 900; $0.resonance = 0.5
        })
        list.append(make(b, "Engine Room", .fmStack, depth: 0.5) {
            $0.waveA = tri; $0.waveB = square; $0.tuneB = -12; $0.cutoff = 1100; $0.resonance = 0.3
        })
        return list
    }

    static func analogPerc2() -> [MS26FactorySound] {
        let b = percBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Kick Circuit", .kickDrop, depth: 1.0) {
            $0.waveA = tri; $0.octaveA = -1; $0.cutoff = 600; $0.amp = Env(0.001, 0.35, 0.0, 0.15)
        })
        list.append(make(b, "Snare Wire", .noiseHat, depth: 0.9) {
            $0.waveA = tri; $0.noise = 0.6; $0.cutoff = 2500; $0.resonance = 0.3; $0.amp = Env(0.001, 0.16, 0.0, 0.1)
        })
        list.append(make(b, "Closed Hat", .noiseHat, depth: 1.2) {
            $0.levelA = 0; $0.noise = 0.9; $0.highpass = 3000; $0.cutoff = 9000; $0.amp = Env(0.001, 0.05, 0.0, 0.04)
        })
        list.append(make(b, "Clap Gate", .doubleTrigger, depth: 0.8) {
            $0.levelA = 0.2; $0.noise = 0.7; $0.highpass = 700; $0.cutoff = 3000; $0.lfoRate = 20; $0.lfoShape = squareLFO
            $0.amp = Env(0.001, 0.2, 0.0, 0.12)
        })
        list.append(make(b, "Cowbell 26", .bellStack, depth: 0.5) {
            $0.waveA = square; $0.waveB = square; $0.levelB = 0.6; $0.tuneB = 7.4; $0.cutoff = 2500; $0.resonance = 0.4
            $0.amp = Env(0.001, 0.25, 0.0, 0.15)
        })
        list.append(make(b, "Laser Tom", .envelopeSnap, depth: 0.9) {
            $0.waveA = tri; $0.cutoff = 1800; $0.amp = Env(0.001, 0.3, 0.0, 0.2)
        })
        list.append(make(b, "Rim Ping", .gatePing, depth: 0.9) {
            $0.waveA = square; $0.pwA = 0.2; $0.cutoff = 1500; $0.resonance = 0.6; $0.amp = Env(0.001, 0.06, 0.0, 0.05)
        })
        list.append(make(b, "Metal Clang", .dualFM, depth: 0.8) {
            $0.waveA = square; $0.waveB = square; $0.levelB = 0.3; $0.tuneB = 6.3; $0.cutoff = 4000
            $0.amp = Env(0.001, 0.4, 0.0, 0.3)
        })
        list.append(make(b, "Shaker Grain", .randomWeb, depth: 0.6) {
            $0.levelA = 0; $0.noise = 0.8; $0.highpass = 4000; $0.cutoff = 8000; $0.lfoRate = 12
            $0.amp = Env(0.01, 0.1, 0.0, 0.08)
        })
        list.append(make(b, "Zap Block", .punch, depth: 0.9) {
            $0.waveA = arc; $0.cutoff = 1300; $0.resonance = 0.5; $0.pitchEnv = 0.2; $0.amp = Env(0.001, 0.12, 0.0, 0.1)
        })
        return list
    }

    static func analogFX2() -> [MS26FactorySound] {
        let b = fxBase
        var list: [MS26FactorySound] = []
        list.append(make(b, "Sci-Fi Chatter", .randomTrigger, depth: 1.0) {
            $0.lfoRate = 9; $0.waveA = square; $0.waveB = saw; $0.tuneB = 7; $0.resonance = 0.7
        })
        list.append(make(b, "Laser Rain", .pulseTrain, depth: 1.0) {
            $0.lfoRate = 6; $0.lfoShape = sawLFO; $0.waveA = tri; $0.pitchEnv = 0.3; $0.cutoff = 3000
        })
        list.append(make(b, "Ring Alarm", .crossFMWeb, depth: 1.0) {
            $0.waveA = square; $0.waveB = square; $0.tuneB = 11; $0.ring = 0.6; $0.cutoff = 3500
        })
        list.append(make(b, "Wind Tunnel", .breath, depth: 1.2) {
            $0.levelA = 0; $0.levelB = 0; $0.noise = 0.8; $0.cutoff = 1200; $0.resonance = 0.75; $0.lfoRate = 0.2
            $0.amp = Env(1.5, 2, 1, 2.5)
        })
        list.append(make(b, "Robot Voice", .talkFilter, depth: 1.2) {
            $0.waveA = saw; $0.waveB = square; $0.tuneB = 12; $0.lfoRate = 5; $0.lfoShape = squareLFO; $0.resonance = 0.65
        })
        list.append(make(b, "Tape Stop", .tapeWarble, depth: 1.5) {
            $0.waveA = saw; $0.waveB = saw; $0.tuneB = 0.2; $0.lfoRate = 0.4; $0.vibrato = 0.02
            $0.mod = Env(0.5, 1.5, 0.0, 1)
        })
        list.append(make(b, "Bubble Burst", .sampleHoldRhythm, depth: 1.0) {
            $0.lfoRate = 14; $0.waveA = tri; $0.levelB = 0; $0.cutoff = 1500; $0.resonance = 0.8
        })
        list.append(make(b, "Siren Web", .lfoMult, depth: 1.4) {
            $0.lfoRate = 0.6; $0.waveA = square; $0.vibrato = 0.2; $0.cutoff = 3000
        })
        list.append(make(b, "Static Storm", .driveStack, depth: 1.0) {
            $0.waveA = edge; $0.noise = 0.5; $0.drive = 0.6; $0.cutoff = 2000; $0.resonance = 0.4
        })
        list.append(make(b, "Dial Up", .fullWeb, depth: 1.0) {
            $0.lfoRate = 11; $0.waveA = square; $0.waveB = square; $0.octaveB = 1; $0.tuneB = 7; $0.ring = 0.4; $0.resonance = 0.5
        })
        return list
    }
}
