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

    static func fourCC(_ v: UInt32) -> String { AUv3PresetList.fourCC(v) }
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
    /// Audio key for an AUv3 instrument that declares an audio input bus.
    var sidechainSource: UUID? = nil
    var sidechainInput: InputChannels? = nil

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
        sidechainSource = try c.decodeIfPresent(UUID.self, forKey: .sidechainSource)
        sidechainInput = try c.decodeIfPresent(InputChannels.self, forKey: .sidechainInput)
    }
}

// MARK: - The MIDI FX chain
//
// Up to eight MIDI processors before the instrument. Separate from the eight AUDIO FX
// slots: a MIDI effect is never an audio insert and never counts toward RACK n/8.

struct MidiRack: Codable, Equatable {
    /// MIDI FX slots a new channel starts with; no limit (a slot is added when they are all taken).
    static let slotCount = 8
    var slots: [MidiSlot?] = Array(repeating: nil, count: MidiRack.slotCount)
    /// Record MIDI to Track Here: the MIDI FX whose output the track records; the slots
    /// above it run on the live input only and the regions play into the chain after it. nil =
    /// the track records at its input, before every MIDI FX. Follows its plug-in when the chain
    /// is reordered; a plug-in taken off the track takes the point with it.
    var recordAfter: UUID? = nil

    var loadedCount: Int { slots.compactMap { $0 }.count }
    var loaded: [MidiSlot] { slots.compactMap { $0 } }
    var firstEmptyIndex: Int? { slots.firstIndex { $0 == nil } }
    /// There is always an empty slot to load into: one is added when all are taken.
    mutating func makeRoom() {
        while slots.count < MidiRack.slotCount { slots.append(nil) }
        if firstEmptyIndex == nil { slots.append(nil) }
    }

    @discardableResult
    mutating func load(_ source: PluginSource, into index: Int) throws -> MidiSlot {
        guard slots.indices.contains(index) else { throw Rack.RackError.badIndex }
        var slot = MidiSlot(source: source)
        if let d = slot.midiDescriptor { slot.parameters = d.defaults }
        // Replace…: the new plug-in takes the old one's place, record point included.
        if let old = slots[index], old.instanceID == recordAfter { recordAfter = slot.instanceID }
        slots[index] = slot
        return slot
    }

    @discardableResult
    mutating func add(_ source: PluginSource) throws -> MidiSlot {
        makeRoom()
        return try load(source, into: firstEmptyIndex ?? slots.count - 1)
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

    /// Every plug-in gets a new instance ID (a copied strip, a loaded stack); the record point
    /// moves with its plug-in.
    mutating func renewInstances() {
        for i in slots.indices where slots[i] != nil {
            let fresh = UUID()
            if slots[i]?.instanceID == recordAfter { recordAfter = fresh }
            slots[i]?.instanceID = fresh
        }
    }

    /// The record point, while its plug-in is still in the chain (nil = the input).
    var recordPoint: UUID? { recordAfter.flatMap { id in slot(withInstance: id) == nil ? nil : id } }

    /// Every place the track can record from: the input, then after each loaded MIDI FX in chain order.
    var recordChoices: [(id: UUID?, title: String)] {
        [(nil, "Input (before MIDI FX)")] + loaded.map { ($0.instanceID, "After \($0.displayName)") }
    }

    /// What the record point reads as in a pop-up: "Input", or "After ARP".
    var recordPointTitle: String {
        guard let id = recordPoint, let s = slot(withInstance: id)?.slot else { return "Input" }
        return "After \(s.displayName)"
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
