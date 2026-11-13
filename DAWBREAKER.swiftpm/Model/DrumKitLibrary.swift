// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The step sequencer's kits and patterns (Resources/DrumKits)
//
// DrumKits.json      466 kits in four banks (Vintage, Modern, Texture, Drum Machine Era), by genre tab,
//                    each with up to 12 sounds (Resources/DrumKits/Samples), incl. the 28 one-shot
//                    PACK A / PACK B kits; "sounds": the 1,277 one-shots, listed in Library › Sounds
// DrumPatterns.json  2,063 patterns by style, one character a step (DrumPattern)
//
// Made by tools/drumkits/build_kits.py from the stock kits and pattern bank (+ tools/drumkits/own_kits.json).
// The sequencer's KIT and PATTERN drop-downs list them; nothing here names where they came from.
// This is DAWBREAKER's only drum machine data: no drum machine plug-in is built in.
//
// How the sounds are organized:
//   - Acoustic drums belong to Vintage only. Vintage kits play only acoustic sounds; no Modern kit plays one.
//   - The 13 live-drummer pattern styles (`vintageStyles`) are Vintage only.
//   - West Coast / Bay Area kits outside Vintage play only one producer's sound folders (checked by the build).
//   - Drum Machine Era kits are Vintage only and play synthesized sounds (tools/drumkits/machine_era.py).
//   - The kit loaded decides the sequencer's mode (`mode(forKit:)`): a Vintage or Drum Machine Era kit lists
//     only Vintage and Drum Machine Era kits and the 13 live-drummer styles; a Modern kit lists Modern and
//     Texture kits with no live-drummer genres, and every style but the 13; a Texture kit lists Modern,
//     Vintage and Texture kits and every style.

enum DrumKitLibrary {
    private struct KitFile: Decodable { let kits: [DrumKit]; var sounds: [OneShot]? }

    /// A one-shot of the sequencer's own (kit or not): Library › Sounds lists every one.
    struct OneShot: Decodable, Equatable {
        let file: String
        let name: String
    }
    private struct PatternFile: Decodable { let patterns: [DrumPattern] }

    /// A kit's bank, and the sequencer's mode (the loaded kit's bank).
    enum Bank: String, CaseIterable {
        case modern = "MODERN", vintage = "VINTAGE", texture = "TEXTURE", machineEra = "DRUM MACHINE ERA"
        var title: String { rawValue }
    }

    /// The modes a sequencer plays in (Drum Machine Era kits play in Vintage).
    static let modes: [Bank] = [.modern, .vintage, .texture]

