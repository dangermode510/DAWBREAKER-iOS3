// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Step Sequencer: favorites, user patterns, templates and user kits
//
// The kit / pattern strip's menus (Editors/StepSequencerStrip.swift) list categories of their own:
//   Kits      All Kits (the factory banks, unchanged) · User Kits (saved from a sequencer's lanes:
//             their sounds copied into the app's StepKits folder) · Imported Folders (the Library's
//             Sample Folders: a folder's sounds become lanes) · Favorites.
//   Patterns  All Patterns (every factory style, unchanged) · each style · User Patterns (saved from
//             a sequencer) · Templates (saved settings and rows, no steps) · Favorites.
// ◀ ▶ step through the category picked last, nothing else. Favorites and the picked categories
// live in the app's settings; user patterns, templates and kits in Documents (never in a song).

/// One saved pattern or template.
struct UserStepPattern: Codable, Identifiable, Equatable {
    struct Lane: Codable, Equatable {
        var pad: DrumPad?
        var name: String
        var pattern: [MidiNote]
        var meta: [Int: BeatStepMeta]?
        var row: BeatRowSettings?
        var subrows: [StepEditMode]?
    }
    var id = UUID()
    var name: String
    /// The user folder it sits in ("" = none).
    var category: String
    /// A template keeps the settings and rows, never the steps.
    var isTemplate: Bool
    var settings: BeatSequencer
    var lanes: [Lane]
    /// The kit it was saved with.
    var kitID: String?
    /// Each automation row's lane, by its place in `lanes` (lane ids are the song's own).
    var autoLanes: [UUID: Int]? = nil
    var saved = Date()
}

/// The saved user kit: its sounds, each copied into Documents/StepKits/<id>/.
struct UserStepKit: Codable, Identifiable, Equatable {
    struct Sound: Codable, Equatable { var pad: DrumPad?; var name: String; var file: String }
    var id = UUID()
    var name: String
    var sounds: [Sound]
}

enum StepKitCategory: String, CaseIterable, Codable {
    case all, modern, vintage, texture, user, folders, favorites
    var title: String {
        switch self {
        case .all: return "All Kits"
        case .modern: return "Modern"
        case .vintage: return "Vintage"
        case .texture: return "Texture"
        case .user: return "User Kits"
        case .folders: return "Imported Folders"
        case .favorites: return "Favorites"
        }
    }

    /// Factory banks are browsable independently of the currently loaded kit.
    /// Drum Machine Era belongs to Vintage, as it did in the original kit menu.
    func factoryKits(in kits: [DrumKit]) -> [DrumKit] {
        kits.filter { kit in
            guard !kit.hidden else { return false }
            switch self {
            case .all: return true
            case .modern: return DrumKitLibrary.bank(of: kit) == .modern
                && !DrumKitLibrary.liveDrummerGenres.contains(kit.genre)
            case .vintage: return [.vintage, .machineEra].contains(DrumKitLibrary.bank(of: kit))
            case .texture: return DrumKitLibrary.bank(of: kit) == .texture
            case .user, .folders, .favorites: return false
            }
        }
    }
}

/// A pattern category: everything, one factory style, the user's patterns, templates, favorites.
enum StepPatternCategory: Hashable, Codable {
    case all, style(String), user, templates, favorites
    var title: String {
        switch self {
        case .all: return "All Patterns"
        case .style(let s): return s
        case .user: return "User Patterns"
        case .templates: return "Templates"
        case .favorites: return "Favorites"
        }
    }
}

/// What a pattern menu entry loads.
enum StepPatternRef: Hashable {
    case factory(String)
    case user(UUID)
}

final class StepPatternStore {
    static let shared = StepPatternStore()
    private let defaults = UserDefaults.standard
    private static let favoriteKitsKey = "DAWBREAKER.StepSeq.FavoriteKits"
    private static let favoritePatternsKey = "DAWBREAKER.StepSeq.FavoritePatterns"
    private static let defaultTemplateKey = "DAWBREAKER.StepSeq.DefaultTemplate"
    private static let kitCategoryKey = "DAWBREAKER.StepSeq.KitCategory"
    private static let patternCategoryKey = "DAWBREAKER.StepSeq.PatternCategory"

    private(set) var patterns: [UserStepPattern] = []
    private(set) var kits: [UserStepKit] = []

    init() {
        patterns = Self.read([UserStepPattern].self, from: Self.patternsURL) ?? []
        kits = Self.read([UserStepKit].self, from: Self.kitsURL) ?? []
    }

