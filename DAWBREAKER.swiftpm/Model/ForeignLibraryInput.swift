// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A foreign preset may carry settings, not authority to read another tape's local sounds.
/// Only explicitly imported artifacts pass here; ordinary local save/recall is unchanged.
enum ForeignLibraryInput {
    static func offline(_ name: String) -> String { "Offline-" + UUID().uuidString + ".wav" }
    static func instrument(_ value: inout InstrumentSlot?) {
        guard let original = value else { return }
        var slot = BuiltInApps.builtIn(original)
        slot.auState = ProjectPackage.rewriteMedia(typeID: slot.source.internalTypeID, state: slot.auState, map: offline)
        value = slot
    }
    static func audio(_ slots: inout [RackSlot?]) {
        for i in slots.indices {
            guard let original = slots[i] else { continue }
            var slot = RetiredModules.replaced(BuiltInApps.builtIn(original))
            slot.auState = ProjectPackage.rewriteMedia(typeID: slot.source.internalTypeID, state: slot.auState, map: offline)
            slot.impulseFile = nil; slot.impulseName = nil
            slots[i] = slot
        }
    }
    static func midi(_ rack: inout MidiRack) {
        for i in rack.slots.indices {
            guard var slot = rack.slots[i] else { continue }
            slot.auState = ProjectPackage.rewriteMedia(typeID: slot.source.internalTypeID, state: slot.auState, map: offline)
            rack.slots[i] = slot
        }
    }
    static func track(_ value: inout Track) {
        BuiltInApps.builtIn(&value); RetiredModules.replaced(&value)
        instrument(&value.instrument); audio(&value.rack.slots); midi(&value.midiRack)
    }
    static func sanitize(_ data: Data, extension ext: String) -> Data? {
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        switch ext {
        case "dbpreset":
            guard let decoded = try? decoder.decode(PluginPreset.self, from: data),
                  var item = BuiltInApps.builtIn(decoded).map(RetiredModules.replaced) else { return nil }
            item.auState = ProjectPackage.rewriteMedia(typeID: item.source.internalTypeID, state: item.auState, map: offline)
            return try? encoder.encode(item)
        case "dbpatch":
            guard var item = try? decoder.decode(ChannelStripSetting.self, from: data) else { return nil }
            instrument(&item.instrument); BuiltInApps.builtIn(&item.rack); audio(&item.rack.slots); midi(&item.midiRack)
            return try? encoder.encode(item)
        case "dbstack":
            guard var item = try? decoder.decode(TrackStackPatch.self, from: data) else { return nil }
            for i in item.tracks.indices { track(&item.tracks[i]) }
            for i in item.auxes.indices { track(&item.auxes[i].channel) }
            return try? encoder.encode(item)
        case "dbchain":
            guard var item = try? decoder.decode(ChainPreset.self, from: data) else { return nil }
            audio(&item.slots)
            return try? encoder.encode(item)
        default: return nil
        }
    }
}
