// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

extension Session {
    func insertChordProgression(_ pattern: ChordProgression, at beat: Double) {
        guard beat.isFinite else { return }
        let bar = Double(project.timeSignature.beatsPerBar)
        guard bar > 0 else { return }
        let start = floor(max(0, beat) / bar) * bar
        guard let events = pattern.events(start: start, barBeats: bar, tonic: project.key.root,
                                          songEnd: project.songEndBeats),
              project.chordTrack.count + events.count <= ChordTrackEvent.maximumCount else {
            flash("NOT ENOUGH SONG SPACE FOR THIS PROGRESSION"); return
        }
        let end = start + Double(events.count) * bar
        guard !project.chordTrack.contains(where: { $0.beat >= start && $0.beat < end }) else {
            flash("REMOVE CHORDS IN THESE BARS BEFORE INSERTING A PROGRESSION"); return
        }
        edit("Insert Chord Progression") { project in
            project.chordTrack.append(contentsOf: events)
            project.chordTrack.sort { $0.beat < $1.beat }
        }
    }

    func setChord(at beat: Double, root: Int, shapeID: String) {
        guard beat.isFinite, beat >= 0, beat < project.songEndBeats,
              (0..<12).contains(root), ChordShape.all.contains(where: { $0.id == shapeID }) else { return }
        // Replacing a chord at this beat preserves its identity. Each choice is one undo step.
        let at = snapBeat(beat)
        guard at < project.songEndBeats else { return }
        guard project.chordTrack.contains(where: { $0.beat == at }) ||
                project.chordTrack.count < ChordTrackEvent.maximumCount else { return }
        edit("Set Chord") { project in
            if let index = project.chordTrack.firstIndex(where: { $0.beat == at }) {
                project.chordTrack[index].root = root
                project.chordTrack[index].shapeID = shapeID
            } else {
                project.chordTrack.append(ChordTrackEvent(beat: at, root: root, shapeID: shapeID))
                project.chordTrack.sort { $0.beat < $1.beat }
            }
        }
    }

    func changeChord(_ id: UUID, root: Int, shapeID: String) {
        guard (0..<12).contains(root), ChordShape.all.contains(where: { $0.id == shapeID }),
              project.chordTrack.contains(where: { $0.id == id }) else { return }
        edit("Change Chord") { project in
            guard let index = project.chordTrack.firstIndex(where: { $0.id == id }) else { return }
            project.chordTrack[index].root = root
            project.chordTrack[index].shapeID = shapeID
        }
    }

    func removeChord(_ id: UUID) {
        guard project.chordTrack.contains(where: { $0.id == id }) else { return }
        edit("Remove Chord") { $0.chordTrack.removeAll { $0.id == id } }
    }

    /// Render the harmonic guide as ordinary, editable MIDI in one undo step. On a selected
    /// MIDI track it appends a region; otherwise it creates one instrument track for the chords.
    func createMIDIFromChordTrack(octave: Int) {
        guard let region = ChordTrackEvent.midiRegion(from: project.chordTrack,
                                                      songEnd: project.songEndBeats, octave: octave) else { return }
        let selectedID = selectedChannelID
        if let selectedID, project.track(selectedID)?.kind == .midi,
           project.tracks.contains(where: { $0.id == selectedID }) {
            edit("Create MIDI from Chord Track") { $0.update(selectedID) { $0.regions.append(region) } }
            selectedRegionID = region.id
            return
        }
        var name = "CHORDS"
        var suffix = 2
        let names = Set(project.tracks.map(\.name))
        while names.contains(name) { name = "CHORDS \(suffix)"; suffix += 1 }
        var track = Track(name: name, kind: .midi)
        track.color = .green
        equipNewInstrumentTrack(&track)
        track.regions = [region]
        edit("Create MIDI from Chord Track") { $0.tracks.append(track) }
        focusTrack(track.id)
        selectedRegionID = region.id
    }
}
