// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Factory presets of the 500-series modules (2026-11-12)
//
// Every module the Efx Rack lists (`EffectCatalog.all`) comes with factory presets, grouped by
// use (Vocals, Drums, Bass, Guitar, Keys & Synths, Mix Bus, Master, Creative …) and named by
// what they do, never by a piece of gear. A preset is the values it sets, by the module's own
// parameter IDs (the one parameter map: faces, automation, Learn and cards read the same
// IDs); everything it doesn't name goes back to the module's default. Values are clamped to
// each control's range when they load, so a preset can never push the engine outside it.
//
// The rack slot's Dry/Wet is part of a preset when it names `dryWetKey` (0 … 1): the reverbs
// and delays add their wet signal on top of the dry one with no mix knob of their own, so
// their presets set how much of it is heard. A preset that doesn't name it leaves the slot's
// Dry/Wet where it is. Set-up controls (BYPASS, meter views, TUNE's key and scale, the tuner's
// reference) keep their current value, so loading a sound never switches a module off or
// moves it out of the song's key.
//
// The lists live in Catalog/ModulePresets*.swift, one file per family. They show where the
// stock plug-ins' factory presets show (Model/PluginPresets.swift): the PRESET key on a rack
// unit and on the plug-in window, Show Presets on slots and cards, Library › Plug-in Presets
// and search. Loading one is one undo step and saves with the song (it is the slot's
// parameters, like any knob move). Pure (no SwiftUI): tools/modulepresets/check.sh renders
// every preset on Linux and checks range, level and that it makes sound.

enum ModuleFactoryPresets {
    /// The rack slot's Dry/Wet, 0 … 1, when a preset sets it (not a module parameter).
    static let dryWetKey = "rack.drywet"

    static let all: [StockFactoryPreset] = dynamics + toneShaping + color + motion + filters + space + utility

    private static let byType: [String: [StockFactoryPreset]] = Dictionary(grouping: all, by: \.typeID)

    static func presets(for typeID: String) -> [StockFactoryPreset] { byType[typeID] ?? [] }

    /// Controls that set a module up rather than shape its sound: a preset never changes them.
    static func keepsCurrent(_ id: ParameterID) -> Bool {
        let raw = id.rawValue
        return raw.hasSuffix(".bypass") || raw.hasSuffix(".meter") || keptSetup.contains(raw)
    }
    private static let keptSetup: Set<String> = ["tune.root", "tune.scale", "tune.followkey", "tune.latency",
                                                 "tuner.reference", "im.monocheck", "scope.source", "restore.learn"]

    /// The module's parameters after loading the preset: its defaults, the preset's values
    /// (clamped to each control's range) and the set-up controls as they are now.
    static func values(_ p: StockFactoryPreset, descriptor d: ProcessorDescriptor, current: ParameterValues) -> ParameterValues {
        var out = d.defaults
        for (key, v) in p.values {
            guard let spec = d.spec(ParameterID(key)) else { continue }
            out[spec.id] = spec.clamped(v)
        }
        for spec in d.parameters where keepsCurrent(spec.id) {
            if let c = current[spec.id] { out[spec.id] = c }
        }
        return out
    }

    /// The slot's Dry/Wet after loading the preset.
    static func dryWet(_ p: StockFactoryPreset, current: Double) -> Double {
        guard let v = p.values[dryWetKey] else { return current }
        return min(max(v, 0), 1)
    }

    // MARK: Writing the lists

    /// One preset as written in the lists: keys without the module's prefix.
    struct Line {
        let folder: String
        let name: String
        let values: [String: Double]
    }

    static func p(_ folder: String, _ name: String, _ values: [String: Double]) -> Line {
        Line(folder: folder, name: name, values: values)
    }

    /// A module's presets: "input" in `prefix` "b76" is "b76.input"; "mix" is the slot's Dry/Wet
    /// in percent unless the module has its own MIX (then `ownMix` is true and it stays a knob).
    static func module(_ typeID: String, _ prefix: String, ownMix: Bool = false, _ lines: [Line]) -> [StockFactoryPreset] {
        lines.map { line in
            var values: [String: Double] = [:]
            for (key, v) in line.values {
                if key == "mix" && !ownMix { values[dryWetKey] = v / 100 } else { values[prefix + "." + key] = v }
            }
            return StockFactoryPreset(typeID: typeID, name: line.name, folder: line.folder, values: values)
        }
    }
}
