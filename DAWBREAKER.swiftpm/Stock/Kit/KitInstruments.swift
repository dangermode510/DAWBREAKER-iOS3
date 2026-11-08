// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The kit instruments: definitions, sample loading and displays
//
// DSP in Engine/Kit/VoltDSP.swift, VectorDSP.swift, SpectraDSP.swift, SampleDSP.swift,
// DrumDSP.swift, ModelledDSP.swift. SPECTRA, GRAIN, VOLT, VECTOR, VAULT, KITROOM, PULSE,
// SUBLINE, GRAND and HORNLINE draw their own faces (`face`: UI/InstrumentFaces*.swift);
// CHAMBER draws the soft kit face (UI/KitFace.swift) from its sections and display.

enum KitInstruments {
    static let all: [KitDefinition] = [spectra, grain, volt, vector, vault, kitRoom, pulse, subline, grand, chamber, hornline]

    // MARK: Shared sections

    static func voice(_ p: String) -> KitSection {
        KitSection("VOICE", [.knob("\(p).voices"), .knob("\(p).bend"), .knob("\(p).glide"), .toggle("\(p).mono"), .big("\(p).volume")])
    }

    static func adsr(_ title: String, _ p: String, _ a: String, _ d: String, _ s: String, _ r: String, extra: [KitControl] = []) -> KitSection {
        KitSection(title, [.knob("\(p).\(a)"), .knob("\(p).\(d)"), .knob("\(p).\(s)"), .knob("\(p).\(r)")] + extra)
    }

