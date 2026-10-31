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
    /// Audio regions: which imported file.
    var audioClipID: UUID? = nil
    /// MIDI regions: which of the roll's three clips (0 Melody, 1 Chords, 2 Bass).
    var rollClip: Int = 0
    var muted = false
    var gainDecibels: Double = 0

    var endBeats: Double { startBeats + lengthBeats }

    static let minimumLengthBeats = 0.25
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
        right.id = UUID()
        right.startBeats = beat
        right.lengthBeats -= cut
        right.offsetBeats += cut
        regions[i] = left
        regions.append(right)
    }
}
