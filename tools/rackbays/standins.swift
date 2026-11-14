import Foundation
// Stand-ins for the app's types: only what Rack.add (Model/Project.swift, extracted by check.sh)
// and Model/PluginReplace.swift touch, with the same zone rules as Model/Project.swift.
enum PluginSource: Hashable { case internalModule(typeID: String) }
struct RackSlot { var instanceID = UUID(); var source: PluginSource; var bypassed = false; var dryWet = 1.0 }
struct MidiSlot { var instanceID = UUID(); var source: PluginSource; var bypassed = false }
struct InstrumentSlot { var instanceID = UUID(); var source: PluginSource; var volumeDecibels: Double = 0; var bypassed = false }
struct Rack {
    enum RackError: Error { case badIndex, wrongZone, full }
    enum Zone { case efx, quick }
    static let slotCount = 8
    static let efxRange = 0..<slotCount
    static let lastInChainTypeIDs: Set<String> = ["danger.redclip"]
    static func isLastInChain(_ source: PluginSource) -> Bool {
        if case .internalModule(let id) = source { return lastInChainTypeIDs.contains(id) }
        return false
    }
    /// "q." modules are Quick Track Audio FX; everything else has a 500-series face.
    static func zone(for source: PluginSource) -> Zone {
        if case .internalModule(let id) = source, id.hasPrefix("q.") { return .quick }
        return .efx
    }
    var slots: [RackSlot?] = Array(repeating: nil, count: 16)
    mutating func makeQuickRoom() { if !slots[Rack.slotCount...].contains(where: { $0 == nil }) { slots.append(nil) } }
    func firstEmptyIndex(in zone: Zone) -> Int? {
        (zone == .efx ? Array(Rack.efxRange) : Array(Rack.slotCount..<slots.count)).first { slots[$0] == nil }
    }
    mutating func load(_ source: PluginSource, into index: Int) throws -> RackSlot {
        guard slots.indices.contains(index) else { throw RackError.badIndex }
        guard (index < Rack.slotCount) == (Rack.zone(for: source) == .efx) else { throw RackError.wrongZone }
        let slot = RackSlot(source: source)
        slots[index] = slot
        return slot
    }
    mutating func move(from: Int, to: Int) throws {
        let moving = slots.remove(at: from)
        slots.insert(moving, at: to)
    }
}
struct MidiRack {
    var slots: [MidiSlot?] = Array(repeating: nil, count: 4)
    mutating func load(_ source: PluginSource, into index: Int) throws -> MidiSlot {
        guard slots.indices.contains(index) else { throw Rack.RackError.badIndex }
        let slot = MidiSlot(source: source)
        slots[index] = slot
        return slot
    }
}
