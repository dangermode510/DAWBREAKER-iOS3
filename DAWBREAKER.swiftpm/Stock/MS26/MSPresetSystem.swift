// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Combine
import Foundation
import UniformTypeIdentifiers

// MARK: - Patch memory: what a preset is, and where presets are kept
//
// A preset (MS26Preset) is: every knob/switch value, every patch cord, the sequencer pattern,
// plus a name, category, bank, author and notes.
//
// Banks:
//   ANALOG, WEST COAST, TRAP, R&B   300 factory presets, built in code below. Read-only.
//   USER                 where your own presets go by default.
//   any other name       banks you create when saving, or banks imported from a file.
//
// Storage:
//   Your presets live in one library file: Application Support/MS26/UserPresets.json
//   (with a backup copy in UserDefaults). Favorites live in UserDefaults.
//
// Sharing (for sound designers):
//   EXPORT writes a .ms26preset (one preset) or .ms26bank (a whole bank) file into the app's
//   Documents/MS26 Exports folder (visible in the Files app) and opens the share sheet.
//   IMPORT, or tapping one of those files in the Files app, adds its presets to the library.
//   The file is plain JSON, described by MS26PresetFile below.

struct MS26SequencerSnapshot: Codable, Equatable {
    var tempo: Double
    var baseNote: UInt8
    var channelA: [Double]
    var channelB: [Double]
    var channelC: [Double]
    var gates: [Bool]

    /// The sequencer of the INIT patch.
    static let initPattern = MS26SequencerSnapshot(
        tempo: 120, baseNote: 48,
        channelA: Array(repeating: 0, count: 12),
        channelB: Array(repeating: 0, count: 12),
        channelC: Array(repeating: 0, count: 12),
        gates: Array(repeating: true, count: 12)
    )
}

struct MS26Preset: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var category: String
    var values: [Float]
    var isFactory: Bool
    var cables: [PanelCable]?
    var bank: String?
    var sequencer: MS26SequencerSnapshot?
    // Added in 0.7. Optional, so presets saved by older versions still load.
    var author: String?
    var notes: String?
    var created: Date?
    var modified: Date?

    init(
        id: UUID = UUID(),
        name: String,
        category: String,
        values: [Float],
        isFactory: Bool,
        cables: [PanelCable]? = nil,
        bank: String? = nil,
        sequencer: MS26SequencerSnapshot? = nil,
        author: String? = nil,
        notes: String? = nil,
        created: Date? = nil,
        modified: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.values = values
        self.isFactory = isFactory
        self.cables = cables
        self.bank = bank
        self.sequencer = sequencer
        self.author = author
        self.notes = notes
        self.created = created
        self.modified = modified
    }

    var bankName: String { bank ?? (isFactory ? "ANALOG" : MS26Banks.user) }
    var cordCount: Int { cables?.count ?? 0 }

    enum CodingKeys: String, CodingKey {
        case id, name, category, values, isFactory, cables, bank, sequencer, author, notes, created, modified
    }
}

extension MS26Preset {
    /// Lenient reading: only `name` and `values` are required, so hand-made or older files still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID(),
            name: try c.decode(String.self, forKey: .name),
            category: (try? c.decodeIfPresent(String.self, forKey: .category)) ?? "OTHER",
            values: try c.decode([Float].self, forKey: .values),
            isFactory: (try? c.decodeIfPresent(Bool.self, forKey: .isFactory)) ?? false,
            cables: try? c.decodeIfPresent([PanelCable].self, forKey: .cables),
            bank: try? c.decodeIfPresent(String.self, forKey: .bank),
            sequencer: try? c.decodeIfPresent(MS26SequencerSnapshot.self, forKey: .sequencer),
            author: try? c.decodeIfPresent(String.self, forKey: .author),
            notes: try? c.decodeIfPresent(String.self, forKey: .notes),
            created: try? c.decodeIfPresent(Date.self, forKey: .created),
            modified: try? c.decodeIfPresent(Date.self, forKey: .modified)
        )
    }
}

/// Bank and category names used across the patch memory.
enum MS26Banks {
    static let analog = "ANALOG"
    static let westCoast = "WEST COAST"
    static let trap = "TRAP"
    static let rnb = "R&B"
    /// 1.0: sounds built around the MULTI CORD Patch Router setups.
    static let patchLab = "PATCH LAB"
    static let user = "USER"
    static let factory = [analog, westCoast, trap, rnb, patchLab]

