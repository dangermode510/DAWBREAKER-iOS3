// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The project
//
// Plain value types, Codable, versioned. This is what a .dawbreaker file contains and what
// undo snapshots. The engine never reads these directly: `AudioEngine.apply(project)` turns
// a project into a realtime graph. Keep every rule about what a valid project is in here
// (eight slots per track, stable instance IDs...) so the UI, the file loader and the self-test
// all agree.

struct Project: Codable, Equatable {
    /// Bump when the on-disk shape changes, and add a migration in `ProjectStore`.
    static let currentFormatVersion = 2

    var formatVersion: Int = Project.currentFormatVersion
    var id: UUID = UUID()
    var name: String = "Untitled"
    var tempo: Double = 120
    var timeSignature: TimeSignature = TimeSignature()
    var key: MusicalKey = MusicalKey()
    /// Every track, as it is drawn: a track added, pasted, duplicated or opened takes the
    /// shared height (`laneHeight`) here, the one place, so no track type is sized apart.
    var tracks: [Track] = [] { didSet { stampLaneHeights() } }
    /// The one height of every track header and lane in the Tracks area (LaneHeights,
    /// Model/Timeline.swift): a vertical zoom changes it, every row follows.
    var laneHeight: Double = LaneHeights.standard { didSet { stampLaneHeights() } }
    var buses: [Track] = []
    var master: Track = Track(name: "MASTER", kind: .master)
    var transport: TransportState = TransportState()
    var monitorLevel: Double = 0.9
    /// Imported audio files: in ProjectStore.audioFolder, or referenced where they live (AudioClip.source).
    var audioClips: [AudioClip] = []
    /// The song's length in whole bars: the Song End marker sits on the bar after it (bar 129 in
    /// a new song). Dragged in the ruler; moves out when clips land past it (Model/SongEnd.swift).
    var lengthBars: Int = SongEnd.defaultBars
    /// Saved with the Song End marker (false only while reading a song from before it, whose
    /// length was never set by hand: it opens at least the default length).
    var songEndMarked = true
    /// The song's end in beats (lengthBars whole bars).
    var songEndBeats: Double { SongEnd.beats(bars: lengthBars, beatsPerBar: timeSignature.beatsPerBar) }
    /// Settings › Project Settings (Model/Settings.swift): saved with the song.
    var settings: ProjectSettings = ProjectSettings()
    /// Immersive mixing (Model/Immersive.swift): off = a stereo mix.
    var immersive: ImmersiveMix = ImmersiveMix()
    /// Learn MIDI (⌘L): controllers assigned to this project's tracks and plug-ins
    /// (Model/MIDILearn.swift). Transport assignments are kept app-wide instead.
    var midiAssignments: [MIDIAssignment] = []
    /// Piano roll ghost notes: tracks whose notes are NOT drawn behind the edited region
    /// (Model/GhostNotes.swift). Empty = every MIDI track shows.
    var ghostHiddenTrackIDs: Set<UUID> = []
    /// Every track's open windows and where they were left (Model/TrackWindows.swift). A view
    /// choice saved with the song, never an undo step.
    var windows: TrackWindows = TrackWindows()
    /// Song Transpose (global transposition, Settings › Project › Tuning): semitones every
    /// MIDI track plays at, except tracks with No Transpose and Step Sequencer rows
    /// (Model/TrackPlayback.swift). An undo step.
    var songTranspose: Int = 0
    /// Master Pitch: independent from legacy MIDI-only Song Transpose. The absolute semitone
    /// offset to this project's non-drum sources; old songs open at zero.
    var masterPitchSemitones: Int = 0
    /// Quick Track cards whose controls were picked by hand, by plug-in (Model/PluginControls.swift).
    /// View state like `windows`: saved with the song, never an undo step.
    var quickControls: QuickControlPicks = QuickControlPicks()
    /// Where the song was left: zoom, scroll, playhead, focus, lanes shown, panes
    /// (Model/ProjectRecall.swift). nil = never captured (songs saved before 2026-11-11).
    var view: ProjectViewState? = nil
    /// Pattern Mode or Song Mode (Model/PlaybackModes.swift): what the transport plays. An undo
    /// step, saved with the song; songs from before 2026-11-14 open in Song Mode.
    var playbackMode: PlaybackMode = .song
    /// The step sequencer whose window is showing (Model/PlaybackModes.swift): its lanes play in
    /// Pattern Mode by themselves while the rest of the song stays in Song Mode. View state, set
    /// by the Session as windows show and hide (`followSequencerWindow`); never an undo step.
    var patternFocusID: UUID? = nil
    /// Track Color › Auto Assign (Settings › App › View): how many new tracks have taken a
    /// spectrum colour in this song, so the next one takes the shade after. An undo step with the
    /// tracks it coloured.
    var colorStep: Int = 0
    /// Mixer groups with their links and VCA faders, and saved mixes (Model/MixGroups.swift).
    /// Undo steps, saved with the song.
    var mixGroups: [MixGroup] = []
    var mixSnapshots: [MixSnapshot] = []
    /// MIDI timing and accent templates extracted from clips. Stored with the song, undoable.
    var groovePool: [GrooveTemplate] = []
    /// Named points in the arrangement, saved and undoable.
    var arrangementMarkers: [ArrangementMarker] = []
    /// Global harmonic guide, independent of individual MIDI or detected audio chords.
    var chordTrack: [ChordTrackEvent] = []

    /// Auto Assign: every track in `self` that `before` did not have takes the next shade of a
    /// run over `steps` colours (24 or 96), in track order. nil (Static) leaves their colours.
    mutating func colorNewTracks(since before: Project, steps: Int?) {
        guard let steps, !tracks.isEmpty else { return }
        let old = Set(before.tracks.map(\.id))
        for i in tracks.indices where !old.contains(tracks[i].id) {
            tracks[i].color = TrackColor.autoAssigned(step: colorStep, of: steps)
            colorStep += 1
        }
    }

    static func new(name: String = "Untitled") -> Project {
        var p = Project()
        p.name = name
        // A fresh project opens with no tracks: add one with +, or drop an instrument from the Browser.
        p.tracks = []
        // Two aux returns to start, like the approved mixer: SEND 1 and SEND 2 (racks empty).
        p.buses = [Track(name: "SEND 1", kind: .bus), Track(name: "SEND 2", kind: .bus)]
        p.buses[0].color = .violet; p.buses[1].color = .teal
        return p
    }

    /// Every channel the mixer shows, in strip order: tracks, buses, master.
    var allChannels: [Track] { tracks + buses + [master] }

    func track(_ id: UUID) -> Track? {
        if master.id == id { return master }
        if let t = tracks.first(where: { $0.id == id }) { return t }
        return buses.first(where: { $0.id == id })
    }

