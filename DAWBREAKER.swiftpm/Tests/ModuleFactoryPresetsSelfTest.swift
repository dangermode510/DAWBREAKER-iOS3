// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the 500-series modules' factory presets and the factory chains, R MODULE PRESETS
//
// Catalog/ModuleFactoryPresets.swift, Catalog/ModulePresets*.swift, Catalog/FactoryChains.swift:
// every listed module has presets, every value is a real control in range, loading keeps the
// set-up controls (BYPASS, meters, TUNE's key), every chain resolves to listed modules and named
// presets, and a chain's rack survives the save format (what a song stores). The rendered checks
// (level, sound, no NaN) run on Linux in tools/modulepresets/check.sh.

extension SelfTest {
    static func moduleFactoryPresetRegressions(_ check: (Bool, String) -> Void) {
        let all = ModuleFactoryPresets.all
        let listed = Set(EffectCatalog.all.map(\.typeID))
        check(EffectCatalog.all.allSatisfy { !ModuleFactoryPresets.presets(for: $0.typeID).isEmpty },
              "R MODULE PRESETS: every listed 500-series module has factory presets")
        check(all.allSatisfy { listed.contains($0.typeID) } && Set(all.map(\.id)).count == all.count,
              "R MODULE PRESETS: presets belong to listed modules, ids unique")
        var bad: [String] = []
        for p in all {
            guard let d = EffectCatalog.descriptor(for: p.typeID) else { continue }
            for (key, v) in p.values where key != ModuleFactoryPresets.dryWetKey {
                guard let s = d.spec(ParameterID(key)) else { bad.append("\(p.name): \(key)"); continue }
                if v < s.minimum || v > s.maximum || ModuleFactoryPresets.keepsCurrent(s.id) { bad.append("\(p.name): \(key) = \(v)") }
            }
        }
        check(bad.isEmpty, "R MODULE PRESETS: every value is a real control in range" + (bad.isEmpty ? "" : " — " + bad.prefix(6).joined(separator: "; ")))

        // Loading keeps BYPASS and TUNE's key; the slot's Dry/Wet follows the preset when it names one.
        if let tune = EffectCatalog.descriptor(for: "danger.tune"), let p = ModuleFactoryPresets.presets(for: "danger.tune").first {
            var current = tune.defaults
            current["tune.root"] = 7
            current["tune.scale"] = 1
            let v = ModuleFactoryPresets.values(p, descriptor: tune, current: current)
            check(v["tune.root"] == 7 && v["tune.scale"] == 1, "R MODULE PRESETS: TUNE keeps its key and scale")
        }
        if let b76 = EffectCatalog.descriptor(for: "danger.black76"), let p = ModuleFactoryPresets.presets(for: "danger.black76").first {
            var current = b76.defaults
            current["b76.bypass"] = 1
            check(ModuleFactoryPresets.values(p, descriptor: b76, current: current)["b76.bypass"] == 1, "R MODULE PRESETS: a preset never switches BYPASS")
        }
        if let hall = ModuleFactoryPresets.presets(for: "danger.hallreverb").first {
            check(abs(ModuleFactoryPresets.dryWet(hall, current: 1) - (hall.values[ModuleFactoryPresets.dryWetKey] ?? -1)) < 1e-9,
                  "R MODULE PRESETS: a reverb preset sets the slot's Dry/Wet")
        }

        // Chains: listed modules, named presets that exist, at most eight bays.
        var chainBad: [String] = []
        for c in FactoryChains.all {
            if c.modules.isEmpty || c.modules.count > Rack.slotCount { chainBad.append("\(c.name): \(c.modules.count) modules") }
            for m in c.modules where m.typeID != RedClipStock.descriptor.typeID {
                if !listed.contains(m.typeID) { chainBad.append("\(c.name): \(m.typeID)") }
                if let name = m.preset, !ModuleFactoryPresets.presets(for: m.typeID).contains(where: { $0.name == name }) { chainBad.append("\(c.name): \(name)") }
            }
        }
        check(chainBad.isEmpty, "R MODULE PRESETS: every chain uses listed modules and real presets" + (chainBad.isEmpty ? "" : " — " + chainBad.prefix(6).joined(separator: "; ")))
        check(Set(FactoryChains.all.map(\.id)).count == FactoryChains.all.count && FactoryChains.folders.allSatisfy { !FactoryChains.chains(in: $0).isEmpty },
              "R MODULE PRESETS: chain ids unique, no empty folder")

        // A chain's rack: the preset's values on each slot, its name shown, and the song format keeps it all.
        if let chain = FactoryChains.chain(id: "vox.rock"), let first = chain.modules.first, let expected = FactoryChains.settings(first) {
            let preset = chain.preset
            let rack = preset.makeRack()
            let slot = rack.slots[0]
            check(slot?.parameters == expected.values && slot?.modulePresetName == first.preset && rack.chainPresetName == chain.name,
                  "R MODULE PRESETS: a chain's slots carry the preset's values and name")
            let data = try? JSONEncoder().encode(preset)
            let back = data.flatMap { try? JSONDecoder().decode(ChainPreset.self, from: $0) }
            check(back == preset, "R MODULE PRESETS: a chain survives the save format")
        }
    }
}
