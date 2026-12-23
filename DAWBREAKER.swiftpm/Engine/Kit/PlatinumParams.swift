// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PLATINUM SYNTH: the parameter map
//
// Four sources (A to D), each with seven elements (additive, spectral, pitch, formant,
// granular, sampler, VA), three source filters and a route; two main filters; five FX racks
// (Main, A to D) after the voices are summed; envelopes, LFOs, MSEG, step sequencer, a
// 16-slot matrix, eight macros, two XY pads, transform snapshots and an arpeggiator.
// Every id below is saved in songs and presets: never rename one, only add.
// DSP: PlatinumSynth.swift, PlatinumVoice.swift, PlatinumFX.swift; analysis: PlatinumAnalysis.swift.

enum Platinum {
    static let typeID = "danger.platinum"
    static let name = "PLATINUM SYNTH"

    static let sources = ["a", "b", "c", "d"]
    static let sourceNames = ["A", "B", "C", "D"]
    static let filterTypes = ["Low Pass 24", "Low Pass 12", "Band Pass 12", "High Pass 12", "High Pass 24", "Peak", "Notch"]
    /// Where a source goes after its own filters: into the main filters, or straight to an FX
    /// rack (past the main filters).
    static let routes = ["F1", "F2", "F1 + F2", "FX Main", "FX A", "FX B", "FX C", "FX D"]
    static let racks = ["Main", "A", "B", "C", "D"]
    static let rackIDs = ["main", "a", "b", "c", "d"]
    static let slotsPerRack = 4
    static let fxTypes = ["None", "Chorus", "Tape Delay", "Plate Reverb", "Drive", "Phaser", "Compressor", "Tilt EQ"]
    /// The three knobs of each FX type, by `fxTypes` index.
    static let fxKnobs: [[String]] = [["—", "—", "—"], ["Rate", "Depth", "Mix"], ["Time", "Feedback", "Mix"],
                                      ["Size", "Damp", "Mix"], ["Drive", "Tone", "Mix"], ["Rate", "Depth", "Mix"],
                                      ["Amount", "Release", "Mix"], ["Tilt", "Low", "High"]]
    /// The FX knobs' starting values when a type is picked (0…100).
    static let fxDefaults: [[Double]] = [[0, 0, 0], [30, 45, 35], [40, 35, 25], [55, 40, 25], [35, 55, 100],
                                         [25, 60, 50], [40, 35, 100], [50, 50, 50]]
    static let divisions = ["1/1", "1/2", "1/4", "1/8", "1/8T", "1/16", "1/16T", "1/32"]
    /// Length of each division in quarter notes.
    static let divisionBeats: [Double] = [4, 2, 1, 0.5, 1.0 / 3, 0.25, 1.0 / 6, 0.125]
    static let specFXTypes = ["None", "Blur", "Freeze", "Scatter"]
    static let lfoShapes = ["Sine", "Triangle", "Saw", "Square", "S&H"]
    static let arpModes = ["Up", "Down", "Up-Down", "As Played", "Random", "Chord"]
    static let elements = ["Additive", "Spectral", "Pitch", "Formant", "Granular", "Sampler", "VA"]
    static let elementKeys = ["add", "spec", "pitch", "form", "gran", "smp", "va"]

    // MARK: Modulation

    /// Matrix sources. 1 ... `lastVoiceSource` change per note (per-voice modulation); the rest
    /// are one value for the whole instrument (global: these alone may reach the FX racks).
    static let modSources = ["None", "Env 2", "Env 3", "LFO 1", "LFO 2", "MSEG", "Sequencer", "Velocity", "Key Track", "Note Random",
                             "Global LFO", "Mod Wheel", "Aftertouch",
                             "Macro 1", "Macro 2", "Macro 3", "Macro 4", "Macro 5", "Macro 6", "Macro 7", "Macro 8",
                             "XY 1 X", "XY 1 Y", "XY 2 X", "XY 2 Y"]
    static let lastVoiceSource = 9
    static let firstMacroSource = 13
    static let firstXYSource = 21

    /// Matrix destinations. 1 ... `lastVoiceDest` act inside each voice; the rest act after the
    /// voices are summed (FX racks and output), so only global sources reach them.
    static let modDests = ["None", "Pitch", "Source A Level", "Source B Level", "Source C Level", "Source D Level",
                           "Source Filter Cutoff", "Main F1 Cutoff", "Main F2 Cutoff", "Main F1 Res", "Main F2 Res",
                           "Morph X", "Morph Y", "Grain Position", "Grain Density", "Grain Size", "Additive Tilt",
                           "VA Symmetry", "Pan", "Amp Level", "Amp Attack", "Amp Release",
                           "Master Level", "Chorus Mix", "Delay Mix", "Reverb Mix", "Drive Amount",
                           "FX Main Mix", "FX A Mix", "FX B Mix", "FX C Mix", "FX D Mix", "Stereo Width"]
    static let lastVoiceDest = 21
    static let matrixSlots = 16
    static let macroCount = 8
    static let defaultMacroNames = ["Brightness", "Motion", "Width", "Texture", "Attack", "Release", "Space", "Delay"]

