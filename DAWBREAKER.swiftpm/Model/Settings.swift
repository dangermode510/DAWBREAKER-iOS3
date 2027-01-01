// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Settings (the wrench in the top bar opens them: UI/SettingsWindow.swift)
//
// Two stores, like the window's two tabs:
//   ProjectSettings   saved inside the project file (Project.settings): what this song needs —
//                     sample rate, count-in, Flex & Smart Tempo, sync / MIDI clock, metronome,
//                     tuning, "only load plug-ins needed for playback".
//   AppSettings       saved on this iPad (UserDefaults), the same for every project — background
//                     audio, selection links, audio devices, recording format, MIDI ports,
//                     articulation switches, automation and view preferences, export options.
//
// Project settings are changed with `Session.updateSettings` (no undo step; undo of
// other edits keeps them). App settings change through `Session.appSettingsChanged()` after the
// value is written, so the engine, MIDI and the Tracks area pick them up at once.

// MARK: Project settings

/// Settings › Project › Audio › Sample Rate.
enum SampleRateChoice: Int, Codable, CaseIterable, Identifiable {
    case r44100 = 44100, r48000 = 48000, r88200 = 88200, r96000 = 96000
    var id: Int { rawValue }
    var hz: Double { Double(rawValue) }
    var label: String {
        switch self {
        case .r44100: return "44.1 kHz"
        case .r48000: return "48 kHz"
        case .r88200: return "88.2 kHz"
        case .r96000: return "96 kHz"
        }
    }
    static func label(hz: Double) -> String {
        let k = hz / 1000
        return k == k.rounded() ? String(format: "%.0f kHz", k) : String(format: "%.1f kHz", k)
    }
}

/// Settings › Project › Recording › Count-in: None, 1–4 bars, or 1/4 … 16/4 (beats).
struct CountIn: Codable, Equatable, Hashable {
    var bars: Int = 1
    var beats: Int = 0

    static let none = CountIn(bars: 0, beats: 0)
    var isNone: Bool { bars <= 0 && beats <= 0 }

    /// How many beats the count-in lasts in a bar of `beatsPerBar`.
    func lengthBeats(beatsPerBar: Int) -> Double {
        if bars > 0 { return Double(bars * max(beatsPerBar, 1)) }
        return Double(max(beats, 0))
    }

    var label: String {
        if isNone { return "None" }
        if bars > 0 { return bars == 1 ? "1 Bar" : "\(bars) Bars" }
        return "\(beats)/4"
    }

    static let barChoices: [CountIn] = (1...4).map { CountIn(bars: $0, beats: 0) }
    static let beatChoices: [CountIn] = (1...16).map { CountIn(bars: 0, beats: $0) }
}

/// Settings › Project › Flex › Flex & Smart Tempo (what happens to audio that comes in).
enum FlexMode: String, Codable, CaseIterable, Identifiable {
    case flexOff = "Flex Off"
    case flexOnSmartTempoOff = "Flex On, Smart Tempo Off"
    case flexOnSmartTempoOn = "Flex On, Smart Tempo On"
    case alignBars = "Flex On, ST On + Align Bars"
    case alignBarsAndBeats = "Flex On, ST On + Align Bars and Beats"
    var id: String { rawValue }
    /// Time-stretching allowed at all (Match Track Tempo, Smart Tempo).
    var flexOn: Bool { self != .flexOff }
    /// New audio is analysed and stretched to the project tempo.
    var smartTempo: Bool { self == .flexOnSmartTempoOn || self == .alignBars || self == .alignBarsAndBeats }
    /// After matching, the region's start lands on the nearest bar.
    var alignsBars: Bool { self == .alignBars || self == .alignBarsAndBeats }
    /// …and its first downbeat (first strong onset) is put on that bar.
    var alignsBeats: Bool { self == .alignBarsAndBeats }
}

/// Settings › Project › Smart Tempo › Project Tempo Mode: Keep leaves the tempo alone; Adapt
/// changes the project tempo to a performance's own tempo (Flashback Capture of MIDI played while
/// stopped, or the first capture in an empty project), like the Smart Tempo Adapt.
enum ProjectTempoMode: String, Codable, CaseIterable, Identifiable {
    case keep = "Keep"
    case adapt = "Adapt"
    var id: String { rawValue }
}

/// Settings › Project › Synchronization › General › Sync Mode.
enum SyncMode: String, Codable, CaseIterable, Identifiable {
    case internalClock = "Internal"
    case midiClock = "External MIDI Clock"
    var id: String { rawValue }
}

/// Settings › Project › Synchronization › MIDI Clock › Mode.
enum ClockMode: String, Codable, CaseIterable, Identifiable {
    case pattern = "Pattern"
    case songPositionPointer = "Send Song Position Pointer"
    var id: String { rawValue }
    var footer: String {
        switch self {
        case .pattern:
            return "MIDI clock starts from the beginning every time you press Play, without a song position, for drum machines and sequencers that loop their own patterns."
        case .songPositionPointer:
            return "MIDI clock is sent with SPP, so that clock receivers with their own song structure can follow the playhead position of DAWBREAKER."
        }
    }
}

/// A position as bar · beat · division (16ths) · tick (240 per division), all from 1.
struct BarPosition: Codable, Equatable {
    var bar: Int = 1
    var beat: Int = 1
    var division: Int = 1
    var tick: Int = 1

    static let ticksPerDivision = 240
    static let divisionsPerBeat = 4