    private static func instrument(_ typeID: String, _ name: String, _ subtitle: String, _ tags: [String], _ params: [KitParam],
                                   _ sections: [KitSection], accent: Color, synth: @escaping () -> KitSynthDSP) -> KitDefinition {
        let d = KitDefinition(typeID: typeID, name: name, subtitle: subtitle, kind: .instrument, category: nil, tags: tags,
                              params: params, sections: sections, synth: synth)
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
            KitSection("MORPH LFO", [.knob("spectra.morphRate"), .knob("spectra.morphLFO")]),
            KitSection("FILTER", [.keys("spectra.mode"), .big("spectra.cutoff"), .knob("spectra.reso")]),
            adsr("FILTER ENV", "spectra", "fA", "fD", "fS", "fR", extra: [.knob("spectra.fEnv")]),
            adsr("MOD ENVELOPE", "spectra", "mA", "mD", "mS", "mR", extra: [.knob("spectra.envMotion")]),
            adsr("AMP ENVELOPE", "spectra", "aA", "aD", "aS", "aR"),
            KitSection("LFO", [.knob("spectra.lfoRate"), .knob("spectra.vibrato")]),
            KitSection("EFFECTS", [.knob("spectra.chorus"), .knob("spectra.space")]),
            voice("spectra")
        ]
        let d = instrument("danger.spectra", "SPECTRA", "Morphing hybrid synth · table, additive, spectral, cloud",
                           ["synth", "wavetable", "additive", "spectral", "granular", "morph", "pad", "hybrid", "texture"],
                           Spectra.params, sections, accent: Color(red: 0.45, green: 0.66, blue: 1.0)) { SpectraSynth() }
        d.display = KitDisplay(height: 200) { AnyView(KitPerformDisplay(instance: $0)) }
        d.migrate = Spectra.migrate
        d.face = { InstrumentFaces.spectra($0) }
        return d
    }()

    // MARK: GRAIN

    static let grain: KitDefinition = {
        let d = instrument("danger.grain", "GRAIN", "Sample resynthesis · classic, granular, warp",
                           ["granular", "sample", "grain", "warp", "texture", "resynthesis", "sampler", "pad", "stretch"],
                           Grain.params,
                           [KitSection("SOURCE", [.keys("grain.mode"), .knob("grain.root"), .knob("grain.start"), .knob("grain.end"), .toggle("grain.loop")]),
                            KitSection("GRAINS", [.big("grain.position"), .knob("grain.scan"), .knob("grain.size"), .knob("grain.density"), .knob("grain.reverse")]),
                            KitSection("SCATTER", [.knob("grain.pitchScatter"), .knob("grain.posScatter"), .knob("grain.spread"), .toggle("grain.keys")]),
                            KitSection("FILTER", [.big("grain.cutoff"), .knob("grain.reso")]),
                            adsr("AMP ENVELOPE", "grain", "aA", "aD", "aS", "aR", extra: [.knob("grain.velocity")]),
                            voice("grain")],
                           accent: Color(red: 0.97, green: 0.72, blue: 0.32)) { GrainSynth() }
        d.takesAudio = true
        d.display = KitDisplay(height: 170) { AnyView(GrainDisplay(instance: $0)) }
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
                inst.model.status = src.sample == nil ? "Missing: \(name)" : name
            })
        }
        return d
    }()

    // MARK: VOLT

    static let volt: KitDefinition = {
        let d = instrumentWithScope(
            instrument("danger.volt", "VOLT", "Classic subtractive synth · analog, sync, table, FM",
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
                       accent: Color(red: 0.98, green: 0.58, blue: 0.28)) { VoltSynth() }
        ) { m in
            let e = Volt.engines[min(max(Int(m.value("volt.engine").rounded()), 0), Volt.engines.count - 1)]
            return "\(e) · CUTOFF \(Int(m.value("volt.cutoff"))) Hz"
        }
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
                           Vector.params, sections, accent: Color(red: 0.35, green: 0.88, blue: 0.66)) { VectorSynth() }
        d.display = KitDisplay(height: 200) { AnyView(VectorPadDisplay(instance: $0)) }
        d.face = { InstrumentFaces.vector($0) }
        return d
    }()

    // MARK: VAULT

    static let vault: KitDefinition = {
        let d = instrument("danger.vault", "VAULT", "Multi-sampler · zones across keys and velocity",
                           ["sampler", "multisample", "zones", "keymap", "sample", "instrument", "exs", "velocity layers"],
                           Vault.params,
                           [KitSection("PITCH", [.knob("vault.tune")]),
                            KitSection("FILTER", [.keys("vault.mode"), .big("vault.cutoff"), .knob("vault.reso"), .knob("vault.fEnv"), .knob("vault.velCut")]),
                            KitSection("FILTER ENVELOPE", [.knob("vault.fA"), .knob("vault.fD")]),
                            adsr("AMP ENVELOPE", "vault", "aA", "aD", "aS", "aR", extra: [.knob("vault.velocity")]),
                            voice("vault")],
                           accent: Color(red: 0.78, green: 0.62, blue: 0.98)) { VaultSynth() }
        d.takesAudio = true
        d.importsMany = true
        d.display = KitDisplay(height: 250) { AnyView(VaultDisplay(instance: $0)) }
        d.face = { InstrumentFaces.vault($0) }
        d.onImport = { inst, file, name in
            // Files of one import arrive one after another: map them together.
            var waiting = inst.cache["vaultImports"] as? [(file: String, name: String)] ?? []
            waiting.append((file, name))
            inst.cache["vaultImports"] = waiting
            guard waiting.count == 1 else { return }
            DispatchQueue.main.async {
                let files = inst.cache["vaultImports"] as? [(file: String, name: String)] ?? []
                inst.cache["vaultImports"] = nil
                guard !files.isEmpty else { return }
                var zones = VaultZones.decode(inst.model.extras)
                let next = zones.isEmpty ? 60 : min(127, (zones.map { $0.high }.max() ?? 59) + 1)
                zones += VaultMap.autoMap(files, startingAt: next)
                inst.model.setMany(files.count == 1 ? "add zone" : "add \(files.count) zones") { v, x in
                    x.strings["zones"] = VaultZones.encode(zones)
                    v[Vault.ix["vault.selected"]] = Double(zones.count)
                }
            }
        }
        d.onChange = { inst in
            let zones = VaultZones.decode(inst.model.extras)
            let rate = inst.sampleRate
            let key = (inst.model.extras.strings["zones"] ?? "") + "@\(rate)"
            guard inst.cache["vaultKey"] as? String != key else { return }
            inst.cache["vaultKey"] = key
            let files = inst.cache["vaultFiles"] as? KitSampleFiles ?? KitSampleFiles()
            inst.cache["vaultFiles"] = files
            if !zones.isEmpty { inst.model.status = "Loading \(zones.count) zone\(zones.count == 1 ? "" : "s")…" }
            inst.design("vault:" + key, {
                VaultMap(zones: zones, samples: zones.map { files.sample($0.file, name: $0.name, rate: rate) })
            }, done: { object in
                guard let map = object as? VaultMap else { return }
                let missing = zip(map.zones, map.samples).filter { $0.1 == nil }.map { $0.0.name }
                if map.zones.isEmpty { inst.model.status = "Import sounds or drop them from the Library" }
                else if let first = missing.first { inst.model.status = "Missing: \(first)\(missing.count > 1 ? " +\(missing.count - 1)" : "")" }
                else { inst.model.status = "\(map.zones.count) zone\(map.zones.count == 1 ? "" : "s")" }
            })
        }
        return d
    }()

    // MARK: KITROOM

    static let kitRoom: KitDefinition = {
        let d = instrument("danger.kitroom", "KITROOM", "Acoustic drum kit · modelled shells, cymbals and room",
                           ["drums", "drum kit", "acoustic", "kit", "kick", "snare", "toms", "cymbals", "brushes", "jazz", "rock"],
                           KitRoomKit.params,
                           [KitSection("KIT", [.keys("kitroom.style")]),
                            KitSection("SHELLS", [.knob("kitroom.snares"), .knob("kitroom.beater"), .knob("kitroom.drive")]),
                            KitSection("MICS", [.knob("kitroom.overheads"), .big("kitroom.room")]),
                            KitSection("VOICE", [.knob("kitroom.voices"), .big("kitroom.volume")])],
                           accent: Color(red: 0.92, green: 0.76, blue: 0.38)) { KitRoomSynth() }
        d.keyboard = false
        d.face = { InstrumentFaces.kitRoom($0) }
        d.display = KitDisplay(height: 230) {
            AnyView(DrumPadDisplay(instance: $0, prefix: "kitroom", names: KitRoomKit.pieces.map { $0.name }, notes: KitRoomKit.pieces.map { $0.notes[0] },
                                   fields: ["tune", "decay", "level", "pan"], columns: 5))
        }
        return d
    }()

    // MARK: PULSE

    static let pulse: KitDefinition = {
        let d = instrument("danger.pulse", "PULSE", "Synthesised drums · eleven tunable pads",
                           ["drums", "drum machine", "synth drums", "808", "electronic", "kick", "clap", "hat", "beat", "percussion"],
                           Pulse.params,
                           [KitSection("MASTER", [.knob("pulse.drive"), .knob("pulse.crush")]),
                            KitSection("VOICE", [.knob("pulse.voices"), .big("pulse.volume")])],
                           accent: Color(red: 0.98, green: 0.45, blue: 0.58)) { PulseSynth() }
        d.keyboard = false
        d.face = { InstrumentFaces.pulse($0) }
        d.display = KitDisplay(height: 230) {
            AnyView(DrumPadDisplay(instance: $0, prefix: "pulse", names: Pulse.pads.map { $0.name }, notes: Pulse.pads.map { $0.notes[0] },
                                   fields: ["tune", "decay", "tone", "snap", "level", "pan"], columns: 6))
        }
        return d
    }()

    // MARK: SUBLINE

    static let subline: KitDefinition = {
        let d = instrumentWithScope(
            instrument("danger.subline", "SUBLINE", "Modelled bass · finger, pick, slap, muted, upright",
                       ["bass", "electric bass", "upright", "slap", "finger", "pick", "modelled", "physical model"],
                       Subline.params,
                       [KitSection("STYLE", [.keys("subline.style")]),
                        KitSection("TONE", [.big("subline.tone"), .knob("subline.pickup"), .knob("subline.position"), .knob("subline.amp")]),
                        KitSection("PLAYING", [.knob("subline.sustain"), .knob("subline.noise"), .knob("subline.velocity"), .knob("subline.release")]),
                        voice("subline")],
                       accent: Color(red: 0.92, green: 0.62, blue: 0.42)) { SublineSynth() }
        ) { m in Subline.styles[min(max(Int(m.value("subline.style").rounded()), 0), Subline.styles.count - 1)] }
        d.face = { InstrumentFaces.subline($0) }
        return d
    }()

    // MARK: GRAND

    static let grand: KitDefinition = {
        let d = instrumentWithScope(
            instrument("danger.grand", "GRAND", "Modelled grand piano · hammers, strings, lid and room",
                       ["piano", "grand", "keys", "acoustic piano", "modelled", "physical model"],
                       Grand.params,
                       [KitSection("TONE", [.big("grand.tone"), .knob("grand.hammer"), .knob("grand.lid"), .knob("grand.stretch"), .knob("grand.unison")]),
                        KitSection("PLAYING", [.knob("grand.dynamics"), .knob("grand.sustain"), .knob("grand.release"), .knob("grand.noise")]),
                        KitSection("SPACE", [.knob("grand.width"), .big("grand.room")]),
                        voice("grand")],
                       accent: Color(red: 0.90, green: 0.76, blue: 0.45)) { GrandSynth() }
        ) { m in "LID \(Int(m.value("grand.lid")))% · ROOM \(Int(m.value("grand.room")))%" }
        d.face = { InstrumentFaces.grand($0) }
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
                           accent: Color(red: 0.90, green: 0.60, blue: 0.40)) { ChamberSynth() }
        d.display = KitDisplay(height: 150) {
            AnyView(ArticulationDisplay(instance: $0, id: "chamber.artic", keyswitch: "chamber.keyswitch", names: Chamber.articulations))
        }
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
                           accent: Color(red: 0.95, green: 0.75, blue: 0.35)) { HornlineSynth() }
        d.display = KitDisplay(height: 150) {
            AnyView(ArticulationDisplay(instance: $0, id: "hornline.artic", keyswitch: "hornline.keyswitch", names: Hornline.articulations))
        }
        d.face = { InstrumentFaces.hornline($0) }
        return d
    }()

    /// A pitched instrument whose display is its live output with a caption.
    private static func instrumentWithScope(_ d: KitDefinition, caption: @escaping (KitModel) -> String) -> KitDefinition {
        d.display = KitDisplay(height: 130) { AnyView(KitScopeDisplay(instance: $0, caption: caption)) }
        return d
    }
}

