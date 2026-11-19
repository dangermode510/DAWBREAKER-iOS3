// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The kit instruments: definitions and sample loading
//
// DSP in Engine/Kit/VoltDSP.swift, VectorDSP.swift, SpectraDSP.swift, SampleDSP.swift,
// ModelledDSP.swift. SPECTRA, MORPHEIND, VOLT, VECTOR, CHAMBER and HORNLINE draw their own faces
// (`face`: UI/InstrumentFaces*.swift).
// Their sections still describe the controls for the generic views (automation, MIDI Learn).

enum KitInstruments {
    static let all: [KitDefinition] = [spectra, grain, volt, vector, chamber, hornline, chop]

    // MARK: Shared sections

    static func voice(_ p: String) -> KitSection {
        KitSection("VOICE", [.knob("\(p).voices"), .knob("\(p).bend"), .knob("\(p).glide"), .toggle("\(p).mono"), .big("\(p).volume")])
    }

    static func adsr(_ title: String, _ p: String, _ a: String, _ d: String, _ s: String, _ r: String, extra: [KitControl] = []) -> KitSection {
        KitSection(title, [.knob("\(p).\(a)"), .knob("\(p).\(d)"), .knob("\(p).\(s)"), .knob("\(p).\(r)")] + extra)
    }

    private static func instrument(_ typeID: String, _ name: String, _ subtitle: String, _ tags: [String], _ params: [KitParam],
                                   _ sections: [KitSection], folder: InstrumentCategory, accent: Color, synth: @escaping () -> KitSynthDSP) -> KitDefinition {
        let d = KitDefinition(typeID: typeID, name: name, subtitle: subtitle, kind: .instrument, category: nil, tags: tags,
                              params: params, sections: sections, synth: synth)
        d.instrumentCategory = folder
        d.accent = accent
        d.keyboard = true
        return d
    }

    // MARK: SPECTRA

    static let spectra: KitDefinition = {
        var sections: [KitSection] = []
        for s in ["A", "B"] {
            sections.append(KitSection("SOURCE \(s)", [.keys("spectra.engine\(s)"), .knob("spectra.tune\(s)"), .knob("spectra.shape\(s)"),
                                                       .knob("spectra.color\(s)"), .knob("spectra.motion\(s)"), .knob("spectra.level\(s)")]))
        }
        sections += [
            KitSection("MORPH", [.big("spectra.morph")]),
            adsr("MORPH ENV", "spectra", "pA", "pD", "pS", "pR", extra: [.knob("spectra.morphEnv")]),
            KitSection("MORPH LFO", [.knob("spectra.morphRate"), .knob("spectra.morphLFO"), .toggle("spectra.morphSync"), .stepKnob("spectra.morphDiv")]),
            KitSection("FILTER", [.keys("spectra.mode"), .big("spectra.cutoff"), .knob("spectra.reso")]),
            adsr("FILTER ENV", "spectra", "fA", "fD", "fS", "fR", extra: [.knob("spectra.fEnv")]),
            adsr("MOD ENVELOPE", "spectra", "mA", "mD", "mS", "mR", extra: [.knob("spectra.envMotion"), .toggle("spectra.mSync"),
                                                                .stepKnob("spectra.mAdiv"), .stepKnob("spectra.mDdiv"), .stepKnob("spectra.mRdiv")]),
            adsr("AMP ENVELOPE", "spectra", "aA", "aD", "aS", "aR"),
            KitSection("LFO", [.knob("spectra.lfoRate"), .knob("spectra.vibrato"), .toggle("spectra.lfoSync"), .stepKnob("spectra.lfoDiv")]),
            KitSection("EFFECTS", [.knob("spectra.chorus"), .knob("spectra.space")]),
            voice("spectra")
        ]
        let d = instrument("danger.spectra", "SPECTRA", "Morphing hybrid synth · table, additive, spectral, cloud",
                           ["synth", "wavetable", "additive", "spectral", "granular", "morph", "pad", "hybrid", "texture"],
                           Spectra.params, sections, folder: .synthesizer, accent: Color(red: 0.45, green: 0.66, blue: 1.0)) { SpectraSynth() }
        d.migrate = Spectra.migrate
        d.face = { InstrumentFaces.spectra($0) }
        return d
    }()

    // MARK: MORPHEIND