    /// Categories offered when you save a preset.
    static let userCategories = ["BASS", "LEAD", "PAD", "KEYS", "PLUCK", "BRASS", "BELL", "CHORD",
                                 "MOTION", "SEQUENCE", "DRONE", "PERC", "FX", "OTHER"]
}

/// The file format for sharing presets. One preset or a whole bank, as JSON.
///
///     {
///       "format": "MS26",
///       "version": 1,
///       "bankName": "NIGHT DRIVE VOL 1",
///       "author": "Your Name",
///       "presets": [ { "id": "...", "name": "...", "category": "BASS", "values": [...75 numbers...],
///                      "cables": [...], "sequencer": {...}, "author": "...", "notes": "..." } ]
///     }
struct MS26PresetFile: Codable {
    var format = "MS26"
    var version = 1
    var bankName: String?
    var author: String?
    var presets: [MS26Preset]

    enum CodingKeys: String, CodingKey {
        case format, version, bankName, author, presets
    }

    static let presetExtension = "ms26preset"
    static let bankExtension = "ms26bank"
    /// Refuse anything bigger than this (a 128-preset bank is ~200 KB).
    static let maximumFileBytes = 8 * 1024 * 1024
    static let maximumPresetsPerFile = 1024

    static var presetType: UTType { UTType(filenameExtension: presetExtension, conformingTo: .json) ?? .json }
    static var bankType: UTType { UTType(filenameExtension: bankExtension, conformingTo: .json) ?? .json }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

extension MS26PresetFile {
    /// Lenient reading: only `presets` is required.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = (try? c.decodeIfPresent(String.self, forKey: .format)) ?? "MS26"
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        bankName = try? c.decodeIfPresent(String.self, forKey: .bankName)
        author = try? c.decodeIfPresent(String.self, forKey: .author)
        presets = try c.decode([MS26Preset].self, forKey: .presets)
    }
}

