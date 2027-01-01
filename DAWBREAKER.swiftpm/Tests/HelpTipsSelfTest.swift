// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: global Help and every plug-in window's title explain their target (Model/PluginHelp.swift), R HELP TIPS
//
// The key and tool-window words are checked on Linux (tools/helptips/check.sh); this needs the
// whole catalog: every stock instrument, MIDI FX and Audio FX gets its own how-to, never the
// generic line, and the keys' shortcuts resolve on this iPad.

enum HelpTipsSelfTest {
    @MainActor static func run(_ check: (Bool, String) -> Void) {
        // Exercise the real global switch and two independently presented scene centers in
        // isolation from the live session. No timer is advanced or project setting mutated.
        let mode = HelpMode()
        let a = HelpTipCenter(mode: mode), b = HelpTipCenter(mode: mode)
        let u = UUID(), v = UUID()
        let frame = CGRect(x: 5, y: 5, width: 30, height: 30)
        let words = HelpTip(title: "Help", text: "Inspect a control.")
        var reads = 0
        func build() -> HelpTip? { reads += 1; return words }
        check(!mode.enabled, "R HELP MODE: starts off")
        a.hover(owner: u, anchor: frame, delay: 20, tip: build)
        a.pin(owner: u, anchor: frame, tip: build)
        check(reads == 0 && a.shown == nil && !a.hasPendingTip, "R HELP MODE: off does not build or queue tips")
        mode.toggle()
        a.hover(owner: u, anchor: frame, delay: 20, tip: build)
        b.pin(owner: v, anchor: frame, tip: build)
        check(mode.enabled && a.hasPendingTip && b.shown?.pinned == true, "R HELP MODE: all scene centers follow one switch")
        a.leave(owner: u)
        check(!a.hasPendingTip, "R HELP MODE: leaving cancels the delayed hover")
        a.hover(owner: u, anchor: frame, delay: 20, tip: build)
        mode.toggle()
        check(!mode.enabled && !a.hasPendingTip && a.shown == nil && b.shown == nil, "R HELP MODE: off cancels pending and pinned tips in every scene")
        mode.toggle()
        check(!a.hasPendingTip && a.shown == nil && b.shown == nil, "R HELP MODE: re-enabling does not resurrect stale tips")
        a.pin(owner: u, anchor: frame, tip: build)
        a.leave(owner: u)
        check(a.shown?.owner == u, "R HELP MODE: touch-pinned tip survives the pointer leaving")
        a.pin(owner: u, anchor: frame, tip: build)
        check(a.shown == nil, "R HELP MODE: second touch on the same target dismisses it")
        a.pin(owner: v, anchor: frame, tip: build)
        a.retire(owner: u)
        check(a.shown?.owner == v, "R HELP MODE: retired target cannot dismiss another identical title")
        a.retire(owner: v)
        check(a.shown == nil, "R HELP MODE: closing a target retires its pinned tip")
        mode.toggle()
        // Every stock plug-in a track can hold in its own window, as the Library lists them.
        let stock = GetStartedCatalog.instruments.map { ($0.typeID, $0.name, PluginKind.instrument) }
            + GetStartedCatalog.midiFX.map { ($0.typeID, $0.name, PluginKind.midiEffect) }
            + GetStartedCatalog.audioFX.map { ($0.typeID, $0.name, PluginKind.audioEffect) }
            + Rack.series500StockTypeIDs.sorted().map { ($0, PluginSource.internalModule(typeID: $0).displayName, PluginKind.audioEffect) }
        check(stock.count >= 90, "R HELP TIPS: the catalogs list the stock plug-ins (\(stock.count))")
        for (id, name, kind) in stock {
            let tip = PluginHelp.stock(id, kind: kind)
            check(tip.title == name, "R HELP TIPS: \(name)'s contextual help shows its name")
            check(tip.text != PluginHelp.fallback(kind) && !tip.text.isEmpty, "R HELP TIPS: \(name)'s contextual help says how to use it")
            check(!(tip.summary ?? "").isEmpty, "R HELP TIPS: \(name)'s contextual help has its plain line")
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
        check(HelpTips.window("Quick Quantize") != nil, "R HELP TIPS: a tool window's contextual help has words")
    }
}