    /// Edit one channel wherever it lives.
    mutating func update(_ id: UUID, _ edit: (inout Track) -> Void) {
        if master.id == id { edit(&master); return }
        if let i = tracks.firstIndex(where: { $0.id == id }) { edit(&tracks[i]); return }
        if let i = buses.firstIndex(where: { $0.id == id }) { edit(&buses[i]) }
    }
}

/// A track's colour (and a clip's own colour): one of the eight named colours, or a shade of
/// the 96-step spectrum that Settings › App › View › Track Color › Auto Assign hands to new
/// tracks (`Project.colorNewTracks`; the shades are drawn from Model/TrackSpectrum.swift).
/// Saved as one string: the name, or "spectrum-N".
enum TrackColor: Hashable, Codable {
    case amber, blue, green, red, violet, teal, orange, grey
    /// Shade `n` of the spectrum, 0 ..< `spectrumSteps`: red, orange, yellow, green, cyan,
    /// blue, violet, magenta and back toward red, every shade as light as the next.
    case spectrum(Int)

    /// The named colours, in menu order (the spectrum shades are never listed one by one).
    static let allCases: [TrackColor] = [.amber, .blue, .green, .red, .violet, .teal, .orange, .grey]
    /// Shades in the full spectrum (Auto Assign 96 steps through every one; Auto Assign 24
    /// through every fourth).
    static let spectrumSteps = 96

    /// The shade `step` of an Auto Assign run over `steps` colours (24 or 96): the run wraps
    /// back to red after its last colour.
    static func autoAssigned(step: Int, of steps: Int) -> TrackColor {
        let steps = min(max(steps, 1), spectrumSteps)
        let k = ((step % steps) + steps) % steps
        return .spectrum(k * spectrumSteps / steps)
    }

    var rawValue: String {
        switch self {
        case .amber: return "amber"
        case .blue: return "blue"
        case .green: return "green"
        case .red: return "red"
        case .violet: return "violet"
        case .teal: return "teal"
        case .orange: return "orange"
        case .grey: return "grey"
        case .spectrum(let n): return "spectrum-\(n)"
        }
    }