    // MARK: Files

    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory()) }
    static var patternsURL: URL { documents.appendingPathComponent("StepPatterns.json") }
    static var kitsURL: URL { documents.appendingPathComponent("StepKits/kits.json") }
    static func kitFolder(_ id: UUID) -> URL { documents.appendingPathComponent("StepKits/\(id.uuidString)", isDirectory: true) }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(value) { try? d.write(to: url, options: .atomic) }
    }

    // MARK: Favorites and categories

    var favoriteKits: Set<String> { Set(defaults.stringArray(forKey: Self.favoriteKitsKey) ?? []) }
    var favoritePatterns: Set<String> { Set(defaults.stringArray(forKey: Self.favoritePatternsKey) ?? []) }

    func toggleFavoriteKit(_ id: String) {
        var f = favoriteKits
        if f.contains(id) { f.remove(id) } else { f.insert(id) }
        defaults.set(Array(f).sorted(), forKey: Self.favoriteKitsKey)
    }

    /// Favorite patterns by key: a factory pattern's name, or "user:" + a saved pattern's id.
    func toggleFavoritePattern(_ ref: StepPatternRef) {
        var f = favoritePatterns
        let k = Self.key(ref)
        if f.contains(k) { f.remove(k) } else { f.insert(k) }
        defaults.set(Array(f).sorted(), forKey: Self.favoritePatternsKey)
    }

    func isFavorite(_ ref: StepPatternRef) -> Bool { favoritePatterns.contains(Self.key(ref)) }

    static func key(_ ref: StepPatternRef) -> String {
        switch ref {
        case .factory(let n): return n
        case .user(let id): return "user:" + id.uuidString
        }
    }

    var kitCategory: StepKitCategory {
        get { StepKitCategory(rawValue: defaults.string(forKey: Self.kitCategoryKey) ?? "") ?? .all }
        set { defaults.set(newValue.rawValue, forKey: Self.kitCategoryKey) }
    }

    var patternCategory: StepPatternCategory {
        get { defaults.data(forKey: Self.patternCategoryKey).flatMap { try? JSONDecoder().decode(StepPatternCategory.self, from: $0) } ?? .all }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.patternCategoryKey) }
    }

    // MARK: Lists

    /// The patterns a category lists, in order (◀ ▶ step through these), filtered by `search`.
    func patterns(in c: StepPatternCategory, search: String = "") -> [(ref: StepPatternRef, name: String)] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        func keep(_ n: String) -> Bool { q.isEmpty || n.lowercased().contains(q) }
        let factory = DrumKitLibrary.patterns.map { (ref: StepPatternRef.factory($0.name), name: $0.name) }
        let users = patterns.filter { !$0.isTemplate }.map { (ref: StepPatternRef.user($0.id), name: $0.name) }
        let templates = patterns.filter(\.isTemplate).map { (ref: StepPatternRef.user($0.id), name: $0.name) }
        let list: [(ref: StepPatternRef, name: String)]
        switch c {
        case .all: list = factory + users
        case .style(let s): list = DrumKitLibrary.patterns(inStyle: s).map { (ref: StepPatternRef.factory($0.name), name: $0.name) }
        case .user: list = users
        case .templates: list = templates
        case .favorites:
            let fav = favoritePatterns
            list = (factory + users + templates).filter { fav.contains(Self.key($0.ref)) }
        }
        return list.filter { keep($0.name) }
    }

    /// The user folders patterns were saved into.
    var userFolders: [String] { Array(Set(patterns.filter { !$0.isTemplate }.map(\.category).filter { !$0.isEmpty })).sorted() }

    func pattern(_ id: UUID) -> UserStepPattern? { patterns.first { $0.id == id } }

    /// The entry `by` places from `current` in a category's list, wrapping (◀ ▶).
    func step(from current: StepPatternRef?, by delta: Int, in c: StepPatternCategory) -> StepPatternRef? {
        let list = patterns(in: c).map(\.ref)
        guard !list.isEmpty else { return nil }
        guard let current, let i = list.firstIndex(of: current) else { return delta >= 0 ? list.first : list.last }
        return list[((i + delta) % list.count + list.count) % list.count]
    }

    /// The kits a category lists (their ids; user kits as "user:" + id, folders as "folder:" + id).
    func kitEntries(in c: StepKitCategory) -> [(id: String, name: String)] {
        switch c {
        case .all, .modern, .vintage, .texture:
            return c.factoryKits(in: DrumKitLibrary.kits).map { ($0.id, $0.name) }
        case .user: return kits.map { ("user:" + $0.id.uuidString, $0.name) }
        case .folders: return SampleFolders.bookmarkedFolders().map { ("folder:" + $0.id, $0.name) }
        case .favorites:
            let fav = favoriteKits
            return (kitEntries(in: .all) + kitEntries(in: .user)).filter { fav.contains($0.id) }
        }
    }

    func stepKit(from current: String?, by delta: Int, in c: StepKitCategory) -> String? {
        let list = kitEntries(in: c).map(\.id)
        guard !list.isEmpty else { return nil }
        guard let current, let i = list.firstIndex(of: current) else { return delta >= 0 ? list.first : list.last }
        return list[((i + delta) % list.count + list.count) % list.count]
    }

    // MARK: Saving

    func save(_ p: UserStepPattern) {
        patterns.removeAll { $0.id == p.id }
        patterns.append(p)
        patterns.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        Self.write(patterns, to: Self.patternsURL)
    }

    func delete(_ id: UUID) {
        patterns.removeAll { $0.id == id }
        Self.write(patterns, to: Self.patternsURL)
        if defaultTemplateID == id { defaultTemplateID = nil }
    }

    func saveKit(_ k: UserStepKit) {
        kits.removeAll { $0.id == k.id }
        kits.append(k)
        kits.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        Self.write(kits, to: Self.kitsURL)
    }

    func userKit(_ id: UUID) -> UserStepKit? { kits.first { $0.id == id } }

    /// The template every new Step Sequencer starts from (nil = the built-in start).
    var defaultTemplateID: UUID? {
        get { defaults.string(forKey: Self.defaultTemplateKey).flatMap(UUID.init(uuidString:)) }
        set { defaults.set(newValue?.uuidString, forKey: Self.defaultTemplateKey) }
    }
}