/// Makes the same UUID from the same text every time (used for factory preset IDs).
enum MS26StableID {
    static func make(_ text: String) -> UUID {
        // Two 64-bit FNV-1a hashes with different seeds = 128 bits.
        var a: UInt64 = 0xcbf2_9ce4_8422_2325
        var b: UInt64 = 0x8422_2325_cbf2_9ce4
        for byte in text.utf8 {
            a = (a ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
            b = (b ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 &+ 0x9E37_79B9_7F4A_7C15
        }
        var raw = (a.bigEndian, b.bigEndian)
        return withUnsafeBytes(of: &raw) { UUID(uuid: $0.load(as: uuid_t.self)) }
    }
}

// MARK: - PresetStore

final class PresetStore: ObservableObject {
    @Published private(set) var factoryPresets: [MS26Preset] = MS26FactoryBank.makeAll()
    @Published private(set) var userPresets: [MS26Preset] = []
    @Published private(set) var favoriteKeys: Set<String> = []
    @Published private(set) var currentPresetID: UUID?
    @Published private(set) var currentPresetName = "INIT"
    @Published private(set) var lastAction = "READY"

    private weak var engine: AudioEngineHost?

    private let storageKey = "MS26.UserPresets.v1"
    private let favoritesKey = "MS26.FavoritePresets.v1"
    private let legacyStorageKeys = ["MS20K.UserPresets.v2", "MS20EmulationPRO.UserPresets.v1"]
    private let legacyFavoritesKey = "MS20K.FavoritePresets.v1"
    /// Accepted lengths of a preset's value list (older versions saved fewer parameters).
    static let acceptedValueCounts: Set<Int> = [44, 58, 62, 64, 75, 76, 77, 78, MS26ParamID.totalParameterCount]

    init(engine: AudioEngineHost) {
        self.engine = engine
        loadUserPresets()
        loadFavorites()
        // After an undo/redo, show the name of the preset that is back on the panel.
        engine.onPatchIdentityRestored = { [weak self] id, name in
            self?.currentPresetID = id
            self?.currentPresetName = name
        }
    }

    // MARK: Looking things up

    var allPresets: [MS26Preset] { factoryPresets + userPresets }

    var currentPreset: MS26Preset? {
        guard let currentPresetID else { return nil }
        return preset(withID: currentPresetID)
    }

    func preset(withID id: UUID) -> MS26Preset? {
        factoryPresets.first { $0.id == id } ?? userPresets.first { $0.id == id }
    }

    /// USER first, then every other bank you made or imported, in the order they appeared.
    var userBanks: [String] {
        var result = [MS26Banks.user]
        for preset in userPresets where !result.contains(preset.bankName) {
            result.append(preset.bankName)
        }
        return result
    }

    func presets(inBank bank: String) -> [MS26Preset] {
        if MS26Banks.factory.contains(bank) {
            return factoryPresets.filter { $0.bank == bank }
        }
        return userPresets.filter { $0.bankName == bank }
    }

    func categories(inBank bank: String) -> [String] {
        var result: [String] = []
        for preset in presets(inBank: bank) where !result.contains(preset.category) {
            result.append(preset.category)
        }
        return result
    }

    var favoritePresets: [MS26Preset] {
        allPresets.filter(isFavorite)
    }

    /// "001" … position of the current preset inside its bank.
    var currentSlotText: String {
        guard let current = currentPreset,
              let index = presets(inBank: current.bankName).firstIndex(where: { $0.id == current.id }) else { return "000" }
        return String(format: "%03d", index + 1)
    }

    // MARK: Loading

    func load(_ preset: MS26Preset) {
        guard let engine else { return }
        engine.recordUndoPoint()              // loading a preset can be undone
        engine.applyPresetValues(preset.values, cables: preset.cables ?? [])
        if let sequencer = preset.sequencer { engine.applySequencerSnapshot(sequencer) }
        setCurrent(id: preset.id, name: preset.name)
        engine.history.markClean()
        lastAction = preset.cordCount > 0 ? "LOADED · \(preset.cordCount) CORDS" : "LOADED"
    }

    /// A blank starting point: every knob at its default, no cords, empty sequencer.
    func loadInit() {
        guard let engine else { return }
        engine.recordUndoPoint()
        engine.applyPresetValues(AudioEngineHost.initValues(), cables: [])
        engine.applySequencerSnapshot(.initPattern)
        setCurrent(id: nil, name: "INIT")
        engine.history.markClean()
        lastAction = "INIT PATCH"
    }

    /// Step through the bank the current preset is in (wraps around). ◀ / ▶ on the top bar.
    func loadPrevious() { step(by: -1) }
    func loadNext() { step(by: 1) }

    private func step(by offset: Int) {
        let bank = currentPreset?.bankName ?? MS26Banks.analog
        let list = presets(inBank: bank).isEmpty ? factoryPresets : presets(inBank: bank)
        guard !list.isEmpty else { return }
        guard let id = currentPresetID, let index = list.firstIndex(where: { $0.id == id }) else {
            load(list[0])
            return
        }
        load(list[(index + offset + list.count) % list.count])
    }

    func loadFirst(inBank bank: String) {
        guard let preset = presets(inBank: bank).first else { return }
        load(preset)
    }

    private func setCurrent(id: UUID?, name: String) {
        currentPresetID = id
        currentPresetName = name
        engine?.setPatchIdentity(id: id, name: name)
    }

    // MARK: Saving

    /// A free name for SAVE AS NEW: "PULSE WEIGHT 2" after a preset, "MY PATCH 01" from INIT.
    func suggestedName() -> String {
        let taken = Set(userPresets.map { $0.name.uppercased() })
        let base = currentPreset.map { String($0.name.uppercased().prefix(20)) }
        for number in 1...999 {
            let candidate: String
            if let base {
                candidate = "\(base) \(number + 1)"      // PULSE WEIGHT 2, 3, …
            } else {
                candidate = String(format: "MY PATCH %02d", number)
            }
            if !taken.contains(candidate) { return candidate }
        }
        return "MY PATCH"
    }

    /// SAVE AS: store what is on the panel now as a new preset.
    @discardableResult
    func saveNew(name: String, category: String, bank: String, author: String, notes: String) -> MS26Preset? {
        guard let engine else {
            lastAction = "SAVE ERROR · ENGINE"
            return nil
        }
        let cleanName = Self.clean(name, limit: 24)
        guard !cleanName.isEmpty else {
            lastAction = "ENTER A PATCH NAME"
            return nil
        }
        let bankName = Self.cleanBank(bank)
        let now = Date()
        let preset = MS26Preset(
            name: cleanName,
            category: Self.cleanCategory(category),
            values: engine.capturePresetValues(),
            isFactory: false,
            cables: PanelCable.sanitized(engine.panelCables),
            bank: bankName,
            sequencer: engine.captureSequencerSnapshot(),
            author: Self.clean(author, limit: 40).nilIfEmpty,
            notes: Self.clean(notes, limit: 400).nilIfEmpty,
            created: now,
            modified: now
        )
        userPresets.append(preset)
        setCurrent(id: preset.id, name: preset.name)
        engine.markCurrentAsPresetInitial()
        engine.history.markClean()
        persistUserPresets()
        lastAction = "SAVED · \(preset.cordCount) CORDS"
        return preset
    }

    /// SAVE: write what is on the panel now over an existing user preset.
    func overwrite(_ preset: MS26Preset) {
        guard let engine, let index = userPresets.firstIndex(where: { $0.id == preset.id }) else {
            lastAction = "FACTORY PRESETS ARE READ-ONLY"
            return
        }
        userPresets[index].values = engine.capturePresetValues()
        userPresets[index].cables = PanelCable.sanitized(engine.panelCables)
        userPresets[index].sequencer = engine.captureSequencerSnapshot()
        userPresets[index].modified = Date()
        setCurrent(id: userPresets[index].id, name: userPresets[index].name)
        engine.markCurrentAsPresetInitial()
        engine.history.markClean()
        persistUserPresets()
        lastAction = "UPDATED · \(userPresets[index].cordCount) CORDS"
    }

    /// EDIT INFO: change name, category, bank, author or notes (not the sound).
    func updateInfo(_ preset: MS26Preset, name: String, category: String, bank: String, author: String, notes: String) {
        let cleanName = Self.clean(name, limit: 24)
        guard !cleanName.isEmpty, let index = userPresets.firstIndex(where: { $0.id == preset.id }) else {
            lastAction = "RENAME ERROR"
            return
        }
        let bankName = Self.cleanBank(bank)
        userPresets[index].name = cleanName
        userPresets[index].category = Self.cleanCategory(category)
        userPresets[index].bank = bankName
        userPresets[index].author = Self.clean(author, limit: 40).nilIfEmpty
        userPresets[index].notes = Self.clean(notes, limit: 400).nilIfEmpty
        userPresets[index].modified = Date()
        if currentPresetID == preset.id { setCurrent(id: preset.id, name: cleanName) }
        persistUserPresets()
        lastAction = "INFO SAVED"
    }

    /// Copy any preset (factory too) into a user bank, so it can be edited and saved.
    @discardableResult
    func duplicate(_ preset: MS26Preset, intoBank bank: String = MS26Banks.user) -> MS26Preset {
        let now = Date()
        var copy = MS26Preset(
            name: Self.clean(preset.name + " COPY", limit: 24),
            category: preset.category,
            values: preset.values,
            isFactory: false,
            cables: preset.cables,
            bank: Self.cleanBank(bank),
            sequencer: preset.sequencer,
            author: preset.author,
            notes: preset.notes,
            created: now,
            modified: now
        )
        copy.values = PanelPresetMigration.values(copy.values, cables: copy.cables ?? [])
        userPresets.append(copy)
        persistUserPresets()
        lastAction = "COPIED TO \(copy.bankName)"
        return copy
    }

    func delete(_ preset: MS26Preset) {
        guard !preset.isFactory else { return }
        favoriteKeys.remove(favoriteKey(for: preset))
        userPresets.removeAll { $0.id == preset.id }
        persistUserPresets()
        persistFavorites()
        if currentPresetID == preset.id { setCurrent(id: nil, name: "INIT") }
        lastAction = "DELETED"
    }

    // MARK: Favorites

    func isFavorite(_ preset: MS26Preset) -> Bool {
        favoriteKeys.contains(favoriteKey(for: preset))
    }

    func toggleFavorite(_ preset: MS26Preset) {
        let key = favoriteKey(for: preset)
        if favoriteKeys.contains(key) {
            favoriteKeys.remove(key)
            lastAction = "FAVORITE OFF"
        } else {
            favoriteKeys.insert(key)
            lastAction = "FAVORITE ON"
        }
        persistFavorites()
    }

    private func favoriteKey(for preset: MS26Preset) -> String {
        // Factory keys use names (as in earlier versions), so old favorites still match.
        preset.isFactory
            ? "FACTORY|\(preset.bank ?? "")|\(preset.category)|\(preset.name)"
            : "USER|\(preset.id.uuidString)"
    }

    // MARK: Export / import (.ms26preset and .ms26bank files)

    /// Folder in the app's Documents (shows up in the Files app under "On My iPad › MS26").
    static var exportFolder: URL? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        return documents.appendingPathComponent("MS26 Exports", isDirectory: true)
    }

    /// Writes one preset to a .ms26preset file and returns where it went.
    func exportPreset(_ preset: MS26Preset) -> URL? {
        var copy = preset
        copy.values = PanelPresetMigration.values(copy.values, cables: copy.cables ?? [])
        let file = MS26PresetFile(bankName: preset.bankName, author: preset.author, presets: [copy])
        return write(file, named: preset.name, fileExtension: MS26PresetFile.presetExtension)
    }

    /// Writes a whole bank to a .ms26bank file and returns where it went.
    func exportBank(_ bank: String) -> URL? {
        let list = presets(inBank: bank)
        guard !list.isEmpty else {
            lastAction = "BANK IS EMPTY"
            return nil
        }
        let authors = Set(list.compactMap(\.author))
        let file = MS26PresetFile(bankName: bank, author: authors.count == 1 ? authors.first : nil, presets: list)
        return write(file, named: bank, fileExtension: MS26PresetFile.bankExtension)
    }

    private func write(_ file: MS26PresetFile, named name: String, fileExtension: String) -> URL? {
        guard let folder = Self.exportFolder else {
            lastAction = "EXPORT ERROR · FOLDER"
            return nil
        }
        let safeName = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
        let url = folder.appendingPathComponent(safeName.isEmpty ? "MS26 Preset" : safeName)
            .appendingPathExtension(fileExtension)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try MS26PresetFile.encoder().encode(file)
            try data.write(to: url, options: .atomic)
            lastAction = "EXPORTED · \(file.presets.count) PRESET\(file.presets.count == 1 ? "" : "S")"
            return url
        } catch {
            lastAction = "EXPORT ERROR"
            return nil
        }
    }

