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
    static let currentFormatVersion = 1

    var formatVersion: Int = Project.currentFormatVersion
    var id: UUID = UUID()
    var name: String = "Untitled"
    var tempo: Double = 120
    var timeSignature: TimeSignature = TimeSignature()
    var key: MusicalKey = MusicalKey()
    var tracks: [Track] = []
    var buses: [Track] = []
    var master: Track = Track(name: "MASTER", kind: .master)
    var transport: TransportState = TransportState()
    var monitorLevel: Double = 0.9
    /// Imported audio files (the samples are on disk; see ProjectStore.audioFolder).
    var audioClips: [AudioClip] = []
    /// Song length shown on the ruler, bars. Grows as regions are placed.
    var lengthBars: Int = 32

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

enum TrackColor: String, Codable, CaseIterable {
    case amber, blue, green, red, violet, teal, orange, grey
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
    /// to the key. Notes already in regions are never changed.
    var scaleLock: Bool = false
    var label: String { "\(MusicalKey.noteNames[max(0, min(11, root))]) \(scaleID == nil ? (minor ? "MIN" : "MAJ") : String(scale.name.prefix(3)).uppercased())" }
}

struct TransportState: Codable, Equatable {
    var loopEnabled: Bool = false
    var loopStartBeats: Double = 0
    var loopEndBeats: Double = 16
}

// MARK: - A track / channel

enum TrackKind: String, Codable {
    case audio, midi, bus, master
}

enum MonitorMode: String, Codable, CaseIterable {
    case auto = "AUTO", on = "ON", off = "OFF"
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
    var recordArmed = false
    var monitor: MonitorMode = .auto
    var sendLevels: [Double] = [0, 0, 0] // 0…1 linear, one per send bus (index = bus order)
    /// Pre-fader per send (false = post-fader, Logic's default).
    var sendPre: [Bool] = []
    /// Green slots: MIDI processors, before the instrument.
    var midiRack: MidiRack = MidiRack()
    /// The instrument (software instrument tracks). nil on audio tracks and buses.
    var instrument: InstrumentSlot? = nil
    /// Blue slots: the eight audio inserts, after the instrument / recording.
    var rack: Rack = Rack()
    /// The track's regions on the Tracks Area (ARRANGE).
    var regions: [Region] = []
    /// Lane height on the Tracks Area, points (pinch vertically to change).
    var laneHeight: Double = 104
    var color: TrackColor = .amber
    /// Automation lanes and the track's mode (OFF / READ / LATCH).
    var automation: [AutomationLane] = []
    var automationMode: AutomationMode = .read
    /// Built-in console channel settings (DESK parameter IDs); empty = neutral.
    var console: ParameterValues = [:]
    /// Labelled TEST SIGNAL (design-preview only, off by default): a sine so the signal path
    /// and the rack can be heard before recording exists. Never on for a saved production mix;
    /// the inspector shows it as TEST SIGNAL in amber while active.
    var testSignal: TestSignal? = nil

    init(name: String, kind: TrackKind) {
        self.name = name
        self.kind = kind
    }

    var supportsInserts: Bool { true }   // every channel kind supports the eight-slot rack
    /// Instruments and MIDI FX make sense on tracks, not on buses or the master.
    var supportsInstrument: Bool { kind == .audio || kind == .midi }
}

struct TestSignal: Codable, Equatable {
    var frequencyHz: Double = 220
    var levelDecibels: Double = -18
}

// MARK: - The eight-slot rack

struct Rack: Codable, Equatable {
    static let slotCount = 8

    /// Exactly eight positions, nil = empty. Never resized.
    var slots: [RackSlot?] = Array(repeating: nil, count: Rack.slotCount)
    var chainBypassed = false
    var chainPresetName: String = "DEFAULT"

    var loadedCount: Int { slots.compactMap { $0 }.count }
    var isFull: Bool { loadedCount >= Rack.slotCount }
    var loaded: [RackSlot] { slots.compactMap { $0 } }
    var firstEmptyIndex: Int? { slots.firstIndex { $0 == nil } }

    /// Chain order = slot order. Empty slots pass through, so processing order is simply the
    /// loaded slots from 1 to 8.
    enum RackError: Error, Equatable {
        case full, badIndex, emptySlot, unknownEffect
    }

