// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - PLATINUM SYNTH: the stock instrument (definition, sound loading, snapshots)
//
// DSP: Engine/Kit/PlatinumSynth.swift, PlatinumVoice.swift, PlatinumFX.swift; analysis and the
// built-in sounds: PlatinumAnalysis.swift; face: UI/PlatinumFace*.swift.
//
// What a song saves besides the knobs (KitExtras.strings):
//   file.<s>, name.<s>   source s's sound ("gen:…" for a built-in one, else a file the app holds)
//   mode.<s>             "full" (analysed for the resynthesis elements) or "sample" (sample only)
//   preset               the preset last loaded (the face's preset bar)
// and (KitExtras.numbers) snap.1 … snap.8: the transform snapshots (`PlatinumSnapshots`).
//
// Main thread, on every change: the sources' files, modes and the FX slots' types are compared
// with what was last built; when they differ the loader (one per instance, on the design queue)
// decodes, analyses and hands the DSP a finished `PlatinumAssets`. The face reads the per-source
// state from `PlatinumWork.state(inst)`: loading, ready (analysed or sample only), or an error.

enum PlatinumSynthStock {
    static let definition: KitDefinition = {
        let d = KitDefinition(typeID: Platinum.typeID, name: Platinum.name,
                              subtitle: "Four-source synth · additive, spectral, granular, sampler, VA",
                              kind: .instrument, category: nil,
                              tags: ["synth", "additive", "spectral", "granular", "sampler", "resynthesis", "virtual analog",
                                     "morph", "pad", "keys", "texture", "arpeggiator", "formant", "hybrid"],
                              params: Platinum.params, sections: sections, synth: { PlatinumSynth() })
        d.instrumentCategory = .synthesizer
        d.accent = PlatinumStyle.accent
        d.keyboard = true
        d.takesAudio = true
        d.face = { AnyView(PlatinumFace(instance: $0)) }
        d.onImport = { inst, file, name in PlatinumWork.imported(inst, file: file, name: name) }
        d.onChange = { PlatinumWork.update($0) }
        return d
    }()

    /// What the generic views (automation lanes, MIDI Learn) list: the controls a player reaches
    /// for. Every other parameter is still automatable by its id.
    static let sections: [KitSection] = {
        var s: [KitSection] = [
            KitSection("GLOBAL", [.big("pt.master"), .knob("pt.voices"), .knob("pt.unison"), .knob("pt.glide"), .toggle("pt.mono"),
                                  .knob("pt.detune"), .knob("pt.spread"), .knob("pt.bend")]),
            KitSection("MORPH", [.keys("pt.morph.mode"), .big("pt.morph.x"), .big("pt.morph.y"), .toggle("pt.morph.on")]),
            KitSection("MACROS", (1...Platinum.macroCount).map { .knob("pt.macro\($0)") }),
            KitSection("XY PADS", [.knob("pt.xy1.x"), .knob("pt.xy1.y"), .knob("pt.xy2.x"), .knob("pt.xy2.y")])
        ]
        for (i, src) in Platinum.sources.enumerated() {
            let n = Platinum.sourceNames[i]
            s.append(KitSection("SOURCE \(n)", [.toggle("pt.\(src).on"), .big("pt.\(src).vol"), .knob("pt.\(src).pan"),
                                                .knob("pt.\(src).tune"), .knob("pt.\(src).fine"), .keys("pt.\(src).route")]))
        }
        for f in 1...2 {
            s.append(KitSection("MAIN FILTER \(f)", [.toggle("pt.mf\(f).on"), .keys("pt.mf\(f).type"), .big("pt.mf\(f).cutoff"), .knob("pt.mf\(f).res")]))
        }
        s += [
            KitSection("AMP ENVELOPE", [.knob("pt.env1.a"), .knob("pt.env1.d"), .knob("pt.env1.s"), .knob("pt.env1.r"), .knob("pt.env1.vel")]),
            KitSection("ARPEGGIATOR", [.toggle("pt.arp.on"), .keys("pt.arp.mode"), .stepKnob("pt.arp.div"), .knob("pt.arp.gate"),
                                       .knob("pt.arp.swing"), .knob("pt.arp.octaves"), .toggle("pt.arp.latch")])
        ]
        return s
    }()
}

// MARK: - Sound loading (main thread)

enum PlatinumWork {
    /// One source's state as the face shows it.
    enum SourceState: Equatable {
        case empty
        case loading(String)
        case ready(name: String, analysed: Bool)
        case failed(String)
    }

    /// The sources' data as last handed to the DSP (pictures for the face), and their states.
    struct Shown {
        var data: [PlatinumSourceData?] = [nil, nil, nil, nil]
        var states: [SourceState] = [.empty, .empty, .empty, .empty]
    }

    static func shown(_ inst: KitInstance) -> Shown { inst.cache["ptShown"] as? Shown ?? Shown() }

    /// Which source the next import (Import key, Library drop) goes to: the face sets it to the
    /// source page it shows.
    static func setImportTarget(_ inst: KitInstance, source: Int, mode: PlatinumSourceData.Mode) {
        inst.cache["ptImportSource"] = min(max(source, 0), 3)
        inst.cache["ptImportMode"] = mode.rawValue
    }