    enum Dest {
        static let pitch = 1, levelA = 2, srcCutoff = 6, mf1Cutoff = 7, mf2Cutoff = 8, mf1Res = 9, mf2Res = 10
        static let morphX = 11, morphY = 12, grainPos = 13, grainDensity = 14, grainSize = 15, addTilt = 16
        static let vaSym = 17, pan = 18, ampLevel = 19, ampAttack = 20, ampRelease = 21
        static let master = 22, chorusMix = 23, delayMix = 24, reverbMix = 25, driveAmount = 26, rackMixMain = 27, width = 32
        static let count = 33
    }

    // MARK: Parameters

    private static func sourceParams(_ s: String, _ n: String, on: Bool) -> [KitParam] {
        let p = "pt.\(s)"
        var list: [KitParam] = [
            .toggle("\(p).on", "\(n) ON", on: on),
            .knob("\(p).vol", "\(n) VOLUME", -60, 6, -6, .decibels),
            .knob("\(p).pan", "\(n) PAN", -1, 1, 0, .pan),
            .knob("\(p).tune", "\(n) TUNE", -36, 36, 0),
            .knob("\(p).fine", "\(n) FINE", -100, 100, 0),
            .steps("\(p).route", "\(n) ROUTE", routes, 2, auto: false),
            // Elements on / off
            .toggle("\(p).add.on", "\(n) ADDITIVE"),
            .toggle("\(p).spec.on", "\(n) SPECTRAL"),
            .toggle("\(p).pitch.on", "\(n) PITCH"),
            .toggle("\(p).form.on", "\(n) FORMANT"),
            .toggle("\(p).gran.on", "\(n) GRANULAR"),
            .toggle("\(p).smp.on", "\(n) SAMPLER"),
            .toggle("\(p).va.on", "\(n) VA", on: true),
            // Additive
            .knob("\(p).add.vol", "\(n) ADD VOLUME", -60, 6, -3, .decibels),
            .count("\(p).add.partials", "\(n) PARTIALS", 1, PlatinumSourceData.harmonics, 64),
            .knob("\(p).add.pvar", "\(n) PARTIAL VAR", 0, 100, 0, .percent),
            .knob("\(p).add.sym", "\(n) ADD TILT", -100, 100, 0, .percent),
            .steps("\(p).add.wave", "\(n) ADD WAVE", ["Sine", "Complex"], 0),
            .steps("\(p).add.shape", "\(n) ADD SHAPE", ["Analysed", "Saw", "Square", "Triangle", "Organ", "Bell", "Glass"], 1),
            .toggle("\(p).add.ampOn", "\(n) ADD AMP", on: true),
            .steps("\(p).add.ampMode", "\(n) ADD AMP MODE", ["Harmonic", "Comb"], 0),
            .knob("\(p).add.fund", "\(n) FUNDAMENTAL", 0, 100, 50, .percent),
            .knob("\(p).add.oct", "\(n) OCTAVES", -100, 100, 0, .percent),
            .knob("\(p).add.oddEven", "\(n) ODD/EVEN", -100, 100, 0, .percent),
            .knob("\(p).add.fifths", "\(n) FIFTHS", -100, 100, 0, .percent),
            .toggle("\(p).add.pitchOn", "\(n) ADD PITCH"),
            .steps("\(p).add.pitchMode", "\(n) ADD PITCH MODE", ["Beating", "Stretch", "Shift"], 0),
            .knob("\(p).add.pAmount", "\(n) PARTIAL PITCH", 0, 100, 20, .percent),
            .count("\(p).add.pPartial", "\(n) FROM PARTIAL", 1, 64, 2),
            .toggle("\(p).add.pTuned", "\(n) TUNED", on: true),
            .toggle("\(p).add.panOn", "\(n) ADD PAN"),
            .steps("\(p).add.panMode", "\(n) ADD PAN MODE", ["Spread", "Alternate", "Sweep"], 0),
            .knob("\(p).add.panAmount", "\(n) PAN AMOUNT", 0, 100, 40, .percent),
            .knob("\(p).add.ramp", "\(n) PAN RAMP", 0, 100, 20, .percent),
            .knob("\(p).add.rate", "\(n) PAN RATE", 0.02, 20, 0.3, .hertz, log: true),
            .count("\(p).add.cycles", "\(n) PAN CYCLES", 1, 16, 4),
            // Spectral
            .knob("\(p).spec.vol", "\(n) SPEC VOLUME", -60, 6, -5, .decibels),
            .steps("\(p).spec.mode", "\(n) SPEC MODE", ["Pitch", "Noise"], 0),
            .knob("\(p).spec.lowCut", "\(n) SPEC LOW CUT", 20, 4000, 20, .hertz, log: true),
            .knob("\(p).spec.highCut", "\(n) SPEC HIGH CUT", 500, 20000, 20000, .hertz, log: true),
            .toggle("\(p).spec.fx1On", "\(n) SPEC FX 1", on: true),
            .steps("\(p).spec.fx1Type", "\(n) SPEC FX 1 TYPE", specFXTypes, 1, auto: false),
            .knob("\(p).spec.fx1Mix", "\(n) SPEC FX 1 MIX", 0, 100, 28, .percent),
            .knob("\(p).spec.fx1Len", "\(n) SPEC FX 1 LENGTH", 5, 2000, 42, .milliseconds, log: true),
            .knob("\(p).spec.fx1Var", "\(n) SPEC FX 1 VARIANCE", 0, 100, 0, .percent),
            .knob("\(p).spec.fx1Gate", "\(n) SPEC FX 1 GATE", 0, 100, 0, .percent),
            .toggle("\(p).spec.fx2On", "\(n) SPEC FX 2"),
            .steps("\(p).spec.fx2Type", "\(n) SPEC FX 2 TYPE", specFXTypes, 0, auto: false),
            .knob("\(p).spec.fx2Mix", "\(n) SPEC FX 2 MIX", 0, 100, 50, .percent),
            .knob("\(p).spec.fx2Len", "\(n) SPEC FX 2 LENGTH", 5, 2000, 300, .milliseconds, log: true),
            .knob("\(p).spec.fx2Var", "\(n) SPEC FX 2 VARIANCE", 0, 100, 0, .percent),
            .knob("\(p).spec.fx2Gate", "\(n) SPEC FX 2 GATE", 0, 100, 0, .percent),
            // Pitch (correction of the analysed pitch line)
            .steps("\(p).pitch.mode", "\(n) PITCH MODE", ["Chromatic", "Scale"], 0),
            .knob("\(p).pitch.amount", "\(n) CORRECTION", 0, 100, 40, .percent),
            .knob("\(p).pitch.speed", "\(n) CORRECT SPEED", 0, 100, 30, .percent),
            .count("\(p).pitch.mask", "\(n) PITCH NOTES", 0, 4095, 4095, auto: false),
            // Formant
            .steps("\(p).form.mode", "\(n) FORMANT MODE", ["Synthesized", "Analysed"], 0),
            .knob("\(p).form.shift", "\(n) FORMANT SHIFT", -24, 24, 0),
            .knob("\(p).form.size", "\(n) FORMANT SIZE", 0, 100, 60, .percent),
            .knob("\(p).form.center", "\(n) FORMANT CENTER", 200, 3000, 940, .hertz, log: true),
            .knob("\(p).form.select", "\(n) VOWEL", 1, 4, 1.5),
            // Granular
            .knob("\(p).gran.vol", "\(n) GRAIN VOLUME", -60, 6, -6, .decibels),
            .knob("\(p).gran.size", "\(n) GRAIN SIZE", 5, 500, 64, .milliseconds, log: true),
            .knob("\(p).gran.density", "\(n) DENSITY", 0.5, 8, 3, log: true),
            .knob("\(p).gran.position", "\(n) POSITION", 0, 100, 40, .percent),
            .toggle("\(p).gran.timeOn", "\(n) GRAIN TIMING", on: true),
            .steps("\(p).gran.timeMode", "\(n) TIMING MODE", ["Position", "Scan", "Random"], 0),
            .knob("\(p).gran.jitter", "\(n) JITTER", 0, 100, 10, .percent),
            .knob("\(p).gran.stretch", "\(n) STRETCH", -200, 200, 100, .percent),
            .toggle("\(p).gran.shapeOn", "\(n) GRAIN SHAPE", on: true),
            .steps("\(p).gran.shapeMode", "\(n) SHAPE MODE", ["Envelope", "Flat Top", "Ramp"], 0),
            .knob("\(p).gran.shape", "\(n) SHAPE", 0, 100, 50, .percent),
            .knob("\(p).gran.random", "\(n) PITCH RANDOM", 0, 100, 0, .percent),
            .toggle("\(p).gran.stereoOn", "\(n) GRAIN STEREO", on: true),
            .steps("\(p).gran.stereoMode", "\(n) STEREO MODE", ["Spread", "Alternate"], 0),
            .knob("\(p).gran.pan", "\(n) GRAIN PAN", -1, 1, 0, .pan),
            .knob("\(p).gran.spread", "\(n) GRAIN SPREAD", 0, 100, 40, .percent),
            // Sampler
            .knob("\(p).smp.vol", "\(n) SAMPLE VOLUME", -60, 6, -6, .decibels),
            .knob("\(p).smp.start", "\(n) START", 0, 100, 0, .percent),
            .knob("\(p).smp.end", "\(n) END", 0, 100, 100, .percent),
            .knob("\(p).smp.tune", "\(n) SAMPLE TUNE", -36, 36, 0),
            .toggle("\(p).smp.playOn", "\(n) PLAYBACK", on: true),
            .steps("\(p).smp.playMode", "\(n) PLAY MODE", ["Forward", "Reverse", "Ping-Pong"], 0),
            .knob("\(p).smp.speed", "\(n) SPEED", 25, 400, 100, .percent, log: true),
            .knob("\(p).smp.fine", "\(n) SAMPLE FINE", -100, 100, 0),
            .toggle("\(p).smp.loopOn", "\(n) LOOP"),
            .steps("\(p).smp.loopMode", "\(n) LOOP MODE", ["Sustain", "Continuous"], 0),
            .knob("\(p).smp.loopStart", "\(n) LOOP START", 0, 100, 20, .percent),
            .knob("\(p).smp.loopEnd", "\(n) LOOP END", 0, 100, 80, .percent),
            .knob("\(p).smp.xfade", "\(n) CROSSFADE", 0, 500, 12, .milliseconds),
            .toggle("\(p).smp.keyOn", "\(n) KEYMAP", on: true),
            .steps("\(p).smp.keyMode", "\(n) KEYMAP MODE", ["Single Zone", "Fixed Pitch"], 0),
            .count("\(p).smp.root", "\(n) ROOT", 0, 127, 48, auto: false),
            .knob("\(p).smp.velocity", "\(n) SAMPLE VELOCITY", 0, 100, 100, .percent),
            // VA
            .knob("\(p).va.vol", "\(n) VA VOLUME", -60, 6, -6, .decibels),
            .toggle("\(p).va.oscOn", "\(n) OSCILLATOR", on: true),
            .steps("\(p).va.wave", "\(n) WAVE", ["Saw", "Square", "Pulse", "Triangle", "Sine", "Noise"], 0),
            .knob("\(p).va.sym", "\(n) SYMMETRY", 0, 100, 50, .percent),
            .knob("\(p).va.sync", "\(n) SYNC", 0, 100, 0, .percent),
            .knob("\(p).va.phase", "\(n) PHASE", 0, 360, 0),
            .knob("\(p).va.coarse", "\(n) VA COARSE", -24, 24, 0),
            .knob("\(p).va.fine", "\(n) VA FINE", -100, 100, 0),
            .toggle("\(p).va.uniOn", "\(n) VA UNISON"),
            .steps("\(p).va.uniMode", "\(n) UNISON MODE", ["Wide", "Thick"], 0),
            .count("\(p).va.uniVoices", "\(n) UNISON VOICES", 1, 4, 2),
            .knob("\(p).va.uniDetune", "\(n) UNISON DETUNE", 0, 100, 14),
            .knob("\(p).va.uniSpread", "\(n) UNISON SPREAD", 0, 100, 75, .percent),
            .toggle("\(p).va.outOn", "\(n) VA OUTPUT", on: true),
            .steps("\(p).va.outMode", "\(n) OUTPUT MODE", ["Stereo", "Mono"], 0),
            .knob("\(p).va.pan", "\(n) VA PAN", -1, 1, 0, .pan),
            .knob("\(p).va.width", "\(n) VA WIDTH", 0, 100, 80, .percent),
            // Source filters
            .toggle("\(p).sf.on", "\(n) FILTERS", on: true),
            .steps("\(p).sf.routing", "\(n) FILTER ROUTING", ["Series", "Parallel"], 0, auto: false)
        ]
        let types = [1, 5, 3], cuts = [2420.0, 820, 90]
        for f in 1...3 {
            list += [.toggle("\(p).sf\(f).on", "\(n) F\(f) ON", on: f == 1),
                     .steps("\(p).sf\(f).type", "\(n) F\(f) TYPE", filterTypes, types[f - 1], auto: false),
                     .knob("\(p).sf\(f).cutoff", "\(n) F\(f) CUTOFF", 20, 20000, cuts[f - 1], .hertz, log: true),
                     .knob("\(p).sf\(f).res", "\(n) F\(f) RES", 0, 100, 10, .percent)]
        }
        return list
    }

