// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: the mixer strip context menu (Model/ChannelStripActions.swift)
//
// On a throw-away session: copy / paste channel strip (fresh instance IDs), save / list /
// load / delete a patch, switch effect plug-ins off and on, remove inactive / all plug-ins,
// remove all sends, reset the strip, delete a track and an aux, one undo step each.

@MainActor extension SelfTest {
    static func channelStripRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-CS-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))

        let fx = PluginSource.internalModule(typeID: DownshiftProcessor.stockTypeID)
        var a = Track(name: "A", kind: .audio)
        let firstAudioFX = Rack.slotCount
        a.rack.slots[firstAudioFX] = RackSlot(source: fx, parameters: [:])
        a.rack.slots[firstAudioFX + 1] = RackSlot(source: fx, parameters: [:])
        a.rack.slots[firstAudioFX + 1]?.bypassed = true
        a.inputTrimDecibels = 4
        a.pan = 0.5
        a.faderDecibels = -6
        a.mute = true
        a.sendSlots = [0]
        a.sendLevels = [0.7, 0, 0]
        let b = Track(name: "B", kind: .audio)
        s.edit("CS tracks") { $0.tracks.append(contentsOf: [a, b]) }
        func track(_ id: UUID) -> Track? { s.project.track(id) }

        // Copy / paste.
        s.copyChannelStrip(a.id)
        check(s.canPasteChannelStrip, "R STRIP MENU: Copy Channel Strip Setting must fill the strip clipboard")
        s.pasteChannelStrip(b.id)
        let pasted = track(b.id)
        check(pasted?.rack.loaded.count == 2 && pasted?.inputTrimDecibels == 4, "R STRIP MENU: Paste must bring the plug-ins and trim")
        check(Set(pasted?.rack.loaded.map(\.instanceID) ?? []).isDisjoint(with: Set(a.rack.loaded.map(\.instanceID))),
              "R STRIP MENU: a pasted strip must get its own plug-in instances")
        check(pasted?.faderDecibels == 0 && pasted?.mute == false, "R STRIP MENU: Paste must leave the target's fader and mute alone")
        s.undo()
        check(track(b.id)?.rack.loaded.isEmpty == true, "R STRIP MENU: Paste must be one undo step")

        // Patches.
        s.saveChannelPatch(a.id, name: "Vox Chain")
        let patches = s.savedPatches
        check(patches.map(\.name) == ["Vox Chain"], "R STRIP MENU: Save Patch must write a patch that Load Patch lists")
        if let p = patches.first { s.loadChannelPatch(p, onto: b.id) }
        check(track(b.id)?.rack.loaded.count == 2, "R STRIP MENU: Load Patch must apply the saved plug-ins")
        s.undo()
        if let p = patches.first { s.deleteChannelPatch(p) }
        check(s.savedPatches.isEmpty, "R STRIP MENU: Delete Patch must remove it from the list")

        // Plug-ins.
        s.setAllEffectPlugins(a.id, on: false)
        check(track(a.id)?.hasActiveEffectPlugins == false, "R STRIP MENU: Switch Off All Effect Plug-ins must bypass every one")
        s.setAllEffectPlugins(a.id, on: true)
        check(track(a.id)?.hasInactiveEffectPlugins == false, "R STRIP MENU: Switch On must turn every one back on")
        s.undo(); s.undo()
        check(track(a.id)?.rack.slots[firstAudioFX + 1]?.bypassed == true && track(a.id)?.rack.slots[firstAudioFX]?.bypassed == false,
              "R STRIP MENU: undoing Switch On / Off must restore each plug-in's own state")
        s.removeInactivePlugins(a.id)
        check(track(a.id)?.rack.loaded.count == 1 && track(a.id)?.rack.slots[firstAudioFX] != nil, "R STRIP MENU: Remove Inactive must take only bypassed plug-ins")
        s.undo()
        s.removeAllEffectPlugins(a.id)
        check(track(a.id)?.effectPluginCount == 0, "R STRIP MENU: Remove All Effect Plug-ins must empty Audio FX and MIDI FX")
        s.undo()
        check(track(a.id)?.rack.loaded.count == 2, "R STRIP MENU: Remove All Effect Plug-ins must undo in one step")

        // Sends.
        s.removeAllSends(a.id)
        check(track(a.id)?.hasSends == false, "R STRIP MENU: Remove All Sends must clear every send slot and level")
        s.undo()
        check(track(a.id)?.sendSlots == [0] && track(a.id)?.sendLevels.first == 0.7, "R STRIP MENU: Remove All Sends must undo")

        // Reset.
        s.resetChannelStrip(a.id)
        let r = track(a.id)
        check(r?.effectPluginCount == 0 && r?.hasSends == false && r?.pan == 0 && r?.faderDecibels == 0 && r?.mute == false && r?.inputTrimDecibels == 0,
              "R STRIP MENU: Reset Channel Strip must clear plug-ins, sends, pan, fader, mute and trim")
        check(r?.name == "A", "R STRIP MENU: Reset must keep the name")
        s.undo()

        // Delete.
        check(!s.canDeleteChannel(s.project.master.id), "R STRIP MENU: the master can't be deleted")
        s.deleteChannel(b.id)
        check(track(b.id) == nil, "R STRIP MENU: Delete must remove the track")
        s.undo()
        check(track(b.id) != nil, "R STRIP MENU: Delete must undo")
        if let bus = s.project.buses.first {
            s.deleteChannel(bus.id)
            check(s.project.buses.first(where: { $0.id == bus.id }) == nil, "R STRIP MENU: Delete on an aux must remove the aux")
            s.undo()
        }
    }
}