    private static let kitFile: KitFile? = {
        guard let url = resourceURL("DrumKits", "json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(KitFile.self, from: data)
    }()

    static let allKits: [DrumKit] = kitFile?.kits ?? []

    /// The one-shots (Resources/DrumKits/Samples, Apple Lossless), in their pack order.
    static let oneShots: [OneShot] = kitFile?.sounds ?? []

    /// Every kit the menus can list (hidden kits are kept only so old projects still find theirs).
    static let kits: [DrumKit] = allKits.filter { !$0.hidden }

    static let patterns: [DrumPattern] = {
        guard let url = resourceURL("DrumPatterns", "json"), let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(PatternFile.self, from: data) else { return [] }
        return file.patterns
    }()

    /// The 13 live-drummer styles, plus Editions Vol 8 Vintage (live breaks, boom bap loops and acoustic
    /// fills): Vintage lists only these, Modern none of them, Texture every style.
    static let vintageStyles: Set<String> = ["Neo Soul", "Dilla Time", "Boom Bap", "90s Rap", "70s Soul", "80s Breaks", "Rock",
                                             "Vintage R&B", "Live Soul", "East Coast", "Lo-fi", "Live Pop", "World & Latin",
                                             "Editions Vol 8 Vintage"]

    /// The live-drummer (acoustic) kit genres: Modern's lists leave them out.
    static let liveDrummerGenres: Set<String> = ["ROCK", "POP ROCK", "LIVE ROCK", "SOFT ROCK", "ARENA ROCK", "LIVE SOUL"]

    /// A kit's bank.
    static func bank(of kit: DrumKit) -> Bank { Bank(rawValue: kit.bank) ?? .modern }

    /// The mode a sequencer with this kit plays in (Modern when there is none).
    static func mode(forKit id: String?) -> Bank {
        guard let kit = allKits.first(where: { $0.id == id }) else { return .modern }
        switch bank(of: kit) {
        case .vintage, .machineEra: return .vintage
        case .texture: return .texture
        case .modern: return .modern
        }
    }

    /// The banks whose kits a sequencer in `mode` lists, in order.
    static func browsedBanks(_ mode: Bank) -> [Bank] {
        switch mode {
        case .vintage, .machineEra: return [.vintage, .machineEra]
        case .modern: return [.modern, .texture]
        case .texture: return [.modern, .vintage, .texture]
        }
    }

    /// A bank's kits as a sequencer in `mode` lists them (Modern leaves out the live-drummer genres).
    static func kits(in bank: Bank, mode: Bank) -> [DrumKit] {
        let mine = kits.filter { $0.bank == bank.rawValue }
        return mode == .modern ? mine.filter { !liveDrummerGenres.contains($0.genre) } : mine
    }

    /// Every kit a sequencer in `mode` lists, in menu order (the ◀ ▶ kit keys step through these).
    static func kitOrder(for mode: Bank) -> [DrumKit] { browsedBanks(mode).flatMap { kits(in: $0, mode: mode) } }

    /// One KIT menu folder: a bank, its genre tabs, each tab's genres and their kits.
    struct KitFolder: Identifiable {
        struct Tab: Identifiable { let tab: String; let genres: [Genre]; var id: String { tab } }
        struct Genre: Identifiable { let genre: String; let kits: [DrumKit]; var id: String { genre } }
        let bank: Bank
        let tabs: [Tab]
        var id: String { bank.rawValue }
    }

    /// The KIT menu: one folder a mode (MODERN, VINTAGE, TEXTURE). Each folder lists its own bank the way
    /// that mode does (Vintage acoustic kits only, Modern no live-drummer genres, Texture all of its kits);
    /// the Drum Machine Era kits sit in the Vintage folder as their own DRUM MACHINE ERA tab.
    static let kitMenu: [KitFolder] = modes.compactMap { bank in
        let mine = kits(in: bank, mode: bank)
        var tabs = ordered(mine.map(\.tab)).map { tab in
            KitFolder.Tab(tab: tab, genres: ordered(mine.filter { $0.tab == tab }.map(\.genre)).map { g in
                KitFolder.Genre(genre: g, kits: mine.filter { $0.tab == tab && $0.genre == g })
            })
        }
        if bank == .vintage {
            let era = kits(in: .machineEra, mode: .vintage)
            if !era.isEmpty {
                tabs.append(KitFolder.Tab(tab: Bank.machineEra.title, genres: ordered(era.map(\.genre)).map { g in
                    KitFolder.Genre(genre: g, kits: era.filter { $0.genre == g })
                }))
            }
        }
        return tabs.isEmpty ? nil : KitFolder(bank: bank, tabs: tabs)
    }

    /// Pattern styles, in the file's order.
    static let styles: [String] = ordered(patterns.map(\.style))

    /// The styles a sequencer in `mode` lists.
    static func styles(for mode: Bank) -> [String] {
        switch mode {
        case .vintage, .machineEra: return styles.filter { vintageStyles.contains($0) }
        case .modern: return styles.filter { !vintageStyles.contains($0) }
        case .texture: return styles
        }
    }

    /// Every pattern a sequencer in `mode` lists, in menu order (the ◀ ▶ pattern keys step through these).
    static func patternOrder(for mode: Bank) -> [DrumPattern] {
        styles(for: mode).flatMap { patterns(inStyle: $0) }
    }

    /// The first kit whose mode lists this style (a Vintage kit for the 13 live-drummer styles, a Modern one otherwise).
    static func firstKit(listing style: String) -> DrumKit? {
        let mode: Bank = isVintage(style: style) ? .vintage : .modern
        return kitOrder(for: mode).first
    }

    /// Whether a pattern style is one of the Vintage live-drummer styles.
    static func isVintage(style: String) -> Bool { vintageStyles.contains(style) }

    static func patterns(inStyle style: String) -> [DrumPattern] { patterns.filter { $0.style == style } }
    static func kit(_ id: String?) -> DrumKit? { id.flatMap { id in allKits.first { $0.id == id } } }
    static func pattern(named name: String?) -> DrumPattern? { name.flatMap { n in patterns.first { $0.name == n } } }

    /// The kit before / after this one in `mode`'s list (the ◀ ▶ keys), wrapping.
    static func kit(after id: String?, by delta: Int, mode: Bank) -> DrumKit? {
        let list = kitOrder(for: mode)
        guard !list.isEmpty else { return nil }
        let i = id.flatMap { id in list.firstIndex { $0.id == id } } ?? (delta > 0 ? -1 : 0)
        return list[((i + delta) % list.count + list.count) % list.count]
    }

    /// The pattern before / after this one in `mode`'s list, wrapping.
    static func pattern(after name: String?, by delta: Int, mode: Bank) -> DrumPattern? {
        let list = patternOrder(for: mode)
        guard !list.isEmpty else { return nil }
        let i = name.flatMap { n in list.firstIndex { $0.name == n } } ?? (delta > 0 ? -1 : 0)
        return list[((i + delta) % list.count + list.count) % list.count]
    }

    /// A kit sound's file in the app. The kits name every sound "<name>.wav"; the stock sounds are
    /// stored as Apple Lossless ("<name>.caf", the same audio in about a third of the space), so a
    /// .wav that isn't there is read from the .caf of the same name.
    static func sampleURL(_ file: String) -> URL? {
        let name = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        if let url = resourceURL(name, ext.isEmpty ? "wav" : ext) { return url }
        return ext.isEmpty || ext.lowercased() == "wav" ? resourceURL(name, "caf") : nil
    }

    /// A resource wherever the build put it: the bundle root (SwiftPM / Xcode flatten
    /// Resources), Resources/DrumKits, or its Samples folder.
    static func resourceURL(_ name: String, _ ext: String) -> URL? {
        for bundle in [Bundle.main] + Bundle.allBundles {
            if let url = bundle.url(forResource: name, withExtension: ext) { return url }
            for sub in ["DrumKits", "DrumKits/Samples", "Resources/DrumKits", "Resources/DrumKits/Samples"] {
                if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: sub) { return url }
            }
        }
        return nil
    }

    private static func ordered(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }
}
