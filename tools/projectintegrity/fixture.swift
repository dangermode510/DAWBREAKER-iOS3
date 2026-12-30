import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
// Linux runner uses its SHA-256 implementation through OpenSSL for this pure
// lifted storage identity test. Production uses CryptoKit's native SHA256.
struct SHA256 {
    private var input = Data()
    mutating func update(data: Data) { input.append(data) }
    func finalize() -> Data {
        let p = Process(), inputPipe = Pipe(), outputPipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        p.arguments = ["dgst", "-sha256", "-binary"]
        p.standardInput = inputPipe
        p.standardOutput = outputPipe
        try! p.run()
        inputPipe.fileHandleForWriting.write(input)
        try! inputPipe.fileHandleForWriting.close()
        let digest = outputPipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        precondition(p.terminationStatus == 0 && digest.count == 32)
        return digest
    }
}
#endif
struct TimeSignature { var beatsPerBar = 4; var beatUnit = 4 }
struct ProjectViewState { var playheadBeats = 0.0; var tracksScrollBeats = 0.0; var tracksScrollY = 0.0; var tracksPointsPerBeat = 100.0; var editorPointsPerBeat = 100.0; var editorRowHeight = 16.0; var editorHeight = 564.0; var mixerHeight = 564.0; var pluginHeight = 216.0 }
struct TransportState { var loopStartBeats = 0.0; var loopEndBeats = 16.0; var punchInBeats = 0.0; var punchOutBeats = 16.0 }
struct MidiRegionTake { var notes: [MidiNote] = []; var controls: [MidiControl] = [] }
struct AudioTake { var delta = 0.0; var gainDecibels = 0.0 }
struct WarpMarker { var beat = 0.0; var sourceSeconds = 0.0 }
struct ChordMark { var startBeats = 0.0; var lengthBeats = 1.0 }
struct Region {
    var id = UUID(); var startBeats = 0.0; var lengthBeats = 4.0; var endBeats: Double { startBeats + lengthBeats }
    var offsetBeats = 0.0; var loopLengthBeats = 0.0; var audioLoopAnchorBeats: Double? = nil; var fadeInBeats = 0.0; var fadeOutBeats = 0.0
    var sourceTempo = 0.0; var gainDecibels = 0.0; var audioQuantizeGrid = 0.25; var activeTake = 0
    var notes: [MidiNote] = []; var controls: [MidiControl] = []; var midiTakes: [MidiRegionTake] = []; var takes: [AudioTake] = []
    var warpMarkers: [WarpMarker] = []; var chords: [ChordMark] = []
}
struct AutomationPoint { var id = UUID(); var beat = 0.0; var value = 0.0; var curve = 0.0 }
enum AutomationTarget: Equatable { case volume, send(Int), vca; var isVCA: Bool { self == .vca } }
struct Lane { var target = AutomationTarget.volume; var points: [AutomationPoint] = [] }
struct Track { var id = UUID(); var regions: [Region] = []; var automation: [Lane] = []; var faderDecibels = 0.0; var inputTrimDecibels = 0.0; var pan = 0.0; var sendLevels: [Double] = [0, 0, 0] }
struct TunedNote {
    var id = UUID(); var start = 0.0; var end = 1.0; var move = 0.0; var stretch = 1.0; var pitch = 60.0
    var pitchShift = 0.0; var drift = 1.0; var driftIn = 1.0; var driftOut = 1.0; var vibrato = 1.0; var formant = 0.0; var gain = 0.0
    var targetStart: Double { start + move }; var targetEnd: Double { targetStart + (end - start) * stretch }
    static let shiftRange = -24.0...24.0, stretchRange = 0.25...4.0, driftRange = 0.0...1.5, driftEdgeRange = 0.0...2.0, vibratoRange = 0.0...2.0, formantRange = -12.0...12.0, gainRange = -30.0...12.0
}
struct NoteTuneDoc { var hop = 0.01; var notes: [TunedNote] = [] }
struct AudioClip { var id = UUID(); var sampleRate = 48000.0; var frames: Int64 = 48000; var channels = 2
    var seconds: Double { Double(frames) / max(sampleRate, 1) }
    var detectedTempo: Double? = nil; var transients: [Double]? = nil; var noteTune: NoteTuneDoc? = nil
}
struct Project: Codable, Equatable {
    var id = UUID(); var name = "Song"; var note = ""
    init(id: UUID = UUID(), name: String = "Song", note: String = "") { self.id = id; self.name = name; self.note = note }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }
}
#if !canImport(Darwin)
extension ImportLimits {
    // Linux has no iCloud resource keys. Production URL overload runs on Darwin;
    // the lifted store uses the actual pure refusal rule for local file bytes.
    static func refusal(_ url: URL, kind: Kind, checkExtension: Bool = true) -> String? {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        if values?.isRegularFile == false { return "A SONG MUST BE A REGULAR FILE" }
        return refusal(name: url.lastPathComponent, bytes: values?.fileSize.map(Int64.init),
                       kind: kind, checkExtension: checkExtension)
    }
}
#endif
final class ProjectStore {
    let documents: URL
    let autosaveFolder: URL
    private let autosaveQueue = DispatchQueue(label: "fixture.persistence")
    static let encoder = JSONEncoder()
    static var decoder: JSONDecoder { JSONDecoder() }
    private var recovered: [URL: (id: UUID, data: Data)] = [:]
    init(root: URL) {
        documents = root
        autosaveFolder = root.appendingPathComponent("Autosave", isDirectory:true)
        try! FileManager.default.createDirectory(at: autosaveFolder, withIntermediateDirectories: true)
        recoverInterruptedRenames()
    }
    static func migrate(_ project: Project) throws -> Project { project }
    func backUp(_ url: URL, id: UUID) {}
