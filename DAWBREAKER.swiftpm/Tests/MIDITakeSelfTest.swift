// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MIDI take folder self-tests (Model/MIDITakeFolders.swift)
//
// Pure Region edits, no Session, so `tools/miditakes/check.sh` runs the same lines on Linux.

enum MIDITakeSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        func n(_ pitch: Int, _ start: Double) -> MidiNote { MidiNote(pitch: pitch, startBeats: start, lengthBeats: 1, velocity: 100) }
        let t1 = MidiRegionTake(name: "Take 1", notes: [n(60, 0), n(62, 1)])
        let t2 = MidiRegionTake(name: "Take 2", notes: [n(64, 2)], controls: [MidiControl(beat: 2, controller: 64, value: 127)])
        let t3 = MidiRegionTake(name: "Take 3", notes: [n(67, 3)])
        var f = Region.midiTakeFolder(name: "KEYS", startBeats: 4, lengthBeats: 16, takes: [t1, t2, t3])
        check(f.isMIDITakeFolder && f.isAnyTakeFolder && f.takeCount == 3 && f.activeTake == 2, "R MIDI TAKES: a folder of three cycle passes, the newest active")
        check(f.notes.map(\.pitch) == [67] && f.controls.isEmpty, "R MIDI TAKES: the region plays only the active take's notes (never stacked)")
        f.chooseTake(1)
        check(f.activeTake == 1 && f.notes.map(\.pitch) == [64] && f.controls.count == 1, "R MIDI TAKES: choosing a take plays its notes and controllers")
        // An edit to the take that plays is kept when another take is chosen and back again.
        f.notes[0].pitch = 65
        f.chooseTake(0)
        check(f.notes.map(\.pitch) == [60, 62], "R MIDI TAKES: take 1 plays")
        f.chooseTake(1)
        check(f.notes.map(\.pitch) == [65], "R MIDI TAKES: edits to a take are kept when switching")
        // Stretch keeps every take lined up.
        let s = f.stretched(toStart: 4, end: 36)
        check(s.midiTakes[0].notes.map(\.startBeats) == [0, 2] && s.midiTakes[2].notes.first?.startBeats == 6,
              "R MIDI TAKES: stretching a folder stretches every take")
        // Delete the active take: the one before plays; two left stays a folder.
        var d = f
        d.deleteActiveMIDITake()
        check(d.takeCount == 2 && d.activeTake == 0 && d.notes.map(\.pitch) == [60, 62], "R MIDI TAKES: deleting a take plays the one before")
        d.deleteActiveMIDITake()
        check(!d.isMIDITakeFolder && d.midiTakes.isEmpty && d.notes.map(\.pitch) == [67], "R MIDI TAKES: one take left is a plain region")
        // Flatten keeps the take that plays.
        var fl = f
        fl.flattenMIDITakes()
        check(!fl.isMIDITakeFolder && fl.notes.map(\.pitch) == [65] && fl.name == "KEYS Take 2", "R MIDI TAKES: flatten keeps the take that plays")
        // Unpack: every other take as its own region, lined up with the folder.
        let un = f.unpackedMIDITakes()
        check(un.count == 2 && un.allSatisfy { $0.midiTakes.isEmpty && $0.startBeats == 4 && $0.lengthBeats == 16 }
              && un.map { $0.notes.map(\.pitch) } == [[60, 62], [67]], "R MIDI TAKES: unpack gives each other take its own region")
        // Live cycle recording (Create Take Folders): a plain region gets a new empty take each pass.
        var live = Region(kind: .midi, name: "REC", startBeats: 0, lengthBeats: 4)
        live.notes = [n(60, 0)]
        live.appendMIDITake(MidiRegionTake(name: "Take 2"))
        check(live.takeCount == 2 && live.activeTake == 1 && live.notes.isEmpty && live.midiTakes[0].notes.map(\.pitch) == [60],
              "R MIDI TAKES: a new cycle pass starts an empty take, the first pass kept as take 1")
        live.notes.append(n(62, 1))
        live.appendMIDITake(MidiRegionTake(name: "Take 3"))
        check(live.takeCount == 3 && live.midiTakes[1].notes.map(\.pitch) == [62], "R MIDI TAKES: each pass's notes stay in their own take")
        // Copies get new note IDs in every take.
        var c = f
        let before = c.midiTakes[0].notes.map(\.id)
        for i in c.notes.indices { c.notes[i].id = UUID() }
        c.renewMIDITakeNoteIDs()
        check(c.midiTakes[0].notes.map(\.id) != before && c.midiTakes[c.activeTake].notes.map(\.id) == c.notes.map(\.id),
              "R MIDI TAKES: a copied folder's notes get new IDs, the active take matching the region")
        // Saved and opened again.
        if let data = try? JSONEncoder().encode(f), let back = try? JSONDecoder().decode(Region.self, from: data) {
            check(back.midiTakes == f.midiTakes && back.activeTake == f.activeTake, "R MIDI TAKES: a folder saves and opens with every take")
        } else {
            check(false, "R MIDI TAKES: a folder saves and opens with every take")
        }
    }
}