    /// Reads a .ms26preset / .ms26bank / .json file and adds its presets to the library.
    /// Returns the name of the bank they went into, or nil if the file could not be used.
    @discardableResult
    func importFile(at url: URL) -> String? {
        // Files picked from Files / iCloud need permission to be read.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= MS26PresetFile.maximumFileBytes,
              let data = try? Data(contentsOf: url) else {
            lastAction = "IMPORT ERROR · CAN'T READ FILE"
            return nil
        }
        let decoded: MS26PresetFile
        if let file = try? MS26PresetFile.decoder().decode(MS26PresetFile.self, from: data) {
            decoded = file
        } else if let single = try? MS26PresetFile.decoder().decode(MS26Preset.self, from: data) {
            decoded = MS26PresetFile(bankName: nil, author: single.author, presets: [single])
        } else if let list = try? MS26PresetFile.decoder().decode([MS26Preset].self, from: data) {
            decoded = MS26PresetFile(bankName: nil, author: nil, presets: list)
        } else {
            lastAction = "IMPORT ERROR · NOT AN MS26 FILE"
            return nil
        }

        let fileName = url.deletingPathExtension().lastPathComponent
        let bank = Self.cleanBank(decoded.bankName ?? (decoded.presets.count > 1 ? fileName : MS26Banks.user))

        var usedIDs = Set(allPresets.map(\.id))
        var added: [MS26Preset] = []
        for incoming in decoded.presets.prefix(MS26PresetFile.maximumPresetsPerFile) {
            guard Self.acceptedValueCounts.contains(incoming.values.count) else { continue }
            let name = Self.clean(incoming.name, limit: 24)
            let preset = MS26Preset(
                // Same ID already here (imported twice)? Give the copy its own ID.
                id: usedIDs.contains(incoming.id) ? UUID() : incoming.id,
                name: name.isEmpty ? "UNTITLED" : name,
                category: Self.cleanCategory(incoming.category),
                values: PanelPresetMigration.values(incoming.values, cables: PanelCable.sanitized(incoming.cables ?? [])),
                isFactory: false,
                cables: PanelCable.sanitized(incoming.cables ?? []),
                bank: bank,
                sequencer: incoming.sequencer,
                author: Self.clean(incoming.author ?? decoded.author ?? "", limit: 40).nilIfEmpty,
                notes: Self.clean(incoming.notes ?? "", limit: 400).nilIfEmpty,
                created: incoming.created ?? Date(),
                modified: incoming.modified ?? Date()
            )
            usedIDs.insert(preset.id)
            added.append(preset)
        }
        guard !added.isEmpty else {
            lastAction = "IMPORT ERROR · NO USABLE PRESETS"
            return nil
        }
        userPresets.append(contentsOf: added)
        persistUserPresets()
        lastAction = "IMPORTED \(added.count) → \(bank)"
        return bank
    }

