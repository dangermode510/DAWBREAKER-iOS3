import Foundation
struct TimeSignature { var beatsPerBar = 4; var beatUnit = 4 }
struct ProjectViewState { var playheadBeats = 0.0; var tracksScrollBeats = 0.0; var tracksScrollY = 0.0; var tracksPointsPerBeat = 100.0; var editorPointsPerBeat = 100.0 }
struct TransportState { var loopStartBeats = 0.0; var loopEndBeats = 16.0; var punchInBeats = 0.0; var punchOutBeats = 16.0 }
struct MidiNote { var id = UUID(); var startBeats = 0.0; var lengthBeats = 1.0; var pitch = 60; var velocity = 100; var ratchetBeats: Double? = nil }
struct MidiControl { static let pitchBend = 128; var beat = 0.0; var controller = 1; var value = 1 }
struct MidiRegionTake { var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
struct AudioTake { var delta = 0.0; var gainDecibels = 0.0 }
struct WarpMarker { var beat = 0.0; var sourceSeconds = 0.0 }
struct ChordMark { var startBeats = 0.0; var lengthBeats = 1.0 }
struct Region {
    var id = UUID(); var startBeats = 0.0; var lengthBeats = 4.0; var endBeats: Double { startBeats + lengthBeats }
    var offsetBeats = 0.0; var loopLengthBeats = 0.0; var fadeInBeats = 0.0; var fadeOutBeats = 0.0
    var sourceTempo = 0.0; var gainDecibels = 0.0; var audioQuantizeGrid = 0.25; var activeTake = 0
    var notes: [MidiNote] = []; var controls: [MidiControl] = []; var midiTakes: [MidiRegionTake] = []; var takes: [AudioTake] = []
    var warpMarkers: [WarpMarker] = []; var chords: [ChordMark] = []
}
struct AutomationPoint { var id = UUID(); var beat = 0.0; var value = 0.0; var curve = 0.0 }
struct Lane { var points: [AutomationPoint] = [] }
struct Track { var id = UUID(); var regions: [Region] = []; var automation: [Lane] = [] }
struct AudioClip { var id = UUID(); var sampleRate = 48000.0; var frames: Int64 = 48000; var channels = 2
    var seconds: Double { Double(frames) / max(sampleRate, 1) }
    var detectedTempo: Double? = nil; var transients: [Double]? = nil
}
struct Project: Codable, Equatable { var id = UUID(); var name = "Song"; var note = "" }
enum ImportLimits {
    struct Refused: LocalizedError { let reason: String; var errorDescription: String? { reason } }
}
final class ProjectStore {
    let documents: URL
    let autosaveFolder: URL
    private let autosaveQueue = DispatchQueue(label: "fixture.persistence")
    static let encoder = JSONEncoder()
    private var recovered: [URL: (id: UUID, data: Data)] = [:]
    init(root: URL) {
        documents = root
        autosaveFolder = root.appendingPathComponent("Autosave", isDirectory:true)
        try! FileManager.default.createDirectory(at: autosaveFolder, withIntermediateDirectories: true)
    }
    func load(_ url: URL) throws -> Project { try JSONDecoder().decode(Project.self, from: Data(contentsOf: url)) }
    func backUp(_ url: URL, id: UUID) {}
