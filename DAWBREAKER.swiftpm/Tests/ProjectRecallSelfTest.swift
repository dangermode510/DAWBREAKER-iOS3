// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(AudioToolbox)
import AudioToolbox
#endif

// MARK: - Self-test: a song comes back with everything (Model/ProjectRecall.swift), R PROJECT RECALL
//
// `ProjectRecallSelfTest.run` is pure (the view state, the plug-in hold, autosave timing) and
// also runs on Linux (tools/projectrecall/check.sh, which also checks every hand-written
// decoder reads back every field it saves). `SelfTest.projectRecallRegressions` saves a full
// song, opens it in a second session, recovers its autosave in a third, and checks every
// setting came back: faders, pans, sends, mutes, solos, routing, automation, 500-series and
// stock plug-in settings moved on their own faces, a plug-in switched off with its track,
// and the view. `auv3RecallRegressions` does the same with an external AUv3 (Apple's AUDelay,
// on every iPad): set on its own parameter tree the way its own view sets it, saved, reopened
// and recovered, its full state written verbatim.

enum ProjectRecallSelfTest {
    /// For a failure message: whether the plug-in was still loaded, and where two saved states
    /// part (their sizes, the first differing byte and the text around it).
    static func why(loaded: Bool, _ a: Data?, _ b: Data?) -> String {
        var out = loaded ? "still loaded; " : ""
        guard let a, let b else { return out + "state \(a == nil ? "missing" : "present") vs \(b == nil ? "missing" : "present")" }
        out += "\(a.count) vs \(b.count) bytes"
        guard let i = zip(a, b).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset ?? (a.count == b.count ? nil : min(a.count, b.count)) else {
            return out + ", same"
        }
        let near = { (d: Data) in String(decoding: d[max(0, i - 24)..<min(d.count, i + 24)], as: UTF8.self) }
        return out + ", first difference at \(i): …\(near(a))… vs …\(near(b))…"
    }