    init?(rawValue: String) {
        if let named = TrackColor.allCases.first(where: { $0.rawValue == rawValue }) { self = named; return }
        guard rawValue.hasPrefix("spectrum-"), let n = Int(rawValue.dropFirst("spectrum-".count)),
              (0..<TrackColor.spectrumSteps).contains(n) else { return nil }
        self = .spectrum(n)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let raw = try c.decode(String.self)
        guard let color = TrackColor(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unknown track colour \(raw)")
        }
        self = color
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

struct TimeSignature: Codable, Equatable {
    var beatsPerBar: Int = 4
    var beatUnit: Int = 4
}

struct MusicalKey: Codable, Equatable {
    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    var root: Int = 2      // D
    var minor: Bool = true
    /// Which scale (Model/Scales.swift); nil = Major / Natural Minor from `minor` (older projects).
    var scaleID: String? = nil
    /// Scale Lock: live notes from MIDI keyboards, the typing keyboard and the Play Surface snap
    /// to the key, and the piano roll's notes snap to it too: drawn, moved and pasted notes, and
    /// every note in the project's melodic MIDI regions when Scale Lock turns on or the key /
    /// scale changes while it is on (Step Sequencer lanes are never re-pitched by a key change;
    /// their notes snap only when the piano roll puts them down or moves them). See
    /// `Session.snapRegionsToKey`, `Session.scaleLockMask`.
    var scaleLock: Bool = false
    /// Scale Lock › Map to Whites: the white keys play the scale in order, black keys are silent.
    var mapToWhites: Bool = false
    /// Scale Lock › Reject Out: live notes outside the scale are dropped (not played, not
    /// recorded) instead of snapped into the key.
    var rejectOut: Bool = false
    var label: String { "\(MusicalKey.noteNames[max(0, min(11, root))]) \(scaleID == nil ? (minor ? "MIN" : "MAJ") : scale.shortName)" }
}

struct TransportState: Codable, Equatable {
    var loopEnabled: Bool = false
    var loopStartBeats: Double = 0
    var loopEndBeats: Double = 16
    /// Label Punch (the Cycle key's menu): takes only write between the red punch locators,
    /// which are separate from the cycle (Model/PunchRecording.swift).
    var punchEnabled: Bool = false
    var punchInBeats: Double = PunchRange.defaultIn
    var punchOutBeats: Double = PunchRange.defaultOut
    /// The punch ruler's Run-Up: bars played before punch in when a take starts with Cycle off
    /// (0 = from the playhead). Model/PunchRecording.swift › PunchRunUp.
    var punchRunUpBars: Int = PunchRunUp.defaultBars
}

// MARK: - A track / channel

enum TrackKind: String, Codable {
    case audio, midi, bus, master

    /// MIDI FX and an instrument go on software instrument (MIDI) tracks only. An audio track
    /// holds Audio FX only (Model/AudioTrackInput.swift); buses and the master too.
    var takesInstrument: Bool { self == .midi }
    /// An audio or software instrument track (plays regions, records, freezes); not an aux or the master.
    var isTrack: Bool { self == .audio || self == .midi }
}

enum MonitorMode: String, Codable, CaseIterable {
    case auto = "AUTO", on = "ON", off = "OFF"

    /// Menus: "Auto (while armed)", "On", "Off".
    var title: String {
        switch self {
        case .auto: return "Auto (While Armed)"
        case .on: return "On"
        case .off: return "Off"
        }
    }
}

struct Track: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var kind: TrackKind
    /// Input trim, dB. In the inspector (tap the name): the approved strip has no trim knob.
    var inputTrimDecibels: Double = 0
    var pan: Double = 0                 // -1 … 1
    var faderDecibels: Double = 0       // -inf … +6 ; -inf is stored as -120
    var mute = false
    var solo = false
    /// Solo Safe: the channel keeps sounding while other channels are soloed (an effect return,
    /// a click). Its own Solo still works. Project.soloedChannels() adds it and its path.
    var soloSafe = false
    var recordArmed = false
    var monitor: MonitorMode = .auto
    /// Audio tracks: the Input, which side(s) of the device input the track hears and records
    /// (Model/AudioTrackInput.swift).
    var audioInput: InputChannels = .stereo
    var sendLevels: [Double] = [0, 0, 0] // 0…1 linear, one per send bus (index = bus order)
    /// Where each send taps the channel strip, index = bus order like `sendLevels` (
    /// send modes, Model/SendModes.swift). Missing = Post Pan (what POST always was).
    var sendModes: [SendMode] = []
    /// Quick Track › Sends: which aux each Send slot feeds, in order (Send 1, Send 2 …), by bus
    /// index. The level lives in `sendLevels[bus]`, so the mixer's send knobs stay the same.
    var sendSlots: [Int] = []
    /// Green slots: MIDI processors, before the instrument.
    var midiRack: MidiRack = MidiRack()
    /// The instrument (software instrument tracks). nil on audio tracks and buses.
    var instrument: InstrumentSlot? = nil
    /// Blue slots: the eight audio inserts, after the instrument / recording.
    var rack: Rack = Rack()
    /// The track's regions on the Tracks Area (ARRANGE).
    var regions: [Region] = []
    /// Lane height on the Tracks Area, points: always the project's shared height
    /// (`Project.laneHeight`, set by the project; a vertical zoom changes it for every track).
    var laneHeight: Double = LaneHeights.standard
    var color: TrackColor = .amber
    /// Change Icon: an SF Symbol shown in place of the ♫ in the track header (nil = the default).
    var icon: String? = nil
    /// Freeze: the track's render, played instead of what it holds (Model/TrackFreeze.swift).
    /// nil = not frozen.
    var frozenClipID: UUID? = nil
    /// Track Inspector › Freeze Mode: Pre Fader (instrument and every plug-in rendered) or
    /// Source Only (the source alone; the Audio FX keep running on the render).
    var freezeMode: FreezeMode = .preFader
    /// Commit Through This Effect (an Audio FX slot's menu, Model/TrackFreeze.swift): the Audio FX
    /// instance the freeze renders through; the Audio FX after it stay live. nil = Freeze Mode.
    var freezeThrough: UUID? = nil
    /// Automation lanes and the track's mode (OFF / READ / LATCH).
    var automation: [AutomationLane] = []
    var automationMode: AutomationMode = .read
    /// Modulation sources and routes (Model/Modulation.swift).
    var modulation = ModRack()
    /// Built-in console channel settings (DESK parameter IDs); empty = neutral.
    var console: ParameterValues = [:]
    /// Labelled TEST SIGNAL (design-preview only, off by default): a sine so the signal path
    /// and the rack can be heard before recording exists. Never on for a saved production mix;
    /// the inspector shows it as TEST SIGNAL in amber while active.
    var testSignal: TestSignal? = nil
    /// Settings › App › MIDI › Articulation Switches, when a setting is Per Track (nil = defaults).
    var articulation: TrackArticulation? = nil
    /// Track stacks (Model/TrackStacks.swift). On a stack's main track: Folder or Summing.
    /// The main is a `.bus` channel in `tracks`, followed by its subtracks.
    var stackKind: TrackStackKind? = nil
    /// On a subtrack: the stack's main track.
    var stackParentID: UUID? = nil
    /// On a stack's main track: its subtracks are hidden in the Tracks area.
    var stackCollapsed = false
    /// Routing (Model/TrackRouting.swift): the Fader window's Options menu.
    /// Output: Stereo Output (default / by hand), Bus n, or none.
    var output: TrackOutput = .automatic
    /// Pan Options: Balance (the original pan law) or Stereo Pan.
    var panMode: PanMode = .balance
    /// Stereo Pan's spread, 0 (mono at the pan position) … 1 (full width).
    var stereoWidth: Double = 1
    /// Step sequencer (Model/Session+BeatSequencer.swift): on its main, the pattern's length,
    /// place, swing, humanize, kit and pattern. The steps themselves are the lanes' region notes.
    var sequencer: BeatSequencer? = nil
    /// On a step sequencer's lane: its kit pad and sound name (Model/BeatGrid.swift).
    var seqLane: BeatLane? = nil
    /// Immersive projects: where this channel sits in the room, Bed or Object (Model/Immersive.swift).
    var immersive: ImmersivePlacement = ImmersivePlacement()
    /// Track Inspector › Internal MIDI In (MIDI tracks): the track whose MIDI this one plays
    /// instead of the keyboards' (Model/InternalMIDI.swift). nil = Off.
    var internalMidiIn: UUID? = nil
    /// Track Inspector › MIDI Out Channel (MIDI tracks): 1–16, nil = All (unchanged).
    var midiOutChannel: Int? = nil
    /// Track Inspector › MIDI Input (MIDI tracks): the one keyboard / controller this track takes,
    /// by its CoreMIDI display name; nil = All (Model/MIDIInputRouting.swift).
    var midiInputDevice: String? = nil
    /// Track Inspector › MIDI In Channel (MIDI tracks): 1–16, nil = All.
    var midiInputChannel: Int? = nil
    /// Track On/Off (the header's power light, Model/TrackPower.swift): off = silent, nothing of
    /// it runs and its plug-ins are unloaded (kept in the project).
    var trackOff = false
    /// Track Inspector › Transpose, Velocity, Key Limit, Velocity Limit, Delay, No Transpose,
    /// No Reset (MIDI tracks, Model/TrackPlayback.swift): how the notes play, not the notes.
    var playback = TrackPlayback()
    init(name: String, kind: TrackKind) {
        self.name = name
        self.kind = kind
        // A new channel strip's built-in legacy DESK console starts powered off; the
        // strip's power key turns it on (Model/ChannelConsole.swift). Saved projects keep what
        // they had. The master has no power key, so it is left as it always was.
        if kind != .master { self.console = ChannelConsole.newChannel }
    }

    /// MIDI FX and an instrument: software instrument tracks only (`TrackKind.takesInstrument`).
    var supportsInstrument: Bool { kind.takesInstrument }
}

struct TestSignal: Codable, Equatable {
    var frequencyHz: Double = 220
    var levelDecibels: Double = -18
}

// MARK: - The rack: eight Efx Rack bays, then as many Audio FX as the channel needs

struct Rack: Codable, Equatable {
    // Two zones in one array, so every lookup by instance (parameters, presets, automation,
    // plug-in state) finds a module wherever it sits:
    //   0..<8   the Efx Rack: plug-ins with a 500-series face only (the Danger Audio modules,
    //           Red Clip's 500-series panel). Eight bays: the one fixed limit.
    //   8...    Audio FX: regular audio plug-ins (AUv3 effects, any stock plug-in without a
    //           500-series face). No limit: a new slot is added whenever they are all taken.
    // A channel plays its Audio FX first, then the Efx Rack; Route Effects Rack before Audio FX
    // (`efxRackFirst`, per channel) swaps the two blocks. Only the order changes: every plug-in
    // keeps its slot, its state and its place inside its own block.
    static let slotCount = 8                       // Efx Rack bays (what RACK n/8 counts)
    /// Audio FX slots a new channel starts with (more are added as they fill).
    static let quickCount = 8
    static let totalSlots = slotCount + quickCount
    static let efxRange = 0..<slotCount
    /// The Audio FX zone of a rack with `count` slots: everything after the bays.
    static func quickRange(count: Int) -> Range<Int> { slotCount..<max(slotCount, count) }
    var quickRange: Range<Int> { Rack.quickRange(count: slots.count) }
    /// Slot indices in the order the audio passes through them.
    var processingOrder: [Int] { Rack.processingOrder(count: slots.count, efxRackFirst: efxRackFirst) }
    /// Audio FX then the Efx Rack, or the Efx Rack then Audio FX.
    static func processingOrder(count: Int, efxRackFirst: Bool) -> [Int] {
        efxRackFirst ? Array(efxRange) + Array(quickRange(count: count))
                     : Array(quickRange(count: count)) + Array(efxRange)
    }