// MARK: - Sample files

/// Decodes sounds from the app's Audio folder at the engine's rate and keeps them by file
/// (VAULT reuses a file's sound when zones change). Used only on the design queue.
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
        let url = QuickSamplerHost.audioFolder.appendingPathComponent(file)
        guard let buffer = AudioClipStore.decode(url, to: rate), buffer.frames > 0 else { return nil }
        return KitSampleData(left: UnsafePointer(buffer.left), right: UnsafePointer(buffer.right), frames: buffer.frames, owner: buffer, name: name)
    }
}

/// VAULT's zones as the project saves them (JSON in the state's extras).
enum VaultZones {
    static func decode(_ x: KitExtras) -> [VaultZone] {
        guard let s = x.strings["zones"], let data = s.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([VaultZone].self, from: data)) ?? []
    }

    static func encode(_ zones: [VaultZone]) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return (try? e.encode(zones)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// "C3" for 60.
    static func noteName(_ n: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[((n % 12) + 12) % 12])\(n / 12 - 2)"
    }
}

// MARK: - Displays

/// The instrument's live output with a caption (VOLT, SUBLINE, GRAND).
private struct KitScopeDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    let caption: (KitModel) -> String
    @ObservedObject private var model: KitModel
    @StateObject private var wave: KitPoll<[Float]>

    init(instance: KitInstance, caption: @escaping (KitModel) -> String) {
        self.instance = instance
        self.caption = caption
        _model = ObservedObject(wrappedValue: instance.model)
        _wave = StateObject(wrappedValue: KitPoll([Float](), every: 1.0 / 60.0) { [weak instance] in
            guard let instance else { return [] }
            return KitScopeDisplay.trace(instance.mailbox.scope.read(1024))
        })
    }

    /// 256 points from the newest samples, started at an upward zero crossing so it stands still.
    static func trace(_ x: [Float]) -> [Float] {
        guard x.count >= 1024 else { return [] }
        var start = 0
        for i in 1..<(x.count - 512) where x[i - 1] <= 0 && x[i] > 0 { start = i; break }
        return (0..<256).map { k in (x[start + k * 2] * 64).rounded() / 64 }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            KitTrace(points: wave.value, color: instance.definition.accent)
            HStack {
                Text(caption(model)).font(Hardware.label(10)).foregroundStyle(palette.textPrimary)
                Spacer()
                KitVoicesLamp(instance: instance)
            }
            .padding(.horizontal, 8).padding(.top, 6)
        }
    }
}

