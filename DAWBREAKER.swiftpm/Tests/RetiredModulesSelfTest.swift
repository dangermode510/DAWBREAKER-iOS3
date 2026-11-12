// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: modules removed from the app (Catalog/RetiredModules.swift), R RETIRED MODULES
//
// Runs on the iPad (Settings › SELF-TEST) and on Linux (tools/retiredmodules/check.sh, against
// the real effect catalog).

enum RetiredModulesSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let old = "danger.modernlead", new = "danger.britishlead"
        check(EffectCatalog.descriptor(for: old) == nil && !EffectCatalog.all.contains { $0.typeID == old },
              "R RETIRED MODULES: MODERN TUBE LEAD is gone from the 500 rack and can't be loaded")
        check(EffectCatalog.all.contains { $0.typeID == new },
              "R RETIRED MODULES: BRITISH TUBE LEAD is still in the 500 rack")
        for (typeID, r) in RetiredModules.replacements {
            let d = EffectCatalog.descriptor(for: r.typeID)
            check(d != nil && r.parameters.values.allSatisfy { d?.spec($0) != nil },
                  "R RETIRED MODULES: \(typeID) has a real replacement with every carried knob")
        }

        // An insert: shared knobs keep their values, the rest start at the replacement's defaults.
        let saved: ParameterValues = ["mtl.gain": 9, "mtl.treble": 3, "mtl.middle": 2, "mtl.bass": 8,
                                      "mtl.presence": 7, "mtl.master": 4, "mtl.mode": 1, "mtl.rectifier": 1, "mtl.bypass": 0]
        var slot = RackSlot(source: .internalModule(typeID: old), parameters: saved)
        slot.dryWet = 0.6
        slot.bypassed = true
        slot.alternateParameters = ["mtl.gain": 2]
        let moved = RetiredModules.replaced(slot)
        let btl = EffectCatalog.descriptor(for: new)
        check(moved.source == .internalModule(typeID: new) && moved.instanceID == slot.instanceID
              && moved.dryWet == 0.6 && moved.bypassed,
              "R RETIRED MODULES: a saved MODERN TUBE LEAD opens as BRITISH TUBE LEAD in the same slot, Dry/Wet and IN kept")
        check(moved.parameters["btl.gain"] == 9 && moved.parameters["btl.treble"] == 3 && moved.parameters["btl.middle"] == 2
              && moved.parameters["btl.bass"] == 8 && moved.parameters["btl.presence"] == 7 && moved.parameters["btl.master"] == 4,
              "R RETIRED MODULES: GAIN, TREBLE, MIDDLE, BASS, PRESENCE and MASTER carry over")
        check(moved.parameters["btl.input"] == btl?.spec("btl.input")?.defaultValue
              && moved.parameters.keys.allSatisfy { btl?.spec($0) != nil }
              && moved.alternateParameters?["btl.gain"] == 2,
              "R RETIRED MODULES: the rest start at BRITISH TUBE LEAD's defaults, the B bank carries too")
        let other = RackSlot(source: .internalModule(typeID: new), parameters: ["btl.gain": 1])
        check(RetiredModules.replaced(other) == other, "R RETIRED MODULES: every other module is left alone")

        // A channel: its automation follows the new knobs; MODE / RECTIFIER lanes go.
        var t = Track(name: "GTR", kind: .audio)
        t.rack.slots[0] = slot
        t.automation = [AutomationLane(target: .parameter(instance: slot.instanceID, id: "mtl.gain")),
                        AutomationLane(target: .parameter(instance: slot.instanceID, id: "mtl.rectifier")),
                        AutomationLane(target: .volume)]
        RetiredModules.replaced(&t)
        check(t.rack.slots[0]?.source == .internalModule(typeID: new)
              && t.automation.map(\.target) == [.parameter(instance: slot.instanceID, id: "btl.gain"), .volume],
              "R RETIRED MODULES: a song's GAIN automation moves to the new knob, lanes with no counterpart are dropped")

        // A plug-in preset.
        let preset = RetiredModules.replaced(PluginPreset(name: "Chug", source: .internalModule(typeID: old), kind: .audioEffect,
                                                          parameters: ["mtl.gain": 10]))
        check(preset.source == .internalModule(typeID: new) && preset.parameters["btl.gain"] == 10,
              "R RETIRED MODULES: a saved MODERN TUBE LEAD preset lists as a BRITISH TUBE LEAD preset")
    }
}
