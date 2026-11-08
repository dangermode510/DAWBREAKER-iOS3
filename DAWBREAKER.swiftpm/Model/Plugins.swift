// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AudioToolbox
import Foundation

// MARK: - Where a plug-in comes from
//
// Every slot on a track (the instrument, a MIDI FX position, an audio-effect position) holds
// a `PluginSource`: either one of Danger Audio's own modules (by catalog type ID) or an
// Audio Unit v3 installed on the iPad (by its component description). The project saves the
// source, so a project opened on another iPad that lacks the AUv3 shows that slot as MISSING
// rather than silently dropping it.

enum PluginSource: Codable, Equatable, Hashable {
    case internalModule(typeID: String)
    case auv3(AUv3Component)

    var displayName: String {
        switch self {
        case .internalModule(let typeID):
            return EffectCatalog.descriptor(for: typeID)?.displayName ?? StockCatalog.descriptor(for: typeID)?.displayName
                ?? MidiEffectCatalog.descriptor(for: typeID)?.displayName ?? typeID
        case .auv3(let c):
            return c.name
        }
    }

    var companyName: String {
        switch self {
        case .internalModule: return "Danger Audio"
        case .auv3(let c): return c.manufacturerName
        }
    }

    var isExternal: Bool {
        if case .auv3 = self { return true }
        return false
    }

    var internalTypeID: String? {
        if case .internalModule(let t) = self { return t }
        return nil
    }

    var auv3Component: AUv3Component? {
        if case .auv3(let c) = self { return c }
        return nil
    }
}

/// What kind of plug-in a component is, by its Audio Unit type.
enum PluginKind: String, Codable, CaseIterable {
    case instrument = "INSTRUMENT"
    case midiEffect = "MIDI FX"
    case audioEffect = "AUDIO FX"

    var audioUnitTypes: [OSType] {
        switch self {
        case .instrument: return [kAudioUnitType_MusicDevice, kAudioUnitType_Generator]
        case .midiEffect: return [kAudioUnitType_MIDIProcessor]
        case .audioEffect: return [kAudioUnitType_Effect, kAudioUnitType_MusicEffect]
        }
    }

    static func kind(forAudioUnitType type: OSType) -> PluginKind? {
        for k in PluginKind.allCases where k.audioUnitTypes.contains(type) { return k }
        return nil
    }
}

/// An installed Audio Unit, as saved in a project. The three OSType codes identify it; the
/// names are for display and for the MISSING message when it is not on this iPad.
struct AUv3Component: Codable, Equatable, Hashable {
    var type: UInt32
    var subType: UInt32
    var manufacturer: UInt32
    var name: String
    var manufacturerName: String
    var version: UInt32 = 0

    var kind: PluginKind? { PluginKind.kind(forAudioUnitType: type) }

    var description: AudioComponentDescription {
        AudioComponentDescription(componentType: type, componentSubType: subType, componentManufacturer: manufacturer,
                                  componentFlags: 0, componentFlagsMask: 0)
    }

    /// "aumu/Synt/Dngr" style, handy in logs and the status matrix.
    var fourCharCodes: String {
        [type, subType, manufacturer].map { AUv3Component.fourCC($0) }.joined(separator: "/")
    }

    static func fourCC(_ v: UInt32) -> String {
        let bytes = [UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)]
        return String(bytes.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "?" })
    }
}

// MARK: - The instrument slot

/// One per track, optional. Audio tracks usually have none; MIDI tracks carry one.
struct InstrumentSlot: Codable, Equatable, Identifiable {
    var id: UUID { instanceID }
    var instanceID: UUID = UUID()
    var source: PluginSource
    /// Internal instruments' parameters (none exist yet); AUv3 state goes in `auState`.
    var parameters: ParameterValues = [:]
    /// `AUAudioUnit.fullState`, as a property list, so the plug-in reopens where it was.
    var auState: Data? = nil
    var volumeDecibels: Double = 0
    /// Off (the power key on its plug-in window, Quick Track card or mixer slot): the instrument
    /// stays loaded with its state but no longer plays; the track is silent from it.
    var bypassed = false

