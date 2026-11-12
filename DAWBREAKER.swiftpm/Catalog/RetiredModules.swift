// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Modules removed from the app, and what replaces them in saved work
//
// A module taken out of DAWBREAKER entirely (not kept loadable like `EffectCatalog.retired`)
// is swapped for its closest relative wherever it was saved: a song's channels and their
// automation, channel patches, chains, plug-in presets and 500 RACK app racks. The knobs both
// share carry over with their values; the rest start at the replacement's defaults, and
// automation of a knob the replacement doesn't have is dropped. Every caller goes through here.
//
// MODERN TUBE LEAD (danger.modernlead) was removed on 2026-11-12; its songs open with BRITISH
// TUBE LEAD, the other high-gain lead head, keeping GAIN, TREBLE, MIDDLE, BASS, PRESENCE,
// MASTER and the bypass (MODE and RECTIFIER have no counterpart).

enum RetiredModules {
    struct Replacement {
        let typeID: String
        /// Removed module's parameter → the replacement's.
        let parameters: [ParameterID: ParameterID]
    }

    static let replacements: [String: Replacement] = [
        "danger.modernlead": Replacement(typeID: "danger.britishlead", parameters: [
            "mtl.gain": "btl.gain", "mtl.treble": "btl.treble", "mtl.middle": "btl.middle", "mtl.bass": "btl.bass",
            "mtl.presence": "btl.presence", "mtl.master": "btl.master", "mtl.bypass": "btl.bypass",
        ]),
    ]

    /// The typeID a saved module loads as (itself when it was never removed).
    static func current(_ typeID: String) -> String { replacements[typeID]?.typeID ?? typeID }

    /// The replacement's full parameter set: shared knobs keep their saved values (clamped to the
    /// replacement's range), everything else its default.
    static func carried(_ values: ParameterValues, _ r: Replacement) -> ParameterValues {
        guard let d = EffectCatalog.descriptor(for: r.typeID) else { return [:] }
        var out = ParameterValues()
        for spec in d.parameters { out[spec.id] = spec.defaultValue }
        for (old, new) in r.parameters {
            if let v = values[old], let spec = d.spec(new) { out[new] = spec.clamped(v) }
        }
        return out
    }

    /// One insert: same instance, Dry/Wet, IN and sidechain; the replacement's module.
    static func replaced(_ slot: RackSlot) -> RackSlot {
        guard let typeID = slot.source.internalTypeID, let r = replacements[typeID] else { return slot }
        var s = slot
        s.source = .internalModule(typeID: r.typeID)
        s.parameters = carried(slot.parameters, r)
        s.alternateParameters = slot.alternateParameters.map { carried($0, r) }
        s.modulePresetName = nil
        return s
    }

    static func replaced(_ slots: [RackSlot?]) -> [RackSlot?] { slots.map { $0.map(replaced) } }

    /// A plug-in preset saved for a removed module becomes the replacement's.
    static func replaced(_ preset: PluginPreset) -> PluginPreset {
        guard let typeID = preset.source.internalTypeID, let r = replacements[typeID] else { return preset }
        var p = preset
        p.source = .internalModule(typeID: r.typeID)
        p.parameters = carried(preset.parameters, r)
        return p
    }

    /// A channel: its inserts, and automation lanes of their knobs follow the new parameter IDs.
    static func replaced(_ track: inout Track) {
        var moved: [UUID: Replacement] = [:]
        for s in track.rack.slots.compactMap({ $0 }) {
            if let typeID = s.source.internalTypeID, let r = replacements[typeID] { moved[s.instanceID] = r }
        }
        guard !moved.isEmpty else { return }
        track.rack.slots = replaced(track.rack.slots)
        track.automation = track.automation.compactMap { lane in
            guard case .parameter(let instance, let id) = lane.target, let r = moved[instance] else { return lane }
            guard let newID = r.parameters[id] else { return nil }
            var l = lane
            l.target = .parameter(instance: instance, id: newID)
            return l
        }
    }
}