    enum Zone { case quick, efx }
    func range(_ zone: Zone) -> Range<Int> { zone == .quick ? quickRange : Rack.efxRange }
    /// Where a plug-in lives: 500-series faces in the Efx Rack, every other audio plug-in in
    /// Quick Track Audio FX.
    static func zone(for source: PluginSource) -> Zone {
        if source.internalTypeID == RedClipStock.descriptor.typeID { return .quick }
        return isSeries500(source) ? .efx : .quick
    }

    /// Stock plug-ins that are drawn as a 500-series panel in the rack. Console E is not one: it
    /// is an optional stock Audio FX insert, never an Efx Rack bay.
    static let series500StockTypeIDs: Set<String> = [RedClipStock.descriptor.typeID]

    /// The rule (2026-11-05): a plug-in is a 500-series plug-in only if it has a
    /// 500-series style face. The Danger Audio modules (every `EffectCatalog` entry, drawn by
    /// `ModuleFace500`) and Red Clip's panel are; AUv3s and any stock plug-in
    /// drawn in its own window are regular audio plug-ins for Quick Track Audio FX.
    static func isSeries500(_ source: PluginSource) -> Bool {
        guard let id = source.internalTypeID else { return false }
        return EffectCatalog.descriptor(for: id) != nil || series500StockTypeIDs.contains(id)
    }
    static func zone(ofIndex i: Int) -> Zone { i >= slotCount ? .quick : .efx }

    /// Eight bays, then the Audio FX (at least eight positions, nil = empty; grows as they fill).
    var slots: [RackSlot?] = Array(repeating: nil, count: Rack.totalSlots)
    // An explicitly added empty rack is saved; populated legacy racks count as installed.
    var series500Installed = false
    var hasSeries500: Bool { series500Installed || loadedCount > 0 }
    var chainBypassed = true               // new Efx Racks start OFF; ordinary Audio FX are unaffected
    func bypassesSlot(at index: Int) -> Bool { chainBypassed && Rack.efxRange.contains(index) }
    var chainPresetName: String = "DEFAULT"
    /// Route Effects Rack before Audio FX: the eight bays play before the Audio FX (off = after).
    var efxRackFirst = false

    /// Efx Rack (500-series) counts, as on every RACK n/8 key.
    var loadedCount: Int { efxLoaded.count }
    var isFull: Bool { loadedCount >= Rack.slotCount }
    var firstEmptyIndex: Int? { firstEmptyIndex(in: .efx) }
    /// Every loaded module, both zones (automation targets, live values).
    var loaded: [RackSlot] { slots.compactMap { $0 } }
    var efxLoaded: [RackSlot] { Rack.efxRange.compactMap { slots.indices.contains($0) ? slots[$0] : nil } }
    var quickLoaded: [RackSlot] { quickRange.compactMap { slots[$0] } }
    func firstEmptyIndex(in zone: Zone) -> Int? { range(zone).first { slots.indices.contains($0) && slots[$0] == nil } }
    /// The Audio FX zone always has an empty slot to load into: one is added when all are taken.
    mutating func makeQuickRoom() {
        while slots.count < Rack.totalSlots { slots.append(nil) }
        if firstEmptyIndex(in: .quick) == nil { slots.append(nil) }
    }

    /// An older eight-slot rack (everything in one row): 500-series modules keep their bay,
    /// AUv3 effects (anything without a 500-series face) move to Quick Track Audio FX in order.
    static func migrated(fromOldSlots old: [RackSlot?]) -> [RackSlot?] {
        var out: [RackSlot?] = Array(repeating: nil, count: Rack.totalSlots)
        var q = Rack.slotCount
        for (i, s) in old.prefix(Rack.slotCount).enumerated() {
            guard let s else { continue }
            if zone(for: s.source) == .quick { if q < Rack.totalSlots { out[q] = s; q += 1 } }
            else { out[i] = s }
        }
        return out
    }

    /// A slot saved in the other zone (a plug-in without a 500-series face in a bay) moves to
    /// the first empty position of its own zone, keeping its state (the Audio FX zone grows to
    /// take it). With no bay free a 500-series module stays put (it still plays) rather than
    /// being thrown away.
    static func rehomed(_ slots: [RackSlot?]) -> [RackSlot?] {
        var out = slots
        for i in out.indices {
            guard let s = out[i], zone(ofIndex: i) != zone(for: s.source) else { continue }
            let quick = zone(for: s.source) == .quick
            if quick, !quickRange(count: out.count).contains(where: { out[$0] == nil }) { out.append(nil) }
            if let j = (quick ? quickRange(count: out.count) : efxRange).first(where: { out[$0] == nil }) {
                out[j] = s
                out[i] = nil
            }
        }
        return out
    }

    /// Chain order = slot order. Empty slots pass through, so processing order is simply the
    /// loaded slots from 1 to 8.
    enum RackError: Error, Equatable {
        case full, badIndex, emptySlot, unknownEffect, wrongZone
    }

    /// Load `typeID` into `index`. Replaces whatever was there (the caller decides whether to
    /// ask). Refuses a ninth effect when loading into an empty slot of a full rack cannot
    /// happen by construction, so `.full` only fires from `add`.
    @discardableResult
    mutating func load(_ source: PluginSource, into index: Int) throws -> RackSlot {
        guard slots.indices.contains(index) else { throw RackError.badIndex }
        // Validate the source before its zone. An unknown effect must never look like a
        // usable effect that simply belongs in another bay.
        var parameters = ParameterValues()
        if case .internalModule(let typeID) = source {
            if let d = EffectCatalog.descriptor(for: typeID) {
                parameters = d.defaults
            } else if let stock = StockCatalog.descriptor(for: typeID) {
                guard stock.kind == .audioEffect else { throw RackError.unknownEffect }   // instruments go in the instrument slot
            } else {
                throw RackError.unknownEffect
            }
        } else if let c = source.auv3Component, c.kind != .audioEffect {
            throw RackError.unknownEffect   // an instrument or MIDI processor is not an audio insert
        }
        // 500-series faces only in the Efx Rack; everything else only in Quick Track.
        guard Rack.zone(ofIndex: index) == Rack.zone(for: source) else { throw RackError.wrongZone }
        var slot = RackSlot(source: source, parameters: parameters)
        // A newly loaded 500-series module is individually OFF, even in an enabled rack.
        // Keep ordinary Audio FX on by default; replacing an existing slot preserves its state.
        slot.bypassed = Rack.efxRange.contains(index) || source.internalTypeID == "danger.series500"
        if Rack.efxRange.contains(index) { series500Installed = true }
        slots[index] = slot
        return slot
    }

    @discardableResult
    mutating func load(typeID: String, into index: Int) throws -> RackSlot {
        try load(.internalModule(typeID: typeID), into: index)
    }

