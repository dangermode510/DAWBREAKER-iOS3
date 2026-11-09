// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Self-test: plug-in windows through a Session, R PLUG-IN WINDOWS
//
// Every plug-in opens in its own floating window; several stay open side by side; Quick Track
// stays in the dock; TILE, tuck (three-finger swipe down / HIDE) and bring back (swipe down again)
// keep each window's place; a lone window follows the selected track, several never do.
// The pure rules: Tests/PluginWindowSelfTest.swift (also on Linux).

@MainActor extension SelfTest {
    static func pluginWindowRegressions(_ check: (Bool, String) -> Void) {
        PluginWindowSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-PW-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let t = Track(name: "PW", kind: .midi)
        let other = Track(name: "PW2", kind: .midi)
        s.edit("PW tracks") { $0.tracks.append(t); $0.tracks.append(other) }
        s.select(t.id)
        s.pluginAreaOpen = true
        let midi = PluginSource.internalModule(typeID: MidiEffectCatalog.all[0].typeID)
        let prism = PluginSource.internalModule(typeID: PrismEQStock.descriptor.typeID)
        guard s.loadMidiEffect(midi, channelID: t.id, into: nil) == nil,
              s.loadEffect(prism, channelID: t.id, into: nil) == nil,
              s.loadEffect(.internalModule(typeID: DownshiftProcessor.stockTypeID), channelID: t.id, into: nil) == nil,
              let m = s.project.track(t.id)?.midiRack.loaded.first?.instanceID,
              let a1 = s.project.track(t.id)?.rack.quickLoaded.first?.instanceID,
              let a2 = s.project.track(t.id)?.rack.quickLoaded.dropFirst().first?.instanceID else {
            check(false, "R PLUG-IN WINDOWS: a MIDI FX and two Audio FX must load"); return
        }
        s.closeAllPluginWindows()
        check(!s.hasPluginWindows && s.pluginDockContent == .quickTrack, "R PLUG-IN WINDOWS: Close Window closes them all, Quick Track stays")

        // Quick Track's cards: MIDI FX, then Audio FX, each its own window; Quick Track stays.
        s.openPluginWindow(m)
        s.openPluginWindow(a1)
        check(s.livePluginWindows == [m, a1] && s.pluginAreaOpen && s.pluginDockContent == .quickTrack,
              "R PLUG-IN WINDOWS: a MIDI FX then an Audio FX open two windows; Quick Track stays in the dock")
        check(s.pluginWindowKind(m) == .midiFX && s.pluginWindowKind(a1) == .audioFX, "R PLUG-IN WINDOWS: each window knows its kind")
        s.openPluginWindow(a2)
        let ws = CGSize(width: 1366, height: 860)
        let layout = s.pluginWindowLayout(in: ws)
        check(layout.order == [m, a1, a2], "R PLUG-IN WINDOWS: the grid's order is MIDI FX, then Audio FX in chain order")
        if let fm = layout.frames[m], let fa = layout.frames[a2] {
            check(fm.midX < fa.midX, "R PLUG-IN WINDOWS: the MIDI FX window sits left of the Audio FX windows")
        } else { check(false, "R PLUG-IN WINDOWS: every open window must have a frame") }
        // Opening an open one brings it to the front; nothing new opens.
        s.openPluginWindow(m)
        check(s.openPluginWindows.count == 3 && s.openPluginWindows.last == m, "R PLUG-IN WINDOWS: opening an open plug-in brings its window to the front")

        // Moved by hand, then TILE.
        let moved = CGRect(x: 40, y: 40, width: 500, height: 320)
        s.setPluginWindowFrame(a1, moved)
        check(s.pluginWindowLayout(in: ws).frames[a1] == moved, "R PLUG-IN WINDOWS: a window moved by hand stays where it was put")
        s.tilePluginWindows()
        check(s.pluginWindowLayout(in: ws).frames[a1] == layout.frames[a1], "R PLUG-IN WINDOWS: TILE puts it back in its grid cell")
        s.setPluginWindowFrame(a1, moved)

        // Three fingers down hides (tucks), down again shows: the same places.
        let before = s.pluginWindowLayout(in: ws).frames
        s.pluginWindowSwipe(.down)
        check(s.pluginWindowsTucked && s.livePluginWindows.count == 3, "R PLUG-IN WINDOWS: three fingers down hides every window (they stay open)")
        s.pluginWindowSwipe(.down)
        check(!s.pluginWindowsTucked && s.pluginWindowLayout(in: ws).frames == before,
              "R PLUG-IN WINDOWS: three fingers down again brings every window back exactly where it was")
        s.togglePluginWindowsTucked()
        check(s.pluginWindowsTucked, "R PLUG-IN WINDOWS: the tuck toggle tucks")
        s.openPluginWindow(a2)
        check(!s.pluginWindowsTucked, "R PLUG-IN WINDOWS: opening a plug-in brings the tucked windows back with it")

        // Full screen: one plug-in, the front one; closing it ends full screen.
        s.togglePluginWindowFullScreen(a1)
        check(s.pluginWindowFullScreen && s.fullScreenPluginWindow == a1, "R PLUG-IN WINDOWS: ⤢ fills the screen with that window's plug-in")
        s.togglePluginWindowFullScreen()
        check(!s.pluginWindowFullScreen, "R PLUG-IN WINDOWS: ⤡ puts it back in its window")
        s.togglePluginWindowFullScreen(a1)
        s.closePluginWindow(a1)
        check(!s.pluginWindowFullScreen && s.livePluginWindows.count == 2 && s.pluginWindowFrames[a1] == nil,
              "R PLUG-IN WINDOWS: ✕ closes that window (and its full screen) and forgets its place")

        // Several windows never follow the selection; a lone one does, keeping its place.
        s.select(other.id)
        check(Set(s.livePluginWindows) == [m, a2], "R PLUG-IN WINDOWS: selecting another track leaves a layout of several windows alone")
        s.select(t.id)
        s.setInstrument(.internalModule(typeID: MS26Stock.descriptor.typeID), channelID: t.id)
        s.setInstrument(.internalModule(typeID: MS26Stock.descriptor.typeID), channelID: other.id)
        s.closeAllPluginWindows()
        if let inst = s.project.track(t.id)?.instrument?.instanceID {
            s.openPluginWindow(inst)
            s.setPluginWindowFrame(inst, moved)
            s.select(other.id)
            let followed = s.project.track(other.id)?.instrument?.instanceID
            check(followed != nil && s.livePluginWindows == [followed!] && s.pluginWindowFrames[followed!] == moved,
                  "R PLUG-IN WINDOWS: a lone window follows the selected track and keeps its place")
        } else { check(false, "R PLUG-IN WINDOWS: the MIDI track must take an instrument") }
        s.closeAllPluginWindows()
        // The power key on a window's bar: off and on again, each one undo step, for every kind.
        if let inst = s.project.track(t.id)?.instrument?.instanceID {
            for id in [m, a2, inst] {
                s.togglePluginOn(id)
                let off = s.pluginIsOn(id) == false
                s.undo()
                let undone = s.pluginIsOn(id) == true
                s.togglePluginOn(id); s.togglePluginOn(id)
                check(off && undone && s.pluginIsOn(id) == true, "R PLUG-IN WINDOWS: the power key turns a \(s.pluginWindowKind(id)?.label ?? "plug-in") off and on (one undo step)")
            }
            s.togglePluginOn(inst)
            check(s.project.track(t.id)?.instrument?.bypassed == true && s.project.track(t.id)?.instrument?.instanceID == inst,
                  "R PLUG-IN WINDOWS: an instrument turned off stays loaded on its track")
            s.togglePluginOn(inst)
        }
        // Projects saved before the instrument had a power key open with it on.
        if let old = #"{"instanceID":"3F2504E0-4F89-11D3-9A0C-0305E82C3301","source":{"internalModule":{"typeID":"danger.ms26"}}}"#.data(using: .utf8) {
            let slot = try? JSONDecoder().decode(InstrumentSlot.self, from: old)
            let fresh = InstrumentSlot(source: .internalModule(typeID: "danger.ms26"))
            let round = (try? JSONEncoder().encode(fresh)).flatMap { try? JSONDecoder().decode(InstrumentSlot.self, from: $0) }
            check((slot == nil || slot?.bypassed == false) && round == fresh, "R PLUG-IN WINDOWS: an instrument saved without a power state opens on")
        }
        // Shift-V: nothing but the arrangement; again brings back exactly what it cleared.
        s.closeAllPluginWindows()
        s.openPluginWindow(m)
        s.openRackChannelID = t.id
        s.mixerPaneOpen = true
        s.browserOpen = true
        s.playSurfaceOpen = true
        s.arrangementOnlyPress()
        check(s.floatingRackID == nil && s.openRackChannelID == nil && !s.mixerPaneOpen && !s.browserOpen && !s.playSurfaceOpen
              && !s.pluginAreaOpen && s.pluginWindowsTucked && s.pluginTabsHidden && s.hasPluginWindows
              && !s.arrangementOnlyNow().anythingShowing,
              "R PLUG-IN WINDOWS: Shift-V hides the FX rack and plug-in windows (tabs too) and closes every other window and panel")
        s.arrangementOnlyPress()
        check(s.openRackChannelID == t.id && s.mixerPaneOpen && s.browserOpen && s.playSurfaceOpen && s.pluginAreaOpen
              && !s.pluginWindowsTucked && !s.pluginTabsHidden && s.livePluginWindows == [m],
              "R PLUG-IN WINDOWS: Shift-V again brings back the rack, the plug-in windows and every window it closed")
        var settingsShown = true
        s.arrangementOnlyPress(settingsOpen: true, closeSettings: { settingsShown = false })
        check(!settingsShown, "R PLUG-IN WINDOWS: Shift-V closes Settings too")
        s.arrangementOnlyPress()
        s.openRackChannelID = nil
        s.mixerPaneOpen = false; s.browserOpen = false; s.playSurfaceOpen = false; s.pluginAreaOpen = true
        s.closeAllPluginWindows()

        // A removed plug-in's window goes.
        s.openPluginWindow(m)
        s.removeMidiEffect(channelID: t.id, at: 0)
        check(!s.hasPluginWindows, "R PLUG-IN WINDOWS: removing a plug-in removes its window")
    }
}