    // MARK: Library file

    private var archiveURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("MS26", isDirectory: true).appendingPathComponent("UserPresets.json")
    }

    private var legacyArchiveURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base.appendingPathComponent("MS20K", isDirectory: true).appendingPathComponent("UserPresets.json")
    }

    private func loadUserPresets() {
        var data: Data?

        if let url = archiveURL, FileManager.default.fileExists(atPath: url.path) {
            data = try? Data(contentsOf: url)
        }
        if data == nil, let oldURL = legacyArchiveURL, FileManager.default.fileExists(atPath: oldURL.path) {
            data = try? Data(contentsOf: oldURL)
        }
        if data == nil { data = UserDefaults.standard.data(forKey: storageKey) }
        if data == nil {
            for key in legacyStorageKeys where data == nil {
                data = UserDefaults.standard.data(forKey: key)
            }
        }

        guard let data,
              let decoded = try? JSONDecoder().decode([MS26Preset].self, from: data) else {
            userPresets = []
            return
        }

        userPresets = decoded
            .filter { Self.acceptedValueCounts.contains($0.values.count) }
            .map { preset in
                var safe = preset
                safe.isFactory = false
                safe.cables = PanelCable.sanitized(preset.cables ?? [])
                safe.values = PanelPresetMigration.values(preset.values, cables: safe.cables ?? [])
                // Presets saved before 0.7 all said bank USER / category USER.
                if safe.bank == nil || MS26Banks.factory.contains(safe.bankName) { safe.bank = MS26Banks.user }
                return safe
            }
    }

    private func persistUserPresets() {
        guard let data = try? JSONEncoder().encode(userPresets) else {
            lastAction = "SAVE ERROR · ENCODE"
            return
        }
        // Backup copy in UserDefaults, as long as it stays small.
        if data.count < 1_000_000 {
            UserDefaults.standard.set(data, forKey: storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: storageKey)
        }

        if let url = archiveURL {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                lastAction = "SAVE ERROR · DISK"
            }
        }
    }

    private func loadFavorites() {
        let current = UserDefaults.standard.stringArray(forKey: favoritesKey)
        let legacy = UserDefaults.standard.stringArray(forKey: legacyFavoritesKey)
        favoriteKeys = Set(current ?? legacy ?? [])
    }

    private func persistFavorites() {
        UserDefaults.standard.set(Array(favoriteKeys).sorted(), forKey: favoritesKey)
    }

    /// Trim spaces/new lines and cap the length.
    static func clean(_ text: String, limit: Int) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    /// Upper-case category, "OTHER" if empty.
    static func cleanCategory(_ text: String) -> String {
        let value = clean(text, limit: 16).uppercased()
        return value.isEmpty ? "OTHER" : value
    }

    /// Upper-case bank name. Empty or a factory bank name becomes USER (factory banks are read-only).
    static func cleanBank(_ text: String) -> String {
        let value = clean(text, limit: 24).uppercased()
        return value.isEmpty || MS26Banks.factory.contains(value) ? MS26Banks.user : value
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