    /// Red Clip is the clipper that finishes a chain: it always lands last.
    static let lastInChainTypeIDs: Set<String> = ["danger.redclip"]
    static func isLastInChain(_ source: PluginSource) -> Bool {
        if case .internalModule(let id) = source { return lastInChainTypeIDs.contains(id) }
        return false
    }

    /// Put the effect in the first empty slot. Audio FX always find one (the zone grows); the
    /// Efx Rack throws `.full` at eight.
    /// Red Clip goes to the last empty bay instead, so the clipper ends up last. Adding never
    /// moves a module that is already in the rack (2026-11-14): every bay keeps its place, the
    /// new one only fills an empty bay. (Dragging a module by hand still moves it.)
    @discardableResult
    mutating func add(_ source: PluginSource) throws -> RackSlot {
        let zone = Rack.zone(for: source)
        if zone == .quick { makeQuickRoom() }
        guard let i = firstEmptyIndex(in: zone) else { throw RackError.full }
        if zone == .efx, Rack.isLastInChain(source) {
            let last = Rack.efxRange.last { slots[$0] == nil } ?? i
            return try load(source, into: last)
        }
        return try load(source, into: i)
    }

    @discardableResult
    mutating func add(typeID: String) throws -> RackSlot {
        try add(.internalModule(typeID: typeID))
    }

    mutating func remove(at index: Int) throws {
        guard slots.indices.contains(index) else { throw RackError.badIndex }
        guard slots[index] != nil else { throw RackError.emptySlot }
        slots[index] = nil
    }

    /// Move the module in `from` to `to`, shifting the others along. Instance IDs travel with
    /// their modules, so the engine keeps their DSP state (a reverb tail survives a reorder).
    mutating func move(from: Int, to: Int) throws {
        guard slots.indices.contains(from), slots.indices.contains(to) else { throw RackError.badIndex }
        guard Rack.zone(ofIndex: from) == Rack.zone(ofIndex: to) else { throw RackError.wrongZone }   // never across zones
        guard from != to else { return }
        let moving = slots.remove(at: from)
        slots.insert(moving, at: to)
    }

    mutating func setBypassed(_ bypassed: Bool, at index: Int) throws {
        guard slots.indices.contains(index), slots[index] != nil else { throw RackError.badIndex }
        slots[index]?.bypassed = bypassed
    }

    func slot(withInstance id: UUID) -> (index: Int, slot: RackSlot)? {
        for (i, s) in slots.enumerated() {
            if let s, s.instanceID == id { return (i, s) }
        }
        return nil
    }

    /// A rack is valid when it has at least its sixteen first positions and no instance ID repeats.
    var isValid: Bool {
        guard slots.count >= Rack.totalSlots else { return false }
        let ids = loaded.map(\.instanceID)
        return Set(ids).count == ids.count
    }
}

/// One loaded module. `instanceID` is stable for the life of the module in this track: it is
/// what the engine keys DSP state by, what "Commit through this effect" will point at, and
/// what makes two PRESS modules on one track different things.
struct RackSlot: Codable, Equatable, Identifiable {
    var id: UUID { instanceID }
    var instanceID: UUID = UUID()
    var source: PluginSource
    var parameters: ParameterValues
    var dryWet: Double = 1          // 0 = dry, 1 = wet
    var bypassed = false
    var modulePresetName: String? = nil
    /// Sidechain source (a track or aux) the slot keys from, when its processor takes one (PRISM EQ: Engine/Sidechain.swift).
    var sidechainSource: UUID? = nil
    /// Or the device input (mic or interface) it keys from: the Input choices. Never both.
    var sidechainInput: InputChannels? = nil
    /// A/B compare: the other setting bank. nil until the user touches B.
    var alternateParameters: ParameterValues? = nil
    /// `AUAudioUnit.fullState` for AUv3 inserts, so they reopen where they were.
    var auState: Data? = nil
    /// CONVEROOM's own impulse response (IR LOAD): the copy's file name in Documents/Impulses
    /// (`ImpulseFiles`) and the name it's shown by. nil = the built-in rooms.
    var impulseFile: String? = nil
    var impulseName: String? = nil

    var descriptor: ProcessorDescriptor? { source.internalTypeID.flatMap { EffectCatalog.descriptor(for: $0) } }
    var stockDescriptor: StockDescriptor? { source.internalTypeID.flatMap { StockCatalog.descriptor(for: $0) } }
    var isStock: Bool { stockDescriptor != nil }
    var displayName: String { source.displayName }
}

// MARK: - A saved chain (.dbchain)
//
// Recalling a chain on another track makes NEW instance IDs, so the two tracks never share
// a module.

struct ChainPreset: Codable, Equatable {
    var formatVersion: Int = 1
    var name: String
    var slots: [RackSlot?]

    init(name: String, rack: Rack) {
        self.name = name
        self.slots = Array(rack.slots.prefix(Rack.slotCount))   // the Efx Rack bays only
    }

    /// A rack with fresh instance IDs and the preset's name.
    /// Efx Rack chain presets: only the 500-series bays (Quick Track Audio FX are not part of
    /// a chain preset; recalling one keeps them, see Session.recallChain).
    func makeRack() -> Rack {
        var rack = Rack()
        rack.chainPresetName = name
        for (i, s) in slots.prefix(Rack.slotCount).enumerated() {
            guard var s, Rack.zone(for: s.source) == .efx else { continue }   // non-500-series plug-ins belong in Quick Track
            s.instanceID = UUID()
            rack.slots[i] = s
        }
        return rack
    }
}


// MARK: - Tolerant decoding
//
// A field added after a project was saved must not make the project unreadable. Every field
// below falls back to its default when the key is missing (older projects and autosaves).

/// Keys only projects from before the step sequencer rebuild (2026-11-09) wrote.
private enum SequencerLegacyKeys: String, CodingKey { case drumLane }

extension Rack {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slots = try c.decodeIfPresent([RackSlot?].self, forKey: .slots) ?? Array(repeating: nil, count: Rack.totalSlots)
        // Old songs without a power field played their populated racks. Keep that sound;
        // empty legacy racks adopt the new OFF default. Explicit saved power always wins.
        chainBypassed = try c.decodeIfPresent(Bool.self, forKey: .chainBypassed)
            ?? !slots.prefix(Rack.slotCount).contains(where: { $0 != nil })
        series500Installed = try c.decodeIfPresent(Bool.self, forKey: .series500Installed)
            ?? slots.prefix(Rack.slotCount).contains(where: { $0 != nil })
        chainPresetName = try c.decodeIfPresent(String.self, forKey: .chainPresetName) ?? "DEFAULT"
        efxRackFirst = try c.decodeIfPresent(Bool.self, forKey: .efxRackFirst) ?? false
    }
}

