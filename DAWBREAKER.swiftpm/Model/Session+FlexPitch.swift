// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Flex Pitch in the audio editor (Model/FlexPitch.swift has the pure rules)
//
// The Flex key and mode menu on the audio editor's toolbar, the notes' Reset items and Create
// MIDI Track from Flex Pitch Data. Each change is one undo step; the note edits themselves go
// through `editNotes` (Model/Session+NoteTune.swift) like every NOTES page's.

extension Session {
    /// Flex on / off in the audio editor (the E key's editor). Turning it on in Flex Pitch finds
    /// the notes of the track's recordings that have none yet.
    func toggleAudioFlex(_ trackID: UUID) {
        audioEditor.flexOn.toggle()
        if audioEditor.flexOn && audioEditor.flexMode.showsNotes { detectFlexNotes(trackID) }
    }

    /// The mode menu: Flex Pitch shows the notes; a Flex Time mode shows the waveform and sets
    /// the Stretch Mode of the track's audio regions (the picked ones when there are any), one
    /// undo step. Picking a mode turns Flex on.
    func setAudioFlexMode(_ mode: FlexEditorMode, trackID: UUID) {
        audioEditor.flexMode = mode
        audioEditor.flexOn = true
        guard let stretch = mode.stretchMode else { detectFlexNotes(trackID); return }
        let picked = audioTargets(trackID).filter { $0.kind == .audio }
        let ids = Set((picked.isEmpty ? noteTuneRegions(trackID) : picked).map(\.id))
        guard !ids.isEmpty else { return }
        edit("Flex Mode: \(mode.short)") { p in
            p.update(trackID) { t in for id in ids { t.update(region: id) { $0.stretchMode = stretch } } }
        }
        flash("FLEX: \(mode.label.uppercased())")
    }

    /// Finds the notes of every recording on the track that has none yet.
    func detectFlexNotes(_ trackID: UUID) {
        for id in noteTuneUndetected(trackID) { detectNotes(clipID: id) }
    }

    /// The right-click menu's Reset items on picked notes (one undo step).
    func resetNotes(_ selection: [UUID: Set<UUID>], _ what: NoteReset) {
        editNotes(selection, what.rawValue) { doc, _, ids in doc.reset(ids, what) }
    }

    /// Edit › Create MIDI Track from Flex Pitch Data: the track's notes (with `pickedOnly`, the
    /// audio editor's picked regions' when there are any) as a MIDI region on a new instrument track under it, every note on
    /// its edited pitch, time and length, velocity from its loudness. Recordings without notes
    /// are analysed first; the track is made once they all land.
    func createMIDITrackFromFlexPitch(_ trackID: UUID, pickedOnly: Bool = true) {
        guard let track = project.track(trackID), track.kind == .audio else { flash("PICK AN AUDIO TRACK"); return }
        let picked = pickedOnly ? audioTargets(trackID).filter { $0.kind == .audio && $0.audioClipID != nil } : []
        let regions = picked.isEmpty ? noteTuneRegions(trackID) : picked
        guard !regions.isEmpty else { flash("NO AUDIO ON \(track.name.uppercased())"); return }
        let missing = Array(Set(regions.compactMap(\.audioClipID)).filter { noteTuneDoc($0) == nil })
        if !missing.isEmpty {
            flash("FINDING NOTES…")
            var left = missing.count
            for id in missing {
                detectNotes(clipID: id) { [weak self] in
                    left -= 1
                    if left == 0 { self?.createMIDITrackFromFlexPitch(trackID, pickedOnly: pickedOnly) }
                }
            }
            return
        }
        var notes: [FlexPitchMIDINote] = []
        for r in regions {
            guard let clipID = r.audioClipID, let doc = noteTuneDoc(clipID), let map = noteTuneMap(r) else { continue }
            notes += FlexPitchMIDI.notes(doc, beat: { map.beat(at: $0) }, shifts: map.passShifts, lo: r.startBeats, hi: r.endBeats)
        }
        guard !notes.isEmpty else { flash("NO NOTES FOUND ON \(track.name.uppercased())"); return }
        let start = regions.map(\.startBeats).min() ?? 0
        let end = regions.map(\.endBeats).max() ?? start + 4
        var t = Track(name: NameText.oneLine("\(track.name) PITCH"), kind: .midi)
        t.color = track.color
        equipNewInstrumentTrack(&t)
        var m = Region(kind: .midi, name: "\(track.name) Pitch", startBeats: start, lengthBeats: max(end - start, 1))
        m.notes = notes.map { MidiNote(pitch: $0.pitch, startBeats: $0.startBeats - start, lengthBeats: $0.lengthBeats, velocity: $0.velocity) }
        t.regions = [m]
        let newTrack = t
        edit("Create MIDI Track from Flex Pitch Data") { p in
            let at = (p.tracks.firstIndex { $0.id == trackID } ?? (p.tracks.count - 1)) + 1
            p.tracks.insert(newTrack, at: min(at, p.tracks.count))
        }
        flash("MIDI TRACK: \(notes.count) NOTE\(notes.count == 1 ? "" : "S")")
    }
}

extension FlexEditorMode {
    /// The region Stretch Mode a Flex Time mode sets (nil: Flex Pitch).
    var stretchMode: StretchMode? {
        switch self {
        case .pitch: return nil
        case .slice: return .slice
        case .monophonic: return .monophonic
        case .polyphonic: return .polyphonic
        case .varispeed: return .varispeed
        }
    }
}
