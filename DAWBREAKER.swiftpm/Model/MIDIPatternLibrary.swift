// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Factory MIDI patterns (Library › MIDI Files › Factory Patterns)
//
// 1,706 Standard MIDI Files that ship inside the app (Resources/MIDIPatterns), written by
// tools/midipatterns/build_patterns.py: chord progressions, melodies, basslines and full loops
// (chords + bass + melody) across 15 genres: a first set written out note for note, 100 more
// per genre from the templates in expansion.py, and six owner-supplied Roman numeral shapes.
// MIDIPatterns.json lists them with their genre, part,
// key, tempo, length and chords. A pattern drags onto the Tracks area like any MIDI file
// (DragPayload .midiFile with its file URL): Import Tempo / Match Project Tempo, one undo step.
// The files are read-only: they can be favourited but not deleted.

/// One factory pattern, as MIDIPatterns.json lists it.
struct MIDIPattern: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let genre: String
    /// "Chords", "Melody", "Bass" or "Full Loop".
    let part: String
    /// The feel or sub-genre ("Bossa", "Gqom", "Swung 16ths, laid back" …).
    let style: String
    /// Tonic and mode as a player says it: "C minor", "Eb dorian", "C# harmonic minor".
    let key: String
    let bpm: Int
    let bars: Int
    let beatsPerBar: Int
    /// The chord symbols in the order they first play (Cm9, Abmaj7#11, G7alt, F/G …).
    let chords: [String]
    /// The chords bar by bar: "Cm9 | Abmaj7 | Fm9 | G7b9" (two in a bar share it: "Bmaj7 Db9").
    var progression: String? = nil
    let tracks: [String]
    let file: String

    /// "C MINOR · 140 BPM · 4 BARS" (plus "3/4" when not in four).
    var details: String {
        var out = [key.uppercased(), "\(bpm) BPM", "\(bars) BARS"]
        if beatsPerBar != 4 { out.append("\(beatsPerBar)/4") }
        return out.joined(separator: " · ")
    }

    /// The chords as one line: "Cm9 · Abmaj7 · Fm9 · G7b9".
    var chordLine: String { chords.joined(separator: " · ") }

    /// The Library row's symbol for the part.
    var icon: String {
        switch part {
        case "Chords": return "pianokeys"
        case "Melody": return "music.note"
        case "Bass": return "waveform"
        default: return "square.stack.3d.up"
        }
    }

    /// Favourites id: by pattern, not by path (the app's folder moves between installs).
    var favoriteID: String { MIDIPatternLibrary.favoritePrefix + id }
}

enum MIDIPatternLibrary {
    /// The parts in the order a genre folder lists them.
    static let parts = ["Chords", "Melody", "Bass", "Full Loop"]

    private struct Index: Codable {
        let version: Int
        let genres: [String]
        let patterns: [MIDIPattern]
    }

    /// Where the files are read from. Tests on Linux point it at the repository's folder.
    static var folderOverride: URL? = nil

    /// A pattern file wherever the build put it: in a MIDIPatterns folder or the bundle root
    /// (SwiftPM flattens Resources).
    static func resourceURL(_ name: String) -> URL? {
        if let folder = folderOverride {
            let url = folder.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        for bundle in [Bundle.main] + Bundle.allBundles {
            for sub in [nil, "MIDIPatterns", "Resources/MIDIPatterns"] {
                if let url = bundle.url(forResource: base, withExtension: ext, subdirectory: sub) { return url }
            }
        }
        return nil
    }

    private static func load() -> Index? {
        guard let url = resourceURL("MIDIPatterns.json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Index.self, from: data)
    }

    private static let index: Index? = load()

    /// Every factory pattern, genre by genre in the catalogue's order.
    static var all: [MIDIPattern] { index?.patterns ?? [] }

    /// The genres in the order the Library lists them.
    static var genres: [String] { index?.genres ?? [] }

    /// One part's patterns inside a genre folder.
    struct Group: Identifiable {
        let part: String
        let patterns: [MIDIPattern]
        var id: String { part }
        /// The folder's name: "Chord Progressions", "Melodies", "Basslines", "Full Loops".
        var title: String {
            switch part {
            case "Chords": return "Chord Progressions"
            case "Melody": return "Melodies"
            case "Bass": return "Basslines"
            default: return "Full Loops"
            }
        }
    }

    /// A genre's patterns, part by part (Chords, Melody, Bass, Full Loop).
    static func patterns(genre: String) -> [Group] {
        let mine = all.filter { $0.genre == genre }
        return parts.compactMap { part in
            let list = mine.filter { $0.part == part }
            return list.isEmpty ? nil : Group(part: part, patterns: list)
        }
    }

    /// The pattern's file. The build puts every pattern beside the index, so once the index's
    /// folder is known (looked up once) this is a path join, cheap enough for a row to call.
    static func url(_ pattern: MIDIPattern) -> URL? {
        if folderOverride == nil, let folder = indexFolder { return folder.appendingPathComponent(pattern.file) }
        return resourceURL(pattern.file)
    }
    private static let indexFolder: URL? = resourceURL("MIDIPatterns.json")?.deletingLastPathComponent()

    /// The factory pattern a file URL is (a file beside the index, by name), nil for any other
    /// file (one of your own with the same name included).
    static func pattern(file url: URL) -> MIDIPattern? {
        guard let folder = folderOverride ?? indexFolder,
              url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return nil }
        let name = url.lastPathComponent
        return all.first { ($0.file as NSString).lastPathComponent == name }
    }

    /// A Library item id (search, Favorites) that is a factory pattern: never deleted.
    static func isFactory(_ itemID: String) -> Bool { itemID.hasPrefix(favoritePrefix) }
    static let favoritePrefix = "midipattern."

    /// Search words for a pattern: genre, part, style, key, tempo and every chord.
    static func keywords(_ p: MIDIPattern) -> [String] {
        ["midi", "pattern", "factory", p.genre.lowercased(), p.part.lowercased(), p.style.lowercased(),
         p.key.lowercased(), "\(p.bpm) bpm"] + p.chords.map { $0.lowercased() }
    }
}