extension Track {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Track(name: "", kind: .audio)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decode(TrackKind.self, forKey: .kind)
        inputTrimDecibels = try c.decodeIfPresent(Double.self, forKey: .inputTrimDecibels) ?? d.inputTrimDecibels
        pan = try c.decodeIfPresent(Double.self, forKey: .pan) ?? d.pan
        faderDecibels = try c.decodeIfPresent(Double.self, forKey: .faderDecibels) ?? d.faderDecibels
        mute = try c.decodeIfPresent(Bool.self, forKey: .mute) ?? false
        solo = try c.decodeIfPresent(Bool.self, forKey: .solo) ?? false
        soloSafe = try c.decodeIfPresent(Bool.self, forKey: .soloSafe) ?? false
        recordArmed = try c.decodeIfPresent(Bool.self, forKey: .recordArmed) ?? false
        monitor = try c.decodeIfPresent(MonitorMode.self, forKey: .monitor) ?? .auto
        let levels = try c.decodeIfPresent([Double].self, forKey: .sendLevels) ?? d.sendLevels
        sendLevels = levels
        // Projects saved before send modes had a PRE / POST switch: PRE = Pre Fader, POST = Post Pan.
        if let modes = try c.decodeIfPresent([SendMode].self, forKey: .sendModes) {
            sendModes = modes
        } else {
            let legacy = try decoder.container(keyedBy: SendModeLegacyKeys.self)
            sendModes = (try legacy.decodeIfPresent([Bool].self, forKey: .sendPre) ?? []).map { $0 ? .preFader : .postPan }
        }
        // Older projects: every send that is turned up becomes a Send slot.
        sendSlots = try c.decodeIfPresent([Int].self, forKey: .sendSlots) ?? levels.indices.filter { levels[$0] > 0 }
        audioInput = (try? c.decodeIfPresent(InputChannels.self, forKey: .audioInput)) ?? .stereo
        // Audio tracks hold Audio FX only. Songs saved before 2026-11-11 could keep MIDI FX or an
        // instrument on one (they never played: only MIDI tracks get notes), so they are left out.
        if kind.takesInstrument {
            midiRack = try c.decodeIfPresent(MidiRack.self, forKey: .midiRack) ?? MidiRack()
            instrument = try c.decodeIfPresent(InstrumentSlot.self, forKey: .instrument)
        }
        rack = try c.decodeIfPresent(Rack.self, forKey: .rack) ?? Rack()
        regions = try c.decodeIfPresent([Region].self, forKey: .regions) ?? []
        laneHeight = try c.decodeIfPresent(Double.self, forKey: .laneHeight) ?? d.laneHeight
        color = try c.decodeIfPresent(TrackColor.self, forKey: .color) ?? d.color
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        frozenClipID = try c.decodeIfPresent(UUID.self, forKey: .frozenClipID)
        freezeMode = (try? c.decodeIfPresent(FreezeMode.self, forKey: .freezeMode)) ?? .preFader
        freezeThrough = (try? c.decodeIfPresent(UUID.self, forKey: .freezeThrough)) ?? nil
        automation = try c.decodeIfPresent([AutomationLane].self, forKey: .automation) ?? []
        automationMode = try c.decodeIfPresent(AutomationMode.self, forKey: .automationMode) ?? .read
        modulation = (try? c.decodeIfPresent(ModRack.self, forKey: .modulation)) ?? ModRack()
        console = try c.decodeIfPresent(ParameterValues.self, forKey: .console) ?? [:]
        testSignal = try c.decodeIfPresent(TestSignal.self, forKey: .testSignal)
        articulation = try? c.decodeIfPresent(TrackArticulation.self, forKey: .articulation)
        stackKind = try? c.decodeIfPresent(TrackStackKind.self, forKey: .stackKind)
        stackParentID = try? c.decodeIfPresent(UUID.self, forKey: .stackParentID)
        stackCollapsed = (try? c.decodeIfPresent(Bool.self, forKey: .stackCollapsed)) ?? false
        output = (try? c.decodeIfPresent(TrackOutput.self, forKey: .output)) ?? .automatic
        panMode = (try? c.decodeIfPresent(PanMode.self, forKey: .panMode)) ?? .balance
        stereoWidth = (try? c.decodeIfPresent(Double.self, forKey: .stereoWidth)) ?? 1
        sequencer = (try? c.decodeIfPresent(BeatSequencer.self, forKey: .sequencer)) ?? nil
        // Lanes saved before the 2026-11-09 rebuild kept their pad and sound inside `drumLane`
        // (its steps are already the region's notes).
        if let lane = (try? c.decodeIfPresent(BeatLane.self, forKey: .seqLane)) ?? nil {
            seqLane = lane
        } else {
            let legacy = try decoder.container(keyedBy: SequencerLegacyKeys.self)
            seqLane = (try? legacy.decodeIfPresent(BeatLane.self, forKey: .drumLane)) ?? nil
        }
        immersive = (try? c.decodeIfPresent(ImmersivePlacement.self, forKey: .immersive)) ?? ImmersivePlacement()
        internalMidiIn = (try? c.decodeIfPresent(UUID.self, forKey: .internalMidiIn)) ?? nil
        midiOutChannel = ((try? c.decodeIfPresent(Int.self, forKey: .midiOutChannel)) ?? nil).flatMap { (1...16).contains($0) ? $0 : nil }
        midiInputDevice = (try? c.decodeIfPresent(String.self, forKey: .midiInputDevice)) ?? nil
        midiInputChannel = ((try? c.decodeIfPresent(Int.self, forKey: .midiInputChannel)) ?? nil).flatMap { (1...16).contains($0) ? $0 : nil }
        trackOff = (try? c.decodeIfPresent(Bool.self, forKey: .trackOff)) ?? false
        playback = (try? c.decodeIfPresent(TrackPlayback.self, forKey: .playback)) ?? TrackPlayback()
    }
}

extension TransportState {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = TransportState()
        loopEnabled = try c.decodeIfPresent(Bool.self, forKey: .loopEnabled) ?? d.loopEnabled
        loopStartBeats = try c.decodeIfPresent(Double.self, forKey: .loopStartBeats) ?? d.loopStartBeats
        loopEndBeats = try c.decodeIfPresent(Double.self, forKey: .loopEndBeats) ?? d.loopEndBeats
        punchEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .punchEnabled)) ?? false
        let pin = (try? c.decodeIfPresent(Double.self, forKey: .punchInBeats)) ?? d.punchInBeats
        let pout = (try? c.decodeIfPresent(Double.self, forKey: .punchOutBeats)) ?? d.punchOutBeats
        (punchInBeats, punchOutBeats) = PunchRange.normalized(pin, pout)
        punchRunUpBars = PunchRunUp.valid((try? c.decodeIfPresent(Int.self, forKey: .punchRunUpBars)) ?? d.punchRunUpBars)
    }
}