    private static func envParams(_ e: String, _ n: String, a: Double, d: Double, s: Double, r: Double) -> [KitParam] {
        [.time("pt.\(e).a", "\(n) ATTACK", 10_000, a), .time("pt.\(e).d", "\(n) DECAY", 10_000, d),
         .knob("pt.\(e).s", "\(n) SUSTAIN", 0, 100, s, .percent), .time("pt.\(e).r", "\(n) RELEASE", 10_000, r)]
    }

    private static func lfoParams(_ l: String, _ n: String) -> [KitParam] {
        [.steps("pt.\(l).shape", "\(n) SHAPE", lfoShapes, 0), .knob("pt.\(l).rate", "\(n) RATE", 0.02, 30, 2, .hertz, log: true),
         .toggle("pt.\(l).sync", "\(n) SYNC"), .steps("pt.\(l).div", "\(n) DIVISION", divisions, 3)]
    }

    static let params: [KitParam] = {
        var list: [KitParam] = [
            .toggle("pt.mono", "MONO"),
            .count("pt.voices", "VOICES", 1, 16, 8),
            .count("pt.unison", "UNISON", 1, 4, 1),
            .time("pt.glide", "GLIDE", 2000, 0),
            .knob("pt.detune", "DETUNE", 0, 50, 14),
            .knob("pt.spread", "SPREAD", 0, 100, 75, .percent),
            .toggle("pt.wide", "WIDE UNISON", on: true),
            .knob("pt.master", "MASTER", -40, 6, 0, .decibels),
            .knob("pt.bend", "BEND RANGE", 0, 24, 2),
            // Morph
            .steps("pt.morph.mode", "MORPH MODE", ["Morph", "XFade"], 0),
            .knob("pt.morph.x", "MORPH X", 0, 100, 50, .percent),
            .knob("pt.morph.y", "MORPH Y", 0, 100, 50, .percent),
            .toggle("pt.morph.on", "SOURCE BLEND")
        ]
        for (i, s) in sourceNames.enumerated() { list.append(.toggle("pt.morph.inc\(s)", "MORPH INCLUDE \(s)", on: i < 4)) }
        for (i, s) in sources.enumerated() { list += sourceParams(s, sourceNames[i], on: i == 0) }
        // Main filters
        list.append(.steps("pt.mf.routing", "MAIN FILTER ROUTING", ["Parallel", "Series"], 0, auto: false))
        for (f, t, c) in [(1, 0, 1800.0), (2, 2, 4200.0)] {
            list += [.toggle("pt.mf\(f).on", "MAIN F\(f) ON", on: true),
                     .steps("pt.mf\(f).type", "MAIN F\(f) TYPE", filterTypes, t, auto: false),
                     .knob("pt.mf\(f).cutoff", "MAIN F\(f) CUTOFF", 20, 20000, c, .hertz, log: true),
                     .knob("pt.mf\(f).res", "MAIN F\(f) RES", 0, 100, 22, .percent),
                     .steps("pt.mf\(f).send", "MAIN F\(f) SEND", racks, 0, auto: false)]
        }
        // Envelopes and modulators
        list += envParams("env1", "AMP", a: 5, d: 850, s: 70, r: 400)
        list.append(.knob("pt.env1.vel", "VELOCITY > LEVEL", 0, 100, 60, .percent))
        list += envParams("env2", "ENV 2", a: 10, d: 600, s: 30, r: 500)
        list += envParams("env3", "ENV 3", a: 400, d: 1200, s: 60, r: 900)
        list += lfoParams("lfo1", "LFO 1") + lfoParams("lfo2", "LFO 2") + lfoParams("glfo", "GLOBAL LFO")
        list += [.toggle("pt.lfo1.retrig", "LFO 1 RETRIGGER", on: true), .toggle("pt.lfo2.retrig", "LFO 2 RETRIGGER", on: true)]
        // MSEG: up to eight points over its time
        list += [.knob("pt.mseg.time", "MSEG TIME", 0.05, 20, 2, log: true), .toggle("pt.mseg.loop", "MSEG LOOP"),
                 .count("pt.mseg.points", "MSEG POINTS", 2, 8, 4)]
        let msegT = [0.0, 15, 50, 100, 100, 100, 100, 100], msegV = [0.0, 100, 40, 0, 0, 0, 0, 0]
        for k in 1...8 {
            list += [.knob("pt.mseg.t\(k)", "MSEG T\(k)", 0, 100, msegT[k - 1], .percent), .knob("pt.mseg.v\(k)", "MSEG V\(k)", 0, 100, msegV[k - 1], .percent)]
        }
        // Step sequencer
        list += [.count("pt.seq.steps", "SEQ STEPS", 1, 16, 16), .steps("pt.seq.div", "SEQ DIVISION", divisions, 5),
                 .knob("pt.seq.glide", "SEQ GLIDE", 0, 100, 0, .percent)]
        for k in 1...16 { list.append(.knob("pt.seq.s\(k)", "SEQ STEP \(k)", -100, 100, k % 4 == 1 ? 80 : (k % 2 == 0 ? -20 : 30), .percent)) }
        // Matrix
        for k in 1...matrixSlots {
            list += [.steps("pt.mx\(k).src", "MOD \(k) SOURCE", modSources, 0, auto: false),
                     .steps("pt.mx\(k).dst", "MOD \(k) DEST", modDests, 0, auto: false),
                     .knob("pt.mx\(k).amt", "MOD \(k) AMOUNT", -100, 100, 0, .percent)]
        }
        // Macros and XY pads
        for k in 1...macroCount { list.append(.knob("pt.macro\(k)", "MACRO \(k)", 0, 100, 0, .percent)) }
        for k in 1...2 { list += [.knob("pt.xy\(k).x", "XY \(k) X", 0, 100, 50, .percent), .knob("pt.xy\(k).y", "XY \(k) Y", 0, 100, 50, .percent)] }
        list.append(.count("pt.snap.sel", "SNAPSHOT", 0, 8, 0, auto: false))
        // Arpeggiator
        list += [.toggle("pt.arp.on", "ARP"), .steps("pt.arp.mode", "ARP MODE", arpModes, 0), .steps("pt.arp.div", "ARP RATE", divisions, 5),
                 .knob("pt.arp.gate", "ARP GATE", 5, 100, 62, .percent), .knob("pt.arp.swing", "ARP SWING", 0, 75, 14, .percent),
                 .count("pt.arp.octaves", "ARP OCTAVES", 1, 4, 1), .toggle("pt.arp.latch", "ARP LATCH"),
                 .count("pt.arp.steps", "ARP STEPS", 1, 16, 16), .toggle("pt.arp.sync", "ARP SYNC", on: true),
                 .knob("pt.arp.rate", "ARP FREE RATE", 0.5, 30, 8, .hertz, log: true)]
        let arpVel = [100.0, 70, 60, 85, 45, 60, 75, 55, 35, 75, 60, 90, 50, 65, 45, 80]
        for k in 1...16 { list.append(.knob("pt.arp.v\(k)", "ARP STEP \(k)", 0, 100, arpVel[k - 1], .percent)) }
        // FX racks
        for (r, id) in rackIDs.enumerated() {
            for s in 1...slotsPerRack {
                let p = "pt.fx.\(id).\(s)", n = "FX \(racks[r].uppercased()) \(s)"
                list += [.toggle("\(p).on", "\(n) ON", on: true), .steps("\(p).type", "\(n) TYPE", fxTypes, 0, auto: false),
                         .knob("\(p).p1", "\(n) KNOB 1", 0, 100, 50, .percent), .knob("\(p).p2", "\(n) KNOB 2", 0, 100, 50, .percent),
                         .knob("\(p).p3", "\(n) KNOB 3", 0, 100, 50, .percent)]
            }
        }
        return list
    }()