    static func run(_ check: (Bool, String) -> Void) {
        // The view: a round trip keeps every field; an old song (no view) and a view missing
        // fields open with the defaults.
        var v = ProjectViewState()
        v.tracksPointsPerBeat = 61; v.tracksScrollBeats = 12; v.tracksScrollY = 140; v.playheadBeats = 33.5
        v.focusedTrackID = UUID(); v.automationView = true; v.automationLanes = [UUID(): .pan, UUID(): .send(1)]
        v.metronomeOn = true; v.arrangeSnap = .bar; v.editorSnap = .line; v.editorPointsPerBeat = 90; v.editorRowHeight = 22
        v.followArrange = false; v.followRoll = false; v.followAudio = false; v.ghostNotesOn = false; v.showMasterTrack = true; v.newNoteVelocity = 77
        v.editorOpen = true; v.mixerOpen = true; v.pluginAreaOpen = true; v.inspectorOpen = true; v.browserOpen = true
        v.editorHeight = 400; v.mixerHeight = 380; v.pluginHeight = 250
        let back = (try? JSONEncoder().encode(v)).flatMap { try? JSONDecoder().decode(ProjectViewState.self, from: $0) }
        check(back == v, "R PROJECT RECALL: the song's view (zoom, scroll, playhead, focus, lanes, click, snaps, Follow keys, panes) is saved and read back whole")
        let partial = #"{"metronomeOn":true,"playheadBeats":-4}"#.data(using: .utf8).flatMap { try? JSONDecoder().decode(ProjectViewState.self, from: $0) }
        var expect = ProjectViewState(); expect.metronomeOn = true
        check(partial == expect, "R PROJECT RECALL: a view missing fields opens with their defaults (and never a playhead before bar 1)")
        check(SnapValue.smartDefault == .line && ProjectViewState().arrangeSnap == .smartDefault && ProjectViewState().editorSnap == .smartDefault
              && partial?.arrangeSnap == .smartDefault && partial?.editorSnap == .smartDefault,
              "R PROJECT RECALL: a new song, and a view saved without snaps, opens the Tracks area and the piano roll on Smart snap")
        func oldSong(_ json: String) -> Int? { json.data(using: .utf8).flatMap { try? JSONDecoder().decode(ProjectViewState.self, from: $0) }?.newNoteVelocity }
        check(ProjectViewState().newNoteVelocity == 127 && oldSong(#"{"noteVelocity":100}"#) == 127 && oldSong(#"{"noteVelocity":64}"#) == 64
              && oldSong(#"{"noteVelocity":100,"newNoteVelocity":100}"#) == 100,
              "R PROJECT RECALL: new notes start at 127; an older song's untouched 100 opens at 127, a velocity picked (or 100 picked since) stays")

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
        // Exercise an actual first save under iPadOS's app-owned temporary path. On Apple
        // systems the existing directory may resolve through the /private/var alias while
        // the absent file does not. Both spellings of an available alias must work.
        let fm = FileManager.default
        let probe = folder.appendingPathComponent("PathProbe", isDirectory: true)
        let probeStore = ProjectStore(root: probe)
        var spellings = [probe]
        let path = probe.path
        let alternate: String? = path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count))
            : (path.hasPrefix("/var/") ? "/private" + path : nil)
        if let alternate, fm.fileExists(atPath: alternate) {
            spellings.append(URL(fileURLWithPath: alternate, isDirectory: true))
        }
        for (n, spelling) in spellings.enumerated() {
            let store = n == 0 ? probeStore : ProjectStore(root: spelling)
            var p = Project(); p.name = "First Write \(n)"
            let file = store.url(for: p)
            check(!fm.fileExists(atPath: file.path) && InputPath.inside(spelling, file.lastPathComponent, existing: false) == file,
                  "R PROJECT RECALL: a new destination under the actual app tmp directory is authorized (spelling \(n))")
            do {
                try store.save(p)
                check((try? store.load(file))?.id == p.id, "R PROJECT RECALL: native first write reads back (spelling \(n))")
                p.tempo = 103; try store.save(p)
                check((try? store.load(file))?.tempo == 103, "R PROJECT RECALL: native replacement reads back (spelling \(n))")
            } catch {
                check(false, "R PROJECT RECALL: native path spelling \(n) save failed: \(error)")
            }
        }
        if spellings.count == 2 {
            let legacyName = "Legacy Alias Tape"
            let canonical = probeStore.url(forName: legacyName)
            let alternate = spellings[1].appendingPathComponent(canonical.lastPathComponent)
            do {
                try Data(#"{"name":"Legacy Alias Tape"}"#.utf8).write(to: canonical)
                let old = try probeStore.loadLatest(alternate)
                check(ProjectStore.sameTapeLocation(canonical, alternate) &&
                      (try? probeStore.load(canonical))?.id == old.id,
                      "R PROJECT RECALL: alternate native sandbox spelling keeps the same legacy tape ID")
                var changed = old; changed.tempo = 103
                try probeStore.save(changed)
                check((try? probeStore.load(canonical))?.tempo == 103,
                      "R PROJECT RECALL: an alias-opened native tape can save repeatedly")
            } catch { check(false, "R PROJECT RECALL: legacy alias save failed: \(error.localizedDescription)") }
        }
        // A real refused manual save must expose the reason and the existing Save As
        // recovery prompt. The other tape and arrangement survive; the copy saves normally.
        let failureStore = ProjectStore(root: folder.appendingPathComponent("SaveRecoveryProbe", isDirectory: true))
        do {
            var other = Project(); other.name = "Refused Original"
            try failureStore.save(other)
            let original = try Data(contentsOf: failureStore.url(for: other))
            let recovery = Session(engine: AudioEngine(), store: failureStore)
            recovery.renameProject(other.name)
            let before = recovery.project
            let switched = recovery.saveBeforeLeaving(offerCopyOnRefusal: true)
            check(!switched && recovery.savingProjectAs && recovery.project == before &&
                  recovery.lastSaveError == "ANOTHER PROJECT HAS THAT NAME",
                  "R PROJECT RECALL: failed Projects navigation keeps song and offers recoverable Save As")
            let copied = recovery.saveProjectAs("Recovery Copy")
            check(copied == nil && recovery.lastSaveError == nil && recovery.project.id != other.id &&
                  recovery.project.name == "Recovery Copy" && recovery.save(),
                  "R PROJECT RECALL: recovery copy clears save error and saves again")
            check((try? Data(contentsOf: failureStore.url(for: other))) == original &&
                  (try? failureStore.loadLatest(failureStore.url(for: recovery.project)))?.id == recovery.project.id,
                  "R PROJECT RECALL: recovery leaves original bytes intact and reopens the copy")
        } catch { check(false, "R PROJECT RECALL: save recovery fixture failed: \(error.localizedDescription)") }

        // The normal JSON decoder rejects a finite anchor that would trap during audio-frame
        // conversion, and duplicate region UUIDs that would overwrite global render/selection maps.
        var corruptTape = Project()
        var region = Region(kind: .audio, name: "Loop Window", startBeats: 0, lengthBeats: 4)
        region.audioLoopAnchorBeats = 1e300
        var first = Track(name: "First", kind: .audio); first.regions = [region]
        corruptTape.tracks = [first]
        func decodes(_ p: Project) -> Bool {
            guard let data = try? JSONEncoder().encode(p) else { return false }
            return (try? JSONDecoder().decode(Project.self, from: data)) != nil
        }
        check(!decodes(corruptTape), "R PROJECT RECALL: giant finite explicit loop anchor refused before playback")
        region.audioLoopAnchorBeats = -2; first.regions = [region]; corruptTape.tracks = [first]
        check(decodes(corruptTape), "R PROJECT RECALL: valid negative reverse-loop anchor remains decodable")
        var second = Track(name: "Second", kind: .audio); second.regions = [region]
        corruptTape.tracks.append(second)
        check(!decodes(corruptTape), "R PROJECT RECALL: duplicate region identities across distinct tracks refused")
        second.regions[0].id = UUID(); corruptTape.tracks[1] = second
        check(decodes(corruptTape), "R PROJECT RECALL: unique cross-track regions remain decodable")
        // A late chord can legitimately end less than one editing tick after
        // its attack. The actual native ProjectStore must keep both positions.
        let shortOpen = MIDIRecordOpen(pitch: 60, beat: 15.999, velocity: 100, channel: 0, voice: nil)
        let bounds = shortOpen.completedBounds(quantizedStart: shortOpen.beat, rawEnd: 16, cycleEnd: 16, forcedBoundary: true)
        let short = MidiNote(pitch: 60, startBeats: bounds.start, lengthBeats: bounds.end - bounds.start, velocity: 100)
        var edgeRegion = Region(kind: .midi, name: "Cycle Edge", startBeats: 0, lengthBeats: 16)
        edgeRegion.notes = [short]
        var edgeTrack = Track(name: "Cycle Edge Keys", kind: .midi); edgeTrack.regions = [edgeRegion]
        var edgeTape = Project(); edgeTape.name = "Cycle Edge"; edgeTape.tracks = [edgeTrack]
        do {
            try probeStore.save(edgeTape)
            let opened = try probeStore.load(probeStore.url(for: edgeTape))
            check(opened.tracks.first?.regions.first?.notes.first == short,
                  "R PROJECT RECALL: sub-minimum recorded cycle-edge note survives real save and reopen")
        } catch { check(false, "R PROJECT RECALL: cycle-edge note save failed: \(error)") }
        let dangling = probe.appendingPathComponent("Denied.dawbreaker")
        do {
            try fm.createSymbolicLink(at: dangling, withDestinationURL: folder.appendingPathComponent("not-created.dawbreaker"))
            check(InputPath.inside(probe, dangling.lastPathComponent, existing: false) == nil,
                  "R PROJECT RECALL: native missing-leaf save still refuses dangling symlinks")
        } catch {
            check(false, "R PROJECT RECALL: could not create isolated dangling symlink test: \(error)")
        }
        func session() -> Session { Session(engine: AudioEngine(), store: ProjectStore(root: folder)) }
        let s = session()
        // An attempted deck switch while background export is active must not stop/alter the
        // session before open refuses it. Set only the isolated test session's intent, not
        // the actual audio device; preserve the insertion cursor and render job too.
        let beforeIntent = s.transportIntent, beforeInsertion = s.marqueeInsertionBeat
        s.transportIntent = (true, ProcessInfo.processInfo.systemUptime)
        s.marqueeInsertionBeat = 3.25
        let intended = s.transportIntent
        let beforeSong = s.project
        if s.beginRender("SELF TEST EXPORT", background: true) {
            let beforeJob = s.renderJob
            let refused = !s.load(projectAt: folder.appendingPathComponent("Must Not Open.dawbreaker"))
            check(refused && s.project == beforeSong && s.renderJob == beforeJob,
                  "R PROJECT RECALL: opening another tape during export leaves the originating session and job intact")
            check(s.transportIntent?.playing == intended?.playing && s.transportIntent?.at == intended?.at && s.marqueeInsertionBeat == 3.25,
                  "R PROJECT RECALL: rejected export-time deck switch must not clear transport intent or insertion cursor")
            s.endRender()
        } else { check(false, "R PROJECT RECALL: could not arm isolated export rejection fixture") }
        s.transportIntent = beforeIntent; s.marqueeInsertionBeat = beforeInsertion
        s.renameProject("RECALL")

        // A song with something set everywhere.
        var t = Track(name: "SYNTH", kind: .midi), audio = Track(name: "VOX", kind: .audio)
        t.color = .teal; audio.color = .red
        // Previously placed chord progressions use the same stored notes as any MIDI clip.
        var chordRegion = Region(kind: .midi, name: "CHORDS", startBeats: 3.5, lengthBeats: 4)
        chordRegion.notes = [60, 64, 67].map { MidiNote(pitch: $0, startBeats: 0, lengthBeats: 2, velocity: 91) }
        t.regions = [chordRegion]
        s.edit("Recall tracks") { $0.tracks.append(t); $0.tracks.append(audio) }
        t = s.project.track(t.id) ?? t
        let bus = s.project.buses[0].id
        s.setInstrument(.internalModule(typeID: MS26Stock.descriptor.typeID), channelID: t.id)
        let module = EffectCatalog.all[0]
        let allLoaded = s.loadEffect(.internalModule(typeID: module.typeID), channelID: t.id, into: nil) == nil
            && s.loadEffect(.internalModule(typeID: RedClipStock.descriptor.typeID), channelID: t.id, into: nil) == nil
            && s.loadEffect(.internalModule(typeID: PrismEQStock.descriptor.typeID), channelID: audio.id, into: nil) == nil
            && s.loadMidiEffect(.internalModule(typeID: MidiEffectCatalog.all[0].typeID), channelID: t.id, into: nil) == nil
        // PRISM opens on the audio track; focus the synth again so an optional deferred
        // 500 RACK is running before looking up the module's live child ID.
        s.select(t.id)
        guard allLoaded,
              let synth = s.project.track(t.id)?.instrument?.instanceID,
              let rackInsert = s.project.track(t.id)?.rack.quickLoaded.first(where: { $0.source.internalTypeID == Series500Stock.typeID }),
              let savedModule = Series500InsertState.decoded(rackInsert.auState).bays.compactMap({ $0 }).first(where: { $0.descriptor != nil }),
              let mod = (s.engine.stockInstance(for: rackInsert.instanceID) as? Series500InsertInstance)?.runtimeID(for: savedModule.instanceID),
              let clip = s.project.track(t.id)?.rack.quickLoaded.first(where: { $0.source.internalTypeID == RedClipStock.descriptor.typeID })?.instanceID,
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
        check(s.save(), "R PROJECT RECALL: explicit save succeeds (\(s.lastSaveError ?? "no error"))")
        let url = s.store.url(for: s.project)
        let written = try? s.store.load(url)
        check(written == s.project, "R PROJECT RECALL: the saved file reads back as exactly the song that was saved")
        let s2 = session()
        s2.open(url)
        let r = s2.project
        let rt = r.track(t.id), ra = r.track(audio.id)
        check(rt?.regions.first == chordRegion,
              "R PROJECT RECALL: a saved chord progression reopens as an editable MIDI clip")
        check(rt?.faderDecibels == -7.5 && rt?.pan == 0.3 && rt?.inputTrimDecibels == 2 && ra?.faderDecibels == -3 && ra?.pan == -0.6,
              "R PROJECT RECALL: faders, pans and trims come back")
        check(rt?.sendLevels.first == 0.4 && rt?.sendMode(0) == .preFader && ra?.output == .bus(bus),
              "R PROJECT RECALL: sends, send modes and routing come back")
        check(ra?.mute == true && rt?.solo == true && r.tempo == 97, "R PROJECT RECALL: mutes, solos and the tempo come back")
        check(rt?.automation.count == 2 && rt?.automation.contains { $0.target == .pan && !$0.points.isEmpty } == true,
              "R PROJECT RECALL: automation comes back")
        let rmod = Series500InsertState.decoded(rt?.rack.slot(withInstance: rackInsert.instanceID)?.slot.auState)
            .bays.compactMap { $0 }.first(where: { $0.instanceID == savedModule.instanceID })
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
        let offState = s.songToWrite().track(t.id)?.instrument?.auState
        check(s.engine.stockInstance(for: synth) == nil && offState == setTo,
              "R PROJECT RECALL: a track switched off saves its plug-ins as they were set (got \(ProjectRecallSelfTest.why(loaded: s.engine.stockInstance(for: synth) != nil, offState, setTo)))")
        s.setTracksOff([t.id], off: false)
        check(faceValue(s, synth, synthMove2.0) == synthMove2.1, "R PROJECT RECALL: a track switched on again plays its plug-ins as they were set")

        // Duplicating, copying and patches take the plug-ins as they are now, not as last saved.
        s.duplicateTracks([t.id], withContent: false)
        // The copy goes right below the original (the VOX track stays last).
        let copy = s.project.tracks.firstIndex { $0.id == t.id }.flatMap { s.project.tracks.indices.contains($0 + 1) ? s.project.tracks[$0 + 1] : nil }
        let originalNow = s.songToWrite().track(t.id)?.instrument?.auState
        check(copy?.id != t.id && copy?.instrument?.auState == originalNow,
              "R PROJECT RECALL: a duplicated track sounds like the original does now (got \(ProjectRecallSelfTest.why(loaded: true, copy?.instrument?.auState, originalNow)))")

        // The app going to the background saves the song with everything.
        s.setPan(t.id, -0.25)
        s.appLeaving()
        check((try? s.store.load(url))?.track(t.id)?.pan == -0.25, "R PROJECT RECALL: leaving the app saves the song")

        auv3RecallRegressions(check)
    }

    /// An external AUv3 comes back as it was set on its own view: after a save and reopen, and
    /// after a recovery. Apple's AUDelay is on every iPad, so the check never depends on an app.
    static func auv3RecallRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-AUV3RECALL-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func session() -> Session { Session(engine: AudioEngine(), store: ProjectStore(root: folder)) }
        /// Lets the AUv3 finish loading (it answers on the main queue): at most five seconds.
        func ready(_ s: Session, _ id: UUID) -> AUv3Unit? {
            let until = Date().addingTimeInterval(5)
            while Date() < until {
                if let u = s.engine.unit(for: id) {
                    switch u.state {
                    case .ready: return u
                    case .missing, .failed: return nil
                    default: break
                    }
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            return nil
        }
        let delay = AUv3Component(type: kAudioUnitType_Effect, subType: kAudioUnitSubType_Delay, manufacturer: kAudioUnitManufacturer_Apple,
                                  name: "AUDelay", manufacturerName: "Apple")
        let s = session()
        s.renameProject("RECALL AUV3")
        let track = Track(name: "AUV3", kind: .audio)
        s.edit("AUv3 track") { $0.tracks.append(track) }
        s.select(track.id)
        let loadError = s.loadEffect(.auv3(delay), channelID: track.id, into: nil)
        let id = s.project.track(track.id)?.rack.quickLoaded.first?.instanceID
        let unit = id.flatMap { ready(s, $0) }
        let tree = unit?.audioUnit?.parameterTree
        guard loadError == nil, let id, let unit, let tree,
              let param = tree.allParameters.first(where: { $0.maxValue > $0.minValue && $0.flags.contains(.flag_IsWritable) }) else {
            let got = loadError.map { "load refused: \($0)" } ?? (id == nil ? "no Audio FX slot"
                : unit == nil ? "never ready (\(id.flatMap { s.engine.unit(for: $0) }.map { "\($0.state)" } ?? "no unit"))"
                : tree == nil ? "no parameter tree" : "\(tree?.allParameters.count ?? 0) parameters, none writable with a range")
            check(false, "R PROJECT RECALL AUV3: Apple's AUDelay must load as an Audio FX with a writable parameter (got \(got))"); return
        }
        // Set on the plug-in's own parameter tree, as its own view does: the host is not asked.
        func ownView(_ u: AUv3Unit, _ fraction: Float) -> AUValue {
            guard let p = u.audioUnit?.parameterTree?.parameter(withAddress: param.address) else { return .nan }
            p.setValue(p.minValue + (p.maxValue - p.minValue) * fraction, originator: nil)
            return p.value
        }
        func value(_ s: Session) -> AUValue? {
            guard let u = ready(s, id) else { return nil }
            return u.audioUnit?.parameterTree?.parameter(withAddress: param.address)?.value
        }
        s.openPluginWindow(id)
        let watching = s.externalWindowWatch != nil
        s.closePluginWindow(id)
        check(watching && s.externalWindowWatch == nil,
              "R PROJECT RECALL AUV3: while an AUv3's window is open its state is autosaved every few seconds, and only then")
        let first = ownView(unit, 0.71)
        s.save()
        let url = s.store.url(for: s.project)
        let saved = (try? s.store.load(url))?.track(track.id)?.rack.slot(withInstance: id)?.slot.auState
        let plist = saved.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? NSDictionary }
        check(plist != nil && plist == (unit.audioUnit?.fullState as NSDictionary?),
              "R PROJECT RECALL AUV3: the song holds the AUv3's full state exactly as the plug-in reports it")
        let s2 = session()
        s2.open(url)
        s2.select(track.id)
        check(value(s2) == first, "R PROJECT RECALL AUV3: an AUv3 set on its own view comes back that way when the song opens")

        Thread.sleep(forTimeInterval: 0.05)     // the autosave must be newer than the file
        let second = ownView(unit, 0.23)
        s.writeAutosave(wait: true)
        let s3 = session()
        s3.acceptRecovery()
        s3.select(track.id)
        check(value(s3) == second, "R PROJECT RECALL AUV3: a recovered song brings the AUv3 back as it was set after the last save")
    }
}
#endif
