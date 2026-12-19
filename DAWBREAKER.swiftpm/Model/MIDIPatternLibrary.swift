// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Factory MIDI patterns (Library › MIDI Files › Factory Patterns)
//
// 8,000 Standard MIDI Files that ship inside the app (Resources/MIDIPatterns): 4 and 8 bar
// chord loops, 100 in each of 80 genres, copied in from a pattern pack by
// tools/midipatterns/import_pack.py. MIDIPatterns.json lists them with their genre, part,
// key, tempo, length and chords. A pattern drags onto the Tracks area like any MIDI file
// (DragPayload .midiFile with its file URL): Import Tempo / Match Project Tempo, one undo step.
// The files are read-only: they can be favourited but not deleted.

/// One factory pattern, as MIDIPatterns.json lists it.
struct MIDIPattern: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let genre: String
    /// "Chords", "Melody", "Bass" or "Full Loop" (the current pack is all "Chords").
    let part: String
    /// The feel or sub-genre ("Chord loop" for every pattern in the current pack).
    let style: String
    /// Tonic and mode as a player says it: "C minor", "Eb dorian", "C# harmonic minor".
    let key: String
    let bpm: Int
    let bars: Int
    let beatsPerBar: Int
    /// The chord symbols in the order they play (Dbmaj9, Bbm7, Cm7b5(add9) …).
    let chords: [String]
    /// The chords in playing order, "|" between changes: "Dbmaj9 | Bbm7 | Ebm7" (a "." holds).
    var progression: String? = nil
    let tracks: [String]
    let file: String

    /// "C MINOR · 140 BPM · 4 BARS" (plus "3/4" when not in four).
    var details: String {
        var out = [key.uppercased(), "\(bpm) BPM", "\(bars) BARS"]
        if beatsPerBar != 4 { out.append("\(beatsPerBar)/4") }
        return out.joined(separator: " · ")
    }

    /// A compact key and scale label, e.g. Am, Db, Eb Dorian.
    var shortKey: String { MIDIPatternDegrees.shortKey(key) }

    /// Root movement in the catalogue's actual key/mode. Never use the unique chord
    /// list here: it discards recurring roots and their order.
    var degreeLine: String { MIDIPatternDegrees.line(key: key, progression: progression) ?? "" }

    /// Visible metadata only; chord symbols remain in the source for playback/search.
    var browserMetadata: String {
        [shortKey, degreeLine, "\(bpm) BPM"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Kept for consumers of the original chord metadata.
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

/// Pure catalogue formatting. Scale degrees are 1...7 relative to the declared mode,
/// not chromatic keyboard positions. Accidentals denote roots outside that mode.
enum MIDIPatternDegrees {
    private static func splitKey(_ key: String) -> (tonic: String, mode: String)? {
        let pieces = key.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
        guard pieces.count == 2 else { return nil }
        return (String(pieces[0]), String(pieces[1]).lowercased())
    }

    static func shortKey(_ key: String) -> String {
        guard let k = splitKey(key) else { return key }
        switch k.mode {
        case "major": return k.tonic
        case "minor": return k.tonic + "m"
        default: return k.tonic + " " + k.mode.capitalized
        }
    }

    /// Read only the chord's leading root, never its slash bass or quality.
    private static func pitchClass(_ symbol: String) -> Int? {
        guard let first = symbol.first else { return nil }
        let base: Int
        switch first {
        case "C": base = 0
        case "D": base = 2
        case "E": base = 4
        case "F": base = 5
        case "G": base = 7
        case "A": base = 9
        case "B": base = 11
        default: return nil
        }
        var pc = base
        for ch in symbol.dropFirst() {
            if ch == "#" || ch == "♯" { pc += 1 }
            else if ch == "b" || ch == "♭" { pc -= 1 }
            else { break }
        }
        return (pc % 12 + 12) % 12
    }

    private static func referenceScale(_ mode: String) -> [Int]? {
        // Blues/pentatonic roots use the seven-degree parent scale, not a renumbered
        // five/six-note scale. All other factory modes use the app's scale definitions.
        let id: String
        switch mode {
        case "major blues", "major pentatonic": id = "major"
        case "blues", "minor pentatonic": id = "minor"
        default: id = mode.replacingOccurrences(of: " ", with: "-")
        }
        guard let scale = MusicScale.all.first(where: { $0.id == id }), scale.degrees.count == 7 else { return nil }
        return scale.degrees
    }

    static func line(key: String, progression: String?) -> String? {
        guard let k = splitKey(key), let tonic = pitchClass(k.tonic),
              let scale = referenceScale(k.mode), let progression else { return nil }
        // Conventional chromatic degree spelling, adjusted to the actual mode below.
        let chromaticDegree = [0, 1, 1, 2, 2, 3, 3, 4, 5, 5, 6, 6]
        var result: [String] = []
        var previous: Int? = nil
        for token in progression.split(whereSeparator: { $0.isWhitespace || $0 == "|" }) {
            if token == "." { continue } // hold the previous harmony
            guard let root = pitchClass(String(token)) else { return nil }
            if previous == root { continue } // a new voicing of the same root is not new root movement
            previous = root
            let offset = (root - tonic + 12) % 12
            let degree = scale.firstIndex(of: offset) ?? chromaticDegree[offset]
            let alteration = offset - scale[degree]
            let prefix = alteration < 0 ? String(repeating: "♭", count: -alteration)
                : String(repeating: "♯", count: alteration)
            result.append(prefix + String(degree + 1))
        }
        return result.isEmpty ? nil : result.joined(separator: "-")
    }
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

    /// A genre's patterns, part by part (Chords, Melody, Bass, Full Loop). Grouped once: the
    /// Library's folder list asks for every genre on each redraw, and there are 8,000 patterns.
    static func patterns(genre: String) -> [Group] { byGenre[genre] ?? [] }

    private static let byGenre: [String: [Group]] = {
        let mine = Dictionary(grouping: all, by: \.genre)
        return mine.mapValues { list in
            let byPart = Dictionary(grouping: list, by: \.part)
            return parts.compactMap { part in byPart[part].map { Group(part: part, patterns: $0) } }
        }
    }()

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
         p.key.lowercased(), p.shortKey.lowercased(), "\(p.bpm) bpm",
         p.degreeLine, p.degreeLine.replacingOccurrences(of: "♭", with: "b").replacingOccurrences(of: "♯", with: "#")]
            + p.chords.map { $0.lowercased() }
    }
}
