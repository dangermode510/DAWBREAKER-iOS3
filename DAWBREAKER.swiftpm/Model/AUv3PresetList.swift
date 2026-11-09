// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - AUv3 presets in the Library: the pure rules (no AVFoundation, runs on Linux)
//
// Every AUv3 can carry its own presets: factory presets that ship inside the plug-in
// (`AUAudioUnit.factoryPresets`, numbered 0, 1, 2…) and the presets you saved inside the
// plug-in's own window (`AUAudioUnit.userPresets`, numbered below zero). iOS only hands them
// over from a loaded plug-in, so Engine/AUv3PresetCatalog.swift loads each installed AUv3 once,
// out of sight, one at a time, reads both lists and closes it again. What it read is kept on
// disk here (one `AUv3PresetSheet` per plug-in), so the next launch reads nothing: a plug-in is
// only read again when its version changes, when it is new, or when RESCAN is pressed. A
// plug-in that is loaded on a track is re-read from that live copy every time the Library
// opens (no extra loading), so presets you just saved inside it show at once.
//
// This file holds the parts that are plain data: the lists, the ids, which plug-ins need
// reading, the cache file. Self-test: R AUV3 PRESETS (Tests/AUv3PresetListSelfTest.swift,
// tools/auv3presets/check.sh).

/// One preset inside an AUv3.
struct AUv3PresetRecord: Codable, Hashable {
    /// The plug-in's own number for it: 0 and up = factory, below 0 = saved in the plug-in.
    var number: Int
    var name: String

    var isUser: Bool { number < 0 }
}

/// Everything read from one AUv3.
struct AUv3PresetSheet: Codable, Equatable {
    // The Audio Unit (AudioComponentDescription + the names iOS reports).
    var type: UInt32
    var subType: UInt32
    var manufacturer: UInt32
    var name: String
    var manufacturerName: String
    var version: UInt32
    /// PluginKind raw value ("INSTRUMENT", "MIDI FX", "AUDIO FX").
    var kind: String
    var factory: [AUv3PresetRecord] = []
    var user: [AUv3PresetRecord] = []
    /// It could not be loaded (it is not counted again until its version changes or RESCAN).
    var failed = false
    var read = Date()

    /// "aumu/Synt/Dngr" style, the same key the plug-in list uses.
    var key: String { AUv3PresetList.key(type: type, subType: subType, manufacturer: manufacturer) }
    var presets: [AUv3PresetRecord] { factory + user }
    var count: Int { factory.count + user.count }
}

enum AUv3PresetList {
    /// The cache file's format; a different one is ignored (read again).
    static let cacheVersion = 1

    /// A four-char code as text ("aumu"); unprintable bytes read "?". The one copy in the app.
    static func fourCC(_ v: UInt32) -> String {
        let bytes = [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
        return String(bytes.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "?" })
    }

    static func key(type: UInt32, subType: UInt32, manufacturer: UInt32) -> String {
        [type, subType, manufacturer].map(fourCC).joined(separator: "/")
    }

    /// The Library / Favorites id of one preset. Factory presets go by number (the plug-in
    /// keeps them in order); saved ones by number and name (a re-saved preset can take a number
    /// another one had).
    static func itemID(key: String, kind: String, record: AUv3PresetRecord) -> String {
        record.isUser ? "auv3preset.\(kind).\(key).u.\(record.number).\(record.name)"
                      : "auv3preset.\(kind).\(key).f.\(record.number)"
    }

    /// What a plug-in reports, tidied: names trimmed, nameless ones dropped, a repeated number
    /// listed once. Factory presets keep the plug-in's order; saved ones are sorted by name.
    static func clean(factory: [(Int, String)], user: [(Int, String)]) -> (factory: [AUv3PresetRecord], user: [AUv3PresetRecord]) {
        func tidy(_ list: [(Int, String)], wantUser: Bool) -> [AUv3PresetRecord] {
            var seen = Set<String>()
            var out: [AUv3PresetRecord] = []
            for (n, raw) in list {
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, (n < 0) == wantUser else { continue }
                let id = wantUser ? "\(n).\(name)" : "\(n)"
                guard seen.insert(id).inserted else { continue }
                out.append(AUv3PresetRecord(number: n, name: name))
            }
            return out
        }
        let f = tidy(factory, wantUser: false)
        let u = tidy(user, wantUser: true).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return (f, u)
    }

    /// An installed plug-in, as the scan needs it.
    struct Installed: Equatable {
        var key: String
        var version: UInt32
    }

    /// Which installed plug-ins to read now: the ones never read, the ones whose version
    /// changed, and (with `everything`, the RESCAN key) all of them. In the installed order.
    static func toRead(installed: [Installed], cache: [String: AUv3PresetSheet], everything: Bool) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for p in installed where seen.insert(p.key).inserted {
            if everything { out.append(p.key); continue }
            guard let sheet = cache[p.key] else { out.append(p.key); continue }
            if sheet.version != p.version { out.append(p.key) }
        }
        return out
    }

    /// The sheets for plug-ins still installed (an app you deleted drops out of the Library).
    static func installedOnly(_ cache: [String: AUv3PresetSheet], installed: [Installed]) -> [String: AUv3PresetSheet] {
        let keys = Set(installed.map(\.key))
        return cache.filter { keys.contains($0.key) }
    }

    /// The plug-ins that have presets, in Library order: company, then name.
    static func withPresets(_ sheets: [AUv3PresetSheet]) -> [AUv3PresetSheet] {
        sheets.filter { $0.count > 0 }.sorted {
            let c = $0.manufacturerName.localizedCaseInsensitiveCompare($1.manufacturerName)
            if c != .orderedSame { return c == .orderedAscending }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: The cache file

    private struct CacheFile: Codable {
        var version: Int
        var sheets: [AUv3PresetSheet]
    }

    static func encode(_ sheets: [String: AUv3PresetSheet]) -> Data? {
        let file = CacheFile(version: cacheVersion, sheets: sheets.values.sorted { $0.key < $1.key })
        return try? JSONEncoder().encode(file)
    }

    /// Nothing (read everything again) when the file is from another format or damaged.
    static func decode(_ data: Data) -> [String: AUv3PresetSheet] {
        guard let file = try? JSONDecoder().decode(CacheFile.self, from: data), file.version == cacheVersion else { return [:] }
        var out: [String: AUv3PresetSheet] = [:]
        for s in file.sheets { out[s.key] = s }
        return out
    }
}
