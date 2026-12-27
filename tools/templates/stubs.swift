// Stand-ins for the app's model types (Model/Project.swift and friends need the whole app):
// only the fields Model/ProjectTemplates.swift and Tests/ProjectTemplateSelfTest.swift touch,
// with the app's own defaults. The real types are checked on the iPad (R PROJECT TEMPLATES).
import Foundation

typealias ParameterValues = [String: Double]
struct ParameterID: Hashable, Codable { let rawValue: String; init(_ v: String) { rawValue = v } }
enum PluginSource: Codable, Equatable, Hashable { case internalModule(typeID: String) }
struct InstrumentSlot: Codable, Equatable { var instanceID = UUID(); var source: PluginSource }
struct MidiRack: Codable, Equatable { var slots: [String?] = Array(repeating: nil, count: 8); var recordAfter: UUID? = nil }
struct Rack: Codable, Equatable { var slots: [String?] = Array(repeating: nil, count: 16); var chainBypassed = false }
enum TrackKind: String, Codable { case audio, midi, bus, master; var takesInstrument: Bool { self == .midi } }
enum AutomationMode: String, Codable { case off, read, latch }
enum AutomationTarget: Codable, Hashable { case volume, pan, send(Int), parameter(instance: UUID, id: ParameterID), dryWet(instance: UUID) }
struct AutomationLane: Codable, Equatable { var id = UUID(); var target: AutomationTarget; var points: [Double] = [] }
enum RegionKind: String, Codable { case midi, audio }
struct MidiNote: Codable, Equatable { var pitch: Int; var startBeats: Double; var lengthBeats: Double }
struct AudioTake: Codable, Equatable { var id = UUID(); var name: String; var audioClipID: UUID? }
struct Region: Codable, Equatable {
    var id = UUID(); var kind: RegionKind; var name: String; var startBeats: Double; var lengthBeats: Double
    var audioClipID: UUID? = nil; var notes: [MidiNote] = []; var takes: [AudioTake] = []
}
struct AudioClip: Codable, Equatable { var id = UUID(); var name: String; var fileName: String; var sampleRate: Double; var frames: Int64; var channels: Int }
struct BeatLane: Codable, Equatable { var sound: String? = nil }
struct TestSignal: Codable, Equatable { var hz = 440.0 }
enum SendMode: String, Codable { case postPan, postFader, preFader }
enum PanMode: String, Codable { case balance, stereo }
struct Track: Codable, Equatable {
    var id = UUID(); var name: String; var kind: TrackKind
    var inputTrimDecibels = 0.0; var pan = 0.0; var faderDecibels = 0.0; var mute = false; var solo = false
    var recordArmed = false; var sendLevels: [Double] = [0, 0, 0]; var sendModes: [SendMode] = []; var sendSlots: [Int] = []
    var midiRack = MidiRack(); var instrument: InstrumentSlot? = nil; var rack = Rack(); var regions: [Region] = []
    var frozenClipID: UUID? = nil; var freezeThrough: UUID? = nil
    var automation: [AutomationLane] = []; var automationMode: AutomationMode = .read
    var console: ParameterValues = [:]; var testSignal: TestSignal? = nil; var panMode: PanMode = .balance; var stereoWidth = 1.0
    var seqLane: BeatLane? = nil
    init(name: String, kind: TrackKind) { self.name = name; self.kind = kind }
}
struct TimeSignature: Codable, Equatable { var beatsPerBar = 4; var beatUnit = 4 }
struct MusicalKey: Codable, Equatable { static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]; var root = 2; var minor = true; var scaleID: String? = nil }
struct QuickControlPicks: Codable, Equatable { var picks: [String: [String]] = [:] }
struct MIDIAssignment: Codable, Equatable { var cc = 0 }
struct TrackWindows: Codable, Equatable { var plugins: [UUID] = [] }
struct ProjectViewState: Codable, Equatable { var playheadBeats = 0.0 }
struct Project: Codable, Equatable {
    var id = UUID(); var name = "Untitled"; var tempo = 120.0; var timeSignature = TimeSignature(); var key = MusicalKey()
    var tracks: [Track] = []; var buses: [Track] = []; var master = Track(name: "MASTER", kind: .master)
    var monitorLevel = 0.9; var audioClips: [AudioClip] = []; var midiAssignments: [MIDIAssignment] = []
    var windows = TrackWindows(); var songTranspose = 0; var masterPitchSemitones = 0; var quickControls = QuickControlPicks()
    var view: ProjectViewState? = nil; var patternFocusID: UUID? = nil
}
