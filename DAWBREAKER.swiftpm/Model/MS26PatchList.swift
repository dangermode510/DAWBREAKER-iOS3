// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MS26's presets in the Library (Library › Plug-in Presets › MS26)
//
// MS26 is a built-in instrument (Stock/MS26Stock.swift), so its whole preset memory lives in
// the Library: every factory bank (ANALOG, WEST COAST, TRAP, R&B, PATCH LAB) and the presets
// you saved or imported in MS26's own Patch Memory (USER and imported banks). Plug-in Presets'
// MS26 folder holds a folder per bank (UI/LibraryPages.swift); tap a preset to load it onto the
// MS26 on the selected track (MS26 is added when the track has none, or a new track is made
// when the selection can't hold an instrument). Hold a preset for Load / New Track / Favorites.

/// The pure part: banks and ids, shared by Plug-in Presets, search and the self-test.
enum MS26PatchList {
    /// Every factory preset, built once.
    static let factory: [MS26Preset] = MS26FactoryBank.makeAll()

    /// Factory preset positions, for the Library ids ("ms26.f<index>", LibraryIndex.builtInItems).
    private static let factoryIndex: [UUID: Int] = Dictionary(factory.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// The preset's Library id (the same one search and Favorites use): "ms26.f<index>" for a
    /// factory preset, "ms26.u.<name>" for one you saved or imported.
    static func libraryID(_ p: MS26Preset) -> String {
        if p.isFactory, let i = factoryIndex[p.id] { return "ms26.f\(i)" }
        return "ms26.u." + p.name
    }

    /// Factory banks first in MS26's own order, then USER, then imported banks A–Z.
    static func banks(_ presets: [MS26Preset]) -> [String] {
        var seen = Set<String>()
        let names = presets.map(\.bankName).filter { seen.insert($0).inserted }
        let factory = MS26Banks.factory.filter { names.contains($0) }
        let user = names.contains(MS26Banks.user) ? [MS26Banks.user] : []
        let rest = names.filter { !MS26Banks.factory.contains($0) && $0 != MS26Banks.user }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return factory + user + rest
    }

    /// One bank's folder: its name and what it holds.
    struct Bank<Item> {
        let name: String
        let items: [Item]
    }

    /// Anything that carries an MS26 preset (a Library row), grouped by bank in `banks` order,
    /// each bank in its own order.
    static func byBank<Item>(_ items: [Item], preset: (Item) -> MS26Preset) -> [Bank<Item>] {
        banks(items.map(preset)).map { bank in Bank(name: bank, items: items.filter { preset($0).bankName == bank }) }
    }
}