    func beats(beatsPerBar: Int) -> Double {
        Double(max(bar, 1) - 1) * Double(max(beatsPerBar, 1))
            + Double(max(beat, 1) - 1)
            + Double(max(division, 1) - 1) / Double(BarPosition.divisionsPerBeat)
            + Double(max(tick, 1) - 1) / Double(BarPosition.ticksPerDivision * BarPosition.divisionsPerBeat)
    }

    /// Keeps every field inside its range (beat within the bar, 1–4 divisions, 1–240 ticks).
    func clamped(beatsPerBar: Int) -> BarPosition {
        BarPosition(bar: min(max(bar, 1), 9999), beat: min(max(beat, 1), max(beatsPerBar, 1)),
                    division: min(max(division, 1), BarPosition.divisionsPerBeat), tick: min(max(tick, 1), BarPosition.ticksPerDivision))
    }
}

/// One row of Synchronization › MIDI: a MIDI destination and what it gets.
struct ClockDestination: Codable, Equatable {
    var clock = false
    var delayMilliseconds: Double = 0
    var pdc = false
}

/// Settings › Project › Synchronization › Sync Pulse: a click track for gear that syncs to
/// pulses on an audio input instead of MIDI.
struct SyncPulse: Codable, Equatable {
    /// 0 = off, 1 = Output 1, 2 = Output 2 …
    var output = 0
    var perBeat: PulseRate = .two
    var milliseconds: Double = 5

    static let millisecondsRange: ClosedRange<Double> = 1...30

    enum PulseRate: Int, Codable, CaseIterable, Identifiable {
        case one = 1, two = 2, four = 4, twentyFour = 24
        var id: Int { rawValue }
        var title: String { rawValue == 1 ? "1 per Beat" : "\(rawValue) per Beat" }
    }

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        output = max(0, (try? c.decodeIfPresent(Int.self, forKey: .output)) ?? 0)
        perBeat = (try? c.decodeIfPresent(PulseRate.self, forKey: .perBeat)) ?? .two
        milliseconds = min(max((try? c.decodeIfPresent(Double.self, forKey: .milliseconds)) ?? 5, SyncPulse.millisecondsRange.lowerBound),
                           SyncPulse.millisecondsRange.upperBound)
    }
}

/// One metronome note event (Bar, Group, Beat, Division).
struct MetronomeEvent: Codable, Equatable {
    var on: Bool
    var note: Int
    var velocity: Int
}

/// Settings › Project › Metronome.
struct MetronomeSettings: Codable, Equatable {
    var bar = MetronomeEvent(on: true, note: 79, velocity: 127)       // G5
    var group = MetronomeEvent(on: true, note: 75, velocity: 119)     // D#5
    var beat = MetronomeEvent(on: true, note: 72, velocity: 112)      // C5
    var division = MetronomeEvent(on: false, note: 36, velocity: 60)  // C2
    /// 0 … 100: dark round click → bright woody tick.
    var tone: Int = 33
    /// 0 … 100: the click's level (81 ≈ −4 dB).
    var volume: Int = 81
    /// Which output pair the click plays on: 0 = Output 1-2, 1 = Output 3-4 …
    var outputPair: Int = 0
    // When the metronome key is on, it clicks (the top bar's metronome menu):
    /// Simple Mode: one sound per beat (the downbeat accented); Group and Division stay silent.
    var simpleMode = false
    /// Click While Recording.
    var clickWhileRecording = true
    /// …only During Count-in: while recording, only the count-in clicks.
    var onlyDuringCountIn = false
    /// Click While Playing (not recording).
    var clickWhilePlaying = true

    init() {}

    // Older projects have no mode keys: they keep the old behaviour (clicks whenever playing).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MetronomeSettings()
        bar = try c.decodeIfPresent(MetronomeEvent.self, forKey: .bar) ?? d.bar
        group = try c.decodeIfPresent(MetronomeEvent.self, forKey: .group) ?? d.group
        beat = try c.decodeIfPresent(MetronomeEvent.self, forKey: .beat) ?? d.beat
        division = try c.decodeIfPresent(MetronomeEvent.self, forKey: .division) ?? d.division
        tone = try c.decodeIfPresent(Int.self, forKey: .tone) ?? d.tone
        volume = try c.decodeIfPresent(Int.self, forKey: .volume) ?? d.volume
        outputPair = try c.decodeIfPresent(Int.self, forKey: .outputPair) ?? d.outputPair
        simpleMode = try c.decodeIfPresent(Bool.self, forKey: .simpleMode) ?? d.simpleMode
        clickWhileRecording = try c.decodeIfPresent(Bool.self, forKey: .clickWhileRecording) ?? d.clickWhileRecording
        onlyDuringCountIn = try c.decodeIfPresent(Bool.self, forKey: .onlyDuringCountIn) ?? d.onlyDuringCountIn
        clickWhilePlaying = try c.decodeIfPresent(Bool.self, forKey: .clickWhilePlaying) ?? d.clickWhilePlaying
    }
}

/// Settings › Project › Tuning › Software Instrument Scale.
enum InstrumentScale: String, Codable, CaseIterable, Identifiable {
    case equalTempered = "Equal Tempered"
    case justMajor = "Just Intonation (Major)"
    case justMinor = "Just Intonation (Minor)"
    case pythagorean = "Pythagorean"
    case meantone = "Meantone (1/4 Comma)"
    case werckmeister = "Werckmeister III"
    case kirnberger = "Kirnberger III"
    var id: String { rawValue }

