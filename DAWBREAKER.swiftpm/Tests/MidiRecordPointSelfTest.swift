// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Record MIDI to Track Here and Add Plug-in Before… (Model/Session+MidiRecordPoint.swift)
//
// R MIDI RECORD POINT: the point is set on a MIDI FX and back to the input (one undo step each,
// picking it again on the same slot goes back to the input), follows its plug-in through a
// reorder and a Replace…, goes away with its plug-in, moves with the copies Duplicate makes;
// the mixer's slot carries the mark; Add Plug-in Before… puts the new plug-in in front of the
// slot (MIDI FX and Audio FX), one undo step. The engine side runs in tools/midifx/check.sh.

@MainActor extension SelfTest {
    static func midiRecordPointRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MRP-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let keys = Track(name: "KEYS", kind: .midi)
        s.edit("MRP track") { p in p.tracks.append(keys) }
        let arp = PluginSource.internalModule(typeID: ArpModule.descriptor.typeID)
        let keymap = PluginSource.internalModule(typeID: KeymapModule.descriptor.typeID)
        let remap = PluginSource.internalModule(typeID: RemapModule.descriptor.typeID)
        _ = s.loadMidiEffect(arp, channelID: keys.id, into: nil)
        _ = s.loadMidiEffect(keymap, channelID: keys.id, into: nil)
        func rack() -> MidiRack { s.project.track(keys.id)?.midiRack ?? MidiRack() }
        let arpID = rack().loaded[0].instanceID

        check(rack().recordPoint == nil && rack().recordPointTitle == "Input", "R MIDI RECORD POINT: a track records at its input by default")
        check(rack().recordChoices.map(\.title) == ["Input (before MIDI FX)", "After ARPEGGIATOR", "After KEYMAP"], "R MIDI RECORD POINT: the choices are the input and after each MIDI FX, in chain order")
        s.toggleMidiRecordPoint(channelID: keys.id, at: arpID)
        check(rack().recordPoint == arpID && rack().recordPointTitle == "After ARPEGGIATOR", "R MIDI RECORD POINT: Record MIDI to Track Here on ARPEGGIATOR")
        check(s.project.track(keys.id).map { s.mixerStrip($0).midiFX.map(\.recordsHere) } == [true, false], "R MIDI RECORD POINT: the mixer slot carries the mark")
        s.undo()
        check(rack().recordPoint == nil, "R MIDI RECORD POINT: one undo step")
        s.toggleMidiRecordPoint(channelID: keys.id, at: arpID)
        s.toggleMidiRecordPoint(channelID: keys.id, at: arpID)
        check(rack().recordPoint == nil, "R MIDI RECORD POINT: picked again on the same slot, back to the input")
        s.setMidiRecordPoint(channelID: keys.id, after: arpID)
        s.moveMidiFX(channelID: keys.id, from: 0, to: 1)
        check(rack().recordPoint == arpID && rack().loaded[1].instanceID == arpID, "R MIDI RECORD POINT: the point follows its plug-in when the chain is reordered")
        let arpIndex = rack().loadedIndices()[1]
        s.replaceMidiFX(channelID: keys.id, at: arpIndex, with: remap)
        let remapID = rack().loaded[1].instanceID
        check(rack().loaded[1].source == remap && rack().recordPoint == remapID, "R MIDI RECORD POINT: Replace… keeps the point on the new plug-in")

        // Duplicate: the copy's point is on the copy's own plug-in.
        guard let original = s.project.track(keys.id) else { check(false, "R MIDI RECORD POINT: the track must still be there"); return }
        let copy = Session.duplicated(original, withContent: false)
        check(copy.midiRack.loaded.count > 1 && copy.midiRack.recordPoint == copy.midiRack.loaded[1].instanceID && copy.midiRack.recordPoint != remapID,
              "R MIDI RECORD POINT: a duplicated track records after its own copy of the plug-in")
        var renewed = rack()
        renewed.renewInstances()
        check(renewed.recordPoint == renewed.loaded[1].instanceID && renewed.recordPoint != remapID, "R MIDI RECORD POINT: fresh instances keep the point on the same slot")

        s.removeMidiEffect(channelID: keys.id, at: rack().loadedIndices()[1])
        check(rack().recordPoint == nil && rack().recordPointTitle == "Input", "R MIDI RECORD POINT: removing the plug-in takes the point back to the input")
        s.setMidiRecordPoint(channelID: keys.id, after: UUID())
        check(rack().recordAfter == nil || rack().recordPoint == nil, "R MIDI RECORD POINT: a point on a plug-in the track does not have is refused")

        // Add Plug-in Before…
        let first = rack().loaded[0].instanceID
        s.addPlugin(arp, kind: .midiEffect, channelID: keys.id, before: 0)
        check(rack().loaded.map(\.source) == [arp, keymap] && rack().loaded[1].instanceID == first, "R MIDI RECORD POINT: Add Plug-in Before… puts the MIDI FX in front of the slot")
        s.undo()
        check(rack().loaded.map(\.source) == [keymap], "R MIDI RECORD POINT: Add Plug-in Before… is one undo step")
        let audio = Track(name: "VOX", kind: .audio)
        s.edit("MRP audio") { p in p.tracks.append(audio) }
        let downshift = PluginSource.internalModule(typeID: DownshiftProcessor.stockTypeID)
        let prism = PluginSource.internalModule(typeID: PrismEQStock.descriptor.typeID)
        _ = s.loadEffect(downshift, channelID: audio.id, into: nil)
        s.closeAllPluginWindows()
        s.addPlugin(prism, kind: .audioEffect, channelID: audio.id, before: 0)
        s.closeAllPluginWindows()
        check(s.project.track(audio.id)?.rack.quickLoaded.map(\.source) == [prism, downshift], "R MIDI RECORD POINT: Add Plug-in Before… on an Audio FX slot")
    }
}