extension MusicalKey {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        root = min(11, max(0, try c.decodeIfPresent(Int.self, forKey: .root) ?? 2))
        minor = try c.decodeIfPresent(Bool.self, forKey: .minor) ?? true
        scaleID = try c.decodeIfPresent(String.self, forKey: .scaleID)
        scaleLock = try c.decodeIfPresent(Bool.self, forKey: .scaleLock) ?? false
        mapToWhites = try c.decodeIfPresent(Bool.self, forKey: .mapToWhites) ?? false
        rejectOut = try c.decodeIfPresent(Bool.self, forKey: .rejectOut) ?? false
    }
}

extension Project {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Project()
        formatVersion = try c.decodeIfPresent(Int.self, forKey: .formatVersion) ?? d.formatVersion
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        tempo = try c.decodeIfPresent(Double.self, forKey: .tempo) ?? d.tempo
        timeSignature = try c.decodeIfPresent(TimeSignature.self, forKey: .timeSignature) ?? d.timeSignature
        guard ProjectIntegrity.validTiming(tempo: tempo, metre: timeSignature) else {
            throw DecodingError.dataCorruptedError(forKey: .timeSignature, in: c, debugDescription: "Invalid project tempo or time signature")
        }
        key = try c.decodeIfPresent(MusicalKey.self, forKey: .key) ?? d.key
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
        // Songs saved when each track kept its own height open with the one most tracks had.
        laneHeight = min(LaneHeights.maxHeight, max(LaneHeights.minHeight,
            try c.decodeIfPresent(Double.self, forKey: .laneHeight) ?? LaneHeights.shared(tracks.map(\.laneHeight))))
        buses = try c.decodeIfPresent([Track].self, forKey: .buses) ?? []
        master = try c.decodeIfPresent(Track.self, forKey: .master) ?? d.master
        transport = try c.decodeIfPresent(TransportState.self, forKey: .transport) ?? d.transport
        monitorLevel = try c.decodeIfPresent(Double.self, forKey: .monitorLevel) ?? d.monitorLevel
        audioClips = try c.decodeIfPresent([AudioClip].self, forKey: .audioClips) ?? []
        lengthBars = SongEnd.clamped(try c.decodeIfPresent(Int.self, forKey: .lengthBars) ?? d.lengthBars)
        if let why = ProjectIntegrity.problem(tempo: tempo, metre: timeSignature, channels: tracks + buses + [master],
                                              transport: transport, audioClips: audioClips) {
            throw DecodingError.dataCorruptedError(forKey: .tracks, in: c, debugDescription: why)
        }
        // Songs from before the Song End marker grew their length by itself: they open with the
        // marker at least on bar 129, so nothing they hold stops short.
        let marked: Bool? = (try? c.decodeIfPresent(Bool.self, forKey: .songEndMarked)) ?? nil
        if marked == nil {
            let content = tracks.flatMap(\.regions).map(\.endBeats).max() ?? 0
            lengthBars = SongEnd.grown(bars: max(lengthBars, SongEnd.defaultBars), toCover: content, beatsPerBar: timeSignature.beatsPerBar)
        }
        songEndMarked = true
        settings = (try? c.decodeIfPresent(ProjectSettings.self, forKey: .settings)) ?? ProjectSettings()
        immersive = (try? c.decodeIfPresent(ImmersiveMix.self, forKey: .immersive)) ?? ImmersiveMix()
        midiAssignments = (try? c.decodeIfPresent([MIDIAssignment].self, forKey: .midiAssignments)) ?? []
        ghostHiddenTrackIDs = (try? c.decodeIfPresent(Set<UUID>.self, forKey: .ghostHiddenTrackIDs)) ?? []
        windows = (try? c.decodeIfPresent(TrackWindows.self, forKey: .windows)) ?? TrackWindows()
        quickControls = (try? c.decodeIfPresent(QuickControlPicks.self, forKey: .quickControls)) ?? QuickControlPicks()
        songTranspose = ((try? c.decodeIfPresent(Int.self, forKey: .songTranspose)) ?? nil).map { max(-48, min(48, $0)) } ?? 0
        masterPitchSemitones = ((try? c.decodeIfPresent(Int.self, forKey: .masterPitchSemitones)) ?? nil).map { max(-12, min(12, $0)) } ?? 0
        view = (try? c.decodeIfPresent(ProjectViewState.self, forKey: .view)) ?? nil
        if let v = view, !ProjectIntegrity.validView(v) { view = nil }
        playbackMode = ((try? c.decodeIfPresent(PlaybackMode.self, forKey: .playbackMode)) ?? nil) ?? .song
        // The showing sequencer when it was saved; the Session sets it again as the windows show.
        patternFocusID = (try? c.decodeIfPresent(UUID.self, forKey: .patternFocusID)) ?? nil
        colorStep = min(1_000_000_000, max(0, (try? c.decodeIfPresent(Int.self, forKey: .colorStep)) ?? 0))
        mixGroups = (try? c.decodeIfPresent([MixGroup].self, forKey: .mixGroups)) ?? []
        mixSnapshots = (try? c.decodeIfPresent([MixSnapshot].self, forKey: .mixSnapshots)) ?? []
        groovePool = GrooveTemplate.recalled((try? c.decodeIfPresent([GrooveTemplate].self, forKey: .groovePool)) ?? [])
        arrangementMarkers = ArrangementMarker.recalled((try? c.decodeIfPresent([ArrangementMarker].self, forKey: .arrangementMarkers)) ?? [], songEnd: songEndBeats)
        chordTrack = ChordTrackEvent.recalled((try? c.decodeIfPresent([ChordTrackEvent].self, forKey: .chordTrack)) ?? [], songEnd: songEndBeats)
        stampLaneHeights()
    }

    /// Every track and the master at the shared height (cheap when they already are).
    mutating func stampLaneHeights() {
        for i in tracks.indices where tracks[i].laneHeight != laneHeight { tracks[i].laneHeight = laneHeight }
        if master.laneHeight != laneHeight { master.laneHeight = laneHeight }
    }
}

extension Track {
    /// Drops the automation lanes of plug-ins that left the channel (removed from the app).
    mutating func removeAutomation(of instances: Set<UUID>) {
        guard !instances.isEmpty else { return }
        automation.removeAll { lane in
            if case .parameter(let instance, _) = lane.target { return instances.contains(instance) }
            return false
        }
    }
}

