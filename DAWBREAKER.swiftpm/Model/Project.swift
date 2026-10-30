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

    static func new(name: String = "Untitled") -> Project {
        var p = Project()
        p.name = name
        p.tracks = [
            Track(name: "KICK", kind: .audio), Track(name: "SNARE", kind: .audio),
            Track(name: "HATS", kind: .audio), Track(name: "808", kind: .audio),
            Track(name: "KEYS", kind: .midi), Track(name: "PAD", kind: .midi),
            Track(name: "LEAD VOX", kind: .audio), Track(name: "DOUBLES", kind: .audio)
        ]
        p.buses = [Track(name: "BUS A", kind: .bus), Track(name: "BUS B", kind: .bus), Track(name: "BUS C", kind: .bus)]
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

struct TimeSignature: Codable, Equatable {
    var beatsPerBar: Int = 4
    var beatUnit: Int = 4
}

struct MusicalKey: Codable, Equatable {
    static let noteNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    var root: Int = 2      // D
    var minor: Bool = true
    var label: String { "\(MusicalKey.noteNames[max(0, min(11, root))]) \(minor ? "MIN" : "MAJ")" }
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
    var sendLevels: [Double] = [0, 0, 0] // dB-ish 0…1 linear for sends A, B, C
    var rack: Rack = Rack()
    /// Labelled TEST SIGNAL (design-preview only, off by default): a sine so the signal path
    /// and the rack can be heard before recording exists. Never on for a saved production mix;
    /// the inspector shows it as TEST SIGNAL in amber while active.
    var testSignal: TestSignal? = nil

    init(name: String, kind: TrackKind) {
        self.name = name
        self.kind = kind
    }

    var supportsInserts: Bool { true }   // every channel kind supports the eight-slot rack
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
    mutating func load(typeID: String, into index: Int) throws -> RackSlot {
        guard slots.indices.contains(index) else { throw RackError.badIndex }
        guard let d = EffectCatalog.descriptor(for: typeID) else { throw RackError.unknownEffect }
        let slot = RackSlot(processorType: typeID, parameters: d.defaults)
        slots[index] = slot
        return slot
    }

    /// Put the effect in the first empty slot; throws `.full` at eight.
    @discardableResult
    mutating func add(typeID: String) throws -> RackSlot {
        guard let i = firstEmptyIndex else { throw RackError.full }
        return try load(typeID: typeID, into: i)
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
    var processorType: String
    var parameters: ParameterValues
    var dryWet: Double = 1          // 0 = dry, 1 = wet
    var bypassed = false
    var modulePresetName: String? = nil
    /// Sidechain source track, when the processor supports one (none do yet).
    var sidechainSource: UUID? = nil
    /// A/B compare: the other setting bank. nil until the user touches B.
    var alternateParameters: ParameterValues? = nil

    var descriptor: ProcessorDescriptor? { EffectCatalog.descriptor(for: processorType) }
    var displayName: String { descriptor?.displayName ?? processorType }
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
