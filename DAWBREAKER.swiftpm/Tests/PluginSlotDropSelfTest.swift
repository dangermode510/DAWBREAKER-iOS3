// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: plug-in slots dragged between mixer strips, ⌘C / ⌘V on a slot
//
// R SLOT DROP: through a Session (Model/Session+PluginSlotDrop.swift): a slot dragged onto
// another strip lands at the place it was let go, with its settings, as a fresh instance; a move
// leaves the strip it came from, a copy doesn't; one undo step either way; MIDI FX refused on a
// bus, a filled initial Audio FX chain grows; Shift-drop inside its own chain copies there; ⌘C on the picked slot
// and ⌘V onto the selected track (after its picked slot, else at the end); a region picked
// after a slot takes ⌘C back.

@MainActor extension SelfTest {
    static func pluginSlotDropRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-SD-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        // Software instrument tracks: they hold MIDI FX and Audio FX (an audio track holds Audio FX only).
        let a = Track(name: "A", kind: .midi), b = Track(name: "B", kind: .midi)
        let aux = Track(name: "AUX", kind: .bus)
        s.edit("SD tracks") { p in p.tracks.append(contentsOf: [a, b]); p.buses.append(aux) }
        let prism = PluginSource.internalModule(typeID: PrismEQStock.descriptor.typeID)
        let down = PluginSource.internalModule(typeID: DownshiftProcessor.stockTypeID)
        _ = s.loadEffect(prism, channelID: a.id, into: nil)
        _ = s.loadEffect(down, channelID: a.id, into: nil)
        _ = s.loadEffect(down, channelID: b.id, into: nil)
        _ = s.loadEffect(down, channelID: b.id, into: nil)
        s.closeAllPluginWindows()
        func audio(_ id: UUID) -> [RackSlot] { s.project.track(id)?.rack.quickLoaded ?? [] }
        guard audio(a.id).count == 2, audio(b.id).count == 2 else { check(false, "R SLOT DROP: the test tracks need their plug-ins"); return }

        // Settings travel: change PRISM's bypass + a parameter, then move it between B's two slots.
        s.setBypass(channelID: a.id, at: Rack.slotCount, true)
        let prismBefore = audio(a.id)[0]
        let moved = s.dropPluginSlot(.audioFX, from: a.id, position: 0,
                                     at: PluginSlotDrop.Spot(track: b.id, section: .audioFX, position: 1), copy: false)
        check(moved && audio(a.id).count == 1 && audio(b.id).count == 3, "R SLOT DROP: a move leaves A and lands on B")
        let landed = audio(b.id)[test: 1]
        check(landed?.source == prism && landed?.bypassed == true && landed?.parameters == prismBefore.parameters,
              "R SLOT DROP: the plug-in lands where it was let go, with its settings")
        check(landed?.instanceID != prismBefore.instanceID, "R SLOT DROP: the landed plug-in is a fresh instance")
        check(s.project.track(a.id)?.rack.loadedIndices(in: .quick) == [Rack.slotCount], "R SLOT DROP: the chain it left is packed")
        s.undo()
        check(audio(a.id).first?.instanceID == prismBefore.instanceID && audio(a.id).count == 2 && audio(b.id).count == 2,
              "R SLOT DROP: a move between strips is one undo step")

        // Copy: the original stays.
        let copied = s.dropPluginSlot(.audioFX, from: a.id, position: 0,
                                      at: PluginSlotDrop.Spot(track: b.id, section: .audioFX, position: 0), copy: true)
        check(copied && audio(a.id).count == 2 && audio(b.id).first?.source == prism, "R SLOT DROP: a Shift-drop copies to the top of B, A keeps it")
        // Onto a bus (Audio FX fine), MIDI FX refused there.
        check(s.dropPluginSlot(.audioFX, from: a.id, position: 1, at: PluginSlotDrop.Spot(track: aux.id, section: .audioFX, position: 0), copy: true)
              && audio(aux.id).count == 1, "R SLOT DROP: Audio FX onto a return")
        _ = s.loadMidiEffect(.internalModule(typeID: MidiEffectCatalog.all[0].typeID), channelID: a.id, into: nil)
        check(!s.dropPluginSlot(.midiFX, from: a.id, position: 0, at: PluginSlotDrop.Spot(track: aux.id, section: .midiFX, position: 0), copy: false)
              && s.project.track(a.id)?.midiRack.loadedCount == 1, "R SLOT DROP: MIDI FX refused on a return, nothing moved")
        check(s.dropPluginSlot(.midiFX, from: a.id, position: 0, at: PluginSlotDrop.Spot(track: b.id, section: .midiFX, position: 0), copy: false)
              && s.project.track(a.id)?.midiRack.loadedCount == 0 && s.project.track(b.id)?.midiRack.loadedCount == 1,
              "R SLOT DROP: a MIDI FX moves to another track's MIDI FX")
        check(!s.dropPluginSlot(.audioFX, from: a.id, position: 0, at: PluginSlotDrop.Spot(track: b.id, section: .midiFX, position: 0), copy: false),
              "R SLOT DROP: Audio FX never land in MIDI FX")

