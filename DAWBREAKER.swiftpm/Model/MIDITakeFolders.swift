// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - MIDI take folders (Logic's Create Take Folders for MIDI)
//
// A MIDI take folder is one MIDI region holding several takes, each a full set of notes and
// controller moves (one per cycle pass of a recording or a Flashback Capture). The active take
// is what plays and what the piano roll edits: its notes and controls ARE the region's own
// `notes` / `controls`; the others wait in `midiTakes` (the active take's entry there is
// refreshed whenever another take is chosen, so edits made to it are kept). Every take's notes
// are timed from the same content start, so moving, trimming, splitting and looping the folder
// keep the takes lined up. `activeTake` is shared with audio take folders.
//
// Pure (no Session), so the Linux self-test runs these lines too.

struct MidiRegionTake: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var notes: [MidiNote] = []
    var controls: [MidiControl] = []
}

extension Region {
    var isMIDITakeFolder: Bool { kind == .midi && midiTakes.count >= 2 }
    /// Audio or MIDI take folder.
    var isAnyTakeFolder: Bool { isTakeFolder || isMIDITakeFolder }
    /// The takes' names, in order (audio or MIDI).
    var takeNames: [String] { isMIDITakeFolder ? midiTakes.map(\.name) : takes.map(\.name) }
    var takeCount: Int { isMIDITakeFolder ? midiTakes.count : takes.count }

    /// A MIDI take folder from takes timed in content beats from the folder's content start
    /// (`startBeats - offsetBeats`). The last take is active, like Logic (the newest pass plays).
    static func midiTakeFolder(name: String, startBeats: Double, lengthBeats: Double, offsetBeats: Double = 0,
                               takes: [MidiRegionTake]) -> Region {
        var r = Region(kind: .midi, name: name, startBeats: startBeats, lengthBeats: lengthBeats)
        r.offsetBeats = offsetBeats
        r.midiTakes = takes.count >= 2 ? takes : []
        r.activeTake = max(0, takes.count - 1)
        r.notes = takes.last?.notes ?? []
        r.controls = takes.last?.controls ?? []
        if takes.count < 2 { r.activeTake = 0 }
        return r
    }

    /// Make MIDI take `k` the one that plays (the current one's edits are kept with it).
    mutating func activateMIDI(take k: Int) {
        guard midiTakes.indices.contains(k) else { return }
        if midiTakes.indices.contains(activeTake) {
            midiTakes[activeTake].notes = notes
            midiTakes[activeTake].controls = controls
        }
        notes = midiTakes[k].notes
        controls = midiTakes[k].controls
        activeTake = k
    }

    /// Choose take `k` in either kind of folder.
    mutating func chooseTake(_ k: Int) {
        if isMIDITakeFolder { activateMIDI(take: k) } else if isTakeFolder { activate(take: k) }
    }

    /// Adds a take to a MIDI region (making it a folder when it was plain) and makes it active.
    /// `name` of the region's own notes when it becomes a folder: "Take 1".
    mutating func appendMIDITake(_ take: MidiRegionTake) {
        if midiTakes.isEmpty {
            midiTakes = [MidiRegionTake(name: "Take 1", notes: notes, controls: controls)]
            activeTake = 0
        }
        midiTakes.append(take)
        activateMIDI(take: midiTakes.count - 1)
    }

    /// Removes the active take (the one before it plays next); one take left = a plain region.
    mutating func deleteActiveMIDITake() {
        guard isMIDITakeFolder else { return }
        let gone = activeTake
        activateMIDI(take: gone == 0 ? 1 : gone - 1)
        midiTakes.remove(at: gone)
        if activeTake > gone { activeTake -= 1 }
        if midiTakes.count < 2 { flattenMIDITakes() }
    }

    /// Keep the active take as a plain region.
    mutating func flattenMIDITakes() {
        if let n = midiTakes[safe: activeTake]?.name, midiTakes.count >= 2 { name = "\(name) \(n)" }
        midiTakes = []
        activeTake = 0
    }

    /// Every take's notes as a plain region each (the active one stays in this region): Unpack.
    func unpackedMIDITakes() -> [Region] {
        guard isMIDITakeFolder else { return [] }
        return midiTakes.enumerated().compactMap { i, t in
            guard i != activeTake else { return nil }
            var r = self
            r.id = UUID()
            r.name = "\(name) \(t.name)"
            r.notes = t.notes.map { var n = $0; n.id = UUID(); return n }
            r.controls = t.controls
            r.midiTakes = []
            r.activeTake = 0
            return r
        }
    }

    /// New note IDs in every take (a pasted or duplicated folder).
    mutating func renewMIDITakeNoteIDs() {
        for i in midiTakes.indices {
            for j in midiTakes[i].notes.indices { midiTakes[i].notes[j].id = UUID() }
        }
        if midiTakes.indices.contains(activeTake) { midiTakes[activeTake].notes = notes }
    }
}