    /// Each scale degree from the root, in cents (12 values, the root first).
    var cents: [Double] {
        func ratios(_ r: [Double]) -> [Double] { r.map { 1200 * log2($0) } }
        switch self {
        case .equalTempered: return (0..<12).map { Double($0) * 100 }
        case .justMajor: return ratios([1, 16.0 / 15, 9.0 / 8, 6.0 / 5, 5.0 / 4, 4.0 / 3, 45.0 / 32, 3.0 / 2, 8.0 / 5, 5.0 / 3, 9.0 / 5, 15.0 / 8])
        case .justMinor: return ratios([1, 16.0 / 15, 9.0 / 8, 6.0 / 5, 5.0 / 4, 4.0 / 3, 45.0 / 32, 3.0 / 2, 8.0 / 5, 5.0 / 3, 16.0 / 9, 15.0 / 8])
        case .pythagorean: return ratios([1, 256.0 / 243, 9.0 / 8, 32.0 / 27, 81.0 / 64, 4.0 / 3, 729.0 / 512, 3.0 / 2, 128.0 / 81, 27.0 / 16, 16.0 / 9, 243.0 / 128])
        case .meantone: return [0, 76.05, 193.16, 310.26, 386.31, 503.42, 579.47, 696.58, 772.63, 889.74, 1006.84, 1082.89]
        case .werckmeister: return [0, 90.225, 192.18, 294.135, 390.225, 498.045, 588.27, 696.09, 792.18, 888.27, 996.09, 1092.18]
        case .kirnberger: return [0, 90.22, 193.16, 294.13, 386.31, 498.04, 590.22, 696.58, 792.18, 889.74, 996.09, 1088.27]
        }
    }

    /// How far (cents) `pitch` sits from equal temperament with the scale built on `root`.
    func offsetCents(pitch: Int, root: Int) -> Double {
        let degree = ((pitch - root) % 12 + 12) % 12
        return cents[degree] - Double(degree) * 100
    }
}

struct TuningSettings: Codable, Equatable {
    /// −50 … +50 cents around A = 440 Hz.
    var cents: Double = 0
    var scale: InstrumentScale = .equalTempered
    var referenceHz: Double { 440 * pow(2, cents / 1200) }
}

/// Everything under Settings › Project Settings. Saved with the project.
struct ProjectSettings: Codable, Equatable {
    // General
    var onlyLoadNeededPlugins = true
    // Audio
    var sampleRate: SampleRateChoice = .r48000
    // Recording: new projects start with a 1-bar count-in switched on.
    var countIn = CountIn(bars: 1, beats: 0)
    // Flex
    var flexMode: FlexMode = .flexOnSmartTempoOff
    var trimStartOfNewRegions = false
    var projectTempoMode: ProjectTempoMode = .keep
    // Synchronization
    var syncMode: SyncMode = .internalClock
    var clockDestinations: [String: ClockDestination] = [:]
    var clockMode: ClockMode = .songPositionPointer
    var clockStart = BarPosition()
    /// MIDI clock keeps ticking at the tempo while the song is stopped.
    var clockWhileStopped = false
    var syncPulse = SyncPulse()
    /// External MIDI Clock: moves the song against the incoming clock, − earlier, + later (ms).
    var clockOffsetMilliseconds: Double = 0
    static let clockOffsetRange: ClosedRange<Double> = -50...50
    // Metronome
    var metronome = MetronomeSettings()
    // Tuning
    var tuning = TuningSettings()

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProjectSettings()
        onlyLoadNeededPlugins = try c.decodeIfPresent(Bool.self, forKey: .onlyLoadNeededPlugins) ?? d.onlyLoadNeededPlugins
        sampleRate = (try? c.decodeIfPresent(SampleRateChoice.self, forKey: .sampleRate)) ?? d.sampleRate
        countIn = (try? c.decodeIfPresent(CountIn.self, forKey: .countIn)) ?? d.countIn
        flexMode = (try? c.decodeIfPresent(FlexMode.self, forKey: .flexMode)) ?? d.flexMode
        trimStartOfNewRegions = try c.decodeIfPresent(Bool.self, forKey: .trimStartOfNewRegions) ?? d.trimStartOfNewRegions
        projectTempoMode = (try? c.decodeIfPresent(ProjectTempoMode.self, forKey: .projectTempoMode)) ?? d.projectTempoMode
        syncMode = (try? c.decodeIfPresent(SyncMode.self, forKey: .syncMode)) ?? d.syncMode
        clockDestinations = (try? c.decodeIfPresent([String: ClockDestination].self, forKey: .clockDestinations)) ?? [:]
        clockMode = (try? c.decodeIfPresent(ClockMode.self, forKey: .clockMode)) ?? d.clockMode
        clockStart = (try? c.decodeIfPresent(BarPosition.self, forKey: .clockStart)) ?? d.clockStart
        clockWhileStopped = (try? c.decodeIfPresent(Bool.self, forKey: .clockWhileStopped)) ?? d.clockWhileStopped
        syncPulse = (try? c.decodeIfPresent(SyncPulse.self, forKey: .syncPulse)) ?? d.syncPulse
        clockOffsetMilliseconds = min(max((try? c.decodeIfPresent(Double.self, forKey: .clockOffsetMilliseconds)) ?? 0,
                                          ProjectSettings.clockOffsetRange.lowerBound), ProjectSettings.clockOffsetRange.upperBound)
        metronome = (try? c.decodeIfPresent(MetronomeSettings.self, forKey: .metronome)) ?? d.metronome
        tuning = (try? c.decodeIfPresent(TuningSettings.self, forKey: .tuning)) ?? d.tuning
    }
}

