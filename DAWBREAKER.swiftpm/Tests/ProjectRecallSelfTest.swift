// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: a song comes back with everything (Model/ProjectRecall.swift), R PROJECT RECALL
//
// `ProjectRecallSelfTest.run` is pure (the view state, the plug-in hold, autosave timing) and
// also runs on Linux (tools/projectrecall/check.sh, which also checks every hand-written
// decoder reads back every field it saves). `SelfTest.projectRecallRegressions` saves a full
// song, opens it in a second session, recovers its autosave in a third, and checks every
// setting came back: faders, pans, sends, mutes, solos, routing, automation, 500-series and
// stock plug-in settings moved on their own faces, a plug-in switched off with its track,
// and the view.

enum ProjectRecallSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // The view: a round trip keeps every field; an old song (no view) and a view missing
        // fields open with the defaults.
        var v = ProjectViewState()
        v.tracksPointsPerBeat = 61; v.tracksScrollBeats = 12; v.tracksScrollY = 140; v.playheadBeats = 33.5
        v.focusedTrackID = UUID(); v.automationView = true; v.automationLanes = [UUID(): .pan, UUID(): .send(1)]
        v.metronomeOn = true; v.arrangeSnap = .bar; v.editorSnap = .line; v.editorPointsPerBeat = 90; v.editorRowHeight = 22
        v.followArrange = false; v.followRoll = false; v.ghostNotesOn = false; v.showMasterTrack = true; v.noteVelocity = 77
        v.editorOpen = true; v.mixerOpen = true; v.pluginAreaOpen = true; v.inspectorOpen = true; v.browserOpen = true
        v.editorHeight = 400; v.mixerHeight = 380; v.pluginHeight = 250
        let back = (try? JSONEncoder().encode(v)).flatMap { try? JSONDecoder().decode(ProjectViewState.self, from: $0) }
        check(back == v, "R PROJECT RECALL: the song's view (zoom, scroll, playhead, focus, lanes, click, snaps, panes) is saved and read back whole")
        let partial = #"{"metronomeOn":true,"playheadBeats":-4}"#.data(using: .utf8).flatMap { try? JSONDecoder().decode(ProjectViewState.self, from: $0) }
        var expect = ProjectViewState(); expect.metronomeOn = true
        check(partial == expect, "R PROJECT RECALL: a view missing fields opens with their defaults (and never a playhead before bar 1)")

        // The hold: a plug-in taken out of the graph comes back as it was left, unless its slot
        // got a new state since (a preset, an undo).
        let id = UUID(), saved = Data([1]), tweaked = Data([2]), preset = Data([3])
        var hold = PluginHold()
        hold.keep(id, state: tweaked, slotState: saved)
        check(hold.peek(id, slotState: saved) == tweaked, "R PROJECT RECALL: a plug-in switched off is saved as it was set, not as it was at the last save")
        check(hold.peek(id, slotState: preset) == nil, "R PROJECT RECALL: a preset loaded onto a switched-off plug-in wins over what it was set to")
        check(hold.take(id, slotState: saved) == tweaked && hold.count == 0 && hold.take(id, slotState: saved) == saved,
              "R PROJECT RECALL: switched on again, the plug-in loads as it was set, once")
        hold.keep(id, state: nil, slotState: saved)
        check(hold.count == 0, "R PROJECT RECALL: a plug-in with no state of its own holds nothing")

        // Autosave timing: one write per burst of changes, none during a drag, none when nothing changed.
        var rule = AutosaveRule()
        check(rule.changed() && !rule.changed() && !rule.changed(plugin: true), "R PROJECT RECALL: a burst of changes arms one autosave")
        check(rule.due(dragging: true, songChanged: true) == .wait && rule.armed, "R PROJECT RECALL: an autosave due mid-drag waits for the drag")
        check(rule.due(dragging: false, songChanged: false) == .write, "R PROJECT RECALL: a plug-in moved on its own face is autosaved")
        check(!rule.armed && rule.due(dragging: false, songChanged: false) == .nothing, "R PROJECT RECALL: nothing changed, nothing written")
        _ = rule.changed(plugin: true)
        check(rule.due(dragging: false, songChanged: false, playing: true) == .wait,
              "R PROJECT RECALL: plug-in moves during playback (automation) wait for the stop")
        check(rule.due(dragging: false, songChanged: true, playing: true) == .write,
              "R PROJECT RECALL: a change to the song during playback (a take) is autosaved at once")
    }
}