/// A waveform line across the display (−1…1 fills the height).
private struct KitTrace: View {
    @PaletteWatch() private var palette: ColorPalette
    let points: [Float]
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            var mid = Path(); mid.move(to: CGPoint(x: 0, y: size.height / 2)); mid.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            ctx.stroke(mid, with: .color(palette.gridLine), lineWidth: 1)
            guard points.count > 1 else { return }
            let peak = max(points.map { abs($0) }.max() ?? 0, 0.25)
            var p = Path()
            for (i, v) in points.enumerated() {
                let pt = CGPoint(x: CGFloat(i) / CGFloat(points.count - 1) * size.width,
                                 y: size.height / 2 - CGFloat(v / peak) * (size.height / 2 - 10))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }
}

/// How many voices sound (meter 1), as a small readout.
private struct KitVoicesLamp: View {
    @PaletteWatch() private var palette: ColorPalette
    @StateObject private var voices: KitPoll<Int>
    let accent: Color

    init(instance: KitInstance) {
        accent = instance.definition.accent
        _voices = StateObject(wrappedValue: KitPoll(0, every: 0.1) { [weak instance] in
            Int(instance?.mailbox.meters[1] ?? 0)
        })
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(voices.value > 0 ? accent : palette.textDisabled).frame(width: 6, height: 6)
            Text("\(voices.value) VOICE\(voices.value == 1 ? "" : "S")").font(Hardware.readout(9)).foregroundStyle(palette.textSecondary)
        }
    }
}

/// A square pad that moves two parameters at once (drag anywhere; one drag = one undo step).
private struct KitPad<Content: View>: View {
    let instance: KitInstance
    let xID: String, yID: String
    let content: (CGSize) -> Content
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            content(g.size)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { gs in
                        let m = instance.model
                        if !dragging { dragging = true; m.beginGesture() }
                        guard let xs = instance.definition.spec(xID), let ys = instance.definition.spec(yID) else { return }
                        let nx = Double(min(max(gs.location.x / max(g.size.width, 1), 0), 1))
                        let ny = Double(1 - min(max(gs.location.y / max(g.size.height, 1), 0), 1))
                        m.set(xID, xs.minimum + nx * (xs.maximum - xs.minimum))
                        m.set(yID, ys.minimum + ny * (ys.maximum - ys.minimum))
                    }
                    .onEnded { _ in
                        if dragging { instance.model.endGesture() }
                        dragging = false
                    })
        }
    }
}

