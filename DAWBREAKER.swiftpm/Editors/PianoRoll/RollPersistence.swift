// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - Presets and files
//
// A preset is the whole RollState (clips, lanes, scale, chord and generator settings, expression,
// view) as JSON. The host saves the same JSON with its project. Files › CPTP › Presets holds
// your presets; Files › CPTP › Exports holds the .mid files EXPORT writes.

enum RollFolders {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
    }
    static var presets: URL { folder("Roll Presets") }
    static var exports: URL { folder("MIDI Exports") }

    private static func folder(_ name: String) -> URL {
        let url = documents.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A file name with nothing a file system minds.
    static func safe(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.newlines).union(.controlCharacters)
        let cleaned = name.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "DAWBREAKER" : String(cleaned.prefix(80))
    }
}

struct PresetFile: Identifiable, Hashable {
    var name: String
    var url: URL?          // nil = a factory preset
    var id: String { url?.path ?? "factory:" + name }
    var isFactory: Bool { url == nil }
}

enum Presets {
    static let fileExtension = "cptp"

    static func encode(_ state: RollState) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(state)
    }

    static func decode(_ data: Data) -> RollState? {
        try? JSONDecoder().decode(RollState.self, from: data)
    }

    static func list() -> [PresetFile] {
        let factory = Factory.all.map { PresetFile(name: $0.name, url: nil) }
        let files = ((try? FileManager.default.contentsOfDirectory(at: RollFolders.presets, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == fileExtension }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
            .map { PresetFile(name: $0.deletingPathExtension().lastPathComponent, url: $0) }
        return factory + files
    }

    static func save(_ state: RollState, name: String) throws -> PresetFile {
        let url = RollFolders.presets.appendingPathComponent(RollFolders.safe(name)).appendingPathExtension(fileExtension)
        guard let data = encode(state) else { throw NSError(domain: "CPTP", code: 1) }
        try data.write(to: url, options: .atomic)
        return PresetFile(name: RollFolders.safe(name), url: url)
    }

    static func load(_ preset: PresetFile) -> RollState? {
        if let url = preset.url {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return decode(data)
        }
        return Factory.all.first { $0.name == preset.name }?.make()
    }

    static func delete(_ preset: PresetFile) {
        if let url = preset.url { try? FileManager.default.removeItem(at: url) }
    }

    /// Factory presets are made by the generators from fixed seeds, so they take no space.
    enum Factory {
        struct Item {
            var name: String
            var make: () -> RollState
        }

        /// A bank per genre; every preset is Chords + Bass + Melody in that style, all from one seed.
        /// Names are vibes, never artists or producers.
        static let all: [Item] = [Item(name: "Init") { RollState() }] + banks.flatMap { bank in
            bank.presets.map { p in Item(name: "\(bank.title) · \(p.name)") { generated(style: bank.style, root: p.root, scale: p.scale, seed: p.seed, tempo: p.tempo, arpMelody: p.arp) } }
        }

        struct Bank { var title: String; var style: GenStyle; var presets: [Preset] }
        struct Preset { var name: String; var root: Int; var scale: String; var seed: Int; var tempo: Double; var arp: Bool = false }

        static let banks: [Bank] = [
            Bank(title: "R&B", style: .rnb, presets: [
                Preset(name: "Late Text", root: 9, scale: "Natural Minor", seed: 112, tempo: 92),
                Preset(name: "Velvet", root: 0, scale: "Dorian", seed: 207, tempo: 88),
                Preset(name: "Sunday Keys", root: 5, scale: "Major", seed: 318, tempo: 96),
                Preset(name: "Never Home", root: 2, scale: "Natural Minor", seed: 44, tempo: 100),
            ]),
            Bank(title: "Neo Soul", style: .neoSoul, presets: [
                Preset(name: "Brown Rhodes", root: 2, scale: "Dorian", seed: 61, tempo: 78),
                Preset(name: "Dusty Chair", root: 9, scale: "Dorian", seed: 150, tempo: 84),
                Preset(name: "Clusters", root: 10, scale: "Natural Minor", seed: 233, tempo: 72),
                Preset(name: "Daylight", root: 3, scale: "Major", seed: 402, tempo: 90),
            ]),
            Bank(title: "Trap R&B", style: .trapRnb, presets: [
                Preset(name: "Blue Tint", root: 0, scale: "Natural Minor", seed: 77, tempo: 70),
                Preset(name: "Exchange", root: 9, scale: "Natural Minor", seed: 190, tempo: 66),
                Preset(name: "Sorry Not Sorry", root: 2, scale: "Natural Minor", seed: 265, tempo: 76),
                Preset(name: "Drift", root: 7, scale: "Phrygian", seed: 333, tempo: 72),
            ]),
            Bank(title: "Trap", style: .trap, presets: [
                Preset(name: "Atlanta Night", root: 5, scale: "Natural Minor", seed: 18, tempo: 142),
                Preset(name: "Mask", root: 9, scale: "Natural Minor", seed: 96, tempo: 150),
                Preset(name: "Haunted Bells", root: 3, scale: "Harmonic Minor", seed: 174, tempo: 140, arp: true),
                Preset(name: "Dark Organ", root: 0, scale: "Phrygian", seed: 251, tempo: 156),
            ]),
            Bank(title: "Detroit", style: .detroit, presets: [
                Preset(name: "Motor City Bounce", root: 7, scale: "Natural Minor", seed: 29, tempo: 150),
                Preset(name: "First Day", root: 2, scale: "Natural Minor", seed: 88, tempo: 146),
                Preset(name: "Flint Fast", root: 4, scale: "Natural Minor", seed: 143, tempo: 164),
                Preset(name: "Piano Stabs", root: 10, scale: "Harmonic Minor", seed: 220, tempo: 154),
            ]),
            Bank(title: "Bay Area", style: .bayArea, presets: [
                Preset(name: "Bay Breeze", root: 5, scale: "Dorian", seed: 36, tempo: 86),
                Preset(name: "Numbers", root: 9, scale: "Natural Minor", seed: 121, tempo: 90),
                Preset(name: "Mobb", root: 2, scale: "Natural Minor", seed: 198, tempo: 92),
                Preset(name: "Orange Juice", root: 0, scale: "Dorian", seed: 277, tempo: 84),
            ]),
        ]

        static func generated(style: GenStyle, root: Int, scale: String, seed: Int, tempo: Double, arpMelody: Bool = false) -> RollState {
            var state = RollState()
            state.scaleRoot = root
            state.scaleName = scale
            state.seed = seed
            state.tempo = tempo
            state.genStyles = [style, style, style]
            let s = MusicScale.named(scale)
            func context(_ clip: Int, chords: Clip?) -> Generators.Context {
                Generators.Context(scale: s, root: root, seed: seed + clip, bars: 4, barTicks: Ticks.bar, clipIndex: clip,
                                   chordType: .triad, chordDegree: 1, voicing: .close, chordsClip: chords, style: style)
            }
            // Chords first; Bass and Melody read the harmony from them.
            state.clips[1].notes = assign(Generators.generate(kind: .melody, context: context(1, chords: nil), existing: []), &state.clips[1])
            let chords = state.clips[1]
            state.clips[2].notes = assign(Generators.generate(kind: .melody, context: context(2, chords: chords), existing: []), &state.clips[2])
            state.clips[0].notes = assign(Generators.generate(kind: arpMelody ? .arp : .melody, context: context(0, chords: chords), existing: []), &state.clips[0])
            return state
        }

        private static func assign(_ notes: [Note], _ clip: inout Clip) -> [Note] {
            var out: [Note] = []
            for var n in notes {
                n.id = clip.nextNoteID
                n.channel = clip.channel
                clip.nextNoteID &+= 1
                out.append(n)
            }
            return out
        }
    }
}