    static let ix = KitIndex(params)

    // MARK: Indices the audio thread reads

    struct SourceIx {
        let on, vol, pan, tune, fine, route: Int
        let addOn, specOn, pitchOn, formOn, granOn, smpOn, vaOn: Int
        let addVol, partials, pvar, sym, addWave, addShape, ampOn, ampMode, fund, oct, oddEven, fifths: Int
        let addPitchOn, addPitchMode, pAmount, pPartial, pTuned, panOn, panMode, panAmount, ramp, panRate, cycles: Int
        let specVol, specMode, lowCut, highCut: Int
        let pitchMode, pitchAmount, pitchSpeed, pitchMask: Int
        let formMode, formShift, formSize, formCenter, formSelect: Int
        let granVol, granSize, granDensity, granPos, timeOn, timeMode, jitter, stretch, shapeOn, shapeMode, shape, random, stereoOn, stereoMode, granPan, granSpread: Int
        let smpVol, smpStart, smpEnd, smpTune, playOn, playMode, speed, smpFine, loopOn, loopMode, loopStart, loopEnd, xfade, keyOn, keyMode, root, smpVel: Int
        let vaVol, oscOn, wave, vaSym, sync, phase, coarse, vaFine, uniOn, uniMode, uniVoices, uniDetune, uniSpread, outOn, outMode, vaPan, width: Int
        let sfOn, sfRouting: Int
        let fOn: (Int, Int, Int), fType: (Int, Int, Int), fCut: (Int, Int, Int), fRes: (Int, Int, Int)