#if canImport(UIKit)
@MainActor extension SelfTest {
    static func projectRecallRegressions(_ check: (Bool, String) -> Void) {
        ProjectRecallSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-RECALL-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func session() -> Session { Session(engine: AudioEngine(), store: ProjectStore(root: folder)) }
        let s = session()
        s.renameProject("RECALL")

        // A song with something set everywhere.
        var t = Track(name: "SYNTH", kind: .midi), audio = Track(name: "VOX", kind: .audio)
        t.color = .teal; audio.color = .red
        s.edit("Recall tracks") { $0.tracks.append(t); $0.tracks.append(audio) }
        t = s.project.track(t.id) ?? t
        let bus = s.project.buses[0].id
        s.setInstrument(.internalModule(typeID: MS26Stock.descriptor.typeID), channelID: t.id)
        let module = EffectCatalog.all[0]
        guard s.loadEffect(.internalModule(typeID: module.typeID), channelID: t.id, into: nil) == nil,
              s.loadEffect(.internalModule(typeID: RedClipStock.descriptor.typeID), channelID: t.id, into: nil) == nil,
              s.loadEffect(.internalModule(typeID: PrismEQStock.descriptor.typeID), channelID: audio.id, into: nil) == nil,
              s.loadMidiEffect(.internalModule(typeID: MidiEffectCatalog.all[0].typeID), channelID: t.id, into: nil) == nil,
              let synth = s.project.track(t.id)?.instrument?.instanceID,
              let mod = s.project.track(t.id)?.rack.efxLoaded.first(where: { $0.descriptor != nil })?.instanceID,
              let clip = s.project.track(t.id)?.rack.efxLoaded.first(where: { $0.isStock })?.instanceID,
              let midiFX = s.project.track(t.id)?.midiRack.loaded.first,
              let spec = module.parameters.first, let midiSpec = midiFX.midiDescriptor?.parameters.first else {
            check(false, "R PROJECT RECALL: MS26, a 500-series module, Red Clip, PRISM and a MIDI FX must load"); return
        }
        s.setFader(t.id, decibels: -7.5); s.setPan(t.id, 0.3); s.setTrim(t.id, decibels: 2)
        s.setSend(t.id, index: 0, level: 0.4); s.setSendMode(t.id, index: 0, .preFader)
        s.setFader(audio.id, decibels: -3); s.setPan(audio.id, -0.6)
        s.setMute(audio.id, true); s.setSolo(t.id, true)
        s.setOutputBus(audio.id, to: bus)
        let moduleValue = spec.minimum + (spec.maximum - spec.minimum) * 0.73
        s.setParameter(instance: mod, spec.id, value: moduleValue)
        s.setDryWet(instance: mod, 0.6)
        s.setParameter(instance: midiFX.instanceID, midiSpec.id, value: midiSpec.maximum)
        s.addAutomationPoint(trackID: t.id, target: .volume, beat: 4, value: -12)
        s.addAutomationPoint(trackID: t.id, target: .pan, beat: 8, value: 0.5)
        s.setTempo(97, announce: false)

        // Moved on the plug-ins' own faces (kept by the plug-ins, not the song, until it is saved).
        func faceMove(_ instance: UUID, _ fraction: Double) -> (ParameterID, Double)? {
            guard let face = s.engine.stockInstance(for: instance) as? StockHostControl,
                  let c = face.hostSpecs.first(where: { $0.maximum > $0.minimum }) else { return nil }
            let value = c.minimum + (c.maximum - c.minimum) * fraction
            face.hostSet(c.id, value)
            return face.hostValue(c.id).map { (c.id, $0) }
        }
        func faceValue(_ s: Session, _ instance: UUID, _ id: ParameterID) -> Double? {
            (s.engine.stockInstance(for: instance) as? StockHostControl)?.hostValue(id)
        }
        guard let synthMove = faceMove(synth, 0.81), let clipMove = faceMove(clip, 0.37) else {
            check(false, "R PROJECT RECALL: MS26 and Red Clip must be running with controls the host can move"); return
        }

        // The view it was left in.
        s.select(audio.id)
        s.automationView = true
        s.automationTarget = [t.id: .pan]
        s.toggleMetronome()
        s.arrangeSnap = .bar
        s.editorPointsPerBeat = 77
        s.mixerPaneOpen = true
        s.arrangeScroll.set(BeatMap(startBeat: 8, pointsPerBeat: 40))

        // Save, then open in a fresh session (another launch).
        s.save()
        let url = s.store.url(for: s.project)
        let written = try? s.store.load(url)
        check(written == s.project, "R PROJECT RECALL: the saved file reads back as exactly the song that was saved")
        let s2 = session()
        s2.open(url)
        let r = s2.project
        let rt = r.track(t.id), ra = r.track(audio.id)
        check(rt?.faderDecibels == -7.5 && rt?.pan == 0.3 && rt?.inputTrimDecibels == 2 && ra?.faderDecibels == -3 && ra?.pan == -0.6,
              "R PROJECT RECALL: faders, pans and trims come back")
        check(rt?.sendLevels.first == 0.4 && rt?.sendMode(0) == .preFader && ra?.output == .bus(bus),
              "R PROJECT RECALL: sends, send modes and routing come back")
        check(ra?.mute == true && rt?.solo == true && r.tempo == 97, "R PROJECT RECALL: mutes, solos and the tempo come back")
        check(rt?.automation.count == 2 && rt?.automation.contains { $0.target == .pan && !$0.points.isEmpty } == true,
              "R PROJECT RECALL: automation comes back")
        let rmod = rt?.rack.slot(withInstance: mod)?.slot
        check(rmod?.parameters[spec.id] == spec.clamped(moduleValue) && rmod?.dryWet == 0.6,
              "R PROJECT RECALL: 500-series module knobs and Dry/Wet come back")
        check(rt?.midiRack.slot(withInstance: midiFX.instanceID)?.slot.parameters[midiSpec.id] == midiSpec.maximum,
              "R PROJECT RECALL: MIDI FX settings come back")
        s2.select(t.id)       // a deferred track loads its plug-ins when focused
        check(faceValue(s2, synth, synthMove.0) == synthMove.1, "R PROJECT RECALL: MS26 comes back as it was set on its own face")
        check(faceValue(s2, clip, clipMove.0) == clipMove.1, "R PROJECT RECALL: Red Clip comes back as it was set on its own face")
        s2.select(audio.id)
        let view = r.view
        check(view?.focusedTrackID == audio.id && s2.automationView && s2.automationTarget[t.id] == .pan && s2.metronomeOn
              && s2.arrangeSnap == .bar && s2.editorPointsPerBeat == 77 && s2.mixerPaneOpen
              && s2.arrangeScroll.pointsPerBeat == 40 && s2.arrangeScroll.beats == 8,
              "R PROJECT RECALL: the song opens with the view it was left in")

        // Recovery: changes after the save, the app stopped before another save.
        Thread.sleep(forTimeInterval: 0.05)     // the autosave must be newer than the file
        s.setFader(t.id, decibels: -20)
        guard let clipMove2 = faceMove(clip, 0.9) else { check(false, "R PROJECT RECALL: Red Clip must move again"); return }
        s.writeAutosave(wait: true)
        let s3 = session()
        check(s3.recoveryOffer?.id == s.project.id, "R PROJECT RECALL: unsaved work is offered for recovery")
        s3.acceptRecovery()
        s3.select(t.id)
        check(s3.project.track(t.id)?.faderDecibels == -20 && faceValue(s3, clip, clipMove2.0) == clipMove2.1,
              "R PROJECT RECALL: a recovered song has every fader and every plug-in setting made after the last save")
        let s4 = session()
        s4.open(url)
        check(s4.project.track(t.id)?.faderDecibels == -20, "R PROJECT RECALL: opening a song with newer unsaved work opens that work")
        let s5 = session()
        s5.declineRecovery()
        check(session().recoveryOffer == nil && (try? s5.store.loadLatest(url))?.track(t.id)?.faderDecibels == -7.5,
              "R PROJECT RECALL: Start fresh opens the saved song and never offers that autosave again")

        // Track Off unloads the plug-ins: what they were set to stays, in the song and when on again.
        guard let synthMove2 = faceMove(synth, 0.22) else { check(false, "R PROJECT RECALL: MS26 must move again"); return }
        let setTo = s.engine.stockInstance(for: synth)?.stateData()
        s.setTracksOff([t.id], off: true)
        check(s.engine.stockInstance(for: synth) == nil && s.songToWrite().track(t.id)?.instrument?.auState == setTo,
              "R PROJECT RECALL: a track switched off saves its plug-ins as they were set")
        s.setTracksOff([t.id], off: false)
        check(faceValue(s, synth, synthMove2.0) == synthMove2.1, "R PROJECT RECALL: a track switched on again plays its plug-ins as they were set")

        // Duplicating, copying and patches take the plug-ins as they are now, not as last saved.
        s.duplicateTracks([t.id], withContent: false)
        let copy = s.project.tracks.last
        check(copy?.id != t.id && copy?.instrument?.auState == s.songToWrite().track(t.id)?.instrument?.auState,
              "R PROJECT RECALL: a duplicated track sounds like the original does now")

        // The app going to the background saves the song with everything.
        s.setPan(t.id, -0.25)
        s.appLeaving()
        check((try? s.store.load(url))?.track(t.id)?.pan == -0.25, "R PROJECT RECALL: leaving the app saves the song")
    }
}
#endif
