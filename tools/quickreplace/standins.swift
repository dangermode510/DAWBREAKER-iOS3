import Foundation
// Stand-ins for the app's types: only what Model/PluginReplace.swift touches, with the same
// rules as Model/Project.swift / Model/Plugins.swift `load` (zones, record point).
enum PluginSource: Hashable { case internalModule(typeID: String) }
struct RackSlot { var instanceID = UUID(); var source: PluginSource; var bypassed = false; var dryWet = 1.0 }
struct MidiSlot { var instanceID = UUID(); var source: PluginSource; var bypassed = false }
struct InstrumentSlot { var instanceID = UUID(); var source: PluginSource; var volumeDecibels: Double = 0; var bypassed = false }
struct Rack {
    enum RackError: Error { case badIndex, wrongZone }
    static let slotCount = 8
    var slots: [RackSlot?] = Array(repeating: nil, count: 16)
    mutating func load(_ source: PluginSource, into index: Int) throws -> RackSlot {
        guard slots.indices.contains(index) else { throw RackError.badIndex }
        if case .internalModule(let id) = source, id.hasPrefix("500."), index >= Rack.slotCount { throw RackError.wrongZone }
        let slot = RackSlot(source: source)
        slots[index] = slot
        return slot
    }
}
struct MidiRack {
    var slots: [MidiSlot?] = Array(repeating: nil, count: 4)
    var recordAfter: UUID? = nil
    mutating func load(_ source: PluginSource, into index: Int) throws -> MidiSlot {
        guard slots.indices.contains(index) else { throw Rack.RackError.badIndex }
        let slot = MidiSlot(source: source)
        if let old = slots[index], old.instanceID == recordAfter { recordAfter = slot.instanceID }
        slots[index] = slot
        return slot
    }
}