        init(_ s: String) {
            let p = "pt.\(s)"
            func i(_ k: String) -> Int { Platinum.ix["\(p).\(k)"] }
            on = i("on"); vol = i("vol"); pan = i("pan"); tune = i("tune"); fine = i("fine"); route = i("route")
            addOn = i("add.on"); specOn = i("spec.on"); pitchOn = i("pitch.on"); formOn = i("form.on"); granOn = i("gran.on"); smpOn = i("smp.on"); vaOn = i("va.on")
            addVol = i("add.vol"); partials = i("add.partials"); pvar = i("add.pvar"); sym = i("add.sym"); addWave = i("add.wave"); addShape = i("add.shape")
            ampOn = i("add.ampOn"); ampMode = i("add.ampMode"); fund = i("add.fund"); oct = i("add.oct"); oddEven = i("add.oddEven"); fifths = i("add.fifths")
            addPitchOn = i("add.pitchOn"); addPitchMode = i("add.pitchMode"); pAmount = i("add.pAmount"); pPartial = i("add.pPartial"); pTuned = i("add.pTuned")
            panOn = i("add.panOn"); panMode = i("add.panMode"); panAmount = i("add.panAmount"); ramp = i("add.ramp"); panRate = i("add.rate"); cycles = i("add.cycles")
            specVol = i("spec.vol"); specMode = i("spec.mode"); lowCut = i("spec.lowCut"); highCut = i("spec.highCut")
            pitchMode = i("pitch.mode"); pitchAmount = i("pitch.amount"); pitchSpeed = i("pitch.speed"); pitchMask = i("pitch.mask")
            formMode = i("form.mode"); formShift = i("form.shift"); formSize = i("form.size"); formCenter = i("form.center"); formSelect = i("form.select")
            granVol = i("gran.vol"); granSize = i("gran.size"); granDensity = i("gran.density"); granPos = i("gran.position")
            timeOn = i("gran.timeOn"); timeMode = i("gran.timeMode"); jitter = i("gran.jitter"); stretch = i("gran.stretch")
            shapeOn = i("gran.shapeOn"); shapeMode = i("gran.shapeMode"); shape = i("gran.shape"); random = i("gran.random")
            stereoOn = i("gran.stereoOn"); stereoMode = i("gran.stereoMode"); granPan = i("gran.pan"); granSpread = i("gran.spread")
            smpVol = i("smp.vol"); smpStart = i("smp.start"); smpEnd = i("smp.end"); smpTune = i("smp.tune"); playOn = i("smp.playOn"); playMode = i("smp.playMode")
            speed = i("smp.speed"); smpFine = i("smp.fine"); loopOn = i("smp.loopOn"); loopMode = i("smp.loopMode"); loopStart = i("smp.loopStart")
            loopEnd = i("smp.loopEnd"); xfade = i("smp.xfade"); keyOn = i("smp.keyOn"); keyMode = i("smp.keyMode"); root = i("smp.root"); smpVel = i("smp.velocity")
            vaVol = i("va.vol"); oscOn = i("va.oscOn"); wave = i("va.wave"); vaSym = i("va.sym"); sync = i("va.sync"); phase = i("va.phase")
            coarse = i("va.coarse"); vaFine = i("va.fine"); uniOn = i("va.uniOn"); uniMode = i("va.uniMode"); uniVoices = i("va.uniVoices")
            uniDetune = i("va.uniDetune"); uniSpread = i("va.uniSpread"); outOn = i("va.outOn"); outMode = i("va.outMode"); vaPan = i("va.pan"); width = i("va.width")
            sfOn = i("sf.on"); sfRouting = i("sf.routing")
            fOn = (i("sf1.on"), i("sf2.on"), i("sf3.on")); fType = (i("sf1.type"), i("sf2.type"), i("sf3.type"))
            fCut = (i("sf1.cutoff"), i("sf2.cutoff"), i("sf3.cutoff")); fRes = (i("sf1.res"), i("sf2.res"), i("sf3.res"))
        }

