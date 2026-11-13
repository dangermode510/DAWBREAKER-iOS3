// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import CoreGraphics
import Foundation

// MARK: - Self-test: MIDI files dropped on the Tracks area, through a Session (R MIDI FILE DROP)
//
// On a throw-away session: a dropped MIDI file asks first (nothing changes until a choice),
// Import Tempo sets the song's tempo / time signature and makes one track per part named from
// the file, all as ONE undo step; Match Project Tempo keeps the song's tempo; a one-part file
// dropped on a MIDI lane lands on that track; it saves with the song; Library › MIDI Files keeps
// a dropped file. The reader's own rules: MIDIFileSelfTest.

@MainActor extension SelfTest {
    static func midiFileDropRegressions(_ check: (Bool, String) -> Void) {
        MIDIFileSelfTest.run(check)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MF-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        let url = folder.appendingPathComponent("Night Song.mid")
        try? MIDIFileSelfTest.song().write(to: url)
        s.setTempo(92)
        let tracksBefore = s.project.tracks.count

        // Ask first.
        s.dropFiles([url], onTrack: nil, atBeat: 8, point: CGPoint(x: 40, y: 10), place: .space)
        guard let choice = s.midiFileDropChoice else { check(false, "R MIDI FILE DROP: a dropped MIDI file must open Import Tempo / Match Project Tempo"); return }
        check(choice.name == "Night Song" && choice.shows(on: .space) && !choice.shows(on: .lane, track: UUID()) && s.project.tracks.count == tracksBefore
              && s.project.tempo == 92, "R MIDI FILE DROP: the drop opens the choice where it landed and changes nothing yet")

        // Import Tempo: one undo step for tempo, meter, tracks and clips.
        let placed = s.placeMIDIFile(choice, .importTempo)
        let made = s.project.tracks.suffix(2)
        check(s.midiFileDropChoice == nil && s.project.tempo == 128 && s.project.timeSignature.beatsPerBar == 3,
              "R MIDI FILE DROP: Import Tempo sets the song's tempo and time signature")
        check(placed.count == 2 && s.project.tracks.count == tracksBefore + 2 && made.map { $0.name } == ["BASS", "KEYS"]
              && made.allSatisfy { $0.kind == .midi && $0.regions.count == 1 && $0.regions[0].startBeats == 8 && !$0.regions[0].notes.isEmpty },
              "R MIDI FILE DROP: a two-part file makes two instrument tracks named from the file, clips at the drop beat")
        check(made.allSatisfy { $0.instrument?.source == .internalModule(typeID: MS26Stock.descriptor.typeID) },
              "R MIDI FILE DROP: with no default instrument patch, new tracks play MS26")
        s.undo()
        check(s.project.tempo == 92 && s.project.timeSignature.beatsPerBar == 4 && s.project.tracks.count == tracksBefore,
              "R MIDI FILE DROP: one undo takes back tempo, time signature, tracks and clips together")

        // Match Project Tempo.
        s.dropFiles([url], onTrack: nil, atBeat: 0, point: .zero, place: .space)
        if let c = s.midiFileDropChoice { s.placeMIDIFile(c, .matchProject) }
        check(s.project.tempo == 92 && s.project.timeSignature.beatsPerBar == 4 && s.project.tracks.count == tracksBefore + 2,
              "R MIDI FILE DROP: Match Project Tempo keeps the song's tempo and meter")
        if let keys = s.project.tracks.last?.regions.first {
            check(keys.notes.first.map { abs($0.startBeats - 2) < 1e-6 } == true && keys.lengthBeats == 8,
                  "R MIDI FILE DROP: Match Project Tempo puts the notes on the same beats of the song's grid")
        }

        // One part onto the MIDI lane it was dropped on.
        typealias M = MIDIFileSelfTest
        let one = M.cat(M.header(format: 0, tracks: 1, division: 96),
                        M.chunk("MTrk", M.cat(M.vlq(0), [0x90, 60, 100], M.vlq(96), [0x80, 60, 0], M.end)))
        let oneURL = folder.appendingPathComponent("Hook.mid")
        try? Data(one).write(to: oneURL)
        let lane = s.addTrack(kind: .midi)
        check(s.project.track(lane)?.instrument?.source == Session.defaultInstrument && Session.defaultInstrument == .internalModule(typeID: MS26Stock.descriptor.typeID),
              "R MIDI FILE DROP: every new software instrument track starts with MS26 when no default patch is set")
        let count = s.project.tracks.count
        s.dropFiles([oneURL], onTrack: lane, atBeat: 4, point: .zero, place: .lane)
        check(s.midiFileDropChoice?.shows(on: .lane, track: lane) == true, "R MIDI FILE DROP: a lane drop shows the choice on that lane")
        if let c = s.midiFileDropChoice { s.placeMIDIFile(c, .matchProject) }
        check(s.project.tracks.count == count && s.project.track(lane)?.regions.first.map { $0.name == "Hook" && $0.startBeats == 4 } == true,
              "R MIDI FILE DROP: a one-part file lands on the MIDI track it was dropped on")

        // Saves with the song.
        if let data = try? JSONEncoder().encode(s.project), let back = try? JSONDecoder().decode(Project.self, from: data) {
            check(back.track(lane)?.regions.first?.notes == s.project.track(lane)?.regions.first?.notes, "R MIDI FILE DROP: the placed clip saves and opens with the song")
        } else { check(false, "R MIDI FILE DROP: the song must encode") }

        // Not a MIDI file: refused, nothing asked.
        let text = folder.appendingPathComponent("notes.txt")
        try? Data("hello".utf8).write(to: text)
        s.dropFiles([text], onTrack: nil, atBeat: 0, point: .zero, place: .space)
        check(s.midiFileDropChoice == nil && s.project.tracks.count == count, "R MIDI FILE DROP: a file that is neither MIDI nor audio is refused")
        check(MIDIFileLibrary.holdsMIDI(oneURL) && !MIDIFileLibrary.holdsMIDI(text), "R MIDI FILE DROP: MIDI files are told apart by name or first bytes")
    }
}