    static let grain: KitDefinition = {
        let d = instrument("danger.grain", "MORPHEIND", "Sample resynthesis · classic, granular, warp",
                           ["granular", "sample", "grain", "warp", "texture", "resynthesis", "sampler", "pad", "stretch"],
                           Grain.params,
                           [KitSection("SOURCE", [.keys("grain.mode"), .knob("grain.root"), .knob("grain.start"), .knob("grain.end"), .toggle("grain.loop")]),
                            KitSection("GRAINS", [.big("grain.position"), .knob("grain.scan"), .knob("grain.size"), .knob("grain.density"), .knob("grain.reverse")]),
                            KitSection("SCATTER", [.knob("grain.pitchScatter"), .knob("grain.posScatter"), .knob("grain.spread"), .toggle("grain.keys")]),
                            KitSection("FILTER", [.big("grain.cutoff"), .knob("grain.reso")]),
                            adsr("AMP ENVELOPE", "grain", "aA", "aD", "aS", "aR", extra: [.knob("grain.velocity")]),
                            voice("grain")],
                           folder: .sampler, accent: Color(red: 0.97, green: 0.72, blue: 0.32)) { GrainSynth() }
        d.takesAudio = true
        d.face = { InstrumentFaces.grain($0) }
        d.onImport = { inst, file, name in
            inst.model.setMany("sample") { _, x in
                x.strings["file"] = file
                x.strings["name"] = name
            }
        }
        d.onChange = { inst in
            let file = inst.model.extras.strings["file"] ?? ""
            let name = inst.model.extras.strings["name"] ?? ""
            let rate = inst.sampleRate
            guard !file.isEmpty else {
                if inst.cache["grainFile"] as? String != "" {
                    inst.cache["grainFile"] = ""
                    inst.cache["overview"] = [Float]()
                    inst.hand(GrainSource(nil))
                    inst.model.status = "Import a sound or drop one from the Library"
                }
                return
            }
            guard inst.cache["grainFile"] as? String != "\(file)@\(rate)" else { return }
            inst.cache["grainFile"] = "\(file)@\(rate)"
            inst.model.status = "Loading \(name)…"
            inst.design("grain:\(file)@\(rate)", {
                let s = KitSampleFiles.load(file, name: name, rate: rate)
                return GrainSource(s, overview: s.map { GrainSource.overview($0) } ?? [])
            }, done: { object in
                guard let src = object as? GrainSource else { return }
                inst.cache["overview"] = src.overview
                inst.model.status = src.sample == nil ? SampleReferences.shared.missingNote(fileName: file, name: name, missing: "Missing: \(name)") : name
            })
        }
        return d
    }()

    // MARK: VOLT

    static let volt: KitDefinition = {
        let d = instrument("danger.volt", "VOLT", "Classic subtractive synth · analog, sync, table, FM",
                           ["synth", "analog", "virtual analog", "sync", "fm", "wavetable", "bass", "lead", "retro", "subtractive"],
                           Volt.params,
                           [KitSection("ENGINE", [.keys("volt.engine")]),
                            KitSection("OSCILLATORS", [.stepKnob("volt.shapeA"), .stepKnob("volt.shapeB"), .knob("volt.detune"), .knob("volt.fine"),
                                                       .big("volt.mix"), .knob("volt.width"), .knob("volt.noise")]),
                            KitSection("SYNC", [.knob("volt.syncPitch"), .knob("volt.syncEnv")]),
                            KitSection("TABLE", [.knob("volt.table"), .knob("volt.tableEnv")]),
                            KitSection("FM", [.knob("volt.fmRatio"), .knob("volt.fmDepth"), .knob("volt.fmEnv")]),
                            KitSection("FILTER", [.keys("volt.mode"), .big("volt.cutoff"), .knob("volt.reso"), .knob("volt.envAmt"), .knob("volt.keyTrack")]),
                            adsr("FILTER ENVELOPE", "volt", "fA", "fD", "fS", "fR"),
                            adsr("AMP ENVELOPE", "volt", "aA", "aD", "aS", "aR", extra: [.knob("volt.velocity")]),
                            KitSection("LFO", [.stepKnob("volt.lfoShape"), .knob("volt.lfoRate"), .knob("volt.vibrato"), .knob("volt.lfoFilter"),
                                               .knob("volt.lfoShape2"), .knob("volt.wheel")]),
                            KitSection("EFFECTS", [.knob("volt.chorus")]),
                            voice("volt")],
                           folder: .synthesizer, accent: Color(red: 0.98, green: 0.58, blue: 0.28)) { VoltSynth() }
        d.face = { InstrumentFaces.volt($0) }
        return d
    }()

    // MARK: VECTOR