// MARK: App settings

enum ClipSpectralMode: String, CaseIterable, Identifiable {
    case classic = "Classic"
    case colorMap = "Color Map"
    case multiband = "Multiband"
    var id: String { rawValue }
}

enum RegionColorMode: String, CaseIterable, Identifiable {
    case individual = "Individual"
    case asTrackColor = "As Track Color"
    var id: String { rawValue }
}

/// Settings › App › View › Track Color: what colour a new track gets. Static: the colour each way
/// of adding a track has always given it. Auto Assign 24 / 96: every new track takes the next
/// shade of a smooth spectrum (`Project.colorNewTracks`), 24 colours apart from one another or
/// 96 close shades.
enum TrackColorMode: String, CaseIterable, Identifiable {
    case fixed = "Static"
    case auto24 = "Auto Assign 24"
    case auto96 = "Auto Assign 96"
    var id: String { rawValue }
    /// Colours in one run of the spectrum; nil = Static.
    var steps: Int? {
        switch self {
        case .fixed: return nil
        case .auto24: return 24
        case .auto96: return 96
        }
    }
}

enum GridPlacement: String, CaseIterable, Identifiable {
    case foreground = "Foreground"
    case background = "Background"
    var id: String { rawValue }
}

/// Settings › App › View › MIDI Data › Display as: how 0…127 values (velocity) read.
enum MIDIValueDisplay: String, CaseIterable, Identifiable {
    case midi1 = "MIDI 1.0"
    case fine = "0.0 - 127.9"
    case percent = "Percent"
    var id: String { rawValue }

    func text(_ value: Double) -> String {
        let v = min(max(value, 0), 127.9)
        switch self {
        case .midi1: return "\(Int(v.rounded(.down)))"
        case .fine: return String(format: "%.1f", v)
        case .percent: return "\(Int((v / 127 * 100).rounded())) %"
        }
    }
    func text(_ value: Int) -> String { text(Double(value)) }
    static var current: MIDIValueDisplay { AppSettings.shared.midiValueDisplay }
}

enum AutomationFollow: String, CaseIterable, Identifiable {
    case never = "Never"
    case always = "Always"
    case ask = "Ask"
    var id: String { rawValue }
}

enum RecordingFileType: String, CaseIterable, Identifiable {
    case wave = "WAVE (BWF)"
    case aiff = "AIFF"
    case caf = "CAF"
    var id: String { rawValue }
    var fileExtension: String {
        switch self {
        case .wave: return "wav"
        case .aiff: return "aif"
        case .caf: return "caf"
        }
    }
}

enum RecordingBitDepth: Int, CaseIterable, Identifiable {
    case b16 = 16, b24 = 24, b32Float = 32
    var id: Int { rawValue }
    var label: String { self == .b32Float ? "32-bit Float" : "\(rawValue)-bit" }
    var isFloat: Bool { self == .b32Float }
    /// AIFF holds integer samples only.
    func available(for type: RecordingFileType) -> Bool { !(isFloat && type == .aiff) }
}

/// Settings › App › Recording › Overlapping MIDI Recordings.
enum MIDIOverlapMode: String, CaseIterable, Identifiable {
    case merge = "Merge"
    case replace = "Replace"
    case newRegion = "New Region"
    /// Cycle on only: each pass is a take, all of them in one take folder (the newest plays).
    case takeFolder = "Create Take Folders"
    var id: String { rawValue }
    /// The choices for Cycle off (a take folder needs cycle passes).
    static var cycleOffCases: [MIDIOverlapMode] { allCases.filter { $0 != .takeFolder } }
    var summary: String {
        switch self {
        case .merge: return "New notes join the region already there."
        case .replace: return "New notes replace the notes they record over."
        case .newRegion: return "Each take (each pass in Cycle) makes its own region."
        case .takeFolder: return "Each cycle pass is a take in one take folder."
        }
    }
}

/// Articulation switches: one app-wide value, or each track's own.
enum ArticulationScope: String, CaseIterable, Identifiable, Codable {
    case global = "Global"
    case perTrack = "Per Track"
    var id: String { rawValue }
}

/// A track's own articulation-switch settings (used when a setting is Per Track).
struct TrackArticulation: Codable, Equatable {
    var midiRemote = false
    /// 0 = all channels, 1…16.
    var channel = 0
    var octaveOffset = 0
    /// The last articulation key picked on this track (sent again before playback), or nil.
    var currentKey: Int? = nil
}

/// What the MIDI input listens for as articulation keys (worked out for the target track).
struct ArticulationRemote: Equatable {
    var on = false
    var channel = 0
    var octaveOffset = 0
    /// The 12 remote keys: C-1 … B-1 moved by the octave offset.
    var lowestNote: Int { min(max(octaveOffset * 12, 0), 116) }
    func isRemoteKey(_ note: Int, channel ch: Int) -> Bool {
        on && note >= lowestNote && note < lowestNote + 12 && (channel == 0 || channel == ch + 1)
    }
}