/// VECTOR: the triangle of three oscillators (1 top, 2 bottom left, 3 bottom right) with the
/// dot that mixes them, and the live output beside it.
private struct VectorPadDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
    }

    var body: some View {
        HStack(spacing: 10) {
            KitPad(instance: instance, xID: "vector.x", yID: "vector.y") { size in
                Canvas { ctx, sz in
                    let accent = instance.definition.accent
                    let pt = { (x: Double, y: Double) -> CGPoint in CGPoint(x: CGFloat((x + 1) / 2) * sz.width, y: CGFloat(1 - (y + 1) / 2) * sz.height) }
                    var tri = Path()
                    tri.move(to: pt(0, 1)); tri.addLine(to: pt(-1, -1)); tri.addLine(to: pt(1, -1)); tri.closeSubpath()
                    ctx.fill(tri, with: .color(accent.opacity(0.08)))
                    ctx.stroke(tri, with: .color(palette.gridLineStrong), lineWidth: 1)
                    let x = instance.playing("vector.x"), y = instance.playing("vector.y")
                    let shares = Vector.shares(x: Float(x), y: Float(y))
                    let corners: [(String, CGPoint, Float, UnitPoint)] = [("OSC 1", pt(0, 1), shares.0, .top), ("OSC 2", pt(-1, -1), shares.1, .bottomLeading),
                                                                          ("OSC 3", pt(1, -1), shares.2, .bottomTrailing)]
                    let shapes = [1, 2, 3].map { Vector.shapes[min(max(Int(model.value("vector.shape\($0)").rounded()), 0), Vector.shapes.count - 1)] }
                    for (i, c) in corners.enumerated() {
                        let label = Text("\(c.0) \(shapes[i]) \(Int((c.2 * 100).rounded()))%").font(Hardware.label(8)).foregroundColor(palette.textSecondary)
                        let at = CGPoint(x: min(max(c.1.x, 4), sz.width - 4), y: min(max(c.1.y + (c.3 == .top ? 4 : -4), 4), sz.height - 4))
                        ctx.draw(label, at: at, anchor: c.3)
                    }
                    let dot = pt(x, y)
                    ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 7, y: dot.y - 7, width: 14, height: 14)), with: .color(accent))
                    ctx.stroke(Path(ellipseIn: CGRect(x: dot.x - 7, y: dot.y - 7, width: 14, height: 14)), with: .color(palette.textPrimary), lineWidth: 1)
                }
                .frame(width: size.width, height: size.height)
            }
            .aspectRatio(1.2, contentMode: .fit)
            .accessibilityLabel("Vector pad")
            KitScopeDisplay(instance: instance) { m in
                Vector.motions[min(max(Int(m.value("vector.motion").rounded()), 0), Vector.motions.count - 1)] == "STILL"
                    ? "VECTOR" : "MOTION " + Vector.motions[min(max(Int(m.value("vector.motion").rounded()), 0), Vector.motions.count - 1)]
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// SPECTRA: the perform pad (X shifts the morph, Y opens or closes the filter) beside the
/// morph between sources A and B and the live output.
private struct KitPerformDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
    }

    private func engine(_ s: String) -> String {
        Spectra.engines[min(max(Int(model.value("spectra.engine\(s)").rounded()), 0), Spectra.engines.count - 1)]
    }

    var body: some View {
        HStack(spacing: 10) {
            KitPad(instance: instance, xID: "spectra.perfX", yID: "spectra.perfY") { _ in
                Canvas { ctx, sz in
                    let accent = instance.definition.accent
                    for k in 1..<4 {
                        let f = CGFloat(k) / 4
                        var p = Path()
                        p.move(to: CGPoint(x: f * sz.width, y: 0)); p.addLine(to: CGPoint(x: f * sz.width, y: sz.height))
                        p.move(to: CGPoint(x: 0, y: f * sz.height)); p.addLine(to: CGPoint(x: sz.width, y: f * sz.height))
                        ctx.stroke(p, with: .color(palette.gridLine), lineWidth: 1)
                    }
                    ctx.draw(Text("A ‹ MORPH › B").font(Hardware.label(8)).foregroundColor(palette.textSecondary), at: CGPoint(x: sz.width / 2, y: sz.height - 4), anchor: .bottom)
                    ctx.draw(Text("BRIGHT").font(Hardware.label(8)).foregroundColor(palette.textSecondary), at: CGPoint(x: 4, y: 4), anchor: .topLeading)
                    let x = instance.playing("spectra.perfX") / 100, y = instance.playing("spectra.perfY") / 100
                    let c = CGPoint(x: x * sz.width, y: (1 - y) * sz.height)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 16, y: c.y - 16, width: 32, height: 32)), with: .color(accent.opacity(0.25)))
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)), with: .color(accent))
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .accessibilityLabel("Perform pad")
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("A · \(engine("A"))").font(Hardware.label(9)).foregroundStyle(palette.textPrimary)
                    Spacer()
                    Text("B · \(engine("B"))").font(Hardware.label(9)).foregroundStyle(palette.textPrimary)
                }
                GeometryReader { g in
                    let morph = min(max(instance.playing("spectra.morph") / 100 + (instance.playing("spectra.perfX") / 100 - 0.5), 0), 1)
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.gridLine).frame(height: 6)
                        Capsule().fill(instance.definition.accent).frame(width: max(6, g.size.width * morph), height: 6)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 14)
                KitScopeDisplay(instance: instance) { m in "MORPH \(Int(m.value("spectra.morph")))%" }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// GRAIN: the sound's waveform with START / END, the cloud's POSITION and where the newest