    static let vector: KitDefinition = {
        var sections: [KitSection] = []
        for o in 1...3 {
            sections.append(KitSection("OSC \(o)", [.stepKnob("vector.shape\(o)"), .knob("vector.coarse\(o)"), .knob("vector.fine\(o)")]))
        }
        sections += [
            KitSection("MIX", [.knob("vector.ring"), .knob("vector.width"), .knob("vector.drive")]),
            KitSection("VECTOR MOTION", [.keys("vector.motion"), .knob("vector.motionRate"), .knob("vector.motionDepth")]),
            KitSection("FILTER 1", [.keys("vector.routing"), .big("vector.cut1"), .knob("vector.res1")]),
            KitSection("FILTER 2", [.keys("vector.mode2"), .knob("vector.cut2"), .knob("vector.res2"), .knob("vector.blend"), .knob("vector.fEnv")]),
            adsr("FILTER ENVELOPE", "vector", "fA", "fD", "fS", "fR"),
            adsr("AMP ENVELOPE", "vector", "aA", "aD", "aS", "aR"),
            KitSection("LFOS", [.knob("vector.lfo1"), .knob("vector.lfo2")])
        ]
        for s in 1...4 {
            sections.append(KitSection("MOD \(s)", [.stepKnob("vector.src\(s)"), .stepKnob("vector.dst\(s)"), .knob("vector.amt\(s)")]))
        }
        sections.append(voice("vector"))
        let d = instrument("danger.vector", "VECTOR", "Three-oscillator synth · vector pad, dual filters, mod matrix",
                           ["synth", "vector", "three oscillator", "mod matrix", "pad", "lead", "bass", "subtractive", "dual filter"],
                           Vector.params, sections, folder: .synthesizer, accent: Color(red: 0.35, green: 0.88, blue: 0.66)) { VectorSynth() }
        d.face = { InstrumentFaces.vector($0) }
        return d
    }()

    // MARK: CHAMBER

    static let chamber: KitDefinition = {
        let d = instrument("danger.chamber", "CHAMBER", "String ensemble · sections, articulations, keyswitches",
                           ["strings", "orchestra", "violin", "viola", "cello", "bass", "ensemble", "pizzicato", "tremolo", "staccato"],
                           Chamber.params,
                           [KitSection("SECTION", [.keys("chamber.section")]),
                            KitSection("PLAYERS", [.knob("chamber.players"), .knob("chamber.spread"), .knob("chamber.width")]),
                            KitSection("EXPRESSION", [.keys("chamber.dynSource"), .knob("chamber.vibrato"), .knob("chamber.vibRate")]),
                            KitSection("TONE", [.knob("chamber.bow"), .big("chamber.body")]),
                            KitSection("ENVELOPE", [.knob("chamber.attack"), .knob("chamber.release")]),
                            KitSection("SPACE", [.big("chamber.room")]),
                            voice("chamber")],
                           folder: .orchestral, accent: Color(red: 0.90, green: 0.60, blue: 0.40)) { ChamberSynth() }
        d.face = { InstrumentFaces.chamber($0) }
        return d
    }()

    // MARK: HORNLINE

    static let hornline: KitDefinition = {
        let d = instrument("danger.hornline", "HORNLINE", "Brass and sax · articulations, falls, doits, keyswitches",
                           ["horns", "brass", "trumpet", "trombone", "french horn", "sax", "saxophone", "section", "stabs"],
                           Hornline.params,
                           [KitSection("INSTRUMENT", [.stepKnob("hornline.instrument"), .knob("hornline.players"), .knob("hornline.spread")]),
                            KitSection("TONE", [.big("hornline.brightness"), .knob("hornline.breath"), .knob("hornline.growl"), .toggle("hornline.mute")]),
                            KitSection("EXPRESSION", [.keys("hornline.dynSource"), .knob("hornline.scoop"), .knob("hornline.vibrato")]),
                            KitSection("ENVELOPE", [.knob("hornline.attack"), .knob("hornline.release")]),
                            KitSection("SPACE", [.big("hornline.room")]),
                            voice("hornline")],
                           folder: .orchestral, accent: Color(red: 0.95, green: 0.75, blue: 0.35)) { HornlineSynth() }
        d.face = { InstrumentFaces.hornline($0) }
        return d
    }()

}

// MARK: - Sample files

/// Kept in a KitInstance's cache by a plug-in that loads sounds itself (KARATE SAMPLER): told to
/// load them again when a referenced sound comes back (KitInstance.samplesCameBack).
protocol KitSampleReloading: AnyObject {
    func reloadSamples()
}

/// Decodes sounds (the app's Audio folder, or referenced where they live) at the engine's rate
/// and keeps them by file. Used only on the design queue.
final class KitSampleFiles {
    private var loaded: [String: KitSampleData] = [:]

    func sample(_ file: String, name: String, rate: Double) -> KitSampleData? {
        let key = "\(file)@\(rate)"
        if let s = loaded[key] { return s }
        guard let s = KitSampleFiles.load(file, name: name, rate: rate) else { return nil }
        loaded[key] = s
        return s
    }

    static func load(_ file: String, name: String, rate: Double) -> KitSampleData? {
        guard !file.isEmpty else { return nil }
        // On the design queue: a referenced sound is opened here (QuickSamplerHost.fileURL).
        guard let buffer = AudioClipStore.decode(QuickSamplerHost.fileURL(file), to: rate), buffer.frames > 0 else { return nil }
        return KitSampleData(left: UnsafePointer(buffer.left), right: UnsafePointer(buffer.right), frames: buffer.frames, owner: buffer, name: name)
    }
}