    var displayName: String { source.displayName }
}

extension InstrumentSlot {
    /// Projects saved before an instrument could be turned off open with it on.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        instanceID = try c.decodeIfPresent(UUID.self, forKey: .instanceID) ?? UUID()
        source = try c.decode(PluginSource.self, forKey: .source)
        parameters = try c.decodeIfPresent(ParameterValues.self, forKey: .parameters) ?? [:]
        auState = try c.decodeIfPresent(Data.self, forKey: .auState)
        volumeDecibels = try c.decodeIfPresent(Double.self, forKey: .volumeDecibels) ?? 0
        bypassed = try c.decodeIfPresent(Bool.self, forKey: .bypassed) ?? false
    }
}

// MARK: - The MIDI FX chain
//
// Up to eight MIDI processors before the instrument. Separate from the eight AUDIO FX
// slots: a MIDI effect is never an audio insert and never counts toward RACK n/8.

struct MidiRack: Codable, Equatable {
    static let slotCount = 8
    var slots: [MidiSlot?] = Array(repeating: nil, count: MidiRack.slotCount)

    var loadedCount: Int { slots.compactMap { $0 }.count }
    var loaded: [MidiSlot] { slots.compactMap { $0 } }
    var isFull: Bool { loadedCount >= MidiRack.slotCount }
    var firstEmptyIndex: Int? { slots.firstIndex { $0 == nil } }

    @discardableResult
    mutating func load(_ source: PluginSource, into index: Int) throws -> MidiSlot {
        guard slots.indices.contains(index) else { throw Rack.RackError.badIndex }
        var slot = MidiSlot(source: source)
        if let d = slot.midiDescriptor { slot.parameters = d.defaults }
        slots[index] = slot
        return slot
    }

    @discardableResult
    mutating func add(_ source: PluginSource) throws -> MidiSlot {
        guard let i = firstEmptyIndex else { throw Rack.RackError.full }
        return try load(source, into: i)
    }

    mutating func remove(at index: Int) throws {
        guard slots.indices.contains(index), slots[index] != nil else { throw Rack.RackError.badIndex }
        slots[index] = nil
    }

    mutating func move(from: Int, to: Int) throws {
        guard slots.indices.contains(from), slots.indices.contains(to) else { throw Rack.RackError.badIndex }
        guard from != to else { return }
        let moving = slots.remove(at: from)
        slots.insert(moving, at: to)
    }

    func slot(withInstance id: UUID) -> (index: Int, slot: MidiSlot)? {
        for (i, s) in slots.enumerated() { if let s, s.instanceID == id { return (i, s) } }
        return nil
    }
}

struct MidiSlot: Codable, Equatable, Identifiable {
    var id: UUID { instanceID }
    var instanceID: UUID = UUID()
    var source: PluginSource
    var bypassed = false
    var auState: Data? = nil
    /// Internal MIDI FX parameters (AUv3 state goes in `auState`).
    var parameters: ParameterValues = [:]

    var midiDescriptor: MidiProcessorDescriptor? { source.internalTypeID.flatMap { MidiEffectCatalog.descriptor(for: $0) } }

    var displayName: String { source.displayName }
}


extension MidiSlot {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        instanceID = try c.decodeIfPresent(UUID.self, forKey: .instanceID) ?? UUID()
        source = try c.decode(PluginSource.self, forKey: .source)
        bypassed = try c.decodeIfPresent(Bool.self, forKey: .bypassed) ?? false
        auState = try c.decodeIfPresent(Data.self, forKey: .auState)
        parameters = try c.decodeIfPresent(ParameterValues.self, forKey: .parameters) ?? [:]
    }
}
