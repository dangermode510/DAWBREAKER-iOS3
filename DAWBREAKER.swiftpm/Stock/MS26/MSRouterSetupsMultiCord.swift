// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// MARK: - The 50 MULTI CORD Patch Router setups
//
// Made for the many-to-many Patch Router: one SOURCE can feed several DESTINATIONS (a mult), and
// one DESTINATION takes up to `PanelRouting.cordsPerInput` cords, which add together there. Every
// setup here does at least one of the two, most do both. They show up in ROUTER MEMORY under
// MULTI CORD (RTR 21 … RTR 70) and the PATCH LAB bank is built on them.
//
// Same units as the first 20 setups: pitch cords are tiny on purpose (0.04 is about one semitone),
// filter cords move the cutoff up to 4 octaves at 1. The trigger jack only ever gets gates, LFO,
// random or sequencer cords (ENV 2 fires from the sum), and ENV 1 TRIG is left alone so a note
// always starts and stops with the key.

extension MS26RouterPreset {
    struct MultiCordSetup {
        let title: String
        let summary: String
        let cords: [(MS26Jack, MS26Jack, Float)]
    }

    /// Title, sound and cords of one of the MULTI CORD setups (RTR 21 and up).
    var multiCord: MultiCordSetup {
        switch self {
        case .stackedSweep:
            return .init(title: "STACKED SWEEP",
                         summary: "ENV 2, velocity and key position all open the filter together. Play harder for drive.",
                         cords: [(.eg2Out, .lpf, 0.40), (.velocityOut, .lpf, 0.25), (.keyboardCV, .lpf, 0.20), (.eg2Out, .driveIn, 0.20)])
        case .quadFilter:
            return .init(title: "QUAD FILTER",
                         summary: "Four cords in LP CUTOFF: ENV 2, the LFO, pressure and the mod wheel, all summed.",
                         cords: [(.eg2Out, .lpf, 0.35), (.mgTriangle, .lpf, 0.15), (.aftertouchOut, .lpf, 0.25), (.wheel, .lpf, 0.30)])
        case .envelopeMult:
            return .init(title: "ENV MULT",
                         summary: "ENV 2 split four ways: filter, both pulse widths in opposite directions, and drive.",
                         cords: [(.eg2Out, .lpf, 0.40), (.eg2Out, .pwmA, 0.35), (.eg2Out, .pwmB, -0.30), (.eg2Out, .driveIn, 0.25)])
        case .lfoMult:
            return .init(title: "LFO MULT",
                         summary: "One LFO moves the filter, OSC A's pulse, the stereo position and a touch of OSC B pitch.",
                         cords: [(.mgTriangle, .lpf, 0.25), (.mgTriangle, .pwmA, 0.30), (.mgTriangle, .panIn, 0.50), (.mgTriangle, .pitchB, 0.004)])
        case .velocityWeb:
            return .init(title: "VELOCITY WEB",
                         summary: "Velocity reaches the filter, drive and both resonances. Soft is round, hard is a snarl.",
                         cords: [(.velocityOut, .lpf, 0.35), (.velocityOut, .driveIn, 0.30), (.velocityOut, .hpRes, 0.20),
                                 (.velocityOut, .lpRes, 0.15), (.eg2Out, .lpf, 0.25)])
        case .pressureWeb:
            return .init(title: "PRESSURE WEB",
                         summary: "Press into a held note: the filter opens, rings, the pulse widens and OSC B leans sharp.",
                         cords: [(.aftertouchOut, .lpf, 0.35), (.aftertouchOut, .lpRes, 0.20), (.aftertouchOut, .pitchB, 0.006),
                                 (.aftertouchOut, .pwmA, 0.30), (.eg2Out, .lpf, 0.25)])
        case .wheelWeb:
            return .init(title: "WHEEL WEB",
                         summary: "The mod wheel morphs five things at once: both filters, both pulse widths and drive.",
                         cords: [(.wheel, .lpf, 0.35), (.wheel, .hpf, 0.20), (.wheel, .pwmA, 0.35), (.wheel, .pwmB, -0.35), (.wheel, .driveIn, 0.25)])
        case .fmStack:
            return .init(title: "FM STACK",
                         summary: "OSC B frequency-modulates OSC A and also shakes the filter. Velocity rings the high-pass.",
                         cords: [(.oscBOut, .pitchA, 0.05), (.oscBOut, .lpf, 0.15), (.eg2Out, .lpf, 0.30), (.velocityOut, .hpRes, 0.15)])
        case .dualFM:
            return .init(title: "DUAL FM",
                         summary: "Each oscillator modulates the other's pitch at audio speed: clangy, complex and alive.",
                         cords: [(.oscBOut, .pitchA, 0.04), (.oscAOut, .pitchB, 0.03), (.eg2Out, .lpf, 0.30), (.eg2Out, .driveIn, 0.20)])
        case .audioFilter:
            return .init(title: "AUDIO FILTER",
                         summary: "Both oscillators and ENV 2 stack into LP CUTOFF: a buzzy, vocal, semi-modular edge.",
                         cords: [(.oscAOut, .lpf, 0.15), (.oscBOut, .lpf, 0.15), (.eg2Out, .lpf, 0.35)])
        case .growlStack:
            return .init(title: "GROWL STACK",
                         summary: "OSC B and noise rough up the filter while ENV 2 and velocity pile on the drive.",
                         cords: [(.oscBOut, .lpf, 0.20), (.whiteNoise, .lpf, 0.08), (.eg2Out, .lpf, 0.30),
                                 (.eg2Out, .driveIn, 0.40), (.velocityOut, .driveIn, 0.20)])
        case .randomWeb:
            return .init(title: "RANDOM WEB",
                         summary: "One random voltage, four places: filter, OSC B pitch, stereo position and pulse width.",
                         cords: [(.randomOut, .lpf, 0.30), (.randomOut, .pitchB, 0.006), (.randomOut, .panIn, 0.60), (.randomOut, .pwmA, 0.30)])
        case .sampleHoldRhythm:
            return .init(title: "S&H RHYTHM",
                         summary: "The LFO re-fires ENV 2 while random steps move the cutoff and resonance: robot chatter.",
                         cords: [(.randomOut, .lpf, 0.35), (.mgTriangle, .trigger, 1.0), (.eg2Out, .lpf, 0.30), (.randomOut, .lpRes, 0.20)])
        case .doubleTrigger:
            return .init(title: "DOUBLE TRIGGER",
                         summary: "The key and the LFO both fire ENV 2 (stacked in TRIG): every note, then a pulse train.",
                         cords: [(.keyboardTrigger, .trigger, 1.0), (.mgTriangle, .trigger, 1.0), (.eg2Out, .lpf, 0.45), (.eg2Out, .pwmA, 0.30)])
        case .seqWeb:
            return .init(title: "SEQ WEB",
                         summary: "The sequencer's pitch row also drives the filter, pulse width, stereo position and drive.",
                         cords: [(.seqCV, .lpf, 0.35), (.seqCV, .pwmA, 0.30), (.seqCV, .panIn, 0.50), (.seqCV, .driveIn, 0.20), (.eg2Out, .lpf, 0.25)])
        case .seqTrigger:
            return .init(title: "SEQ TRIGGER",
                         summary: "Keys and high sequencer steps both fire ENV 2. The steps also lift the resonance.",
                         cords: [(.seqCV, .trigger, 1.0), (.keyboardTrigger, .trigger, 1.0), (.eg2Out, .lpf, 0.40), (.seqCV, .lpRes, 0.20)])
        case .keyMap:
            return .init(title: "KEY MAP",
                         summary: "Key position shapes everything: brighter and thinner up high, warmer and dirtier down low, spread in stereo.",
                         cords: [(.keyboardCV, .lpf, 0.30), (.keyboardCV, .hpf, 0.20), (.keyboardCV, .lpRes, -0.15),
                                 (.keyboardCV, .driveIn, -0.15), (.keyboardCV, .panIn, 0.40)])
        case .stereoSpread:
            return .init(title: "STEREO SPREAD",
                         summary: "Three cords stacked in PAN: the LFO sways, random jumps and key position sets the seat.",
                         cords: [(.mgTriangle, .panIn, 0.40), (.randomOut, .panIn, 0.30), (.keyboardCV, .panIn, 0.25), (.eg2Out, .lpf, 0.25)])
        case .pwmQuad:
            return .init(title: "PWM QUAD",
                         summary: "Two cords in each PWM jack: LFO plus ENV 2 on A, LFO plus random on B. Thick and moving.",
                         cords: [(.mgTriangle, .pwmA, 0.35), (.eg2Out, .pwmA, 0.25), (.mgTriangle, .pwmB, -0.35), (.randomOut, .pwmB, 0.15)])
        case .pulseCrossfire:
            return .init(title: "PULSE CROSSFIRE",
                         summary: "Each oscillator moves the other's pulse width at audio speed, with an LFO stacked on A.",
                         cords: [(.oscAOut, .pwmB, 0.35), (.oscBOut, .pwmA, 0.30), (.mgTriangle, .pwmA, 0.15), (.eg2Out, .lpf, 0.30)])
        case .resonanceStack:
            return .init(title: "RES STACK",
                         summary: "LFO, velocity and pressure stack in LP PEAK. Play into it and the filter starts to sing.",
                         cords: [(.mgTriangle, .lpRes, 0.25), (.velocityOut, .lpRes, 0.20), (.aftertouchOut, .lpRes, 0.20), (.eg2Out, .lpf, 0.35)])
        case .highpassWeb:
            return .init(title: "HIGHPASS WEB",
                         summary: "ENV 2, the LFO and key position stack in HP CUTOFF: thin attacks and breathing lows.",
                         cords: [(.eg2Out, .hpf, 0.25), (.mgTriangle, .hpf, 0.12), (.keyboardCV, .hpf, 0.20),
                                 (.velocityOut, .hpRes, 0.20), (.eg2Out, .lpf, 0.25)])
        case .driveStack:
            return .init(title: "DRIVE STACK",
                         summary: "Four cords in DRIVE: ENV 2, velocity, pressure and a little noise. Grit you can play.",
                         cords: [(.eg2Out, .driveIn, 0.30), (.velocityOut, .driveIn, 0.25), (.aftertouchOut, .driveIn, 0.25),
                                 (.whiteNoise, .driveIn, 0.08), (.eg2Out, .lpf, 0.30)])
        case .kickDrop:
            return .init(title: "KICK DROP",
                         summary: "ENV 2 drops both oscillators' pitch and the filter. Velocity adds extra drop on A.",
                         cords: [(.eg2Out, .pitchA, 0.25), (.eg2Out, .pitchB, 0.25), (.eg2Out, .lpf, 0.40), (.velocityOut, .pitchA, 0.02)])
        case .vibratoStack:
            return .init(title: "VIBRATO STACK",
                         summary: "LFO vibrato on both oscillators, pressure bends A up and random keeps B unstable.",
                         cords: [(.mgTriangle, .pitchA, 0.004), (.mgTriangle, .pitchB, 0.005), (.aftertouchOut, .pitchA, 0.006), (.randomOut, .pitchB, 0.003)])
        case .detuneCloud:
            return .init(title: "DETUNE CLOUD",
                         summary: "Random, LFO and noise each nudge the pitch a hair while the LFO pans: a wide, drifting cloud.",
                         cords: [(.randomOut, .pitchA, 0.004), (.randomOut, .pitchB, -0.004), (.mgTriangle, .pitchB, 0.004),
                                 (.mgTriangle, .panIn, 0.45), (.whiteNoise, .pitchA, 0.004)])
        case .breath:
            return .init(title: "BREATH",
                         summary: "Noise in the filter and OSC B pitch, pressure and velocity open it: a blown, breathy tone.",
                         cords: [(.whiteNoise, .lpf, 0.06), (.whiteNoise, .pitchB, 0.01), (.aftertouchOut, .lpf, 0.30),
                                 (.aftertouchOut, .driveIn, 0.20), (.velocityOut, .lpf, 0.20)])
        case .envelopeCrossover:
            return .init(title: "ENV CROSSOVER",
                         summary: "ENV 1 and ENV 2 share the filter, then split: ENV 1 to drive, ENV 2 to pulse and high-pass.",
                         cords: [(.eg1Out, .lpf, 0.30), (.eg2Out, .lpf, 0.25), (.eg1Out, .driveIn, 0.20), (.eg2Out, .pwmA, 0.35), (.eg2Out, .hpf, 0.10)])
        case .ampEnvelopeMult:
            return .init(title: "AMP ENV MULT",
                         summary: "The amplifier envelope also opens the filter, widens the pulse, pans and lifts OSC B.",
                         cords: [(.eg1Out, .lpf, 0.35), (.eg1Out, .pwmA, 0.30), (.eg1Out, .panIn, 0.30), (.eg1Out, .pitchB, 0.004)])
        case .gatePing:
            return .init(title: "GATE PING",
                         summary: "The key gate pings both resonances and the drive on every note: a percussive ring.",
                         cords: [(.keyboardTrigger, .lpRes, 0.30), (.keyboardTrigger, .hpRes, 0.20), (.keyboardTrigger, .driveIn, 0.15), (.eg2Out, .lpf, 0.35)])
        case .wheelVibrato:
            return .init(title: "WHEEL VIBRATO",
                         summary: "The wheel bends both oscillators apart and opens the filter, with the LFO stacked on the cutoff.",
                         cords: [(.wheel, .pitchA, 0.006), (.wheel, .pitchB, 0.008), (.wheel, .lpf, 0.20), (.mgTriangle, .lpf, 0.15)])
        case .pressureBend:
            return .init(title: "PRESSURE BEND",
                         summary: "Pressure bends both oscillators up about half a semitone and opens the filter.",
                         cords: [(.aftertouchOut, .pitchA, 0.02), (.aftertouchOut, .pitchB, 0.02), (.aftertouchOut, .lpf, 0.30)])
        case .wobbleStack:
            return .init(title: "WOBBLE STACK",
                         summary: "LFO and wheel stack in the cutoff, the LFO also rides resonance and drive: heavy wobble.",
                         cords: [(.mgTriangle, .lpf, 0.40), (.wheel, .lpf, 0.25), (.mgTriangle, .lpRes, 0.20), (.mgTriangle, .driveIn, 0.20)])
        case .talkFilter:
            return .init(title: "TALK FILTER",
                         summary: "The LFO moves low-pass and high-pass together, a band that talks. Pressure adds peak.",
                         cords: [(.mgTriangle, .lpf, 0.25), (.eg2Out, .lpf, 0.30), (.mgTriangle, .hpf, 0.20),
                                 (.mgTriangle, .hpRes, 0.25), (.aftertouchOut, .lpRes, 0.20)])
        case .panChase:
            return .init(title: "PAN CHASE",
                         summary: "The LFO and the sequencer stack in PAN, and the sequencer moves the filter too.",
                         cords: [(.mgTriangle, .panIn, 0.45), (.seqCV, .panIn, 0.35), (.seqCV, .lpf, 0.30), (.eg2Out, .lpf, 0.25)])
        case .punch:
            return .init(title: "PUNCH",
                         summary: "ENV 2 kicks the level, drive and filter at the start of each note. Velocity adds bite.",
                         cords: [(.eg2Out, .initialGain, 0.20), (.eg2Out, .driveIn, 0.30), (.eg2Out, .lpf, 0.40), (.velocityOut, .driveIn, 0.20)])
        case .velocityFM:
            return .init(title: "VELOCITY FM",
                         summary: "OSC B FM on A, while velocity opens, drives and rings the filters. Hard notes clang.",
                         cords: [(.oscBOut, .pitchA, 0.03), (.velocityOut, .lpf, 0.35), (.velocityOut, .driveIn, 0.25), (.velocityOut, .hpRes, 0.15)])
        case .noiseHat:
            return .init(title: "NOISE HAT",
                         summary: "Noise shakes both filters and the key gate rings the high-pass: hats, shakers, snares.",
                         cords: [(.whiteNoise, .lpf, 0.10), (.whiteNoise, .hpf, 0.15), (.eg2Out, .lpf, 0.45), (.keyboardTrigger, .hpRes, 0.25)])
        case .envelopeSnap:
            return .init(title: "ENV SNAP",
                         summary: "ENV 2 snaps OSC A's pitch, drive and high-pass at once. Velocity opens the low-pass.",
                         cords: [(.eg2Out, .pitchA, 0.12), (.eg2Out, .driveIn, 0.35), (.eg2Out, .hpf, 0.15), (.velocityOut, .lpf, 0.35)])
        case .crossFMWeb:
            return .init(title: "CROSS FM WEB",
                         summary: "A and B modulate each other's pitch, A moves B's pulse and B ruffles the filter.",
                         cords: [(.oscAOut, .pitchB, 0.03), (.oscBOut, .pitchA, 0.03), (.oscAOut, .pwmB, 0.30),
                                 (.oscBOut, .lpf, 0.12), (.eg2Out, .lpf, 0.30)])
        case .bellStack:
            return .init(title: "BELL STACK",
                         summary: "FM bell on OSC A with ENV 2 and velocity stacked in the cutoff, a gate ping and key-tracked high-pass.",
                         cords: [(.oscBOut, .pitchA, 0.06), (.eg2Out, .lpf, 0.30), (.velocityOut, .lpf, 0.20),
                                 (.keyboardTrigger, .hpRes, 0.20), (.keyboardCV, .hpf, 0.15)])
        case .randomTrigger:
            return .init(title: "RANDOM TRIGGER",
                         summary: "Keys and random steps both fire ENV 2, and the random also throws the sound around in stereo.",
                         cords: [(.randomOut, .trigger, 1.0), (.keyboardTrigger, .trigger, 1.0), (.eg2Out, .lpf, 0.40), (.randomOut, .panIn, 0.50)])
        case .pulseTrain:
            return .init(title: "PULSE TRAIN",
                         summary: "The LFO fires ENV 2 and pans; ENV 2 then hits the filter, drive and pulse width together.",
                         cords: [(.mgTriangle, .trigger, 1.0), (.eg2Out, .lpf, 0.40), (.eg2Out, .driveIn, 0.25),
                                 (.eg2Out, .pwmA, 0.30), (.mgTriangle, .panIn, 0.40)])
        case .evolver:
            return .init(title: "EVOLVER",
                         summary: "LFO, random and ENV 1 stack in the cutoff while LFO and random move both pulses: always changing.",
                         cords: [(.mgTriangle, .lpf, 0.20), (.randomOut, .lpf, 0.15), (.eg1Out, .lpf, 0.20),
                                 (.mgTriangle, .pwmA, 0.30), (.randomOut, .pwmB, 0.20)])
        case .seqDrive:
            return .init(title: "SEQ DRIVE",
                         summary: "Sequencer steps push drive, resonance, both filters: every step has its own color.",
                         cords: [(.seqCV, .driveIn, 0.30), (.seqCV, .lpRes, 0.25), (.seqCV, .hpf, 0.15), (.seqCV, .lpf, 0.25), (.eg2Out, .lpf, 0.30)])
        case .pressureWah:
            return .init(title: "PRESSURE WAH",
                         summary: "Pressure is a wah pedal: cutoff, peak and high-pass move together, with a slow LFO underneath.",
                         cords: [(.aftertouchOut, .lpf, 0.45), (.aftertouchOut, .lpRes, 0.25), (.aftertouchOut, .hpf, 0.15), (.mgTriangle, .lpf, 0.10)])
        case .wheelGrowl:
            return .init(title: "WHEEL GROWL",
                         summary: "The wheel adds drive and peak while OSC B growls in the filter. Push it for a roar.",
                         cords: [(.wheel, .driveIn, 0.40), (.wheel, .lpRes, 0.25), (.oscBOut, .lpf, 0.15), (.eg2Out, .lpf, 0.30)])
        case .tapeWarble:
            return .init(title: "TAPE WARBLE",
                         summary: "Slow LFO and random wobble both oscillators' pitch and the filter, like a worn tape.",
                         cords: [(.mgTriangle, .pitchA, 0.003), (.mgTriangle, .pitchB, 0.003), (.randomOut, .pitchA, 0.002),
                                 (.randomOut, .lpf, 0.10), (.eg2Out, .lpf, 0.25)])
        case .fullWeb:
            return .init(title: "FULL WEB",
                         summary: "Four cords in the cutoff (ENV 2, LFO, velocity, pressure), ENV 2 on the pulse and the LFO on pan.",
                         cords: [(.eg2Out, .lpf, 0.30), (.mgTriangle, .lpf, 0.15), (.velocityOut, .lpf, 0.20), (.aftertouchOut, .lpf, 0.20),
                                 (.eg2Out, .pwmA, 0.30), (.mgTriangle, .panIn, 0.40)])
        case .airLift:
            return .init(title: "AIR LIFT",
                         summary: "Key position and velocity lift the high-pass, ENV 2 dips it on the attack, pressure rings it.",
                         cords: [(.keyboardCV, .hpf, 0.25), (.velocityOut, .hpf, 0.10), (.eg2Out, .hpf, -0.15),
                                 (.eg2Out, .lpf, 0.30), (.aftertouchOut, .hpRes, 0.20)])
        default:
            return .init(title: "", summary: "", cords: [])
        }
    }
}
