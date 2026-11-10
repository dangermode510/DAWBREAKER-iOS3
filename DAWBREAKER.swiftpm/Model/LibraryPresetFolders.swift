// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Library › Plug-in Presets: one folder per plug-in
//
// Every preset the Library knows, gathered by the plug-in it belongs to:
//   built-in plug-ins   factory presets (MS26, Red Clip, Console E, and Model/StockFactoryPresets.swift's
//                       PRISM EQ, DOWNSHIFT, Quick Sampler and kit plug-ins) and the ones you saved in them
//   AUv3 plug-ins       each plug-in's factory presets and the presets saved in its own window
//                       (read by Engine/AUv3PresetCatalog.swift)
//   your presets        .dbpreset files saved from any plug-in (PRESET › Save Preset…)
// Built-in plug-ins come first, then AUv3s by company and name. Inside a folder: factory
// presets in the plug-in's own order, then the ones saved inside the plug-in, then yours.
// Every preset is also a search result and can be starred (its id is its Favorites id).

/// A preset inside an AUv3, as the Library loads it.
struct AUv3PresetRef: Hashable {
    let component: AUv3Component
    let kind: PluginKind
    let record: AUv3PresetRecord

    var source: PluginSource { .auv3(component) }
    var id: String { AUv3PresetList.itemID(key: component.fourCharCodes, kind: kind.rawValue, record: record) }
}

/// One plug-in's presets.
struct PresetFolder: Identifiable {
    /// The plug-in's Library id (LibraryFavorites.pluginID).
    let id: String
    let source: PluginSource
    let kind: PluginKind
    let title: String
    let company: String
    let items: [LibraryItem]

    var isAUv3: Bool { source.isExternal }
}

extension LibraryItem {
    /// The plug-in a preset item belongs to (nil = not a plug-in preset).
    var presetPlugin: (source: PluginSource, kind: PluginKind)? {
        switch action {
        case .pluginPreset(let p): return (p.source, p.kind)
        case .auv3Preset(let r): return (r.source, r.kind)
        case .ms26Preset: return (.internalModule(typeID: MS26Stock.descriptor.typeID), .instrument)
        case .redClipPreset: return (.internalModule(typeID: RedClipStock.descriptor.typeID), .audioEffect)
        case .consoleEPreset: return (.internalModule(typeID: ConsoleEStock.descriptor.typeID), .audioEffect)
        case .stockPreset(let p): return (.internalModule(typeID: p.typeID), StockCatalog.descriptor(for: p.typeID)?.kind ?? .audioEffect)
        default: return nil
        }
    }

    /// Order inside a folder: factory, saved in the plug-in, yours (.dbpreset).
    var presetRank: Int {
        switch action {
        case .pluginPreset: return 2
        case .auv3Preset(let r): return r.record.isUser ? 1 : 0
        case .ms26Preset(let p): return p.isFactory ? 0 : 1
        case .consoleEPreset: return id.hasPrefix("consolee.f") ? 0 : 1
        default: return 0
        }
    }
}

extension LibraryIndex {
    /// Every AUv3's own presets as Library items (any thread).
    static func auv3PresetItems(_ sheets: [AUv3PresetSheet]) -> [LibraryItem] {
        var items: [LibraryItem] = []
        for sheet in AUv3PresetList.withPresets(sheets) {
            guard let kind = PluginKind(rawValue: sheet.kind) else { continue }
            let component = AUv3Component(sheet: sheet)
            for record in sheet.presets {
                let ref = AUv3PresetRef(component: component, kind: kind, record: record)
                items.append(LibraryItem(id: ref.id, group: .presets, title: record.name,
                                         subtitle: "\(sheet.name) preset · " + (record.isUser ? "saved in the plug-in" : "factory"),
                                         icon: "slider.horizontal.3",
                                         keywords: [sheet.name, sheet.manufacturerName, "auv3", "preset", record.isUser ? "yours" : "factory"],
                                         action: .auv3Preset(ref)))
            }
        }
        return items
    }

    /// The Plug-in Presets page's folders, from every preset item.
    static func presetFolders(_ items: [LibraryItem]) -> [PresetFolder] {
        var order: [String] = []
        var byID: [String: (source: PluginSource, kind: PluginKind, items: [LibraryItem])] = [:]
        var seen = Set<String>()
        for item in items {
            guard let plugin = item.presetPlugin, seen.insert(item.id).inserted else { continue }
            let (source, kind) = plugin
            let id = LibraryFavorites.pluginID(source, kind: kind)
            if byID[id] == nil { order.append(id); byID[id] = (source, kind, []) }
            byID[id]?.items.append(item)
        }
        let folders: [PresetFolder] = order.compactMap { id in
            guard let f = byID[id] else { return nil }
            // Stable: keeps each plug-in's own order inside a rank.
            let sorted = f.items.enumerated().sorted { a, b in
                a.element.presetRank != b.element.presetRank ? a.element.presetRank < b.element.presetRank : a.offset < b.offset
            }.map(\.element)
            return PresetFolder(id: id, source: f.source, kind: f.kind, title: f.source.displayName, company: f.source.companyName, items: sorted)
        }
        return folders.sorted { a, b in
            if a.isAUv3 != b.isAUv3 { return !a.isAUv3 }
            if a.isAUv3 {
                let c = a.company.localizedCaseInsensitiveCompare(b.company)
                if c != .orderedSame { return c == .orderedAscending }
            }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }
}
