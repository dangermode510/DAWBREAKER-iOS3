// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

@MainActor extension SelfTest {
    static func chordToolsSessionRegressions(_ check: (Bool, String) -> Void) {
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


        // Projects from before retirement already store generated chords as plain MIDI.
        // Use the actual Project decoder (no special compatibility type or feature state).
        var project = Project.new(name: "Existing chords")
        var track = Track(name: "Keys", kind: .midi)
        let notes = ChordTheorySelfTest.progression([[60, 64, 67, 71], [57, 60, 64, 67], [53, 57, 60, 64]])
        let region = Region(kind: .midi, name: "Chords", startBeats: 8, lengthBeats: 16, notes: notes)
        track.regions = [region]
        project.tracks = [track]
        project.chordTrack = [ChordTrackEvent(beat: 8, root: 0, shapeID: ChordShape.major7.id)]
        guard let data = try? JSONEncoder().encode(project),
              let recalled = try? JSONDecoder().decode(Project.self, from: data),
              let savedRegion = recalled.track(track.id)?.region(region.id) else {
            check(false, "R CHORD RECALL: project with existing MIDI chords and Chord Track reopens")
            return
        }
        check(savedRegion == region, "R CHORD RECALL: existing MIDI region and note identities, timing and voicings remain unchanged")
        check(recalled.chordTrack == project.chordTrack,
              "R CHORD RECALL: persisted Chord Track shape IDs and events remain unchanged")
        check(ChordGrouping.read(savedRegion.notes).chords.count == 3,
              "R CHORD RECALL: existing chord MIDI remains available to the sequencer harmony reader")
    }
}
