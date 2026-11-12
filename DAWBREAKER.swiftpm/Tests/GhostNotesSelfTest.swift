// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: piano roll ghost notes per track (Model/GhostNotes.swift)
//
// R GHOST TRACKS: every MIDI track is listed (audio tracks are not), every one shows by default,
// a hidden track's notes leave the roll while the others stay, Show None / Show All, a track
// added later shows, each ghost carries its track's colour, the edited region never ghosts
// itself, notes off screen are skipped, and the pick survives saving and loading.
// Pure enough to run on Linux: tools/ghostnotes/check.sh.

enum GhostNotesSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        var p = Project()
        var keys = Track(name: "Keys", kind: .midi); keys.color = .green
        var bass = Track(name: "Bass", kind: .midi); bass.color = .violet
        var drums = Track(name: "Drums", kind: .midi); drums.color = .red
        let vox = Track(name: "Vox", kind: .audio)
        var edited = Region(kind: .midi, name: "Edited", startBeats: 0, lengthBeats: 8)
        edited.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1)]
        var keys2 = Region(kind: .midi, name: "Keys 2", startBeats: 8, lengthBeats: 8)
        keys2.notes = [MidiNote(pitch: 64, startBeats: 0, lengthBeats: 1)]
        keys.regions = [edited, keys2]
        var bassR = Region(kind: .midi, name: "Bass", startBeats: 0, lengthBeats: 16)
        bassR.notes = [MidiNote(pitch: 36, startBeats: 0, lengthBeats: 2), MidiNote(pitch: 38, startBeats: 12, lengthBeats: 2)]
        bass.regions = [bassR]
        var drumR = Region(kind: .midi, name: "Beat", startBeats: 0, lengthBeats: 4)
        drumR.notes = [MidiNote(pitch: 42, startBeats: 1, lengthBeats: 0.25), MidiNote(pitch: 42, startBeats: 5, lengthBeats: 0.25)]
        drums.regions = [drumR]
        p.tracks = [keys, vox, bass, drums]

        check(GhostNotes.tracks(in: p).map(\.name) == ["Keys", "Bass", "Drums"], "R GHOST TRACKS: the menu lists every MIDI track, in order, and no audio track")
        check(p.ghostShownCount == 3 && p.ghostShown(bass.id), "R GHOST TRACKS: every track shows by default")
        var all = GhostNotes.notes(in: p, editing: edited.id)
        check(!all.contains { $0.pitch == 60 }, "R GHOST TRACKS: the edited region never ghosts itself")
        check(all.contains { $0.pitch == 64 && $0.trackID == keys.id }, "R GHOST TRACKS: the edited track's other regions ghost too")
        check(all.filter { $0.pitch == 42 }.count == 1, "R GHOST TRACKS: a note past its region's end is not drawn")
        check(all.first { $0.trackID == bass.id }?.color == .violet && all.first { $0.trackID == drums.id }?.color == .red,
              "R GHOST TRACKS: each ghost carries its own track's colour")

        p.setGhost(bass.id, shown: false)
        all = GhostNotes.notes(in: p, editing: edited.id)
        check(!all.contains { $0.trackID == bass.id } && all.contains { $0.trackID == drums.id } && all.contains { $0.trackID == keys.id },
              "R GHOST TRACKS: hiding one track leaves the others shown")
        check(p.ghostShownCount == 2 && !p.ghostShown(bass.id), "R GHOST TRACKS: the count follows the pick")
        p.setGhost(drums.id, shown: false)
        check(GhostNotes.notes(in: p, editing: edited.id).allSatisfy { $0.trackID == keys.id }, "R GHOST TRACKS: several tracks can be hidden at once")
        p.setGhost(bass.id, shown: true)
        check(p.ghostShown(bass.id) && !p.ghostShown(drums.id), "R GHOST TRACKS: showing a track again keeps the others as they were")

        p.setAllGhosts(shown: false)
        check(p.ghostShownCount == 0 && GhostNotes.notes(in: p, editing: edited.id).isEmpty, "R GHOST TRACKS: Show None hides every track")
        var lead = Track(name: "Lead", kind: .midi)
        var leadR = Region(kind: .midi, name: "Lead", startBeats: 0, lengthBeats: 4)
        leadR.notes = [MidiNote(pitch: 72, startBeats: 0, lengthBeats: 1)]
        lead.regions = [leadR]
        p.tracks.append(lead)
        check(p.ghostShown(lead.id) && GhostNotes.notes(in: p, editing: edited.id).map(\.pitch) == [72], "R GHOST TRACKS: a track added later shows its ghosts")
        p.setAllGhosts(shown: true)
        check(p.ghostHiddenTrackIDs.isEmpty && p.ghostShownCount == 4, "R GHOST TRACKS: Show All shows every track")

        p.setGhost(drums.id, shown: false)
        p.setGhost(UUID(), shown: false)
        check(p.ghostHiddenTrackIDs == [drums.id], "R GHOST TRACKS: ids of tracks not in the project are dropped")
        p.tracks.removeAll { $0.id == drums.id }
        p.setGhost(bass.id, shown: true)
        check(p.ghostHiddenTrackIDs.isEmpty, "R GHOST TRACKS: a deleted track's id is dropped on the next pick")

        let window = GhostNotes.notes(in: p, editing: edited.id, window: 8...20)
        check(window.map(\.pitch).sorted() == [38, 64], "R GHOST TRACKS: only notes on screen are returned")

        p.setGhost(keys.id, shown: false)
        if let data = try? JSONEncoder().encode(p), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.ghostHiddenTrackIDs == [keys.id], "R GHOST TRACKS: the pick is saved with the project")
        } else {
            check(false, "R GHOST TRACKS: the project saves and loads")
        }
        if let old = try? JSONDecoder().decode(Project.self, from: Data("{\"name\":\"Old\"}".utf8)) {
            check(old.ghostHiddenTrackIDs.isEmpty, "R GHOST TRACKS: an older project (no pick saved) shows every track")
        } else {
            check(false, "R GHOST TRACKS: an older project loads")
        }
        check(GhostPicker.scrollHeight(tracks: 6) == nil && GhostPicker.scrollHeight(tracks: 0) == nil,
              "R GHOST TRACKS: up to six tracks list in full, no scrolling box")
        check(GhostPicker.scrollHeight(tracks: 7) == 286 && GhostPicker.scrollHeight(tracks: 100) == 286,
              "R GHOST TRACKS: a longer list scrolls in a box six and a half rows tall, so Done stays in reach")
        check(GhostPicker.summary(shown: 2, of: 3) == "2 of 3 tracks shown" && GhostPicker.summary(shown: 1, of: 1) == "1 of 1 track shown",
              "R GHOST TRACKS: the drop-down title counts the ticked tracks")
    }
}
