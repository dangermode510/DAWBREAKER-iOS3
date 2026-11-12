// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: BreaKing built in (Stock/BreaKingStock.swift, Stock/BreakBoss/), R BREAKING BUILT IN

enum BreaKingSelfTest {
    @MainActor static func run(_ check: (Bool, String) -> Void) {
        let appAU = BuiltInAppsSelfTest.au("aumu/brbs/Tdgr", "BreaKing", "Tabdanger")
        let oldNameAU = BuiltInAppsSelfTest.au("aumu/bbos/Tdgr", "BreakBoss", "Danger Audio")
        let stranger = BuiltInAppsSelfTest.au("aumu/brbs/ABCD", "BreaKing", "Someone Else")
        check(BuiltInApps.isAppAUv3(appAU) && BuiltInApps.isAppAUv3(oldNameAU) && !BuiltInApps.isAppAUv3(stranger),
              "R BREAKING BUILT IN: the BreaKing app's AUv3 (and its old BreakBoss name) is replaced by the built-in, nobody else's")
        check(StockCatalog.descriptor(for: BreaKingStock.typeID)?.instrumentCategory == .drums,
              "R BREAKING BUILT IN: BreaKing is a stock instrument in Drums")

        // Its own state reads back, and the app AUv3's saved state becomes the built-in's.
        let one = BreaKingInstance()
        one.controller.set(.punch, 0.8)
        let state = one.stateData()
        check(state != nil, "R BREAKING BUILT IN: the built-in BreaKing's state must save")
        let full = state.flatMap { try? PropertyListSerialization.data(fromPropertyList: ["breakboss.state": $0, "manufacturer": 0x54646772] as [String: Any],
                                                                       format: .binary, options: 0) }
        check(AppStateConvert.breaKing(full) == state && AppStateConvert.breaKing(nil) == nil,
              "R BREAKING BUILT IN: the BreaKing patch inside an AUv3 fullState must be found")
        var old = Project.new(name: "OldBreaKingAU")
        old.tracks = [Track(name: "DRUMS", kind: .midi)]
        var slot = InstrumentSlot(source: .auv3(appAU))
        slot.volumeDecibels = -3
        slot.auState = full
        old.tracks[0].instrument = slot
        if let back = try? ProjectStore.migrate(old), let inst = back.tracks.first?.instrument {
            check(inst.source == PluginSource.internalModule(typeID: BreaKingStock.typeID) && inst.instanceID == slot.instanceID
                  && inst.volumeDecibels == -3 && inst.auState == state,
                  "R BREAKING BUILT IN: an old song's BreaKing AUv3 opens as the built-in BreaKing (same slot, volume and kit)")
        } else { check(false, "R BREAKING BUILT IN: an old BreaKing AUv3 song must open") }
        if let state {
            let two = BreaKingInstance()
            two.restore(state)
            check(abs(two.controller.value(.punch) - 0.8) < 0.001, "R BREAKING BUILT IN: a restored state plays with its knobs")
        }

        // Automation lanes and Learn MIDI reach every knob and switch.
        check(BreaKingStock.specs.count == KParam.allCases.count
              && KParam.allCases.allSatisfy { BreaKingStock.param(BreaKingStock.parameterID($0)) == $0 },
              "R BREAKING BUILT IN: every BreaKing control is an automation lane with its own id")
        let three = BreaKingInstance()
        three.drums.setAutomatedValue(BreaKingStock.parameterID(.grit).rawValue, 0.6)
        three.hostSet(BreaKingStock.parameterID(.shine), 0.4)
        check(abs(three.controller.value(.shine) - 0.4) < 0.001 && three.hostValue(BreaKingStock.parameterID(.shine)).map { abs($0 - 0.4) < 0.001 } == true,
              "R BREAKING BUILT IN: Learn MIDI moves a BreaKing knob")
        check(StockSampleLibrary.bundled.failure == nil && !StockSampleLibrary.bundled.allSounds.isEmpty,
              "R BREAKING BUILT IN: BreaKing's stock sounds are all found in the app (shared ones in the drum kits' folder)")
    }
}