/// Everything under Settings › App Settings, kept on this iPad for every project.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    /// Settings › App › Audio › Input Gain's range in dB.
    static let inputGainRange: ClosedRange<Double> = -30...30
    /// "+3.0 dB", "0.0 dB", "−12.5 dB".
    static func inputGainText(_ dB: Double) -> String {
        let tenths = Int((dB * 10).rounded())
        if tenths == 0 { return "0.0 dB" }
        return (tenths > 0 ? "+" : "\u{2212}") + String(format: "%.1f dB", Double(abs(tenths)) / 10)
    }
    private let d = UserDefaults.standard
    private static let prefix = "DAWBREAKER.App."

    // General
    @Published var runInBackground: Bool { didSet { save("runInBackground", runInBackground) } }
    @Published var selectRegionsOnTrackSelection: Bool { didSet { save("selectRegionsOnTrackSelection", selectRegionsOnTrackSelection) } }
    @Published var selectTrackOnRegionSelection: Bool { didSet { save("selectTrackOnRegionSelection", selectTrackOnRegionSelection) } }
    /// Get Started (Model/GetStarted.swift): the tour has opened once on this iPad, and the step
    /// it was on when it last closed (Resume picks up there; empty = from the start).
    @Published var getStartedSeen: Bool { didSet { save("getStartedSeen", getStartedSeen) } }
    @Published var getStartedStep: String { didSet { save("getStartedStep", getStartedStep) } }
    /// Sample Files (Model/SampleReference.swift): sounds from Files / a drive / the Library are
    /// played where they live (default), or copied into the project.
    @Published var sampleImportMode: SampleImportMode { didSet { save("sampleImportMode", sampleImportMode.rawValue) } }
    // Audio › Devices
    @Published var autoselectAudioDevices: Bool { didSet { save("autoselectAudioDevices", autoselectAudioDevices) } }
    /// The input port's UID picked while Autoselect is off ("" = the system's choice).
    @Published var preferredInputUID: String { didSet { save("preferredInputUID", preferredInputUID) } }
    /// A Bluetooth headset's mic may be picked as the input. Off: Bluetooth always plays in full
    /// stereo quality (iOS turns playback into call audio while a headset mic is in use).
    @Published var bluetoothHeadsetMic: Bool { didSet { save("bluetoothHeadsetMic", bluetoothHeadsetMic) } }
    /// Built-in microphone: "<data source ID>|<polar pattern raw value>" ("" = system default).
    @Published var microphoneOrientation: String { didSet { save("microphoneOrientation", microphoneOrientation) } }
    /// Settings › App › Audio › Input Gain in dB, −30 … +30 (0 dB = the input as it arrives).
    @Published var inputGainDB: Double { didSet { save("inputGainDB", inputGainDB) } }
    /// Library › a patch's menu › Set as Default for New (Model/AudioTrackInput.swift › PatchDefaults):
    /// what every new audio / software instrument track starts with ("" = nothing).
    @Published var defaultAudioPatch: String { didSet { save("defaultAudioPatch", defaultAudioPatch) } }
    @Published var defaultInstrumentPatch: String { didSet { save("defaultInstrumentPatch", defaultInstrumentPatch) } }
    // Audio › General
    /// Request non-mixing audio focus; opt out for reference audio in other apps.
    @Published var exclusiveAudioFocus: Bool { didSet { save("exclusiveAudioFocus", exclusiveAudioFocus) } }
    @Published var softwareMonitoring: Bool { didSet { save("softwareMonitoring", softwareMonitoring) } }
    /// Control room output only; stored on this device, never inside a song.
    @Published var spaces: SpacesSettings {
        didSet {
            // A brightness drag saves only the small preference record, never a large collection
            // of measured response points on every slider step.
            var preferences = spaces
            preferences.measurements = []
            if let data = try? JSONEncoder().encode(preferences) { save("spaces", data) }
        }
    }
    // Audio › Input Monitoring (Model/InputMonitoring.swift)
    /// Monitor even when the output is the iPad's own speaker (off: monitoring is held there).
    @Published var monitorThroughSpeaker: Bool { didSet { save("monitorThroughSpeaker", monitorThroughSpeaker) } }
    /// The howl detector: a monitored input pinned at full scale mutes monitoring.
    @Published var feedbackProtection: Bool { didSet { save("feedbackProtection", feedbackProtection) } }
    /// Low Latency Mode: live processing for played instruments and monitored audio.
    /// The explicit I/O buffer and plug-in bypass states are unchanged.
    @Published var lowLatencyMode: Bool { didSet { save("lowLatencyMode", lowLatencyMode) } }
    /// Low Latency Mode's limit, ms (default 5).
    /// Plug-in Delay Compensation (Model/DelayCompensation.swift): delay the rest of the mix so
    /// plug-ins with latency (LINEAR PHASE, look-ahead) stay in time.
    @Published var pluginDelayCompensation: Bool { didSet { save("pluginDelayCompensation", pluginDelayCompensation) } }
    /// Render tracks on every CPU core (Engine/RenderWorkers.swift); off = the audio thread alone.
    @Published var useAllCores: Bool { didSet { save("useAllCores", useAllCores) } }
    /// Move takes earlier by the round trip iOS reports.
    @Published var compensateRecordingLatency: Bool { didSet { save("compensateRecordingLatency", compensateRecordingLatency) } }
    /// Extra recording offset, ms (positive = takes land earlier).
    @Published var recordingOffsetMilliseconds: Double { didSet { save("recordingOffsetMilliseconds", recordingOffsetMilliseconds) } }
    // Recording
    @Published var recordingFileType: RecordingFileType { didSet { save("recordingFileType", recordingFileType.rawValue) } }
    @Published var recordingBitDepth: RecordingBitDepth { didSet { save("recordingBitDepth", recordingBitDepth.rawValue) } }
    @Published var overlapCycleOn: MIDIOverlapMode { didSet { save("overlapCycleOn", overlapCycleOn.rawValue) } }
    @Published var overlapCycleOff: MIDIOverlapMode { didSet { save("overlapCycleOff", overlapCycleOff.rawValue) } }
    /// Input Quantize: recorded MIDI note starts land on the main snap (the Tracks area's Snap)
    /// when it is a fixed step, beat or bar value; lengths kept (Model/Snap.swift, InputQuantize).
    @Published var inputQuantize: Bool { didSet { save("inputQuantize", inputQuantize) } }
    /// Flashback Capture MIDI in Stop Mode: notes played while stopped keep their timing (on), or
    /// all land on the playhead one tick long (off).
    @Published var flashbackStopModeTiming: Bool { didSet { save("flashbackStopModeTiming", flashbackStopModeTiming) } }
    /// Record Automation with MIDI Regions: volume, pan and plug-in moves made while MIDI is
    /// recorded (or played and then Flashback Captured) are written as the track's automation.
    @Published var recordAutomationWithMIDIRegions: Bool { didSet { save("recordAutomationWithMIDIRegions", recordAutomationWithMIDIRegions) } }
    /// Chase Notes: on start or locate, notes still held at the playhead are played.
    /// Off keeps the previous 50 ms early-note window.
    @Published var chaseNotes: Bool { didSet { save("chaseNotes", chaseNotes) } }
    // MIDI
    /// Input ports switched off for recording / playing (by display name).
    @Published var disabledMIDIInputs: Set<String> { didSet { save("disabledMIDIInputs", Array(disabledMIDIInputs)) } }
    /// Network MIDI (RTP-MIDI over Wi-Fi): the iPad's network session is on and takes connections.
    /// Off until switched on, so iOS only asks for Local Network access when it is wanted.
    @Published var networkMIDI: Bool { didSet { save("networkMIDI", networkMIDI) } }
    @Published var articulationRemote: Bool { didSet { save("articulationRemote", articulationRemote) } }
    @Published var articulationRemoteScope: ArticulationScope { didSet { save("articulationRemoteScope", articulationRemoteScope.rawValue) } }
    @Published var articulationChannel: Int { didSet { save("articulationChannel", articulationChannel) } }
    @Published var articulationChannelScope: ArticulationScope { didSet { save("articulationChannelScope", articulationChannelScope.rawValue) } }
    @Published var articulationOctave: Int { didSet { save("articulationOctave", articulationOctave) } }
    @Published var articulationOctaveScope: ArticulationScope { didSet { save("articulationOctaveScope", articulationOctaveScope.rawValue) } }
    // Automation
    @Published var moveAutomationWithRegions: AutomationFollow { didSet { save("moveAutomationWithRegions", moveAutomationWithRegions.rawValue) } }
    // View
    @Published var trackColorMode: TrackColorMode { didSet { save("trackColorMode", trackColorMode.rawValue) } }
    @Published var regionColor: RegionColorMode { didSet { save("regionColor", regionColor.rawValue) } }
    @Published var gridPlacement: GridPlacement { didSet { save("gridPlacement", gridPlacement.rawValue) } }
    @Published var midiValueDisplay: MIDIValueDisplay { didSet { save("midiValueDisplay", midiValueDisplay.rawValue) } }
    // View › Cursor (Model/CursorRules.swift, UI/CursorEngine.swift)
    @Published var cursorMode: CursorMode { didSet { save("cursorMode.v2", cursorMode.rawValue) } }
    @Published var cursorStyle: CursorStyle { didSet { save("cursorStyle", cursorStyle.rawValue) } }
    @Published var cursorTransitions: Bool { didSet { save("cursorTransitions", cursorTransitions) } }
    @Published var contextualToolSwitching: Bool { didSet { save("contextualToolSwitching", contextualToolSwitching) } }
    // View › Mouse: the right button (RightClickRule, Model/CursorRules.swift).
    @Published var rightClickMode: RightClickMode { didSet { save("rightClickMode", rightClickMode.rawValue) } }
    @Published var rightClickTracksTool: EditTool { didSet { save("rightClickTracksTool", rightClickTracksTool.rawValue) } }
    @Published var rightClickRollTool: EditTool { didSet { save("rightClickRollTool", rightClickRollTool.rawValue) } }
    @Published var rightClickAudioTool: EditTool { didSet { save("rightClickAudioTool", rightClickAudioTool.rawValue) } }
    /// A live readout of where ⌘ goes on this iPad (UI/CmdReadout.swift): off by default.
    @Published var cmdReadout: Bool { didSet { save("cmdReadout", cmdReadout); CmdReadout.shared.on = cmdReadout } }
    /// Settings › General › Smoothness › Lag Finder (UI/LagFinder.swift): off by default.
    @Published var lagFinder: Bool { didSet { save("lagFinder", lagFinder) } }
    /// Settings › App › View › Help Tags (UI/HelpTip.swift): a key's help shows while the pointer
    /// rests on it. On by default; the ? keys work either way.
    @Published var helpTags: Bool { didSet { save("helpTags", helpTags) } }
    /// Settings › App › View › Audio Edits (Model/ClipZeroCrossing.swift): off by default.
    @Published var snapToZeroCrossings: Bool { didSet { save("snapToZeroCrossings", snapToZeroCrossings) } }
    // Export (Export Mix window, the Projects deck's DUB): WAV 24-bit at the project rate by default.
    @Published var exportOptions: ExportOptions {
        didSet { if let data = try? JSONEncoder().encode(exportOptions) { save("exportOptions", data) } }
    }
    /// Settings › View › Automatic Crossfades: milliseconds, 0 = Off (Model/Crossfades.swift › AutoCrossfade).
    @Published var autoCrossfadeMs: Double { didSet { save("autoCrossfadeMs", autoCrossfadeMs) } }
    /// Settings › Keyboard Shortcuts: keys changed on this iPad, by shortcut name (Model/ShortcutBindings.swift).
    @Published var shortcutOverrides: [String: KeyChord] {
        didSet { if let data = try? JSONEncoder().encode(shortcutOverrides) { save("shortcutOverrides", data) } }
    }
    /// Export Mix's extras: stems, mix versions, more formats (Model/ExportSet.swift).
    @Published var exportSet: ExportSetOptions {
        didSet { if let data = try? JSONEncoder().encode(exportSet) { save("exportSet", data) } }
    }
    // Immersive (Model/Immersive.swift): what an immersive mix is heard on, AirPods head tracking
    // for the binaural render, and the immersive export's choices.
    @Published var immersiveMonitor: ImmersiveMonitor { didSet { save("immersiveMonitor", immersiveMonitor.rawValue) } }
    @Published var immersiveHeadTracking: Bool { didSet { save("immersiveHeadTracking", immersiveHeadTracking) } }
    @Published var immersiveExport: ImmersiveExportOptions {
        didSet { if let data = try? JSONEncoder().encode(immersiveExport) { save("immersiveExport", data) } }
    }
    /// Chord Assist (Model/ChordAssistSuggest.swift): the piano roll's Next Chord bubble.
    @Published var chordAssist: ChordAssistOptions {
        didSet { if let data = try? JSONEncoder().encode(chordAssist) { save("chordAssist", data) } }
    }

    private init() {
        let d = UserDefaults.standard
        func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: AppSettings.prefix + k) as? Bool ?? def }
        func int(_ k: String, _ def: Int) -> Int { d.object(forKey: AppSettings.prefix + k) as? Int ?? def }
        func double(_ k: String, _ def: Double) -> Double { d.object(forKey: AppSettings.prefix + k) as? Double ?? def }
        func string(_ k: String, _ def: String) -> String { d.string(forKey: AppSettings.prefix + k) ?? def }
        runInBackground = bool("runInBackground", true)
        selectRegionsOnTrackSelection = bool("selectRegionsOnTrackSelection", true)
        selectTrackOnRegionSelection = bool("selectTrackOnRegionSelection", false)
        getStartedSeen = bool("getStartedSeen", false)
        getStartedStep = string("getStartedStep", "")
        sampleImportMode = SampleImportMode(rawValue: string("sampleImportMode", "")) ?? .standard
        autoselectAudioDevices = bool("autoselectAudioDevices", true)
        bluetoothHeadsetMic = bool("bluetoothHeadsetMic", false)
        preferredInputUID = string("preferredInputUID", "")
        microphoneOrientation = string("microphoneOrientation", "")
        inputGainDB = min(max(double("inputGainDB", 0), Self.inputGainRange.lowerBound), Self.inputGainRange.upperBound)
        defaultAudioPatch = string("defaultAudioPatch", "")
        defaultInstrumentPatch = string("defaultInstrumentPatch", "")
        exclusiveAudioFocus = bool("exclusiveAudioFocus", true)
        softwareMonitoring = bool("softwareMonitoring", true)
        var loadedSpaces = (d.data(forKey: AppSettings.prefix + "spaces"))
            .flatMap { try? JSONDecoder().decode(SpacesSettings.self, from: $0) } ?? SpacesSettings()
        loadedSpaces.measurements = (d.data(forKey: AppSettings.prefix + "spacesMeasurements"))
            .flatMap { try? JSONDecoder().decode([SpacesMeasurement].self, from: $0) } ?? loadedSpaces.measurements
        spaces = loadedSpaces
        monitorThroughSpeaker = bool("monitorThroughSpeaker", false)
        feedbackProtection = bool("feedbackProtection", true)
        lowLatencyMode = bool("lowLatencyMode", false)
        pluginDelayCompensation = bool("pluginDelayCompensation", true)
        useAllCores = bool("useAllCores", true)
        compensateRecordingLatency = bool("compensateRecordingLatency", true)
        recordingOffsetMilliseconds = min(max(double("recordingOffsetMilliseconds", 0), -200), 200)
        recordingFileType = RecordingFileType(rawValue: string("recordingFileType", "")) ?? .wave
        recordingBitDepth = RecordingBitDepth(rawValue: int("recordingBitDepth", 24)) ?? .b24
        overlapCycleOn = MIDIOverlapMode(rawValue: string("overlapCycleOn", "")) ?? .merge
        overlapCycleOff = MIDIOverlapMode(rawValue: string("overlapCycleOff", "")).flatMap { $0 == .takeFolder ? nil : $0 } ?? .merge
        inputQuantize = bool("inputQuantize", false)
        flashbackStopModeTiming = bool("flashbackStopModeTiming", true)
        recordAutomationWithMIDIRegions = bool("recordAutomationWithMIDIRegions", false)
        chaseNotes = bool("chaseNotes", true)
        disabledMIDIInputs = Set(d.stringArray(forKey: AppSettings.prefix + "disabledMIDIInputs") ?? [])
        networkMIDI = bool("networkMIDI", false)
        articulationRemote = bool("articulationRemote", false)
        articulationRemoteScope = ArticulationScope(rawValue: string("articulationRemoteScope", "")) ?? .global
        articulationChannel = min(max(int("articulationChannel", 0), 0), 16)
        articulationChannelScope = ArticulationScope(rawValue: string("articulationChannelScope", "")) ?? .global
        articulationOctave = min(max(int("articulationOctave", 0), 0), 9)
        articulationOctaveScope = ArticulationScope(rawValue: string("articulationOctaveScope", "")) ?? .perTrack
        moveAutomationWithRegions = AutomationFollow(rawValue: string("moveAutomationWithRegions", "")) ?? .always
        trackColorMode = TrackColorMode(rawValue: string("trackColorMode", "")) ?? .fixed
        regionColor = RegionColorMode(rawValue: string("regionColor", "")) ?? .asTrackColor
        gridPlacement = GridPlacement(rawValue: string("gridPlacement", "")) ?? .background
        midiValueDisplay = MIDIValueDisplay(rawValue: string("midiValueDisplay", "")) ?? .midi1
        cursorMode = CursorMode(rawValue: string("cursorMode.v2", "")) ?? .intelligent
        cursorStyle = CursorStyle(rawValue: string("cursorStyle", "")) ?? .standard
        cursorTransitions = bool("cursorTransitions", true)
        contextualToolSwitching = bool("contextualToolSwitching", true)
        cmdReadout = bool("cmdReadout", false)
        rightClickMode = RightClickMode(rawValue: string("rightClickMode", "")) ?? .contextMenu
        func rightTool(_ k: String, _ w: ToolWindow) -> EditTool {
            EditTool(rawValue: string(k, "")).flatMap { w.pieTools.contains($0) ? $0 : nil } ?? RightClickRule.defaultTool(w)
        }
        rightClickTracksTool = rightTool("rightClickTracksTool", .tracks)
        rightClickRollTool = rightTool("rightClickRollTool", .pianoRoll)
        rightClickAudioTool = rightTool("rightClickAudioTool", .audioEditor)
        lagFinder = bool("lagFinder", false)
        snapToZeroCrossings = bool("snapToZeroCrossings", false)
        helpTags = bool("helpTags", true)
        exportOptions = (d.data(forKey: AppSettings.prefix + "exportOptions")).flatMap { try? JSONDecoder().decode(ExportOptions.self, from: $0) } ?? ExportOptions()
        autoCrossfadeMs = min(max(double("autoCrossfadeMs", 0), 0), 50)
        shortcutOverrides = (d.data(forKey: AppSettings.prefix + "shortcutOverrides")).flatMap { try? JSONDecoder().decode([String: KeyChord].self, from: $0) } ?? [:]
        exportSet = (d.data(forKey: AppSettings.prefix + "exportSet")).flatMap { try? JSONDecoder().decode(ExportSetOptions.self, from: $0) } ?? ExportSetOptions()
        immersiveMonitor = ImmersiveMonitor(rawValue: string("immersiveMonitor", "")) ?? .binaural
        immersiveHeadTracking = bool("immersiveHeadTracking", false)
        immersiveExport = (d.data(forKey: AppSettings.prefix + "immersiveExport")).flatMap { try? JSONDecoder().decode(ImmersiveExportOptions.self, from: $0) } ?? ImmersiveExportOptions()
        chordAssist = (d.data(forKey: AppSettings.prefix + "chordAssist")).flatMap { try? JSONDecoder().decode(ChordAssistOptions.self, from: $0) } ?? ChordAssistOptions()
        if d.data(forKey: AppSettings.prefix + "spacesMeasurements") == nil && !spaces.measurements.isEmpty {
            persistSpacesMeasurements()
        }
    }

    private func save(_ key: String, _ value: Any) { d.set(value, forKey: AppSettings.prefix + key) }

    /// Window `w`'s right-click tool (View › Mouse).
    func rightClickTool(_ w: ToolWindow) -> EditTool {
        switch w {
        case .tracks: return rightClickTracksTool
        case .pianoRoll: return rightClickRollTool
        case .audioEditor: return rightClickAudioTool
        }
    }
    func setRightClickTool(_ t: EditTool, window w: ToolWindow) {
        guard w.pieTools.contains(t) else { return }
        switch w {
        case .tracks: rightClickTracksTool = t
        case .pianoRoll: rightClickRollTool = t
        case .audioEditor: rightClickAudioTool = t
        }
    }

    /// Called only after importing or deleting a Spaces measurement, not on every control move.
    func persistSpacesMeasurements() {
        if let data = try? JSONEncoder().encode(spaces.measurements) { save("spacesMeasurements", data) }
    }

    /// The articulation remote for a track: each setting from the app or the track, per its scope.
    func remote(for track: Track?) -> ArticulationRemote {
        let own = track?.articulation ?? TrackArticulation()
        return ArticulationRemote(
            on: articulationRemoteScope == .global ? articulationRemote : own.midiRemote,
            channel: articulationChannelScope == .global ? articulationChannel : own.channel,
            octaveOffset: articulationOctaveScope == .global ? articulationOctave : own.octaveOffset)
    }
}