        /// The element toggles in `Platinum.elements` order.
        var elementToggles: [Int] { [addOn, specOn, pitchOn, formOn, granOn, smpOn, vaOn] }
        func filter(_ k: Int) -> (on: Int, type: Int, cut: Int, res: Int) {
            switch k {
            case 0: return (fOn.0, fType.0, fCut.0, fRes.0)
            case 1: return (fOn.1, fType.1, fCut.1, fRes.1)
            default: return (fOn.2, fType.2, fCut.2, fRes.2)
            }
        }
    }

    static let src: [SourceIx] = sources.map { SourceIx($0) }

    struct SpecFXIx {
        let on1, type1, mix1, len1, var1, gate1, on2, type2, mix2, len2, var2, gate2: Int
        init(_ s: String) {
            func i(_ k: String) -> Int { Platinum.ix["pt.\(s).spec.\(k)"] }
            on1 = i("fx1On"); type1 = i("fx1Type"); mix1 = i("fx1Mix"); len1 = i("fx1Len"); var1 = i("fx1Var"); gate1 = i("fx1Gate")
            on2 = i("fx2On"); type2 = i("fx2Type"); mix2 = i("fx2Mix"); len2 = i("fx2Len"); var2 = i("fx2Var"); gate2 = i("fx2Gate")
        }
    }
    static let specFX: [SpecFXIx] = sources.map { SpecFXIx($0) }

