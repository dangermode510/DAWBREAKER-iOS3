// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import AudioToolbox

// MARK: - Self-test: plug-ins listed by type, then category (Model/PluginFolders.swift), R PLUGIN FOLDERS

enum PluginFoldersSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Every stock plug-in names its category in its descriptor.
        for d in StockCatalog.all {
            if d.kind == .instrument {
                check(d.instrumentCategory != nil, "R PLUGIN FOLDERS: \(d.displayName) must name its instrument category")
            } else {
                check(d.category != nil, "R PLUGIN FOLDERS: \(d.displayName) must name its effect category")
            }
        }

        // Instruments: folders in the fixed order, every instrument in exactly one.
        let inst = StockCatalog.folders(.instrument)
        let order = InstrumentCategory.allCases.map(\.rawValue)
        check(inst.map(\.key) == order.filter { k in inst.contains { $0.key == k } }, "R PLUGIN FOLDERS: instrument folders follow Synthesizer, Sampler, Drums …")
        check(inst.flatMap(\.items).count == StockCatalog.stock(of: .instrument).count, "R PLUGIN FOLDERS: every stock instrument is listed once")
        func folder(of typeID: String) -> String? { inst.first { $0.items.contains { $0.id == typeID } }?.key }
        check(folder(of: Chop.typeID) == "SAMPLER" && folder(of: QuickSamplerStock.typeID) == "SAMPLER" && folder(of: MS26Stock.descriptor.typeID) == "SYNTHESIZER"
              && folder(of: "danger.chamber") == "ORCHESTRAL",
              "R PLUGIN FOLDERS: instruments land in their categories")
        // BreaKing is built in: listed under Drums, the stock drum instrument.
        check(folder(of: BreaKingStock.typeID) == "DRUMS", "R PLUGIN FOLDERS: BreaKing is listed under Drums, not Synthesizer")
        // Removed for good (2026-11-17): no folder lists them.
        for gone in ["danger.vault", "danger.kitroom", "danger.pulse", "danger.subline", "danger.grand", ConsoleEStock.typeID] {
            check(folder(of: gone) == nil && !ProjectStore.isAvailable(gone), "R PLUGIN FOLDERS: \(gone) is removed and in no folder")
        }
        for f in inst + StockCatalog.folders(.audioEffect) {
            let names = f.items.map(\.displayName)
            check(names == names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }, "R PLUGIN FOLDERS: \(f.title) lists A to Z")
        }

        // Audio FX: the regular stock list and the Efx Rack group never share a plug-in.
        let regular = StockCatalog.folders(.audioEffect) { !Rack.isSeries500($0.source) }.flatMap(\.items).map(\.id)
        let rack = Series500Entry.all.map(\.typeID)
        check(Set(regular).isDisjoint(with: rack), "R PLUGIN FOLDERS: 500-series plug-ins stay in the Efx Rack group only")
        check(regular.contains(PrismEQStock.descriptor.typeID) && !rack.contains(PrismEQStock.descriptor.typeID), "R PLUGIN FOLDERS: PRISM EQ is a regular Audio FX")
        check(rack.contains(RedClipStock.descriptor.typeID) && !rack.contains(ConsoleEStock.typeID), "R PLUGIN FOLDERS: Red Clip is in the Efx Rack group, Console E is not")
        check(Set(rack).count == rack.count && rack.count == EffectCatalog.all.count + Rack.series500StockTypeIDs.count, "R PLUGIN FOLDERS: every 500-series plug-in is listed once")
        let tuner = Series500Entry.folders(Series500Entry.all).first { $0.items.contains { $0.typeID == "danger.tuner" } }
        check(tuner?.key == "METERING", "R PLUGIN FOLDERS: TUNER is under Metering")

        // AUv3 developer folders: blank names under Other, A to Z, Other last.
        check(PluginFolders.developer(" ") == PluginFolders.otherDeveloper, "R PLUGIN FOLDERS: no developer name goes under Other")
        check(["b", PluginFolders.otherDeveloper, "A"].sorted(by: PluginFolders.developerOrder) == ["A", "b", PluginFolders.otherDeveloper],
              "R PLUGIN FOLDERS: developer folders A to Z, Other last")

        // Titles read like menus.
        check(PluginFolders.title("AMPS AND PEDALS") == "Amps and Pedals" && PluginFolders.title("EQ") == "EQ"
              && InstrumentCategory.synthesizer.title == "Synthesizer", "R PLUGIN FOLDERS: folder names read like menu items")

        // Search: Danger Audio before AUv3s in a plug-in group, even when an AUv3 scores higher.
        let items = [
            LibraryItem(id: "au.Audio FX.x", group: .audioEffects, title: "Press", subtitle: "", icon: "dial.medium", action: .kit("x")),
            LibraryItem(id: "module.danger.press", group: .audioEffects, title: "PRESS 2", subtitle: "", icon: "dial.medium", action: .kit("x"))
        ]
        let hits = LibraryIndex.match([items], terms: LibrarySearchRank.terms("press")).first?.items.map(\.id) ?? []
        check(hits == ["module.danger.press", "au.Audio FX.x"], "R PLUGIN FOLDERS: search lists Danger Audio plug-ins before AUv3s")
    }
}
