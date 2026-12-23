// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - A plug-in's help bubble
//
// The ? key on every plug-in window's bar (UI/FloatingPluginWindows.swift) shows this. It is
// built from what the catalogs already say, so a stock plug-in never needs a second set of words:
//   title    the plug-in's name
//   summary  its plain line (Catalog/PluginBlurbs.swift), else its catalog subtitle
//   text     how to use it (Model/GetStartedText.swift › pluginTips, which R GET STARTED keeps
//            complete for every stock instrument, MIDI FX and Audio FX); a 500-series module
//            takes its folder's line (rackFolderTips); RED CLIP, listed as a 500-series panel
//            rather than a Get Started step, has its own line here (`panelTips`)
// Another developer's Audio Unit gets its name, its maker and where its own help lives.

enum PluginHelp {
    static func tip(_ source: PluginSource, kind: PluginKind) -> HelpTip {
        switch source {
        case .internalModule(let typeID):
            return stock(typeID, kind: kind)
        case .auv3(let c):
            let what = kind == .instrument ? "An instrument" : kind == .midiEffect ? "A MIDI FX" : "An Audio FX"
            return HelpTip(title: c.name,
                           summary: c.manufacturerName.isEmpty ? nil : c.manufacturerName,
                           text: "\(what) from another developer, running in its own process. Its maker's app has its manual. PRESET saves and loads its states here, and every knob move can be undone.")
        }
    }

    static func stock(_ typeID: String, kind: PluginKind) -> HelpTip {
        let name = PluginSource.internalModule(typeID: typeID).displayName
        let module = EffectCatalog.descriptor(for: typeID)
        let subtitle = StockCatalog.descriptor(for: typeID)?.subtitle
            ?? MidiEffectCatalog.descriptor(for: typeID)?.subtitle
            ?? module?.subtitle
        let summary = PluginBlurb.text(typeID) ?? subtitle
        let tip = GetStartedText.pluginTips[typeID] ?? panelTips[typeID]
            ?? module.flatMap { GetStartedText.rackFolderTips[$0.category.rawValue] }
        return HelpTip(title: name, summary: summary, text: tip ?? fallback(kind))
    }

    /// Stock plug-ins with a 500-series panel that the tour lists by folder, not by name.
    static let panelTips: [String: String] = [
        "danger.redclip": "A clipper that shaves off peaks so the track can be louder. DRIVE pushes into the CEILING; pick Hard, Classic or Modern for how sharp the edge is, and the oversampling for how clean. LINK moves INPUT and OUTPUT opposite ways so the level stays put; DELTA plays only what is shaved off."
    ]

    /// Only for a plug-in the catalogs don't describe (R HELP TIPS fails on any stock one).
    static func fallback(_ kind: PluginKind) -> String {
        switch kind {
        case .instrument: return "A Danger Audio instrument. Play it from a MIDI keyboard, Play Surfaces (P) or musical typing."
        case .midiEffect: return "A Danger Audio MIDI FX: it changes the notes before they reach the instrument."
        case .audioEffect: return "A Danger Audio Audio FX: it processes the sound of this track."
        }
    }

    /// Stock plug-ins whose bubble would fall back to the generic line (the self-test lists them).
    static func undescribed(_ typeIDs: [String]) -> [String] {
        typeIDs.filter { id in
            GetStartedText.pluginTips[id] == nil && panelTips[id] == nil
                && EffectCatalog.descriptor(for: id).flatMap({ GetStartedText.rackFolderTips[$0.category.rawValue] }) == nil
        }
    }
}