        // The Audio FX zone starts with eight slots but grows when all are occupied.
        while audio(b.id).count < Rack.quickCount { _ = s.loadEffect(down, channelID: b.id, into: nil) }
        s.closeAllPluginWindows()
        let aBeforeOverflow = audio(a.id).map(\.instanceID)
        let filledCount = audio(b.id).count
        check(s.dropPluginSlot(.audioFX, from: a.id, position: 0, at: PluginSlotDrop.Spot(track: b.id, section: .audioFX, position: 0), copy: true)
              && audio(a.id).map(\.instanceID) == aBeforeOverflow
              && audio(b.id).count == filledCount + 1
              && audio(b.id).first?.source == prism
              && s.project.track(b.id)?.rack.slots.count == Rack.totalSlots + 1,
              "R SLOT DROP: a filled Audio FX chain grows for a copy, the original stays home")
        let bFirst = audio(b.id)[0].instanceID
        check(s.dropPluginSlot(.audioFX, from: b.id, position: 0, at: PluginSlotDrop.Spot(track: b.id, section: .audioFX, position: 3), copy: false)
              && audio(b.id)[test: 2]?.instanceID == bFirst, "R SLOT DROP: a drop inside its own chain is a move (lands third)")
        // Shift inside its own chain: a copy there.
        let aFirst = audio(a.id)[0]
        check(s.dropPluginSlot(.audioFX, from: a.id, position: 0, at: PluginSlotDrop.Spot(track: a.id, section: .audioFX, position: 2), copy: true)
              && audio(a.id).count == 3 && audio(a.id)[test: 2]?.source == aFirst.source && audio(a.id)[0].instanceID == aFirst.instanceID,
              "R SLOT DROP: a Shift-drop in its own chain copies it there")

        // ⌘C / ⌘V: copy the picked slot, paste after the picked slot of the selected track.
        s.focusPluginSlot(audio(a.id)[1].instanceID, channelID: a.id)
        var copiedSource: PluginSource? = nil
        let didCopy = s.copyFocusedPluginSlot()
        if case .audio(let c) = s.fxClipboard { copiedSource = c.source }
        check(didCopy && s.lastCopySource == .plugin && copiedSource == audio(a.id)[1].source,
              "R SLOT DROP: ⌘C copies the picked slot with its settings")
        s.select(aux.id)
        s.focusPluginSlot(audio(aux.id)[0].instanceID, channelID: aux.id)
        check(s.pastePluginOnSelectedTrack() && audio(aux.id).count == 2 && audio(aux.id)[test: 1]?.source == audio(a.id)[1].source,
              "R SLOT DROP: ⌘V lands after the picked slot on the selected track")
        s.pluginSlotFocus = nil
        s.select(a.id)
        check(s.pastePluginOnSelectedTrack() && audio(a.id).count == 4, "R SLOT DROP: ⌘V with no picked slot adds at the end")
        s.undo()
        check(audio(a.id).count == 3, "R SLOT DROP: ⌘V is one undo step")
        s.select(b.id)
        let bBeforePaste = audio(b.id).count
        check(s.pastePluginOnSelectedTrack() && audio(b.id).count == bBeforePaste + 1
              && audio(b.id).last?.source == copiedSource,
              "R SLOT DROP: ⌘V adds after a filled Audio FX chain")
        // A region picked after the slot: ⌘C goes back to clips.
        s.focusPluginSlot(audio(a.id)[0].instanceID, channelID: a.id)
        s.selectedRegionID = UUID()
        check(s.pluginSlotFocus == nil && !s.copyFocusedPluginSlot(), "R SLOT DROP: picking a region hands ⌘C back to clips")
        s.selectedRegionID = nil
    }
}
