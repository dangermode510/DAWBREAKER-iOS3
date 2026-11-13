// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Plug-in folders: type, then category (pure, no UI)
//
// Every list that offers Danger Audio plug-ins for picking (Quick Track and mixer slot menus,
// the Efx Rack's browser, the Library's Instruments and Audio Effects pages, the + track menu,
// search results) groups them the same way:
//
//   type       Instruments, MIDI FX, Audio FX (each menu already is one type), and inside
//              Audio FX the 500-series modules as their own Efx Rack group
//   category   Synthesizer, Sampler, Drums ... for instruments; EQ, Dynamics, Delay ... for
//              effects, in the fixed order of the enums below
//   name       A to Z inside a category
//
// Danger Audio apps still hosted as AUv3s (DangerAudioApp) sit in their category folder like
// the built-in plug-ins. Third-party AUv3s follow, one folder per developer (the manufacturer
// name each component reports, never a name written here), A to Z, Other last (developer).

/// Instrument folders, in browser order. Every stock instrument names one.
enum InstrumentCategory: String, CaseIterable, Codable {
    case synthesizer = "SYNTHESIZER"
    case sampler = "SAMPLER"
    case drums = "DRUMS"
    case keyboards = "KEYBOARDS"
    case bass = "BASS"
    case orchestral = "ORCHESTRAL"

    /// The folder's name in menus ("Synthesizer").
    var title: String { PluginFolders.title(rawValue) }
}

/// A Danger Audio app still hosted as an AUv3 (not compiled into the DAW): the category folder
/// and words every plug-in list shows for it, known by its component codes.
struct DangerAudioApp {
    /// "subtype/manufacturer" four-char codes ("brbs/Tdgr").
    let codes: String
    let instrumentCategory: InstrumentCategory
    let subtitle: String
    let searchTags: [String]

    /// None today: every Danger Audio app is built in (Stock/BuiltInApps.swift). A Danger Audio
    /// app hosted as an AUv3 without being compiled in would get its folder from a row here.
    static let all: [DangerAudioApp] = []

    /// The app whose AUv3 has these "type/subtype/manufacturer" codes ("aumu/brbs/Tdgr").
    /// Also matches a Library id that ends in them ("au.Instrument.aumu/brbs/Tdgr").
    static func of(fourCharCodes: String) -> DangerAudioApp? {
        all.first { fourCharCodes.hasSuffix("/" + $0.codes) }
    }
}

/// One folder of a plug-in list.
struct PluginFolder<Item> {
    /// The category's raw name ("DYNAMICS"), as chips and tags show it.
    let key: String
    var items: [Item]

    /// The folder's name in menus ("Dynamics", "Amps and Pedals", "EQ").
    var title: String { PluginFolders.title(key) }
}

enum PluginFolders {
    /// Groups `items` into folders by `folder`. Folders come in `order`; a key not in `order`
    /// goes after them, A to Z. Items are A to Z by `name` inside a folder (ties keep their
    /// order). Empty folders are left out.
    static func group<Item>(_ items: [Item], order: [String],
                            folder: (Item) -> String, name: (Item) -> String) -> [PluginFolder<Item>] {
        var byKey: [String: [(Int, Item)]] = [:]
        for (i, item) in items.enumerated() { byKey[folder(item), default: []].append((i, item)) }
        let extra = byKey.keys.filter { !order.contains($0) }.sorted()
        return (order + extra).compactMap { key in
            guard let list = byKey[key], !list.isEmpty else { return nil }
            let sorted = list.sorted { a, b in
                let c = name(a.1).localizedCaseInsensitiveCompare(name(b.1))
                return c == .orderedSame ? a.0 < b.0 : c == .orderedAscending
            }
            return PluginFolder(key: key, items: sorted.map { $0.1 })
        }
    }

    /// "AMPS AND PEDALS" → "Amps and Pedals", "EQ" stays "EQ".
    static func title(_ raw: String) -> String {
        raw.split(separator: " ").map { word -> String in
            let w = String(word)
            if w == "EQ" || w == "MIDI" { return w }
            if w == "AND" { return "and" }
            return w.prefix(1).uppercased() + w.dropFirst().lowercased()
        }.joined(separator: " ")
    }

    // MARK: Developer folders (third-party AUv3s)

    /// The folder for plug-ins whose component reports no developer name.
    static let otherDeveloper = "Other"

    /// The developer folder a component goes in: the manufacturer name it reports, trimmed;
    /// a blank name goes under Other.
    static func developer(_ manufacturerName: String) -> String {
        let name = manufacturerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? otherDeveloper : name
    }

    /// Developer folders A to Z (ignoring case), Other last.
    static func developerOrder(_ a: String, _ b: String) -> Bool {
        if (a == otherDeveloper) != (b == otherDeveloper) { return b == otherDeveloper }
        return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
    }

    /// Library ids of Danger Audio plug-ins (built-in stock, 500-series modules, MIDI FX, the
    /// Danger Audio apps' AUv3s): search lists them before the other AUv3s.
    static func isDangerAudioItemID(_ id: String) -> Bool {
        id.hasPrefix("stock.") || id.hasPrefix("module.") || id.hasPrefix("midi.")
            || (id.hasPrefix("au.") && DangerAudioApp.of(fourCharCodes: id) != nil)
    }
}
