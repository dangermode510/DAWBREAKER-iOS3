"""Execute production identity repair with minimal serializable model fixtures."""
import pathlib
import sys
source = pathlib.Path(sys.argv[1]).read_text()
start = source.index('        var seenPluginIDs = Set<UUID>()')
end = source.index('        if repairedIdentityCount > 0', start)
print('''import Foundation
struct Slot: Codable, Equatable { var instanceID: UUID }
enum Target: Codable, Equatable {
 case parameter(instance: UUID, id: String)
 case dryWet(instance: UUID)
 case volume
}
struct Lane: Codable, Equatable { var target: Target }
struct Rack: Codable, Equatable { var slots: [Slot?] = []; var recordAfter: UUID? }
struct Track: Codable, Equatable {
 var instrument: Slot?
 var rack = Rack()
 var midiRack = Rack()
 var automation: [Lane] = []
}
struct Project: Codable, Equatable { var tracks: [Track]; var buses: [Track]; var master: Track }
func repair(_ original: Project) -> Project {
 var p = original
''')
print(source[start:end])
print('''return p
}
func check(_ value: Bool, _ message: String) {
 if !value { fatalError(message) }
 print("PASS: " + message)
}
let instrument = UUID(), effect = UUID(), midi = UUID()
let track = Track(instrument: Slot(instanceID: instrument),
 rack: Rack(slots: [nil, Slot(instanceID: effect)]),
 midiRack: Rack(slots: [Slot(instanceID: midi)], recordAfter: midi),
 automation: [Lane(target: .parameter(instance: effect, id: "gain")),
 Lane(target: .dryWet(instance: effect)), Lane(target: .volume)])
let original = Project(tracks: [track], buses: [], master: Track())
check(repair(original) == original, "unique identities survive migration unchanged")
let decoded = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(original))
check(repair(decoded) == original, "JSON recall preserves identity and automation")
let duplicates = Project(tracks: [track, track], buses: [track], master: track)
let fixed = repair(duplicates)
let channels = fixed.tracks + fixed.buses + [fixed.master]
var ids = Set<UUID>()
for channel in channels {
 let ins = channel.instrument!.instanceID
 let fx = channel.rack.slots[1]!.instanceID
 let mid = channel.midiRack.slots[0]!.instanceID
 check(ids.insert(ins).inserted && ids.insert(fx).inserted && ids.insert(mid).inserted,
       "instrument, audio and MIDI identities are globally unique")
 check(channel.automation[0].target == .parameter(instance: fx, id: "gain") &&
       channel.automation[1].target == .dryWet(instance: fx), "automation follows its channel's repaired identity")
 check(channel.midiRack.recordAfter == mid, "record tap follows repaired MIDI identity")
}
check(fixed.tracks[0] == track, "first owner retains its original identities")
check(repair(fixed) == fixed, "repeat migration is idempotent")
''')
