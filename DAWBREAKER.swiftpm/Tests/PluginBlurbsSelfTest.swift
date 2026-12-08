// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: every Audio FX and MIDI FX says what it does (Catalog/PluginBlurbs.swift), R PLUGIN BLURBS

enum PluginBlurbsSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Every Danger Audio plug-in the Audio FX tiles and the MIDI FX menu list has a plain line.
        let audio = StockCatalog.stock(of: .audioEffect).filter { Rack.zone(for: .internalModule(typeID: $0.typeID)) == .quick }
        for d in audio {
            check(PluginBlurb.text(d.typeID) != nil, "R PLUGIN BLURBS: \(d.displayName) (Audio FX) says what it does")
        }
        for d in MidiEffectCatalog.all {
            check(PluginBlurb.text(d.typeID) != nil, "R PLUGIN BLURBS: \(d.displayName) (MIDI FX) says what it does")
        }
        // No line for a plug-in that no list shows (a renamed or removed id).
        let listed = Set(audio.map(\.typeID) + MidiEffectCatalog.all.map(\.typeID))
        for id in PluginBlurb.table.keys.sorted() {
            check(listed.contains(id), "R PLUGIN BLURBS: \(id) is a listed Audio FX or MIDI FX")
        }
        // Each fits three lines of its tile.
        for (id, text) in PluginBlurb.table {
            check(!text.isEmpty && text.count <= PluginBlurb.maxLength, "R PLUGIN BLURBS: \(id) fits its tile (\(text.count) characters)")
        }
        // Other developers' Audio Units: their own tags, without the ones every effect has.
        check(PluginBlurb.tags(["Effects", "Delay", "Reverb"]) == "Delay · Reverb", "R PLUGIN BLURBS: an Audio Unit shows its maker's tags")
        check(PluginBlurb.tags(["Effects"]) == nil && PluginBlurb.tags([]) == nil, "R PLUGIN BLURBS: no tags, no line")
    }
}