    struct EnvIx { let a, d, s, r: Int; init(_ e: String) { a = ix["pt.\(e).a"]; d = ix["pt.\(e).d"]; s = ix["pt.\(e).s"]; r = ix["pt.\(e).r"] } }
    struct LFOIx { let shape, rate, sync, div: Int; init(_ l: String) { shape = ix["pt.\(l).shape"]; rate = ix["pt.\(l).rate"]; sync = ix["pt.\(l).sync"]; div = ix["pt.\(l).div"] } }
    struct FilterIx { let on, type, cut, res, send: Int; init(_ f: Int) { on = ix["pt.mf\(f).on"]; type = ix["pt.mf\(f).type"]; cut = ix["pt.mf\(f).cutoff"]; res = ix["pt.mf\(f).res"]; send = ix["pt.mf\(f).send"] } }
    struct SlotIx { let on, type, p1, p2, p3: Int; init(_ p: String) { on = ix["\(p).on"]; type = ix["\(p).type"]; p1 = ix["\(p).p1"]; p2 = ix["\(p).p2"]; p3 = ix["\(p).p3"] } }

    static let mono = ix["pt.mono"], voices = ix["pt.voices"], unison = ix["pt.unison"], glide = ix["pt.glide"], detune = ix["pt.detune"]
    static let spread = ix["pt.spread"], wide = ix["pt.wide"], master = ix["pt.master"], bend = ix["pt.bend"]
    static let morphMode = ix["pt.morph.mode"], morphX = ix["pt.morph.x"], morphY = ix["pt.morph.y"], morphOn = ix["pt.morph.on"]
    static let morphInc = sourceNames.map { ix["pt.morph.inc\($0)"] }
    static let mfRouting = ix["pt.mf.routing"]
    static let mf = [FilterIx(1), FilterIx(2)]
    static let env1 = EnvIx("env1"), env2 = EnvIx("env2"), env3 = EnvIx("env3"), env1Vel = ix["pt.env1.vel"]
    static let lfo1 = LFOIx("lfo1"), lfo2 = LFOIx("lfo2"), glfo = LFOIx("glfo")
    static let lfo1Retrig = ix["pt.lfo1.retrig"], lfo2Retrig = ix["pt.lfo2.retrig"]
    static let msegTime = ix["pt.mseg.time"], msegLoop = ix["pt.mseg.loop"], msegPoints = ix["pt.mseg.points"]
    // One declaration per table: Swift 6.0 -O folded two closures written on one `static let`
    // into one, so the second table read the first one's parameters.
    static let msegT = (1...8).map { ix["pt.mseg.t\($0)"] }
    static let msegV = (1...8).map { ix["pt.mseg.v\($0)"] }
    static let seqSteps = ix["pt.seq.steps"], seqDiv = ix["pt.seq.div"], seqGlide = ix["pt.seq.glide"]
    static let seqStep = (1...16).map { ix["pt.seq.s\($0)"] }
    static let mxSrc = (1...matrixSlots).map { ix["pt.mx\($0).src"] }
    static let mxDst = (1...matrixSlots).map { ix["pt.mx\($0).dst"] }
    static let mxAmt = (1...matrixSlots).map { ix["pt.mx\($0).amt"] }
    static let macro = (1...macroCount).map { ix["pt.macro\($0)"] }
    static let xy = [ix["pt.xy1.x"], ix["pt.xy1.y"], ix["pt.xy2.x"], ix["pt.xy2.y"]]
    static let snapSel = ix["pt.snap.sel"]
    static let arpOn = ix["pt.arp.on"], arpMode = ix["pt.arp.mode"], arpDiv = ix["pt.arp.div"], arpGate = ix["pt.arp.gate"]
    static let arpSwing = ix["pt.arp.swing"], arpOctaves = ix["pt.arp.octaves"], arpLatch = ix["pt.arp.latch"], arpSteps = ix["pt.arp.steps"]
    static let arpSync = ix["pt.arp.sync"], arpRate = ix["pt.arp.rate"]
    static let arpVel = (1...16).map { ix["pt.arp.v\($0)"] }
    /// FX slots, rack by rack (`rackIDs` order), four each.
    static let slots: [SlotIx] = rackIDs.flatMap { r in (1...slotsPerRack).map { SlotIx("pt.fx.\(r).\($0)") } }

    /// Is a matrix source per voice (changes per note)?
    @inline(__always) static func isVoiceSource(_ s: Int) -> Bool { s >= 1 && s <= lastVoiceSource }
    /// Can this source reach this destination? (Per-voice sources never reach the FX racks.)
    static func allowed(source: Int, dest: Int) -> Bool { !(isVoiceSource(source) && dest > lastVoiceDest) }
}
