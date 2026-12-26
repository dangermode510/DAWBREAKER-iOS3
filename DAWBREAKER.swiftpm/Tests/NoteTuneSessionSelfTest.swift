// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: TUNE's NOTES page through a real Session
//
// The DSP and edit maths are NoteTuneSelfTest (also run on Linux by tools/notetune/check.sh);
// these are the session's side: a note edit is one undo step, a live drag reaches undo only when
// it ends, A / B keeps the edits, old projects open without notes, and a region shows its clip's
// seconds on the right beats (trimmed, looped and following the tempo).

@MainActor extension SelfTest {
    static func noteTuneRegressions(_ check: (Bool, String) -> Void) {
        NoteTuneSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-NOTES-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var clip = AudioClip(name: "Vocal", fileName: "vocal.wav", sampleRate: 48000, frames: 192_000, channels: 1)   // 4 s
        let note = TunedNote(start: 1, end: 1.5, pitch: 60.2, cents: [Int16](repeating: 6020, count: 50))
        clip.noteTune = NoteTuneDoc(notes: [note])
        var t = Track(name: "Lead", kind: .audio)
        let r = Region(kind: .audio, name: "Vocal", startBeats: 8, lengthBeats: 8, audioClipID: clip.id)
        t.regions = [r]
        s.edit("notes setup") { p in p.tempo = 120; p.audioClips.append(clip); p.tracks.append(t) }
        func doc() -> NoteTuneDoc? { s.noteTuneDoc(clip.id) }

        s.editNotes(clipID: clip.id, "Note Pitch") { d in d.update([note.id]) { n in n.pitchShift = -0.2 } }
        check(abs((doc()?.notes.first?.targetPitch ?? 0) - 60) < 1e-9, "R NOTE TUNE SESSION: a pitch edit lands on the clip's notes")
        check(doc()?.audible == true, "R NOTE TUNE SESSION: an edited clip plays its edits")
        s.undo()
        check(doc()?.notes.first?.pitchShift == 0, "R NOTE TUNE SESSION: one undo takes the edit back")

        // A drag: live steps, then one commit.
        s.editNotes([clip.id: [note.id]], "Note Time", live: true) { d, _, ids in d.update(ids) { n in n.move = 0.1 } }
        s.editNotes([clip.id: [note.id]], "Note Time", live: true) { d, _, ids in d.update(ids) { n in n.move = 0.2 } }
        s.editNotes([clip.id: [note.id]], "Note Time") { d, _, ids in d.update(ids) { n in n.move = 0.2 } }
        check(doc()?.notes.first?.move == 0.2, "R NOTE TUNE SESSION: a drag's last step is kept")
        s.undo()
        check(doc()?.notes.first?.move == 0, "R NOTE TUNE SESSION: a whole drag is one undo step")

        s.editNotes(clipID: clip.id, "Note Level") { d in d.update([note.id]) { n in n.gain = -3 } }
        s.setNoteTuneBypass(trackID: t.id, true)
        check(doc()?.audible == false && doc()?.hasEdits == true && s.noteTuneBypassed(trackID: t.id),
              "R NOTE TUNE A/B: hearing the original keeps the edits")
        s.setNoteTuneBypass(trackID: t.id, false)
        check(doc()?.audible == true, "R NOTE TUNE A/B: and B brings them back")

        // Old projects: clips decode without notes.
        if let data = try? JSONEncoder().encode(AudioClip(name: "Old", fileName: "old.wav", sampleRate: 44100, frames: 10, channels: 1)),
           var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            json["noteTune"] = nil
            if let back = try? JSONSerialization.data(withJSONObject: json),
               let old = try? JSONDecoder().decode(AudioClip.self, from: back) {
                check(old.noteTune == nil, "R NOTE TUNE SAVE: older clips open with no notes")
            } else { check(false, "R NOTE TUNE SAVE: an older clip must still decode") }
        }

        // Region maths: 120 BPM, region at beat 8 trimmed by 1 beat, looped over 16 beats of an 8-beat clip.
        var looped = r
        looped.offsetBeats = 1
        looped.looped = true
        looped.lengthBeats = 16
        let map = NoteTuneRegionMap(region: looped, tempo: 120, clipSeconds: 4)
        check(abs(map.beat(at: 1) - 9) < 1e-9, "R NOTE TUNE MAP: second 1 of the clip sounds at beat 9 (start 8 + 2 − trim 1)")
        check(map.beats(at: 1).count == 2 && abs(map.beats(at: 1)[1] - 17) < 1e-9, "R NOTE TUNE MAP: a looped region shows the note every pass")
        check(abs(map.second(atBeat: 17) - 1) < 1e-9, "R NOTE TUNE MAP: beats fold back into the clip on later passes")
        var follow = r
        follow.followTempo = true
        follow.sourceTempo = 90
        let fmap = NoteTuneRegionMap(region: follow, tempo: 120, clipSeconds: 4)
        check(abs(fmap.beat(at: 2) - 11) < 1e-9, "R NOTE TUNE MAP: Follow Tempo measures the file in its own beats (2 s at 90 BPM = 3 beats)")