// Untrusted project data must not reach sample-frame casts or duplicate-key dictionaries.
// These limits are generous relative to the supported 9999 × 16-beat song ruler; they do
// not tighten musical edit ranges or require external audio files to be online.
enum ProjectIntegrity {
    static let timelineLimit = Double(SongEnd.maximumBars * 16)
    static let sourceLimit = timelineLimit * 16
    static func validTiming(tempo: Double, metre: TimeSignature) -> Bool {
        tempo.isFinite && (20...400).contains(tempo) &&
        (1...16).contains(metre.beatsPerBar) && [1, 2, 4, 8, 16, 32, 64].contains(metre.beatUnit)
    }
    static func validView(_ v: ProjectViewState) -> Bool {
        func within(_ x: Double, _ maxValue: Double = ProjectIntegrity.sourceLimit) -> Bool { x.isFinite && abs(x) <= maxValue }
        return within(v.playheadBeats, timelineLimit) && within(v.tracksScrollBeats, timelineLimit) &&
            within(v.tracksScrollY) && within(v.tracksPointsPerBeat) && v.tracksPointsPerBeat > 0 &&
            within(v.editorPointsPerBeat) && v.editorPointsPerBeat > 0 &&
            within(v.editorRowHeight, 10_000) && v.editorRowHeight > 0 &&
            within(v.editorHeight, 10_000) && within(v.mixerHeight, 10_000) && within(v.pluginHeight, 10_000)
    }
    static func problem(tempo: Double, metre: TimeSignature, channels: [Track], transport: TransportState,
                        audioClips: [AudioClip]) -> String? {
        guard validTiming(tempo: tempo, metre: metre) else { return "Invalid project tempo or time signature" }
        // Reject invalid identities and time values before migration, timeline layout or
        // audio-frame conversion. The largest supported ruler is 9999 bars of 16 beats;
        // the source window can be much longer (trimmed recordings and takes).
        func bounded(_ value: Double, _ limit: Double? = nil) -> Bool {
            value.isFinite && abs(value) <= (limit ?? ProjectIntegrity.sourceLimit)
        }
        func validNotes(_ notes: [MidiNote], _ controls: [MidiControl]) -> Bool {
            Set(notes.map(\.id)).count == notes.count &&
            notes.allSatisfy { bounded($0.startBeats) && bounded($0.lengthBeats) && $0.lengthBeats >= 0 &&
                (0...127).contains($0.pitch) && (0...127).contains($0.velocity) &&
                ($0.ratchetBeats.map { bounded($0) && $0 > 0 } ?? true) } &&
            controls.allSatisfy { bounded($0.beat) && (0...129).contains($0.controller) &&
                (0...($0.controller == MidiControl.pitchBend ? 16383 : 127)).contains($0.value) }
        }
        guard Set(channels.map(\.id)).count == channels.count,
              Set(audioClips.map(\.id)).count == audioClips.count else {
            return "Duplicate project channel or audio clip identity"
        }
        guard bounded(transport.loopStartBeats, timelineLimit), bounded(transport.loopEndBeats, timelineLimit),
              bounded(transport.punchInBeats, timelineLimit), bounded(transport.punchOutBeats, timelineLimit),
              transport.loopStartBeats >= 0, transport.loopEndBeats >= transport.loopStartBeats else {
            return "Invalid project cycle or punch range"
        }
        // Region identities are used by project-wide selection/cache maps, not just a track.
        var regionIDs = Set<UUID>()
        for track in channels {
            guard bounded(track.faderDecibels, 300), bounded(track.inputTrimDecibels, 300),
                  bounded(track.pan, 1.000001), track.sendLevels.allSatisfy({ bounded($0, 1.000001) && $0 >= 0 }) else {
                return "Invalid channel gain or pan"
            }
            for r in track.regions {
                guard regionIDs.insert(r.id).inserted else { return "Duplicate region identity" }
                let n = max(r.takes.count, r.midiTakes.count)
                guard bounded(r.startBeats, timelineLimit), bounded(r.endBeats, sourceLimit),
                      bounded(r.lengthBeats), r.lengthBeats >= 0, bounded(r.offsetBeats),
                      bounded(r.loopLengthBeats), r.loopLengthBeats >= 0,
                      (r.audioLoopAnchorBeats.map { bounded($0) } ?? true),
                      bounded(r.fadeInBeats), r.fadeInBeats >= 0,
                      bounded(r.fadeOutBeats), r.fadeOutBeats >= 0,
                      bounded(r.sourceTempo, 1000), r.sourceTempo >= 0,
                      bounded(r.gainDecibels, 300),
                      bounded(r.audioQuantizeGrid), r.audioQuantizeGrid > 0,
                      (n < 2 || (0..<n).contains(r.activeTake)),
                      validNotes(r.notes, r.controls),
                      r.midiTakes.allSatisfy({ validNotes($0.notes, $0.controls) }),
                      r.takes.allSatisfy({ bounded($0.delta) && bounded($0.gainDecibels, 300) }),
                      r.warpMarkers.allSatisfy({ bounded($0.beat) && bounded($0.sourceSeconds) }),
                      r.chords.allSatisfy({ bounded($0.startBeats) && bounded($0.lengthBeats) }) else {
                    return "Invalid region timing, note, take or warp data"
                }
            }
            for lane in track.automation {
                // A send index also reaches the label's index+1 arithmetic.
                if case .send(let index) = lane.target, !(0...4096).contains(index) { return "Invalid send automation index" }
                let valueLimit = lane.target == .volume || lane.target.isVCA ? 300.0 : ProjectIntegrity.sourceLimit
                guard Set(lane.points.map(\.id)).count == lane.points.count,
                      lane.points.allSatisfy({ bounded($0.beat) && bounded($0.value, valueLimit) && bounded($0.curve, 1.000001) }) else {
                    return "Invalid automation data"
                }
            }
        }
        guard audioClips.allSatisfy({ clip in
            if let doc = clip.noteTune {
                // Pitch-line data has its own time-to-index casts. A hostile tiny hop,
                // unbounded stretch or pitch is rejected before a notes view/DSP reads it.
                guard doc.hop.isFinite && (0.001...1).contains(doc.hop),
                      Set(doc.notes.map(\.id)).count == doc.notes.count,
                      doc.notes.allSatisfy({ n in
                          bounded(n.start) && n.start >= 0 && bounded(n.end) && n.end >= n.start &&
                          bounded(n.move) && bounded(n.targetStart) && bounded(n.targetEnd) &&
                          bounded(n.pitch, 256) && TunedNote.shiftRange.contains(n.pitchShift) &&
                          TunedNote.stretchRange.contains(n.stretch) &&
                          TunedNote.driftRange.contains(n.drift) && TunedNote.driftEdgeRange.contains(n.driftIn) &&
                          TunedNote.driftEdgeRange.contains(n.driftOut) && TunedNote.vibratoRange.contains(n.vibrato) &&
                          TunedNote.formantRange.contains(n.formant) && TunedNote.gainRange.contains(n.gain)
                      }) else { return false }
            }
            return clip.sampleRate.isFinite && (1...768_000).contains(clip.sampleRate) &&
            clip.frames >= 0 && bounded(clip.seconds) && (1...256).contains(clip.channels) &&
            (clip.detectedTempo.map { $0.isFinite && (1...1000).contains($0) } ?? true) &&
            (clip.transients?.allSatisfy { bounded($0) && $0 >= 0 } ?? true)
        }) else {
            return "Invalid audio clip timing or format"
        }
        return nil
    }
}
