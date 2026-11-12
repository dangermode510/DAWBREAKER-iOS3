// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - DANGER FLUX as a stock Audio FX
//
// The kit definition (parameters, face, DSP) and what the face's preset strip does: GENERATE,
// RANDOMIZE, RESET, the factory bank, and your own presets. Every one of them sets the whole
// state in one undo step through the kit model, so the sound, the face, automation and the song
// all follow. Your presets are the app's plug-in presets (Documents/Presets, Library › Plug-in
// Presets): saved here, they list there too, and the other way round.

extension KitEffects {
    static let flux: KitDefinition = {
        var sections: [KitSection] = [
            KitSection("MACROS", ["flux.warmth", "flux.movement", "flux.age", "flux.space", "flux.chaos"].map { .knob($0) }),
            KitSection("GLOBAL", [.knob("flux.input"), .big("flux.mix"), .knob("flux.output"), .toggle("flux.bypass")]),
        ]
        for p in 0..<Flux.pedalCount {
            let controls: [KitControl] = Flux.ids(of: p).map { id in
                let spec = Flux.params[Flux.ix[id]].spec
                switch spec.unit {
                case .toggle: return .toggle(id)
                case .steps where !spec.stepNames.isEmpty: return spec.stepNames.count > 5 ? .stepKnob(id) : .keys(id)
                default: return .knob(id)
                }
            }
            sections.append(KitSection(Flux.pedalNames[p], controls))
        }
        let d = KitDefinition(typeID: Flux.typeID, name: "DANGER FLUX",
                              subtitle: "Eight-pedal stereo multi-effect", kind: .audioEffect, category: .modulation,
                              tags: ["multi effect", "multi-effect", "multifx", "fx chain", "pedalboard", "pedals", "saturation", "lo-fi", "lofi",
                                     "bitcrusher", "resampler", "tape", "wow", "flutter", "chorus", "tremolo", "auto pan", "reverse",
                                     "delay", "echo", "reverb", "texture", "character", "vintage", "generator"],
                              params: Flux.params, sections: sections, effect: { FluxDSP() })
        d.accent = Color(red: 0.93, green: 0.33, blue: 1.0)
        d.face = { FluxFaces.face($0) }
        return d
    }()
}

/// The preset strip's actions. Main thread.
enum FluxPresets {
    /// The values the instance holds now, by id.
    static func current(_ inst: KitInstance) -> [String: Double] { named(inst.model.values) }

    /// Values in parameter order, by id.
    private static func named(_ values: [Double]) -> [String: Double] {
        var out: [String: Double] = [:]
        for (i, p) in Flux.params.enumerated() where i < values.count { out[p.spec.id.rawValue] = values[i] }
        return out
    }

    /// Sets every value named (one undo step) and names what is loaded.
    static func apply(_ values: [String: Double], label: String, userName: String?, to inst: KitInstance) {
        inst.model.setMany(label) { v, x in
            for (k, value) in values { if let i = Flux.ix.lookup(k) { v[i] = value } }
            if let userName { x.strings["userPreset"] = userName } else { x.strings.removeValue(forKey: "userPreset") }
        }
    }

    static func generate(_ inst: KitInstance) {
        apply(FluxGenerator.generate(category: category(inst), intensity: inst.model.value("flux.intensity"), seed: newSeed()),
              label: "generate", userName: nil, to: inst)
    }

    static func randomize(_ inst: KitInstance) {
        apply(FluxGenerator.randomize(current(inst), category: category(inst), intensity: inst.model.value("flux.intensity"),
                                      seed: newSeed()),
              label: "randomize", userName: nil, to: inst)
    }

    private static func category(_ inst: KitInstance) -> Int { Int(inst.model.value("flux.gencat").rounded()) }
    private static func newSeed() -> Int { Int.random(in: 1...99_999) }

    static func reset(_ inst: KitInstance) {
        apply(FluxGenerator.initValues(keeping: current(inst)), label: "reset", userName: nil, to: inst)
    }

    // MARK: The bank (factory chains, then yours)

    enum Entry: Equatable {
        case factory(Int)
        case user(PluginPreset)

        var name: String {
            switch self {
            case .factory(let i): return FluxGenerator.factory[i].name
            case .user(let p): return p.name
            }
        }
    }

    static var source: PluginSource { .internalModule(typeID: Flux.typeID) }

    /// Your saved DANGER FLUX presets.
    static func userPresets() -> [PluginPreset] { PluginPresetStore.list().filter { $0.source == source } }

    static func load(_ entry: Entry, into inst: KitInstance) {
        switch entry {
        case .factory(let i):
            apply(FluxGenerator.factoryValues(i), label: "preset \(FluxGenerator.factory[i].name)", userName: nil, to: inst)
        case .user(let p):
            guard let state = KitState.decoded(p.auState) else { return }
            apply(named(Flux.ix.values(from: state.values)), label: "preset \(p.name)", userName: p.name, to: inst)
        }
    }

    /// Saves what the instance plays now under `name` (replacing a preset of that name).
    @discardableResult
    static func save(_ inst: KitInstance, name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        var state = inst.model.state
        state.values["flux.preset"] = 0
        state.extras.strings["userPreset"] = clean
        let preset = PluginPreset(name: clean, source: source, kind: .audioEffect, auState: state.encoded())
        guard (try? PluginPresetStore.save(preset)) != nil else { return false }
        inst.model.setMany("save preset") { v, x in
            v[Flux.preset] = 0
            x.strings["userPreset"] = clean
        }
        return true
    }

    /// What is loaded now: a factory chain, one of yours, or nil (generated or edited from INIT).
    static func loaded(_ inst: KitInstance, users: [PluginPreset]) -> Entry? {
        if let name = inst.model.extras.strings["userPreset"], let p = users.first(where: { $0.name == name }) { return .user(p) }
        let i = Int(inst.model.value("flux.preset").rounded()) - 1
        return FluxGenerator.factory.indices.contains(i) ? .factory(i) : nil
    }

    /// The name the preset browser shows.
    static func title(_ inst: KitInstance, users: [PluginPreset]) -> String {
        if let entry = loaded(inst, users: users) { return entry.name }
        if let name = inst.model.extras.strings["userPreset"] { return name }
        let seed = Int(inst.model.value("flux.seed").rounded())
        guard seed > 0 else { return "INIT" }
        let cat = Flux.categories[min(max(category(inst), 0), Flux.categories.count - 1)]
        return "\(cat.capitalized) #\(seed)"
    }

    /// NEXT / PREVIOUS: the factory chains, then yours, wrapping round.
    static func step(_ inst: KitInstance, by delta: Int) {
        let users = userPresets()
        let all: [Entry] = FluxGenerator.factory.indices.map { .factory($0) } + users.map { .user($0) }
        guard !all.isEmpty else { return }
        let at = loaded(inst, users: users).flatMap { e in all.firstIndex(of: e) }
        let next = at.map { ($0 + delta + all.count) % all.count } ?? (delta > 0 ? 0 : all.count - 1)
        load(all[next], into: inst)
    }
}