    /// Load `typeID` into `index`. Replaces whatever was there (the caller decides whether to
    /// ask). Refuses a ninth effect when loading into an empty slot of a full rack cannot
    /// happen by construction, so `.full` only fires from `add`.
    @discardableResult
    mutating func load(_ source: PluginSource, into index: Int) throws -> RackSlot {
        guard slots.indices.contains(index) else { throw RackError.badIndex }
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
        let slot = RackSlot(source: source, parameters: parameters)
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

    /// Put the effect in the first empty slot; throws `.full` at eight.
    /// Red Clip goes to the end of the chain instead, and anything added after it is placed
    /// in front of it, so the clipper stays last. (Dragging a module by hand still wins.)
    @discardableResult
    mutating func add(_ source: PluginSource) throws -> RackSlot {
        guard let i = firstEmptyIndex else { throw RackError.full }
        if Rack.isLastInChain(source) {
            let last = slots.lastIndex { $0 == nil } ?? i
            return try load(source, into: last)
        }
        let slot = try load(source, into: i)
        if let clip = slots.firstIndex(where: { $0.map { Rack.isLastInChain($0.source) } ?? false }), clip < i {
            try move(from: i, to: clip)
        }
        return slot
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

    /// A rack is valid when it has exactly eight positions and no instance ID repeats.
    var isValid: Bool {
        guard slots.count == Rack.slotCount else { return false }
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
    /// Sidechain source track, when the processor supports one (none do yet).
    var sidechainSource: UUID? = nil
    /// A/B compare: the other setting bank. nil until the user touches B.
    var alternateParameters: ParameterValues? = nil
    /// `AUAudioUnit.fullState` for AUv3 inserts, so they reopen where they were.
    var auState: Data? = nil

    /// Internal modules only; nil for an AUv3.
    var processorType: String { source.internalTypeID ?? "auv3" }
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
        self.slots = rack.slots
    }

    /// A rack with fresh instance IDs and the preset's name.
    func makeRack() -> Rack {
        var rack = Rack()
        rack.chainPresetName = name
        for (i, s) in slots.prefix(Rack.slotCount).enumerated() {
            guard var s else { continue }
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
        recordArmed = try c.decodeIfPresent(Bool.self, forKey: .recordArmed) ?? false
        monitor = try c.decodeIfPresent(MonitorMode.self, forKey: .monitor) ?? .auto
        sendLevels = try c.decodeIfPresent([Double].self, forKey: .sendLevels) ?? d.sendLevels
        sendPre = try c.decodeIfPresent([Bool].self, forKey: .sendPre) ?? []
        midiRack = try c.decodeIfPresent(MidiRack.self, forKey: .midiRack) ?? MidiRack()
        instrument = try c.decodeIfPresent(InstrumentSlot.self, forKey: .instrument)
        rack = try c.decodeIfPresent(Rack.self, forKey: .rack) ?? Rack()
        regions = try c.decodeIfPresent([Region].self, forKey: .regions) ?? []
        laneHeight = try c.decodeIfPresent(Double.self, forKey: .laneHeight) ?? d.laneHeight
        color = try c.decodeIfPresent(TrackColor.self, forKey: .color) ?? d.color
        automation = try c.decodeIfPresent([AutomationLane].self, forKey: .automation) ?? []
        automationMode = try c.decodeIfPresent(AutomationMode.self, forKey: .automationMode) ?? .read
        console = try c.decodeIfPresent(ParameterValues.self, forKey: .console) ?? [:]
        testSignal = try c.decodeIfPresent(TestSignal.self, forKey: .testSignal)
    }
}

extension MusicalKey {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        root = try c.decodeIfPresent(Int.self, forKey: .root) ?? 2
        minor = try c.decodeIfPresent(Bool.self, forKey: .minor) ?? true
        scaleID = try c.decodeIfPresent(String.self, forKey: .scaleID)
        scaleLock = try c.decodeIfPresent(Bool.self, forKey: .scaleLock) ?? false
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
        key = try c.decodeIfPresent(MusicalKey.self, forKey: .key) ?? d.key
        tracks = try c.decodeIfPresent([Track].self, forKey: .tracks) ?? []
        buses = try c.decodeIfPresent([Track].self, forKey: .buses) ?? []
        master = try c.decodeIfPresent(Track.self, forKey: .master) ?? d.master
        transport = try c.decodeIfPresent(TransportState.self, forKey: .transport) ?? d.transport
        monitorLevel = try c.decodeIfPresent(Double.self, forKey: .monitorLevel) ?? d.monitorLevel
        audioClips = try c.decodeIfPresent([AudioClip].self, forKey: .audioClips) ?? []
        lengthBars = try c.decodeIfPresent(Int.self, forKey: .lengthBars) ?? d.lengthBars
    }
}
