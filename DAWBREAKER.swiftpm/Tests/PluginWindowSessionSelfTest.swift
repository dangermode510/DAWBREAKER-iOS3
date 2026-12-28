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
        crossTrackClipRegressions(check)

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
        // A Quick Track card tap toggles: a second tap closes that window only, a third reopens it.
        s.togglePluginWindow(a2)
        check(!s.openPluginWindows.contains(a2) && s.shownPluginWindows.count == 2,
              "R PLUG-IN WINDOWS: a second tap on a card closes its plug-in window, the others stay")
        s.togglePluginWindow(a2)
        check(s.shownPluginWindows.contains(a2) && s.openPluginWindows.last == a2,
              "R PLUG-IN WINDOWS: tapping the card again opens its window again")
        s.pluginWindowsTucked = true
        s.togglePluginWindow(a2)
        check(s.shownPluginWindows.contains(a2) && !s.pluginWindowsTucked,
              "R PLUG-IN WINDOWS: a card tap with its window tucked brings it back, never closes it")
        s.openPluginWindow(m)

        // Moved by hand, then TILE.
        let moved = CGRect(x: 40, y: 40, width: 500, height: 320)
        s.setPluginWindowFrame(a1, moved)
        let keptFrame = s.pluginPlate(a1).map { PluginWindowLayout.fitted(moved, $0, in: ws) } ?? moved
        check(s.pluginWindowLayout(in: ws).frames[a1] == keptFrame, "R PLUG-IN WINDOWS: a window moved by hand stays where it was put, preserving a faceplate's aspect ratio")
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

        // B and Shift-V independently control the dock and the floating windows. Exercise
        // all four combinations, without making a project edit or forgetting saved windows.
        let bFrames = s.pluginWindowFrames, bOpen = s.openPluginWindows
        let bProject = s.project, bUndo = s.history.undoCount, bRedo = s.history.canRedo
        let bTransport = s.isTransportPlaying, bArmed = s.recordArmed, bTake = s.takeInProgress
        s.togglePluginArea()
        check(!s.pluginAreaOpen && !s.popUpsHidden && s.pluginWindowShowing(m)
              && s.shownFloatingWindows.contains(.plugins) && s.openFloatingWindowIDs.contains(.plugin(m)),
              "R B WINDOWS: B closes only Quick Track; the plug-in faces remain visible")
        s.togglePopUpWindows()
        check(!s.pluginAreaOpen && s.popUpsHidden && !s.pluginWindowShowing(m)
              && !s.shownFloatingWindows.contains(.plugins),
              "R B WINDOWS: Shift-V hides the faces even with Quick Track closed")
        check(s.openPluginWindows == bOpen && s.pluginWindowFrames == bFrames
              && s.project == bProject && s.history.undoCount == bUndo && s.history.canRedo == bRedo
              && s.isTransportPlaying == bTransport && s.recordArmed == bArmed && s.takeInProgress == bTake,
              "R B WINDOWS: B and Shift-V do not edit the project, window frames, undo or recording")
        s.select(other.id)
        check(s.popUpsHidden && s.shownPluginWindows.isEmpty, "R B WINDOWS: no old windows appear on changing tracks while hidden")
        s.select(t.id)
        check(s.popUpsHidden && !s.pluginWindowShowing(a1), "R B WINDOWS: refocusing the owner preserves Shift-V")
        s.togglePopUpWindows()
        check(!s.pluginAreaOpen && !s.popUpsHidden && s.pluginWindowShowing(m)
              && s.pluginWindowFrames == bFrames && s.openPluginWindows == bOpen,
              "R B WINDOWS: Shift-V shows the same windows without reopening Quick Track")
        s.togglePluginArea()
        check(s.pluginAreaOpen && s.pluginWindowShowing(m), "R B WINDOWS: B opens Quick Track without hiding the faces")
        s.togglePopUpWindows()
        check(s.pluginAreaOpen && s.popUpsHidden && !s.pluginWindowShowing(m), "R B WINDOWS: Shift-V leaves Quick Track and arrangement usable without the faces")
        s.togglePluginArea(); s.togglePluginArea()
        check(s.pluginAreaOpen && s.popUpsHidden && !s.pluginWindowShowing(m), "R B WINDOWS: B never overrides Shift-V")
        s.togglePopUpWindows()
        check(s.pluginAreaOpen && s.pluginWindowShowing(m), "R B WINDOWS: Shift-V again restores the faces with Quick Track open")

        s.tuckPluginWindows()
        s.togglePluginArea(); s.togglePluginArea()
        check(s.pluginWindowsTucked && !s.pluginWindowShowing(m), "R B WINDOWS: B preserves manual HIDE")
        s.togglePopUpWindows(); s.togglePopUpWindows()
        check(s.pluginWindowsTucked && !s.popUpsHidden && !s.pluginWindowShowing(m)
              && !s.openFloatingWindowIDs.contains(.plugin(m)), "R B WINDOWS: Shift-V returns manually tucked tabs, not untucked faces")
        s.showPluginWindows()
        check(s.pluginWindowShowing(m), "R B WINDOWS: a tab still restores a manually tucked face")

        // A full-screen cover must actually dismiss when hiding; showing the windows again
        // returns to the saved floating frame, not the modal cover (which could hold keys).
        for dockOpen in [true, false] {
            if s.pluginAreaOpen != dockOpen { s.togglePluginArea() }
            s.togglePluginWindowFullScreen(a1)
            let fullScreenFrames = s.pluginWindowFrames
            check(s.pluginWindowFullScreen && s.fullScreenPluginWindow == a1, "R B WINDOWS: full-screen face opens with either dock state")
            s.togglePopUpWindows()
            check(!s.pluginWindowFullScreen && s.popUpsHidden && s.pluginAreaOpen == dockOpen, "R B WINDOWS: Shift-V dismisses the cover but not Quick Track")
            s.togglePopUpWindows()
            check(!s.pluginWindowFullScreen && s.pluginWindowShowing(a1) && s.pluginAreaOpen == dockOpen
                  && s.pluginWindowFrames == fullScreenFrames, "R B WINDOWS: Shift-V restores the full-screen plug-in to its floating frame")
        }
        s.togglePopUpWindows()
        s.openPluginWindow(m)
        check(!s.pluginAreaOpen && !s.popUpsHidden && s.pluginWindowShowing(m), "R B WINDOWS: explicit plug-in open reveals hidden windows without opening the dock")
        s.togglePluginArea()
        // Compact layout selects an existing hidden tab before toggling it closed, without
        // changing either the pop-up state or Mixer's open state.
        s.mixerPaneOpen = true
        s.compactDockLayoutActive = true
        s.selectCompactDock(.mixer)
        s.togglePopUpWindows()
        s.togglePluginArea()
        check(s.pluginAreaOpen && s.visibleCompactDock == .plugins && s.popUpsHidden && !s.pluginWindowShowing(m),
              "R B WINDOWS: B selects an existing compact Quick Track tab, preserving Shift-V")
        s.togglePopUpWindows()
        check(s.pluginAreaOpen && s.visibleCompactDock == .plugins && s.pluginWindowShowing(m),
              "R B WINDOWS: compact Shift-V shows faces without changing the selected tab")
        s.togglePluginArea()
        check(!s.pluginAreaOpen && s.pluginWindowShowing(m) && s.mixerPaneOpen && s.visibleCompactDock == .mixer,
              "R B WINDOWS: next B closes Quick Track only, returning compact focus to Mixer")
        s.togglePopUpWindows(); s.togglePopUpWindows()
        check(!s.pluginAreaOpen && s.pluginWindowShowing(m) && s.visibleCompactDock == .mixer,
              "R B WINDOWS: Shift-V restores faces over compact Mixer with Quick Track closed")
        s.togglePluginArea()
        check(s.pluginAreaOpen && s.visibleCompactDock == .plugins && s.pluginWindowShowing(m),
              "R B WINDOWS: compact B restores Quick Track independently of faces")
        s.compactDockLayoutActive = false
        s.mixerPaneOpen = false
        s.openPluginWindow(a2)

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
            // Quick Track open: the Play Surface window, which opens low, moves up above it.
            s.browserOpen = false; s.faderDockOpen = false; s.mixerPaneOpen = false; s.pluginAreaOpen = true
            let surfaceWas = (s.playSurfaceOpen, s.playSurfaceFrame)
            s.playSurfaceOpen = true; s.playSurfaceFrame = nil
            s.clearDockedWindows(in: CGSize(width: 1366, height: 900))
            check(s.playSurfaceFrame.map { $0.maxY <= CGFloat(900 - Session.quickTrackHeight) + 0.01 } == true,
                  "R PLUG-IN WINDOWS: the Play Surface window moves up above Quick Track")
            s.playSurfaceOpen = surfaceWas.0; s.playSurfaceFrame = surfaceWas.1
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
        check(!s.popUpsHidden && !s.pluginAreaOpen && s.pluginWindowShowing(m), "R PLUG-IN WINDOWS: Quick Track closed by hand stays closed when Shift-V actually restores the plug-in face")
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

    /// Clips picked together across tracks: no track's windows pop up, and Mute acts on every
    /// picked clip, audio and MIDI (R TRACK WINDOWS, R CLIP MUTE).
    static func crossTrackClipRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-XT-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var keys = Track(name: "XT KEYS", kind: .midi)
        var vox = Track(name: "XT VOX", kind: .audio)
        let m1 = Region(kind: .midi, name: "M1", startBeats: 0, lengthBeats: 4)
        let m2 = Region(kind: .midi, name: "M2", startBeats: 8, lengthBeats: 4)
        let a1 = Region(kind: .audio, name: "A1", startBeats: 0, lengthBeats: 4)
        keys.regions = [m1, m2]
        vox.regions = [a1]
        s.edit("XT tracks") { $0.tracks.append(keys); $0.tracks.append(vox) }
        let setting = AppSettings.shared.selectTrackOnRegionSelection
        AppSettings.shared.selectTrackOnRegionSelection = true
        defer { AppSettings.shared.selectTrackOnRegionSelection = setting }

        // A plain pick brings its track's windows.
        s.selectTrackForRegion(keys.id, bringWindows: s.regionPickBringsWindows(m1.id, adding: false))
        s.selectRegionForDirectHit(m1.id)
        check(s.selectedChannelID == keys.id && s.windowTrackID == keys.id, "R TRACK WINDOWS: a plain clip pick brings its track's windows")
        // Shift-click a clip on another track: the focus moves, the windows stay with KEYS.
        check(!s.regionPickBringsWindows(a1.id, adding: true), "R TRACK WINDOWS: adding a clip on another track is a cross-track pick")
        s.selectTrackForRegion(vox.id, bringWindows: s.regionPickBringsWindows(a1.id, adding: true))
        s.toggleRegionInSelection(a1.id)
        check(s.selectedChannelID == vox.id && s.windowTrackID == nil && s.shownPluginWindows.isEmpty,
              "R TRACK WINDOWS: clips picked together across tracks put every pop-up window away")
        // Grabbing a clip of that selection (a drag) keeps them away too.
        check(!s.regionPickBringsWindows(m1.id, adding: false), "R TRACK WINDOWS: a drag of a cross-track selection pops up no windows")
        // A clip outside the selection picked on its own: its track's windows still come.
        check(s.regionPickBringsWindows(m2.id, adding: false), "R TRACK WINDOWS: a clip picked on its own brings its track's windows")
        s.selectTrackForRegion(keys.id, bringWindows: true)
        check(s.windowTrackID == keys.id, "R TRACK WINDOWS: a pick back on one track brings its windows back")
        s.selectTrackForRegion(vox.id, bringWindows: false)

        // Mute from the region menu on one clip of the selection: every picked clip, one undo.
        s.toggleRegionInSelection(m2.id)
        s.setRegionMuted(a1.id, trackID: vox.id, true)
        let muted = { (t: UUID, r: UUID) in s.project.track(t)?.region(r)?.muted == true }
        check(muted(keys.id, m1.id) && muted(keys.id, m2.id) && muted(vox.id, a1.id) && s.history.undoLabel == "Mute Regions",
              "R CLIP MUTE: Mute on one clip of a selection mutes every picked clip, audio and MIDI, in one undo step")
        s.undo()
        check(!muted(keys.id, m1.id) && !muted(keys.id, m2.id) && !muted(vox.id, a1.id), "R CLIP MUTE: one undo unmutes them all")
        s.redo()
        check(muted(keys.id, m1.id) && muted(keys.id, m2.id) && muted(vox.id, a1.id),
              "R CLIP MUTE: one redo restores the full audio and MIDI selection's mute")
        s.undo()
        // ⌃M: mixed → all muted; all muted → all unmuted.
        s.setRegionMuted(m1.id, trackID: keys.id, true)
        check(muted(keys.id, m1.id) && muted(keys.id, m2.id), "R CLIP MUTE: the Inspector's Mute row acts on the selection too")
        s.undo()
        s.edit("XT one muted") { $0.update(keys.id) { $0.update(region: m1.id) { $0.muted = true } } }
        s.toggleMuteSelectedRegions()
        check(muted(keys.id, m1.id) && muted(keys.id, m2.id) && muted(vox.id, a1.id), "R CLIP MUTE: ⌃M mutes every picked clip when any plays")
        s.toggleMuteSelectedRegions()
        check(!muted(keys.id, m1.id) && !muted(keys.id, m2.id) && !muted(vox.id, a1.id), "R CLIP MUTE: ⌃M again unmutes them all")
        // Pressing a picked clip to drag it keeps the group; tapping it leaves just it picked.
        s.selectRegionForDirectHit(m2.id)
        check(s.groupSelection(containing: m2.id) == [m1.id, m2.id, a1.id], "R CLIP MUTE: pressing a picked clip to drag it keeps the group")
        s.selectRegionForTap(m2.id)
        check(s.selectedRegionID == m2.id && s.selectedRegionIDs.isEmpty, "R CLIP MUTE: tapping one clip of a group leaves just it picked")
        // A single clip on its own: just it.
        s.setRegionMuted(m2.id, trackID: keys.id, true)
        check(muted(keys.id, m2.id) && !muted(keys.id, m1.id) && s.history.undoLabel == "Mute Region", "R CLIP MUTE: one clip picked mutes only it")
    }
}
