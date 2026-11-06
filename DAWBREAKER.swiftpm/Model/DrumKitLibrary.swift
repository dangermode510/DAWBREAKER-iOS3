// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The step sequencer's kits and patterns (Resources/DrumKits)
//
// DrumKits.json      438 kits by genre tab, each with up to 12 sounds (Resources/DrumKits/Samples)
// DrumPatterns.json  1,804 patterns by style, one character a step (DrumPattern)
//
// Made by tools/drumkits/build_kits.py from the stock kits and pattern bank. The sequencer's
// KIT and PATTERN drop-downs list them; nothing here names where they came from.

enum DrumKitLibrary {
    private struct KitFile: Decodable { let kits: [DrumKit] }
    private struct PatternFile: Decodable { let patterns: [DrumPattern] }

    static let kits: [DrumKit] = {
        guard let url = resourceURL("DrumKits", "json"), let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(KitFile.self, from: data) else { return [] }
        return file.kits
    }()

    static let patterns: [DrumPattern] = {
        guard let url = resourceURL("DrumPatterns", "json"), let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(PatternFile.self, from: data) else { return [] }
        return file.patterns
    }()

    /// Kit genre tabs, in the file's order (TRAP, WEST COAST, SOUL & R&B …).
    static let tabs: [String] = ordered(kits.map(\.tab))
    /// Pattern styles, in the file's order.
    static let styles: [String] = ordered(patterns.map(\.style))

    static func kits(inTab tab: String) -> [DrumKit] { kits.filter { $0.tab == tab } }
    /// A tab's genres (each a submenu of kits).
    static func genres(inTab tab: String) -> [String] { ordered(kits(inTab: tab).map(\.genre)) }
    static func kits(inTab tab: String, genre: String) -> [DrumKit] { kits.filter { $0.tab == tab && $0.genre == genre } }
    static func patterns(inStyle style: String) -> [DrumPattern] { patterns.filter { $0.style == style } }
    static func kit(_ id: String?) -> DrumKit? { id.flatMap { id in kits.first { $0.id == id } } }
    static func pattern(named name: String?) -> DrumPattern? { name.flatMap { n in patterns.first { $0.name == n } } }

    /// The kit before / after this one (the ◀ ▶ keys), wrapping.
    static func kit(after id: String?, by delta: Int) -> DrumKit? {
        guard !kits.isEmpty else { return nil }
        let i = id.flatMap { id in kits.firstIndex { $0.id == id } } ?? (delta > 0 ? -1 : 0)
        return kits[((i + delta) % kits.count + kits.count) % kits.count]
    }

    static func pattern(after name: String?, by delta: Int) -> DrumPattern? {
        guard !patterns.isEmpty else { return nil }
        let i = name.flatMap { n in patterns.firstIndex { $0.name == n } } ?? (delta > 0 ? -1 : 0)
        return patterns[((i + delta) % patterns.count + patterns.count) % patterns.count]
    }

    /// A kit sound's file in the app.
    static func sampleURL(_ file: String) -> URL? {
        let name = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        return resourceURL(name, ext.isEmpty ? "wav" : ext)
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
