// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: MS26 built in (Stock/MS26Stock.swift, UI/MS26PatchesView.swift), R MS26 BUILT IN

enum MS26BuiltInSelfTest {
    @MainActor static func run(_ check: (Bool, String) -> Void) {
        let builtInID = MS26Stock.descriptor.typeID
        let appAU = AUv3Component(type: 0x61756d75, subType: 0x6d733236, manufacturer: 0x54646772, name: "MS26", manufacturerName: "Danger Audio")
        let otherAU = AUv3Component(type: 0x61756d75, subType: 0x52436c70, manufacturer: 0x54646772, name: "Red Clip", manufacturerName: "Danger Audio")
        let stranger = AUv3Component(type: 0x61756d75, subType: 0x6d733236, manufacturer: 0x41424344, name: "MS26", manufacturerName: "Someone Else")
        check(BuiltInApps.isAppAUv3(appAU) && !BuiltInApps.isAppAUv3(otherAU) && !BuiltInApps.isAppAUv3(stranger),
              "R MS26 BUILT IN: only the MS26 app's own AUv3 is replaced by the built-in MS26")
        check(StockCatalog.stock(of: .instrument).contains { $0.typeID == builtInID },
              "R MS26 BUILT IN: MS26 must be listed as a stock instrument")

        // An old project's MS26 AUv3 opens as the built-in MS26 with the same sound.
        let host = AudioEngineHost(hosting: .plugin)
        let state = host.pluginStateData()
        check(state.map(MS26Stock.isState) == true, "R MS26 BUILT IN: the built-in MS26's own state must read back")
        if let state {
            let wrapped = try? PropertyListSerialization.data(fromPropertyList: ["manufacturer": 0x54646772, "ms26State": state] as [String: Any],
                                                              format: .binary, options: 0)
            check(MS26Stock.stateFromAUFullState(wrapped) == state, "R MS26 BUILT IN: the MS26 patch inside an AUv3 fullState must be found")
            let asText = try? PropertyListSerialization.data(fromPropertyList: ["data": String(decoding: state, as: UTF8.self)] as [String: Any],
                                                             format: .xml, options: 0)
            check(MS26Stock.stateFromAUFullState(asText) == state, "R MS26 BUILT IN: an MS26 patch kept as JSON text must be found")
        }
        check(MS26Stock.stateFromAUFullState(Data("nothing".utf8)) == nil && MS26Stock.stateFromAUFullState(nil) == nil,
              "R MS26 BUILT IN: a fullState with no MS26 patch gives the default patch, not a crash")

        var old = Project.new(name: "OldMS26AU")
        old.tracks = [Track(name: "SYNTH", kind: .midi)]
        var slot = InstrumentSlot(source: .auv3(appAU))
        slot.volumeDecibels = -4
        slot.auState = state
        old.tracks[0].instrument = slot
        if let back = try? ProjectStore.migrate(old), let inst = back.tracks.first?.instrument {
            check(inst.source == .internalModule(typeID: builtInID) && inst.instanceID == slot.instanceID && inst.volumeDecibels == -4
                  && inst.auState == state,
                  "R MS26 BUILT IN: an old project's MS26 AUv3 must open as the built-in MS26 (same slot, volume and patch)")
        } else { check(false, "R MS26 BUILT IN: an old MS26 AUv3 project must open") }
        check(BuiltInApps.builtIn(PluginSource.auv3(otherAU)) == PluginSource.auv3(otherAU), "R MS26 BUILT IN: other plug-ins stay as they were")

        // Library › Instrument Patches: every MS26 preset, by bank and category.
        let factory = MS26PatchList.factory
        let banks = MS26PatchList.banks(factory)
        check(!factory.isEmpty && banks == MS26Banks.factory.filter { b in factory.contains { $0.bankName == b } } && banks.count == MS26Banks.factory.count,
              "R MS26 BUILT IN: the Library must list every MS26 factory bank in MS26's order")
        check(MS26PatchList.filtered(factory, bank: nil, category: nil).count == factory.count,
              "R MS26 BUILT IN: ALL must list every MS26 factory preset")
        if let first = banks.first, let cat = MS26PatchList.categories(factory, bank: first).first {
            let list = MS26PatchList.filtered(factory, bank: first, category: cat)
            check(!list.isEmpty && list.allSatisfy { $0.bankName == first && $0.category.uppercased() == cat },
                  "R MS26 BUILT IN: a bank + category must list only its presets")
        }
        let ids = Set(LibraryIndex.builtInItems().map(\.id))
        check(factory.indices.allSatisfy { ids.contains(MS26PatchList.libraryID(factory[$0])) && MS26PatchList.libraryID(factory[$0]) == "ms26.f\($0)" },
              "R MS26 BUILT IN: each Instrument Patches row must use its Library id so Favorites lists it")
        var user = factory[0]
        user.bank = "NIGHT DRIVE"; user.isFactory = false
        var mine = factory[0]
        mine.bank = nil; mine.isFactory = false
        check(MS26PatchList.libraryID(user) == "ms26.u." + user.name, "R MS26 BUILT IN: a saved preset's Library id is ms26.u.<name>")
        check(MS26PatchList.banks(factory + [user, mine]).suffix(2) == [MS26Banks.user, "NIGHT DRIVE"],
              "R MS26 BUILT IN: USER and imported banks follow the factory banks")
    }
}