/// voice is reading (its play head and grains). Drag sideways to move POSITION.
private struct GrainDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel
    @StateObject private var heads: KitPoll<[Float]>
    @State private var dragging = false

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
        _heads = StateObject(wrappedValue: KitPoll([Float](), every: 1.0 / 60.0) { [weak instance] in
            guard let m = instance?.mailbox.readMeters() else { return [] }
            return Array(m[2..<(3 + Grain.maxGrains)]).map { ($0 * 500).rounded() / 500 }
        })
    }

    var body: some View {
        GeometryReader { g in
            Canvas { ctx, sz in
                let accent = instance.definition.accent
                let overview = instance.cache["overview"] as? [Float] ?? []
                let start = model.value("grain.start") / 100, end = model.value("grain.end") / 100
                // Outside START…END dimmed.
                ctx.fill(Path(CGRect(x: 0, y: 0, width: start * sz.width, height: sz.height)), with: .color(palette.textPrimary.opacity(0.06)))
                ctx.fill(Path(CGRect(x: end * sz.width, y: 0, width: (1 - end) * sz.width, height: sz.height)), with: .color(palette.textPrimary.opacity(0.06)))
                if overview.isEmpty {
                    ctx.draw(Text("IMPORT A SOUND OR DROP ONE FROM THE LIBRARY").font(Hardware.label(10)).foregroundColor(palette.textSecondary),
                             at: CGPoint(x: sz.width / 2, y: sz.height / 2))
                } else {
                    let peak = max(overview.max() ?? 1, 0.01)
                    var p = Path()
                    for (i, v) in overview.enumerated() {
                        let x = CGFloat(i) / CGFloat(overview.count) * sz.width
                        let h = CGFloat(v / peak) * (sz.height / 2 - 12)
                        p.addRect(CGRect(x: x, y: sz.height / 2 - h, width: max(1, sz.width / CGFloat(overview.count) - 0.5), height: h * 2))
                    }
                    ctx.fill(p, with: .color(palette.textPrimary.opacity(0.55)))
                }
                for (x, label) in [(start, "S"), (end, "E")] {
                    var l = Path(); l.move(to: CGPoint(x: x * sz.width, y: 0)); l.addLine(to: CGPoint(x: x * sz.width, y: sz.height))
                    ctx.stroke(l, with: .color(palette.textSecondary), lineWidth: 1)
                    ctx.draw(Text(label).font(Hardware.label(8)).foregroundColor(palette.textSecondary), at: CGPoint(x: x * sz.width + 3, y: 8), anchor: .leading)
                }
                let pos = instance.playing("grain.position") / 100
                var pl = Path(); pl.move(to: CGPoint(x: pos * sz.width, y: 0)); pl.addLine(to: CGPoint(x: pos * sz.width, y: sz.height))
                ctx.stroke(pl, with: .color(accent), lineWidth: 2)
                let h = heads.value
                if let head = h.first, head >= 0 {
                    var hl = Path(); hl.move(to: CGPoint(x: CGFloat(head) * sz.width, y: 0)); hl.addLine(to: CGPoint(x: CGFloat(head) * sz.width, y: sz.height))
                    ctx.stroke(hl, with: .color(palette.textPrimary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                for (k, gpos) in h.dropFirst().enumerated() where gpos >= 0 {
                    let x = CGFloat(gpos) * sz.width, y = sz.height * (0.2 + 0.6 * CGFloat(k % 8) / 7)
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y - 3.5, width: 7, height: 7)), with: .color(accent.opacity(0.85)))
                }
                let mode = Grain.modes[min(max(Int(model.value("grain.mode").rounded()), 0), Grain.modes.count - 1)]
                ctx.draw(Text(mode).font(Hardware.label(9)).foregroundColor(accent), at: CGPoint(x: sz.width - 6, y: 8), anchor: .trailing)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gs in
                    let m = instance.model
                    if !dragging { dragging = true; m.beginGesture() }
                    m.set("grain.position", Double(min(max(gs.location.x / max(g.size.width, 1), 0), 1)) * 100)
                }
                .onEnded { _ in
                    if dragging { instance.model.endGesture() }
                    dragging = false
                })
            .accessibilityLabel("Sample position")
        }
    }
}

