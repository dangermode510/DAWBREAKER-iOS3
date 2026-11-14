// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CoreGraphics

// MARK: - R CHORD PLACE: LOCKSMITH's clip lands where the sphere is dropped
//
// Model/Session+ChordGenerator.swift: a drop on a MIDI lane puts the clip on that track at the
// drop beat; the empty space (or an audio lane) makes a new MIDI track with MS26; a header drop
// lands at the playhead; Place at Playhead uses the focused MIDI track; one undo step each. The
// window follows the project's key, and is a pop-up window for Shift-V.

@MainActor extension SelfTest {
    static func chordGeneratorRegressions(_ check: (Bool, String) -> Void) {
        ChordGeneratorSelfTest.run(check)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-CG-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        s.setKey(root: 7, minor: true)

        // The window follows the project's key.
        s.toggleChordGenerator()
        let g = s.chordGenerator
        check(s.chordGeneratorOpen && s.hasPopUpWindows, "R CHORD PLACE: Shift-G opens LOCKSMITH, a pop-up window")
        guard let p = g.progression, let clip = g.clip else { check(false, "R CHORD PLACE: the window must make a progression on opening"); return }
        let firstRoot = p.spans[0].chord.root
        s.setKey(root: 9, minor: true)
        g.follow(s.project.key)
        check(g.progression.map { $0.spans[0].chord.root == (firstRoot + 2) % 12 } == true,
              "R CHORD PLACE: a key change moves the same progression into the new key")

        // The payload survives the drag.
        let payload = DragPayload(kind: .chords, chordClip: clip)
        check(DragPayload.decode(payload.encoded)?.chordClip == clip, "R CHORD PLACE: the sphere's drag carries the clip")

        // Empty space: a new MIDI track with MS26, at the drop beat; one undo.
        let before = s.project.tracks.count
        s.drop(payload, onTrack: nil, atBeat: 8)
        let made = s.project.tracks.last
        check(s.project.tracks.count == before + 1 && made?.kind == .midi
              && made?.instrument?.source == .internalModule(typeID: MS26Stock.descriptor.typeID)
              && made?.regions.first.map { $0.startBeats == 8 && $0.lengthBeats == clip.lengthBeats && $0.notes.count == clip.notes.count } == true,
              "R CHORD PLACE: dropped on the empty space, the chords make a new MS26 track at the drop beat")
        s.undo()
        check(s.project.tracks.count == before, "R CHORD PLACE: one undo takes the new track and clip back")

        // A MIDI lane: on that track, where it was dropped.
        let lane = s.addTrack(kind: .midi)
        let count = s.project.tracks.count
        s.drop(payload, onTrack: lane, atBeat: 16)
        check(s.project.tracks.count == count && s.project.track(lane)?.regions.contains { $0.startBeats == 16 } == true,
              "R CHORD PLACE: dropped on a MIDI lane, the clip lands on that track at the drop beat")
        // Two drops are two clips with notes of their own.
        s.drop(payload, onTrack: lane, atBeat: 32)
        let ids = (s.project.track(lane)?.regions ?? []).flatMap { $0.notes.map(\.id) }
        check(Set(ids).count == ids.count, "R CHORD PLACE: each drop is a clip of its own")

        // An audio lane: a new MIDI track.
        let audio = s.addTrack(kind: .audio)
        let n = s.project.tracks.count
        s.drop(payload, onTrack: audio, atBeat: 0)
        check(s.project.tracks.count == n + 1 && s.project.track(audio)?.regions.isEmpty == true,
              "R CHORD PLACE: dropped on an audio lane, the chords get a MIDI track of their own")

        // A header: at the playhead.
        let head = s.snapBeat(s.playheadBeats)
        let onLane = s.project.track(lane)?.regions.count ?? 0
        s.headerDrop(payload, onTrack: lane, at: .zero)
        check(s.project.track(lane)?.regions.count == onLane + 1 && s.project.track(lane)?.regions.contains { abs($0.startBeats - head) < 1e-9 } == true,
              "R CHORD PLACE: dropped on a header, the clip lands on that track at the playhead")

        // Place at Playhead: the focused MIDI track.
        s.focusTrack(lane)
        let regions = s.project.track(lane)?.regions.count ?? 0
        s.placeChordsAtPlayhead()
        check(s.project.track(lane)?.regions.count == regions + 1, "R CHORD PLACE: Place at Playhead puts the chords on the focused MIDI track")

        // Shift-V hides it with the pop-ups; closing stops everything.
        s.togglePopUpWindows()
        check(s.popUpsHidden && s.chordGeneratorOpen, "R CHORD PLACE: Shift-V hides LOCKSMITH with the pop-ups")
        s.togglePopUpWindows()
        s.closeChordGenerator()
        check(!s.chordGeneratorOpen && !g.isPreviewing, "R CHORD PLACE: closing the window stops the preview")
    }
}