        // Flex Pitch in the audio editor (Model/Session+FlexPitch.swift).
        s.audioEditor.flexOn = false
        s.toggleAudioFlex(t.id)
        check(s.audioEditor.showsFlexPitch, "R FLEX PITCH: the Flex key shows the track's notes")
        s.setAudioFlexMode(.monophonic, trackID: t.id)
        check(!s.audioEditor.showsFlexPitch && s.audioEditor.flexOn && s.project.track(t.id)?.region(r.id)?.stretchMode == .monophonic,
              "R FLEX PITCH: a Flex Time mode keeps the waveform and sets the regions' Stretch Mode")
        s.undo()
        check(s.project.track(t.id)?.region(r.id)?.stretchMode == .auto, "R FLEX PITCH: the Flex Time mode is one undo step")
        s.setAudioFlexMode(.pitch, trackID: t.id)
        check(s.audioEditor.showsFlexPitch, "R FLEX PITCH: Flex Pitch in the mode menu shows the notes again")
        s.editNotes(clipID: clip.id, "Note Formant") { d in d.update([note.id]) { n in n.formant = 4; n.driftIn = 0 } }
        s.resetNotes([clip.id: [note.id]], .formant)
        check(doc()?.notes.first?.formant == 0 && doc()?.notes.first?.driftIn == 0,
              "R FLEX PITCH: Reset Formant (right-click menu) takes off only the formant")
        s.undo()
        check(doc()?.notes.first?.formant == 4, "R FLEX PITCH: a Reset item is one undo step")
        s.resetNotes([clip.id: [note.id]], .all)
        let tracksBefore = s.project.tracks.count
        s.createMIDITrackFromFlexPitch(t.id, pickedOnly: false)
        let madeAt = s.project.tracks.firstIndex { $0.name == "Lead PITCH" }
        let made = madeAt.map { s.project.tracks[$0] }
        let midi = made?.regions.first?.notes.first
        check(s.project.tracks.count == tracksBefore + 1 && made?.kind == .midi && made?.regions.first?.notes.count == 1
              && madeAt == (s.project.tracks.firstIndex { $0.id == t.id }).map { $0 + 1 },
              "R FLEX PITCH: Create MIDI Track from Flex Pitch Data adds one MIDI track under the audio track")
        check(midi?.pitch == 60 && abs((made?.regions.first?.startBeats ?? 0) - 8) < 1e-9
              && abs((midi?.startBeats ?? 0) - 2) < 1e-9 && abs((midi?.lengthBeats ?? 0) - 1) < 1e-9,
              "R FLEX PITCH: the sung note (C4 +20 ¢, 1 … 1.5 s) becomes C4 on beat 10 for one beat")
        s.undo()
        check(s.project.tracks.count == tracksBefore, "R FLEX PITCH: the new MIDI track is one undo step")

        // TUNE's NOTES page toggles per instance.
        let id = UUID()
        s.toggleTuneNotes(id)
        check(s.tuneNotesPages.contains(id), "R NOTE TUNE PAGE: NOTES opens the page")
        s.toggleTuneNotes(id)
        check(!s.tuneNotesPages.contains(id), "R NOTE TUNE PAGE: FACE goes back to the face")
        check(Session.notesPageTypeIDs == [Session.tuneTypeID, KitEffects.pitchLine.typeID] && StockCatalog.descriptor(for: KitEffects.pitchLine.typeID)?.category == .pitch,
              "R NOTE TUNE PAGE: PITCHLINE (a stock Audio FX under Pitch) has the NOTES page too")
        // PITCHLINE's direct controls and offline note editor are distinct window pages.
        // The note editor still resolves the exact track from the insert's instance ID.
        var singer = Track(name: "Singer", kind: .audio)
        if let slot = try? singer.rack.add(typeID: KitEffects.pitchLine.typeID) {
            s.edit("Self-test PITCHLINE") { $0.tracks.append(singer) }
            let face = s.engine.stockInstance(for: slot.instanceID) as? KitInstance
            check(face?.notesInstanceID == slot.instanceID && s.isPitchLine(slot.instanceID) && !s.isTune(slot.instanceID),
                  "R NOTE TUNE PAGE: PITCHLINE's face knows its slot (its screen edits the notes)")
            check(s.noteTuneChannel(slot.instanceID)?.id == singer.id, "R NOTE TUNE PAGE: PITCHLINE's screen finds its track")
            check(!s.showsTuneNotes(slot.instanceID), "R NOTE TUNE PAGE: PITCHLINE opens on its basic effect face")
            s.toggleTuneNotes(slot.instanceID)
            check(s.showsTuneNotes(slot.instanceID) && !s.showsTuneNotes(id),
                  "R NOTE TUNE PAGE: NOTES opens only this instance's separate editor")
            s.toggleTuneNotes(slot.instanceID)
            check(!s.showsTuneNotes(slot.instanceID), "R NOTE TUNE PAGE: FACE returns to live correction")
            check(s.hasNotesPage(slot.instanceID) && s.hasNotesBarKey(slot.instanceID),
                  "R NOTE TUNE PAGE: PITCHLINE's window has NOTES ⇄ FACE (its approved face draws the live correction)")
            s.openPluginWindow(slot.instanceID)
            s.toggleTuneNotes(slot.instanceID)
            s.closePluginWindow(slot.instanceID)
            s.openPluginWindow(slot.instanceID)
            check(!s.showsTuneNotes(slot.instanceID), "R NOTE TUNE PAGE: newly reopened PITCHLINE starts on the basic face")
            s.closePluginWindow(slot.instanceID)
        } else {
            check(false, "R NOTE TUNE PAGE: PITCHLINE must load onto an audio track")
        }
    }
}