    /// A file came in for this instance: it becomes the target source's sound (one undo step), and
    /// that source's sample-based element is switched on when none is, so the sound is heard.
    static func imported(_ inst: KitInstance, file: String, name: String) {
        let s = inst.cache["ptImportSource"] as? Int ?? 0
        let mode = inst.cache["ptImportMode"] as? String ?? PlatinumSourceData.Mode.full.rawValue
        let key = Platinum.sources[s]
        let src = Platinum.src[s]
        inst.model.setMany("import \(name)") { v, x in
            x.strings["file.\(key)"] = file
            x.strings["name.\(key)"] = name
            x.strings["mode.\(key)"] = mode
            v[src.on] = 1
            let sampleElements = [src.addOn, src.specOn, src.pitchOn, src.formOn, src.granOn, src.smpOn]
            if !sampleElements.contains(where: { v[$0] >= 0.5 }) { v[src.smpOn] = 1 }
        }
    }

    /// Sets a source to a built-in sound, or empties it (`file` nil). One undo step.
    static func setBuiltIn(_ inst: KitInstance, source s: Int, file: String?) {
        let key = Platinum.sources[s]
        inst.model.setMany(file == nil ? "clear source \(Platinum.sourceNames[s])" : "built-in sound") { _, x in
            if let file {
                x.strings["file.\(key)"] = file
                x.strings["name.\(key)"] = PlatinumGenerated.name(file)
                if x.strings["mode.\(key)"] == nil { x.strings["mode.\(key)"] = PlatinumSourceData.Mode.full.rawValue }
            } else {
                x.strings["file.\(key)"] = nil
                x.strings["name.\(key)"] = nil
            }
        }
    }

    /// Changes a source's analysis mode (the sound is analysed again). One undo step.
    static func setMode(_ inst: KitInstance, source s: Int, _ mode: PlatinumSourceData.Mode) {
        inst.model.setMany("analysis mode") { _, x in x.strings["mode.\(Platinum.sources[s])"] = mode.rawValue }
    }

    /// The loader's request for the current extras and FX slot types.
    static func request(_ extras: KitExtras, values: [Double]) -> (files: [PlatinumLoader.Source?], slots: [Int]) {
        let files: [PlatinumLoader.Source?] = Platinum.sources.map { key in
            guard let file = extras.strings["file.\(key)"], !file.isEmpty else { return nil }
            let mode = PlatinumSourceData.Mode(rawValue: extras.strings["mode.\(key)"] ?? "") ?? .full
            return PlatinumLoader.Source(file: file, name: extras.strings["name.\(key)"] ?? PlatinumGenerated.name(file), mode: mode)
        }
        let slots = Platinum.slots.map { Int(values[$0.type].rounded()) }
        return (files, slots)
    }

    static func update(_ inst: KitInstance) {
        let rate = inst.sampleRate
        // Automation never changes the files or FX types (neither is automatable), so the face's
        // values are the ones to build from.
        let want = request(inst.model.extras, values: inst.model.values)
        let key = "\(want.files.map { $0.map { "\($0.file)|\($0.mode.rawValue)" } ?? "-" }.joined(separator: ","))#\(want.slots)@\(rate)"
        guard inst.cache["ptKey"] as? String != key else { return }
        inst.cache["ptKey"] = key
        let loader: PlatinumLoader
        if let l = inst.cache["ptLoader"] as? PlatinumLoader { loader = l } else {
            loader = PlatinumLoader(open: { KitSampleFiles.load($0, name: $1, rate: $2) })
            inst.cache["ptLoader"] = loader
        }
        // The face shows which sources are being read while the design queue works.
        var now = Self.shown(inst)
        let before = inst.cache["ptFiles"] as? [PlatinumLoader.Source?] ?? [nil, nil, nil, nil]
        for s in 0..<4 {
            guard let f = want.files[s] else { now.states[s] = .empty; now.data[s] = nil; continue }
            if before.indices.contains(s), before[s] == f, case .ready = now.states[s] { continue }
            now.states[s] = .loading(f.mode == .full ? "Analysing \(f.name)…" : "Loading \(f.name)…")
        }
        inst.cache["ptShown"] = now
        let busy = now.states.contains(where: { if case .loading = $0 { return true } else { return false } })
        inst.model.status = busy ? "Loading sounds…" : nil
        // Every request goes through the same loader on the design queue, newest first.
        let files = want.files, slots = want.slots
        inst.design("platinum:\(key)", {
            loader.assets(files, slotTypes: slots, rate: rate).0
        }, done: { object in
            guard let r = object as? PlatinumAssets else { return }
            inst.cache["ptFiles"] = files
            var shown = Shown()
            for s in 0..<4 {
                shown.data[s] = r.sources[s]
                if let d = r.sources[s] {
                    shown.states[s] = .ready(name: files[s]?.name ?? d.name, analysed: d.analysed)
                } else if s < r.errors.count, let e = r.errors[s] {
                    let file = files[s]?.file ?? ""
                    shown.states[s] = .failed(PlatinumGenerated.isGenerated(file) ? e
                                              : SampleReferences.shared.missingNote(fileName: file, name: files[s]?.name ?? "", missing: e))
                } else {
                    shown.states[s] = .empty
                }
            }
            inst.cache["ptShown"] = shown
            inst.model.status = nil
            inst.model.objectWillChange.send()
        })
    }
}
