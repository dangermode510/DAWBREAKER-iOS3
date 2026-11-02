// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Regions on the timeline
//
// Audio and MIDI clips on the Tracks Area are Regions. Time is in beats (quarter notes)
// from the song start, so a tempo change moves nothing on the grid. A MIDI region plays the
// track's piano-roll clip: `offsetBeats` is where in the clip it starts (trim) and the clip
// repeats for the region's length when `looped` (the Loop tool). An audio region plays a
// slice of an imported file the same way.

enum RegionKind: String, Codable { case midi, audio }

/// The Tracks Area's tool matrix (local toolbar above the lanes).
/// The editing tools (Logic-style). The Pointer is always the primary tool; holding ⌘ turns
/// the pointer into the window's ⌘ tool, picked from the bubble that appears while ⌘ is held
/// (or, by touch, from the two-finger touch-and-hold bubble, where the pick stays on).
enum EditTool: String, CaseIterable {
    case pointer = "POINTER", marquee = "MARQUEE", pencil = "PENCIL", scissors = "SCISSORS", fade = "FADE"
    var symbol: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .marquee: return "rectangle.dashed"
        case .pencil: return "pencil"
        case .scissors: return "scissors"
        case .fade: return "chart.line.downtrend.xyaxis"
        }
    }
}

/// Which window a tool choice belongs to (each remembers its own).
enum ToolWindow { case tracks, pianoRoll
    /// The tools that window's bubble offers (Fade is for audio regions, so Tracks only).
    var cmdTools: [EditTool] { self == .tracks ? [.marquee, .pencil, .scissors, .fade] : [.marquee, .pencil, .scissors] }
}

/// A Marquee selection: a time range on one or more tracks (Tracks area), or a time range in
/// the piano roll (song beats; `tracks` empty).
struct MarqueeRange: Equatable {
    var tracks: [UUID]
    var start: Double
    var end: Double
}

enum TrackTool: String, CaseIterable {
    case pointer = "POINTER", loop = "LOOP", split = "SPLIT", text = "TEXT", stretch = "STRETCH"
    var symbol: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .loop: return "arrow.triangle.2.circlepath"
        case .split: return "scissors"
        case .text: return "textformat"
        case .stretch: return "arrow.left.and.right.square"
        }
    }
}

struct Region: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var kind: RegionKind
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    /// Trim: how far into the content the region begins.
    var offsetBeats: Double = 0
    /// Loop tool: the content repeats to fill the region.
    var looped = false
    /// MIDI regions: the length of one repeat when looped (set by the Loop tool; 0 = the region's length).
    var loopLengthBeats: Double = 0
    /// Audio regions: which imported file.
    var audioClipID: UUID? = nil
    /// MIDI regions own their notes (times relative to the region's content start, in beats).
    var notes: [MidiNote] = []
    var muted = false
    var gainDecibels: Double = 0
    /// Audio regions: fade-in / fade-out lengths in beats (Fade tool), 0 = none.
    var fadeInBeats: Double = 0
    var fadeOutBeats: Double = 0

    var endBeats: Double { startBeats + lengthBeats }

    static let minimumLengthBeats = 0.25
}

/// One note in a MIDI region. `startBeats` is from the region's content start (offsetBeats
/// trims the front, like audio), so moving a region moves its notes with it.
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100

    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
}

/// An imported audio file. The samples live in Documents/Audio/<id>.<ext>; the engine
/// loads them into memory at the engine's sample rate when the project is applied.
struct AudioClip: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var fileName: String
    var sampleRate: Double
    var frames: Int64
    var channels: Int

    var seconds: Double { Double(frames) / max(sampleRate, 1) }
    func lengthBeats(tempo: Double) -> Double { seconds * tempo / 60 }
}

extension Track {
    /// Regions sorted by start.
    var sortedRegions: [Region] { regions.sorted { $0.startBeats < $1.startBeats } }

    func region(_ id: UUID) -> Region? { regions.first { $0.id == id } }

    mutating func update(region id: UUID, _ edit: (inout Region) -> Void) {
        if let i = regions.firstIndex(where: { $0.id == id }) { edit(&regions[i]) }
    }

    /// Split at a song position: the region covering `beat` becomes two, both keeping the
    /// content's alignment (the right half's offset moves by the cut).
    mutating func split(at beat: Double) {
        guard let i = regions.firstIndex(where: { $0.startBeats < beat && $0.endBeats > beat }) else { return }
        var left = regions[i]
        var right = regions[i]
        let cut = beat - left.startBeats
        guard cut >= Region.minimumLengthBeats, left.lengthBeats - cut >= Region.minimumLengthBeats else { return }
        left.lengthBeats = cut
        left.fadeOutBeats = 0                 // the fade-out stays with the right-hand piece
        right.fadeInBeats = 0                 // the fade-in stays with the left-hand piece
        right.id = UUID()
        right.startBeats = beat
        right.lengthBeats -= cut
        right.offsetBeats += cut
        regions[i] = left
        regions.append(right)
    }
}


extension Region {
    /// Older projects lack `notes` / `loopLengthBeats`; they decode with defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(RegionKind.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        startBeats = try c.decodeIfPresent(Double.self, forKey: .startBeats) ?? 0
        lengthBeats = try c.decodeIfPresent(Double.self, forKey: .lengthBeats) ?? 4
        offsetBeats = try c.decodeIfPresent(Double.self, forKey: .offsetBeats) ?? 0
        looped = try c.decodeIfPresent(Bool.self, forKey: .looped) ?? false
        loopLengthBeats = try c.decodeIfPresent(Double.self, forKey: .loopLengthBeats) ?? 0
        audioClipID = try c.decodeIfPresent(UUID.self, forKey: .audioClipID)
        notes = try c.decodeIfPresent([MidiNote].self, forKey: .notes) ?? []
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        gainDecibels = try c.decodeIfPresent(Double.self, forKey: .gainDecibels) ?? 0
        fadeInBeats = try c.decodeIfPresent(Double.self, forKey: .fadeInBeats) ?? 0
        fadeOutBeats = try c.decodeIfPresent(Double.self, forKey: .fadeOutBeats) ?? 0
    }
}
