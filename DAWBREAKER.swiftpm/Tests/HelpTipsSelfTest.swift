// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: every plug-in window's ? key explains its plug-in (Model/PluginHelp.swift), R HELP TIPS
//
// The key and tool-window words are checked on Linux (tools/helptips/check.sh); this needs the
// whole catalog: every stock instrument, MIDI FX and Audio FX gets its own how-to, never the
// generic line, and the keys' shortcuts resolve on this iPad.

enum HelpTipsSelfTest {
    @MainActor static func run(_ check: (Bool, String) -> Void) {
        // Every stock plug-in a track can hold in its own window, as the Library lists them.
        let stock = GetStartedCatalog.instruments.map { ($0.typeID, $0.name, PluginKind.instrument) }
            + GetStartedCatalog.midiFX.map { ($0.typeID, $0.name, PluginKind.midiEffect) }
            + GetStartedCatalog.audioFX.map { ($0.typeID, $0.name, PluginKind.audioEffect) }
            + Rack.series500StockTypeIDs.sorted().map { ($0, PluginSource.internalModule(typeID: $0).displayName, PluginKind.audioEffect) }
        check(stock.count >= 90, "R HELP TIPS: the catalogs list the stock plug-ins (\(stock.count))")
        for (id, name, kind) in stock {
            let tip = PluginHelp.stock(id, kind: kind)
            check(tip.title == name, "R HELP TIPS: \(name)'s ? shows its name")
            check(tip.text != PluginHelp.fallback(kind) && !tip.text.isEmpty, "R HELP TIPS: \(name)'s ? says how to use it")
            check(!(tip.summary ?? "").isEmpty, "R HELP TIPS: \(name)'s ? has its plain line")
        }
        check(PluginHelp.undescribed(stock.map(\.0)).isEmpty, "R HELP TIPS: no stock plug-in falls back to the generic line")
        // A 500-series module opened on its own takes its folder's line.
        if let m = EffectCatalog.all.first {
            check(PluginHelp.stock(m.typeID, kind: .audioEffect).text == GetStartedText.rackFolderTips[m.category.rawValue] ?? "",
                  "R HELP TIPS: a 500-series module explains its folder")
        }
        // Another developer's Audio Unit: its name and maker.
        let au = AUv3Component(type: 0x61756678, subType: 1, manufacturer: 2, name: "Some Delay", manufacturerName: "Maker")
        let auTip = PluginHelp.tip(.auv3(au), kind: .audioEffect)
        check(auTip.title == "Some Delay" && auTip.summary == "Maker", "R HELP TIPS: an Audio Unit shows its name and maker")
        // Keys: the words and the shortcut as it is on this iPad.
        check(HelpTips.tag(named: "Cycle")?.keys == HelpTips.keys("Cycle Mode"), "R HELP TIPS: Cycle's tag shows its keys")
        check(HelpTips.keys("Cycle Mode") != nil, "R HELP TIPS: the Cycle Mode row resolves to keys")
        check(HelpTips.tag(named: "Undo Move Region")?.title == "Undo", "R HELP TIPS: a live key name finds its key's words")
        check(HelpTips.window("Quick Quantize") != nil, "R HELP TIPS: a tool window's ? has words")
    }
}