/// VAULT: the zones on a key × velocity map (tap one to pick it), and the picked zone's own
/// controls: keys, root, velocity range, tune, gain, pan, loop, one shot, remove.
private struct VaultDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    @ObservedObject private var model: KitModel

    init(instance: KitInstance) {
        self.instance = instance
        _model = ObservedObject(wrappedValue: instance.model)
    }

    private var zones: [VaultZone] { VaultZones.decode(model.extras) }
    private var selected: Int { Int(model.value("vault.selected").rounded()) - 1 }

    var body: some View {
        let zones = self.zones
        VStack(spacing: 8) {
            GeometryReader { g in
                Canvas { ctx, sz in
                    let accent = instance.definition.accent
                    // Octave lines with C names.
                    for c in stride(from: 0, through: 120, by: 12) {
                        let x = CGFloat(c) / 128 * sz.width
                        var p = Path(); p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: sz.height))
                        ctx.stroke(p, with: .color(palette.gridLine), lineWidth: 1)
                        ctx.draw(Text(VaultZones.noteName(c)).font(Hardware.label(7)).foregroundColor(palette.textSecondary),
                                 at: CGPoint(x: x + 2, y: sz.height - 6), anchor: .leading)
                    }
                    if zones.isEmpty {
                        ctx.draw(Text("IMPORT SOUNDS OR DROP THEM FROM THE LIBRARY · NOTE NAMES (C3, F#2) SET THE ROOT")
                            .font(Hardware.label(9)).foregroundColor(palette.textSecondary), at: CGPoint(x: sz.width / 2, y: sz.height / 2))
                    }
                    for (i, z) in zones.enumerated() {
                        let r = rect(z, sz)
                        let on = i == selected
                        ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(accent.opacity(on ? 0.75 : 0.3)))
                        ctx.stroke(Path(roundedRect: r, cornerRadius: 3), with: .color(on ? palette.textPrimary : accent), lineWidth: on ? 1.5 : 1)
                        let rx = CGFloat(z.root) / 128 * sz.width
                        var root = Path(); root.move(to: CGPoint(x: rx + sz.width / 256, y: r.minY)); root.addLine(to: CGPoint(x: rx + sz.width / 256, y: r.maxY))
                        ctx.stroke(root, with: .color(palette.textPrimary.opacity(0.6)), lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { p in
                    // The smallest zone under the finger.
                    var best: Int? = nil, bestArea = CGFloat.greatestFiniteMagnitude
                    for (i, z) in zones.enumerated() {
                        let r = rect(z, g.size)
                        if r.insetBy(dx: -3, dy: -3).contains(p), r.width * r.height < bestArea { best = i; bestArea = r.width * r.height }
                    }
                    if let best { instance.model.set("vault.selected", Double(best + 1)) }
                }
                .accessibilityLabel("Zone map")
            }
            zoneRow(zones)
                .frame(height: 74)
        }
    }

    private func rect(_ z: VaultZone, _ sz: CGSize) -> CGRect {
        let h = sz.height - 14
        let x0 = CGFloat(z.low) / 128 * sz.width, x1 = CGFloat(z.high + 1) / 128 * sz.width
        let y0 = h - CGFloat(z.highVel) / 127 * h, y1 = h - CGFloat(max(z.lowVel - 1, 0)) / 127 * h
        return CGRect(x: x0, y: y0, width: max(x1 - x0, 3), height: max(y1 - y0, 3))
    }

    @ViewBuilder private func zoneRow(_ zones: [VaultZone]) -> some View {
        if zones.indices.contains(selected) {
            let z = zones[selected]
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("ZONE \(selected + 1) OF \(zones.count)").font(Hardware.label(8)).foregroundStyle(palette.textSecondary)
                        Text(z.name).font(Hardware.label(10)).foregroundStyle(instance.definition.accent).lineLimit(1)
                    }
                    .frame(width: 110, alignment: .leading)
                    zoneKnob("LOW KEY", z.low, 0, 127, note: true) { $0.low = $1; $0.high = max($0.high, $1) }
                    zoneKnob("HIGH KEY", z.high, 0, 127, note: true) { $0.high = $1; $0.low = min($0.low, $1) }
                    zoneKnob("ROOT", z.root, 0, 127, note: true) { $0.root = $1 }
                    zoneKnob("LOW VEL", z.lowVel, 1, 127) { $0.lowVel = $1; $0.highVel = max($0.highVel, $1) }
                    zoneKnob("HIGH VEL", z.highVel, 1, 127) { $0.highVel = $1; $0.lowVel = min($0.lowVel, $1) }
                    zoneDouble("TUNE", z.tune, -100, 100, "%+.0f ct") { $0.tune = $1 }
                    zoneDouble("GAIN", z.gain, -24, 12, "%+.1f dB") { $0.gain = $1 }
                    zoneDouble("PAN", z.pan, -1, 1, "%+.2f") { $0.pan = $1 }
                    zoneToggle("LOOP", z.loop) { $0.loop.toggle() }
                    zoneToggle("ONE SHOT", z.oneShot) { $0.oneShot.toggle() }
                    Button { remove() } label: {
                        Text("REMOVE").font(Hardware.label(9)).foregroundStyle(palette.textPrimary)
                            .frame(width: 70, height: 36)
                            .neuKey(on: false, fill: palette.panel, onFill: palette.well, corner: 8)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
            }
        } else {
            Text(zones.isEmpty ? "NO ZONES YET" : "TAP A ZONE TO EDIT IT").font(Hardware.label(9)).foregroundStyle(palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func edit(_ label: String, _ change: (inout VaultZone) -> Void) {
        var zones = self.zones
        guard zones.indices.contains(selected) else { return }
        change(&zones[selected])
        instance.model.setMany(label) { _, x in x.strings["zones"] = VaultZones.encode(zones) }
    }

    private func remove() {
        var zones = self.zones
        guard zones.indices.contains(selected) else { return }
        zones.remove(at: selected)
        let pick = min(selected + 1, max(zones.count, 1))
        instance.model.setMany("remove zone") { v, x in
            x.strings["zones"] = VaultZones.encode(zones)
            v[Vault.ix["vault.selected"]] = Double(pick)
        }
    }

    private func zoneKnob(_ label: String, _ value: Int, _ lo: Int, _ hi: Int, note: Bool = false,
                          _ set: @escaping (inout VaultZone, Int) -> Void) -> some View {
        let span = Double(hi - lo)
        return VirtualKnob(normalized: Double(value - lo) / span,
                           onChange: { n in
                               let v = lo + Int((n * span).rounded())
                               edit(label.lowercased()) { set(&$0, v) }
                           },
                           label: label, valueText: note ? VaultZones.noteName(value) : "\(value)", name: label,
                           cap: palette.control, fill: instance.definition.accent, diameter: 36,
                           ticks: VirtualKnobStyle.tickCount(steps: nil),
                           onBegin: { instance.model.beginGesture() }, onEnd: { instance.model.endGesture() })
            .frame(minWidth: 56)
    }

    private func zoneDouble(_ label: String, _ value: Double, _ lo: Double, _ hi: Double, _ format: String,
                            _ set: @escaping (inout VaultZone, Double) -> Void) -> some View {
        VirtualKnob(normalized: (value - lo) / (hi - lo),
                    onChange: { n in
                        let v = lo + n * (hi - lo)
                        edit(label.lowercased()) { set(&$0, v) }
                    },
                    label: label, valueText: String(format: format, value), name: label,
                    cap: palette.control, fill: instance.definition.accent, diameter: 36,
                    origin: VirtualKnobStyle.origin(minimum: lo, maximum: hi, defaultNormalized: (0 - lo) / (hi - lo)),
                    ticks: VirtualKnobStyle.tickCount(steps: nil),
                    defaultNormalized: (0 - lo) / (hi - lo),
                    onBegin: { instance.model.beginGesture() }, onEnd: { instance.model.endGesture() })
            .frame(minWidth: 56)
    }

    private func zoneToggle(_ label: String, _ on: Bool, _ flip: @escaping (inout VaultZone) -> Void) -> some View {
        Button { edit(label.lowercased(), flip) } label: {
            VStack(spacing: 4) {
                Circle().fill(on ? instance.definition.accent : palette.textDisabled).frame(width: 6, height: 6)
                Text(label).font(Hardware.label(9)).foregroundStyle(palette.textPrimary).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(minWidth: 60, minHeight: 44)
            .neuKey(on: on, fill: palette.panel, onFill: palette.well, corner: 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(on ? "On" : "Off")
    }
}

/// KITROOM and PULSE: soft pads, one per piece (tap to hear it and pick it), and the picked
/// piece's own knobs underneath.
private struct DrumPadDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    let prefix: String
    let names: [String]
    let notes: [Int]
    let fields: [String]
    let columns: Int
    @ObservedObject private var model: KitModel
    @State private var lit: Int? = nil

    init(instance: KitInstance, prefix: String, names: [String], notes: [Int], fields: [String], columns: Int) {
        self.instance = instance
        self.prefix = prefix
        self.names = names
        self.notes = notes
        self.fields = fields
        self.columns = columns
        _model = ObservedObject(wrappedValue: instance.model)
    }

    private var selected: Int { min(max(Int(model.value("\(prefix).selected").rounded()), 1), names.count) }

    var body: some View {
        VStack(spacing: 10) {
            let rows = (names.count + columns - 1) / columns
            VStack(spacing: 8) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: 8) {
                        ForEach(0..<columns, id: \.self) { c in
                            let i = r * columns + c
                            if i < names.count { pad(i) } else { Color.clear.frame(maxWidth: .infinity) }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            HStack(spacing: 10) {
                Text(names[selected - 1]).font(Hardware.label(10)).foregroundStyle(instance.definition.accent)
                    .lineLimit(1).frame(width: 90, alignment: .leading)
                ForEach(fields, id: \.self) { f in
                    let id = "\(prefix).\(f)\(selected)"
                    KitKnob(id: id, instance: instance, value: instance.playing(id))
                }
                Spacer(minLength: 0)
            }
            .frame(height: 76)
        }
    }

    private func pad(_ i: Int) -> some View {
        let on = lit == i || selected == i + 1
        return Text(names[i])
            .font(Hardware.label(9))
            .foregroundStyle(selected == i + 1 ? instance.definition.accent : palette.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .neuKey(on: on, fill: palette.panel, onFill: palette.well, corner: 9)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard lit != i else { return }
                    lit = i
                    instance.model.set("\(prefix).selected", Double(i + 1))
                    instance.noteOn(notes[i], velocity: 110)
                }
                .onEnded { _ in
                    instance.noteOff(notes[i])
                    lit = nil
                })
            .accessibilityLabel(names[i])
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { instance.model.set("\(prefix).selected", Double(i + 1)); instance.noteOn(notes[i], velocity: 110); instance.noteOff(notes[i]) }
    }
}

/// CHAMBER and HORNLINE: one soft key per articulation with its keyswitch (C0 up). The lit key
/// is what plays now, whether picked here or by a keyswitch.
private struct ArticulationDisplay: View {
    @PaletteWatch() private var palette: ColorPalette
    let instance: KitInstance
    let id: String
    let keyswitch: String
    let names: [String]
    @ObservedObject private var model: KitModel
    @StateObject private var playing: KitPoll<Int>

    init(instance: KitInstance, id: String, keyswitch: String, names: [String]) {
        self.instance = instance
        self.id = id
        self.keyswitch = keyswitch
        self.names = names
        _model = ObservedObject(wrappedValue: instance.model)
        _playing = StateObject(wrappedValue: KitPoll(-1, every: 0.1) { [weak instance] in
            Int(instance?.mailbox.meters[2] ?? -1)
        })
    }

    var body: some View {
        let switching = model.value(keyswitch) >= 0.5
        let current = playing.value >= 0 ? playing.value : Int(model.value(id).rounded())
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ARTICULATION").font(Hardware.label(9)).foregroundStyle(palette.textSecondary)
                Spacer()
                KitVoicesLamp(instance: instance)
            }
            HStack(spacing: 8) {
                ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                    Button { instance.model.set(id, Double(i)) } label: {
                        VStack(spacing: 4) {
                            Text(name).font(Hardware.label(10)).foregroundStyle(i == current ? instance.definition.accent : palette.textPrimary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Text(switching ? VaultZones.noteName(KitKeyswitch.first + i) : " ")
                                .font(Hardware.readout(9)).foregroundStyle(palette.textSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .neuKey(on: i == current, fill: palette.panel, onFill: palette.well, corner: 9)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(i == current ? .isSelected : [])
                }
            }
            HStack(spacing: 10) {
                Button { instance.model.set(keyswitch, switching ? 0 : 1) } label: {
                    HStack(spacing: 6) {
                        Circle().fill(switching ? instance.definition.accent : palette.textDisabled).frame(width: 6, height: 6)
                        Text("KEYSWITCHES C0–\(VaultZones.noteName(KitKeyswitch.first + names.count - 1))")
                            .font(Hardware.label(9)).foregroundStyle(palette.textPrimary)
                    }
                    .padding(.horizontal, 10).frame(height: 28)
                    .neuKey(on: switching, fill: palette.panel, onFill: palette.well, corner: 7)
                }
                .buttonStyle(.plain)
                Text(switching ? "Keys C0 up pick the articulation and don't sound." : "Keyswitches off: every key plays.")
                    .font(Hardware.label(8)).foregroundStyle(palette.textSecondary)
                Spacer()
            }
        }
        .padding(.horizontal, 4)
    }
}
