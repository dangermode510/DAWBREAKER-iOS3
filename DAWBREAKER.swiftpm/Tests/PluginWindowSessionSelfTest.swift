// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Self-test: plug-in windows through a Session, R PLUG-IN WINDOWS
//
// Every plug-in opens in its own floating window; several stay open side by side; Quick Track
// stays in the dock; TILE, tuck (HIDE) and bring back (a tab)
// keep each window's place. Every track keeps its own windows (plug-ins, FX rack, Step
// Sequencer): only the focused track's show, each back where it was left (R TRACK WINDOWS).
// The pure rules: Tests/PluginWindowSelfTest.swift and Tests/TrackWindowsSelfTest.swift (also on Linux).

@MainActor extension SelfTest {
    static func pluginWindowRegressions(_ check: (Bool, String) -> Void) {
        PluginWindowSelfTest.run(check)
        TrackWindowsSelfTest.run(check)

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
        check(s.shownPluginWindows == [m, a1] && s.pluginAreaOpen && s.pluginDockContent == .quickTrack,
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

        // HIDE tucks, a tab shows: the same places.
        let before = s.pluginWindowLayout(in: ws).frames
        s.tuckPluginWindows()
        check(s.pluginWindowsTucked && s.shownPluginWindows.count == 3, "R PLUG-IN WINDOWS: HIDE tucks every window (they stay open)")
        s.showPluginWindows()
        check(!s.pluginWindowsTucked && s.pluginWindowLayout(in: ws).frames == before,
              "R PLUG-IN WINDOWS: a tab brings every window back exactly where it was")
        s.tuckPluginWindows()
        s.openPluginWindow(a2)
        check(!s.pluginWindowsTucked, "R PLUG-IN WINDOWS: opening a plug-in brings the tucked windows back with it")

        // Full screen: one plug-in, the front one; closing it ends full screen.
        s.togglePluginWindowFullScreen(a1)
        check(s.pluginWindowFullScreen && s.fullScreenPluginWindow == a1, "R PLUG-IN WINDOWS: ⤢ fills the screen with that window's plug-in")
        s.togglePluginWindowFullScreen()
        check(!s.pluginWindowFullScreen, "R PLUG-IN WINDOWS: ⤡ puts it back in its window")
        s.togglePluginWindowFullScreen(a1)
        s.closePluginWindow(a1)
        check(!s.pluginWindowFullScreen && s.shownPluginWindows.count == 2 && s.pluginWindowFrames[a1] == nil,
              "R PLUG-IN WINDOWS: ✕ closes that window (and its full screen) and forgets its place")

        // Every track keeps its own windows: focusing another track puts these away and shows
        // that track's own, each where it was left; focusing back brings these back.
        let kept = s.pluginWindowLayout(in: ws).frames
        s.select(other.id)
        check(s.shownPluginWindows.isEmpty && !s.hasPluginWindows && Set(s.openPluginWindows) == [m, a2],
              "R TRACK WINDOWS: focusing a track with no windows open hides the other track's (they stay open)")
        s.setInstrument(.internalModule(typeID: MS26Stock.descriptor.typeID), channelID: other.id)
        s.setInstrument(.internalModule(typeID: MS26Stock.descriptor.typeID), channelID: t.id)
        s.select(t.id)
        check(s.shownPluginWindows == [m, a2] && s.pluginWindowLayout(in: ws).frames == kept,
              "R TRACK WINDOWS: focusing the first track again brings its windows back where they were")
        if let inst2 = s.project.track(other.id)?.instrument?.instanceID {
            s.openPluginWindow(inst2)
            check(s.selectedChannelID == other.id && s.shownPluginWindows == [inst2],
                  "R TRACK WINDOWS: opening another track's plug-in focuses that track and shows only its windows")
            let placed = CGRect(x: 120, y: 60, width: 520, height: 340)
            s.setPluginWindowFrame(inst2, placed)
            s.select(t.id)
            check(s.shownPluginWindows == [m, a2], "R TRACK WINDOWS: the first track's set comes back, the second's goes")
            s.select(nil)
            check(s.shownPluginWindows == [m, a2], "R TRACK WINDOWS: with nothing selected the last focused track's windows stay")
            s.select(other.id)
            check(s.shownPluginWindows == [inst2] && s.pluginWindowLayout(in: ws).frames[inst2] == placed,
                  "R TRACK WINDOWS: the second track's window comes back in its last place")
            s.togglePluginWindowFullScreen(inst2)
            s.select(t.id)
            check(s.pluginWindowFullScreen && [m, a2].contains(s.fullScreenPluginWindow ?? UUID()),
                  "R TRACK WINDOWS: full screen shows the focused track's front window")
            s.pluginWindowFullScreen = false
            s.select(other.id)
            s.closeAllPluginWindows()
            check(!s.hasPluginWindows && Set(s.openPluginWindows) == [m, a2],
                  "R TRACK WINDOWS: Close Window closes only the focused track's windows")
            s.select(t.id)
        } else { check(false, "R TRACK WINDOWS: the second track must take an instrument") }

        // The floating FX rack: one window per track that opened it, each in its own place.
        let wasFloating = s.rackFloating, keptRackDefault = s.rackDefaultFrame
        s.setRackFloating(true)
        // The FX rack is opt-in: a track only has one once a rack was put on it (an older song's
        // bays count). Without it, openRack shows Quick Track instead.
        s.edit("PW rack") { $0.update(other.id) { $0.rack.series500Installed = true } }
        s.openRack(other.id)
        let rackPlace = CGRect(x: 300, y: 100, width: 700, height: 420)
        s.setRackWindowFrame(other.id, rackPlace)
        s.select(t.id)
        check(s.floatingRackID == nil && s.trackWindows.racks == [other.id],
              "R TRACK WINDOWS: the FX rack opened on the second track hides when the first is focused")
        s.select(other.id)
        check(s.floatingRackID == other.id && s.rackWindowFrame(other.id) == rackPlace,
              "R TRACK WINDOWS: the second track's FX rack comes back in its own place")
        s.closeRack()
        s.select(t.id); s.select(other.id)
        check(s.floatingRackID == nil && s.trackWindows.racks.isEmpty, "R TRACK WINDOWS: a closed FX rack stays closed on its track")
        s.setRackFloating(wasFloating)
        s.rackDefaultFrame = keptRackDefault
        s.select(t.id)

        // Saved with the song, never an undo step.
        check(s.project.windows == s.trackWindows, "R TRACK WINDOWS: the open windows are saved with the song")
        s.edit("PW rename") { $0.update(t.id) { $0.name = "PW A" } }
        s.closeAllPluginWindows()
        s.undo()
        check(!s.hasPluginWindows && s.project.windows == s.trackWindows,
              "R TRACK WINDOWS: undo never opens or closes a window")
        s.openPluginWindow(m)
        s.openPluginWindow(a2)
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
        // Shift-V: the pop-up windows hide (they stay open); the docks and panels stay as they are.
        s.closeAllPluginWindows()
        s.openPluginWindow(m)
        s.openRackChannelID = t.id
        s.mixerPaneOpen = true
        s.browserOpen = true
        s.playSurfaceOpen = true
        let rackBefore = s.floatingRackID
        // E: the editor opens and the pop-up windows slide off to the edges, still open.
        s.editorOpen = true
        check(s.popUpsHidden && s.shownPluginWindows == [m] && s.floatingRackID == rackBefore && !s.pluginWindowsTucked,
              "R PLUG-IN WINDOWS: opening the editor hides the pop-up windows without closing them")
        s.togglePopUpWindows()
        check(!s.popUpsHidden && s.editorOpen && s.pluginWindowLayout(in: CGSize(width: 1366, height: 860)).frames[m] != nil,
              "R PLUG-IN WINDOWS: Shift-V brings them back over the open editor as floating windows")
        s.togglePopUpWindows()
        check(s.popUpsHidden && s.hasPluginWindows && s.shownPluginWindows == [m] && s.openRackChannelID == t.id && s.floatingRackID == rackBefore,
              "R PLUG-IN WINDOWS: Shift-V hides the pop-up windows without closing them")
        check(s.mixerPaneOpen && s.browserOpen && s.playSurfaceOpen && s.editorOpen && s.pluginAreaOpen,
              "R PLUG-IN WINDOWS: Shift-V never touches the editor, mixer, Plug-ins dock, Library or Play Surfaces")
        s.togglePopUpWindows()
        check(!s.popUpsHidden && s.shownPluginWindows == [m] && s.openRackChannelID == t.id && s.mixerPaneOpen && s.editorOpen,
              "R PLUG-IN WINDOWS: Shift-V again brings the pop-up windows back as they were")
        s.togglePopUpWindows()
        s.openPluginWindow(a1)
        check(!s.popUpsHidden, "R PLUG-IN WINDOWS: opening a plug-in window while they are hidden brings them back")
        s.closeAllPluginWindows()
        s.closeRack()
        s.togglePopUpWindows()
        check(!s.popUpsHidden && s.mixerPaneOpen && s.editorOpen, "R PLUG-IN WINDOWS: with no pop-up window open Shift-V changes nothing")
        // B and X: the top of Quick Track (or the docked Efx Rack) and the Mixer is where the
        // floating windows move up to; Y, I and V: the side panels' right edge is where they move
        // right to (UI/DockClearance.swift).
        do {
            let was = (s.pluginAreaOpen, s.mixerPaneOpen, s.browserOpen, s.inspectorOpen, s.faderDockOpen)
            s.pluginAreaOpen = true; s.mixerPaneOpen = false
            let alone = s.bottomDocksTop(column: 900)
            s.mixerPaneOpen = true
            let withMixer = s.bottomDocksTop(column: 900)
            check(alone == CGFloat(900 - Session.quickTrackHeight) && (withMixer ?? 900) < (alone ?? 0),
                  "R PLUG-IN WINDOWS: Quick Track's top bar sits right above the Mixer, or the bottom bar")
            s.pluginAreaOpen = false
            check(s.bottomDocksTop(column: 900).map { $0 < 900 } == true, "R PLUG-IN WINDOWS: the Mixer alone moves windows up too")
            s.mixerPaneOpen = false
            check(s.bottomDocksTop(column: 900) == nil, "R PLUG-IN WINDOWS: with no bottom dock open no window is moved up")
            s.browserOpen = false; s.inspectorOpen = false; s.faderDockOpen = false
            check(s.sidePanelsRight(total: 1366) == nil, "R PLUG-IN WINDOWS: with no side panel open no window is moved right")
            s.browserOpen = true
            let library = s.sidePanelsRight(total: 1366) ?? 0
            check(library >= Session.leftSlotMinimum, "R PLUG-IN WINDOWS: the Library moves windows right past its border")
            s.faderDockOpen = true
            check((s.sidePanelsRight(total: 1366) ?? 0) > library, "R PLUG-IN WINDOWS: the Fader window beside the Library moves them further")
            let room = s.floatingRoom(in: CGSize(width: 1366, height: 900))
            let grid = s.pluginWindowLayout(in: CGSize(width: 1366, height: 900)).frames.values
            check(room.minX == s.sidePanelsRight(total: 1366) && grid.allSatisfy { $0.minX >= room.minX },
                  "R PLUG-IN WINDOWS: the grid fills the room right of the side panels")
            s.pluginAreaOpen = was.0; s.mixerPaneOpen = was.1; s.browserOpen = was.2; s.inspectorOpen = was.3; s.faderDockOpen = was.4
        }
        // Quick Track is a dock: Shift-V and E leave its open state alone.
        s.pluginAreaOpen = true
        s.togglePopUpWindows()
        check(s.pluginAreaOpen && !s.popUpsHidden, "R PLUG-IN WINDOWS: with no pop-up window open Shift-V leaves Quick Track open")
        s.openPluginWindow(m)
        s.togglePopUpWindows()
        check(s.popUpsHidden && s.pluginAreaOpen && s.mixerPaneOpen && s.editorOpen,
              "R PLUG-IN WINDOWS: Shift-V hides pop-ups while Quick Track and other docks stay")
        s.togglePopUpWindows()
        check(!s.popUpsHidden && s.pluginAreaOpen && s.pluginDockContent == .quickTrack,
              "R PLUG-IN WINDOWS: Shift-V again brings pop-ups back without changing Quick Track")
        s.editorOpen = false
        s.editorOpen = true
        check(s.popUpsHidden && s.pluginAreaOpen, "R PLUG-IN WINDOWS: opening the editor leaves Quick Track docked")
        s.togglePluginArea()
        s.togglePopUpWindows()
        check(!s.popUpsHidden && !s.pluginAreaOpen, "R PLUG-IN WINDOWS: Quick Track closed by hand stays closed when Shift-V brings the pop-ups back")
        s.closeAllPluginWindows()
        s.editorOpen = false
        s.closeRack()
        s.mixerPaneOpen = false; s.browserOpen = false; s.playSurfaceOpen = false; s.pluginAreaOpen = true
        s.closeAllPluginWindows()

        // A removed plug-in's window goes.
        s.openPluginWindow(m)
        s.removeMidiEffect(channelID: t.id, at: 0)
        check(!s.hasPluginWindows, "R PLUG-IN WINDOWS: removing a plug-in removes its window")
    }
}
