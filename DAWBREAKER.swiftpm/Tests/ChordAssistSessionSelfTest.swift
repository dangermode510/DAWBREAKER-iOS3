// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Chord Assist in the session (Model/Session+ChordAssist.swift)
//
// R CHORD INSERT   a chosen suggestion goes in as ordinary notes at the next chord's place, the
//                  new-note velocity, selected, one undo step ("Add Chord") that Undo and Redo
//                  take back and put back; a region too short grows (and shrinks on Undo); a
//                  looped region is left alone; an insertion point picked on the grid is used.
// R CHORD AUDITION a held suggestion sounds until it is let go, and nothing is left sounding
//                  (stop, close, Audition off).

@MainActor extension SelfTest {
    static func chordAssistSessionRegressions(_ check: (Bool, String) -> Void) {
        let keyboardRows = SurfaceChordTyping.keys
        check(keyboardRows.map(\.count) == [12, 12, 11, 10]
              && SurfaceChordTyping.inputs.count == 35 && !SurfaceChordTyping.inputs.contains("p")
              && keyboardRows[0].first == "1" && keyboardRows[1].first == "q" && keyboardRows[2].first == "a" && keyboardRows[3].first == "z",
              "R CHORD TYPING: number row = triads, QWERTY = sevenths, home row = row 3, Z to / = row 4; P stays the window toggle")
        let major = MusicScale.all[0]
        let rows = SurfaceChordTyping.grid(tonic: 0, rows: [.triad, .seventh, .sus, .dim], custom: [], scale: major)
        check(rows.count == 4 && rows[0][0].pitches(octave: 3, bass: 0) == [48, 52, 55]
              && rows[1][0].pitches(octave: 3, bass: -12) == [36, 48, 52, 55, 59]
              && rows[0][6].shapeID == ChordShape.diminished.id && rows[1][6].shapeID == ChordShape.halfDiminished7.id,
              "R CHORD TYPING: triads and sevenths follow the key and scale, exact voicings with optional bass")
        let neverTwice = MusicScale.all.allSatisfy { scale in
            (0..<12).allSatisfy { tonic in
                let g = SurfaceChordTyping.grid(tonic: tonic, rows: [.triad, .seventh, .dim, .alt], custom: [], scale: scale)
                return (0..<12).allSatisfy { col in
                    let sets = g.map { Set($0[col].pitches(octave: 3, bass: 0).map { $0 % 12 }) }
                    return Set(sets[2...]).count == 2 && !sets[2...].contains(sets[0]) && !sets[2...].contains(sets[1])
                }
            }
        }
        check(neverTwice, "R CHORD TYPING: optional rows never repeat the triad or seventh in any key or scale")
        let four = SurfaceChordTyping.setFourRows(true, picks: [.dim])
        let swapped = SurfaceChordTyping.toggle(.alt, picks: four, oldest: 0, fourRows: true)
        check(four == [.dim, .sus] && swapped.picks == [.alt, .sus],
              "R CHORD TYPING: 4 Rows adds a second, different optional row; a new pick takes the older row")
        let suite = "DAWBREAKER.ChordTypingTest.\(UUID().uuidString)"
        if let prefs = UserDefaults(suiteName: suite) {
            defer { prefs.removePersistentDomain(forName: suite) }
            prefs.set("sus", forKey: SurfaceChordTyping.picksKey)
            for tonic in 0..<12 {
                let grid = SurfaceChordTyping.grid(tonic: tonic, rows: [.triad, .seventh, .sus], custom: [], scale: major)
                let mapped = keyboardRows.prefix(3).enumerated().allSatisfy { row, keys in
                    keys.enumerated().allSatisfy { col, input in
                        SurfaceChordTyping.chord(input: input, bank: 0, projectRoot: tonic, defaults: prefs, scale: major) == grid[row][col]
                    }
                }
                check(mapped, "R CHORD TYPING: every key plays the strip it is printed on, tonic \(tonic)")
            }
            check(!SurfaceChordTyping.takes("z", defaults: prefs), "R CHORD TYPING: Z stays the octave key while row 4 is hidden")
            prefs.set("sus,dim", forKey: SurfaceChordTyping.picksKey)
            prefs.set(true, forKey: SurfaceChordTyping.fourRowsKey)
            let row4 = SurfaceChordTyping.grid(tonic: 0, rows: [.triad, .seventh, .sus, .dim], custom: [], scale: major)[3]
            check(keyboardRows[3].enumerated().allSatisfy { col, input in
                      SurfaceChordTyping.takes(input, defaults: prefs)
                          && SurfaceChordTyping.chord(input: input, bank: 0, projectRoot: 0, defaults: prefs, scale: major) == row4[col]
                  }, "R CHORD TYPING: with 4 Rows, Z to / play the fourth row")
            prefs.set(false, forKey: SurfaceChordTyping.fourRowsKey)
            prefs.set(try? JSONEncoder().encode([SurfaceChord(root: 5, shapeID: ChordShape.minor7.id)]),
                      forKey: "DAWBREAKER.ChordSurface.custom")
            check(SurfaceChordTyping.chord(input: "1", bank: 2, projectRoot: 0, defaults: prefs)?.root == 5
                  && SurfaceChordTyping.chord(input: "2", bank: 2, projectRoot: 0, defaults: prefs) == nil,
                  "R CHORD TYPING: custom bank plays learned chords only")
        }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-CA-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let saved = AppSettings.shared.chordAssist
        defer { AppSettings.shared.chordAssist = saved }
        AppSettings.shared.chordAssist = ChordAssistOptions()

        var t = Track(name: "Keys", kind: .midi)
        var r = Region(kind: .midi, name: "Chords", startBeats: 8, lengthBeats: 16)
        r.notes = ChordAssistSelfTest.progression([[60, 64, 67, 71], [57, 60, 64, 67], [53, 57, 60, 64]])
        t.regions = [r]
        s.edit("Chord test track") { $0.tracks.append(t) }
        let before = r.notes
        func region() -> Region? { s.project.track(t.id)?.region(r.id) }

        s.chordAssistRefreshNow(region: r, snap: 0.25)
        let set = s.chordAssist.result
        check(set?.suggestions.count == 4 && set?.start == 12 && set?.length == 4, "R CHORD INSERT: suggestions for the region, next chord at beat 12")
        let expected = s.chordAssistNotes(0)?.map(\.pitch) ?? []
        s.chordAssistInsert(0, trackID: t.id, regionID: r.id)
        let added = (region()?.notes ?? []).filter { n in !before.contains { $0.id == n.id } }
        check(!added.isEmpty && added.map(\.pitch).sorted() == expected.sorted(), "R CHORD INSERT: the chosen chord's voicing goes in as notes")
        check(added.allSatisfy { $0.startBeats == 12 && $0.lengthBeats == 4 && $0.velocity == s.noteVelocity },
              "R CHORD INSERT: at the next chord's place, its length, the new-note velocity")
        check(s.selectedNoteIDs == Set(added.map(\.id)), "R CHORD INSERT: the new chord is selected")
        check(s.history.undoLabel == "Add Chord", "R CHORD INSERT: one undo step named Add Chord")
        s.undo()
        check(region()?.notes == before, "R CHORD INSERT: Undo takes the chord out")
        s.redo()
        check(region()?.notes.count == before.count + added.count, "R CHORD INSERT: Redo puts it back")

        // Past the region's end: the region grows to hold it, Undo shrinks it back.
        s.chordAssistRefreshNow(region: region() ?? r, snap: 0.25)
        check(s.chordAssist.result?.start == 16, "R CHORD INSERT: after the inserted chord, the next goes at beat 16")
        s.chordAssistInsert(1, trackID: t.id, regionID: r.id)
        check(region()?.lengthBeats == 20, "R CHORD INSERT: a region too short grows to hold the chord")
        s.undo()
        check(region()?.lengthBeats == 16, "R CHORD INSERT: Undo puts the region's length back")

        // A looped region doesn't grow: nothing is added.
        s.edit("loop") { $0.update(t.id) { $0.update(region: r.id) { $0.looped = true } } }
        s.chordAssistRefreshNow(region: region() ?? r, snap: 0.25)
        let count = region()?.notes.count ?? 0
        s.chordAssistInsert(0, trackID: t.id, regionID: r.id)
        check(region()?.notes.count == count, "R CHORD INSERT: a looped region is never stretched")
        s.edit("unloop") { $0.update(t.id) { $0.update(region: r.id) { $0.looped = false } } }

        // An insertion point picked on the grid (a long press) is used.
        s.chordAssistOpen(at: 4)
        s.chordAssistRefreshNow(region: region() ?? r, snap: 0.25)
        check(s.chordAssist.expanded && s.chordAssist.result?.start == 4 && s.chordAssist.result?.lastName == "Cmaj7",
              "R CHORD INSERT: a picked insertion point reads the chords before it and places the chord there")
        s.chordAssistClose()
        check(!s.chordAssist.expanded && s.chordAssist.anchor == nil, "R CHORD INSERT: closing goes back to after the last chord")

        // Audition: held notes sound, and always stop.
        s.chordAssistRefreshNow(region: region() ?? r, snap: 0.25)
        s.chordAssistAuditionStart(2, trackID: t.id)
        check(!s.chordAssist.audition.held.isEmpty && s.chordAssist.auditionTrack == t.id, "R CHORD AUDITION: a held suggestion sounds on its track")
        s.chordAssistAuditionStop()
        check(s.chordAssist.audition.held.isEmpty && s.chordAssist.auditionTrack == nil, "R CHORD AUDITION: letting go stops every note")
        s.chordAssistAuditionStart(1, trackID: t.id)
        s.chordAssistClose()
        check(s.chordAssist.audition.held.isEmpty, "R CHORD AUDITION: closing the bubble stops the audition")
        s.chordAssistAuditionStart(0, trackID: t.id)
        s.chordAssistAuditionStart(3, trackID: t.id)
        let heard = s.chordAssist.audition.held
        s.chordAssistAuditionStop()
        check(heard == (s.chordAssistNotes(3)?.map(\.pitch).sorted() ?? []) && s.chordAssist.audition.held.isEmpty,
              "R CHORD AUDITION: a new press replaces the last one, nothing left hanging")
        var quiet = ChordAssistOptions(); quiet.audition = false
        AppSettings.shared.chordAssist = quiet
        s.chordAssistAuditionStart(0, trackID: t.id)
        check(s.chordAssist.audition.held.isEmpty, "R CHORD AUDITION: Audition off plays nothing")
        // Saving and loading the song is untouched: the inserted notes are plain notes.
        s.chordAssistRefreshNow(region: region() ?? r, snap: 0.25)
        let data = (try? JSONEncoder().encode(s.project)) ?? Data()
        let back = try? JSONDecoder().decode(Project.self, from: data)
        check(back?.track(t.id)?.region(r.id)?.notes == region()?.notes, "R CHORD INSERT: inserted chords save and load as ordinary notes")
    }
}
