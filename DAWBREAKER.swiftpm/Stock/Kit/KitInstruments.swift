// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The kit instruments: definitions and sample loading
//
// PLATINUM SYNTH: Stock/Kit/PlatinumSynthStock.swift (DSP Engine/Kit/Platinum*.swift, face
// UI/PlatinumFace*.swift). CHAMBER and HORNLINE: DSP in Engine/Kit/ModelledDSP.swift, faces in
// UI/InstrumentFacesModelled.swift. Their sections still describe the controls for the generic
// views (automation, MIDI Learn).

enum KitInstruments {
    static let all: [KitDefinition] = [PlatinumSynthStock.definition, chamber, hornline]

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

/// Kept in a KitInstance's cache by a plug-in that loads sounds itself: told to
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

