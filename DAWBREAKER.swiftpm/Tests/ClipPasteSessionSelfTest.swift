// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Copy a clip on one track, Paste it on another (R CLIP PASTE)

@MainActor extension SelfTest {
    static func clipPasteRegressions(_ check: (Bool, String) -> Void) {
        ClipPasteSelfTest.run(check)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-CLIPPASTE-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))

        var a1 = Track(name: "AUD1", kind: .audio), a2 = Track(name: "AUD2", kind: .audio)
        var m1 = Track(name: "MID1", kind: .midi), m2 = Track(name: "MID2", kind: .midi)
        let ar = Region(kind: .audio, name: "Loop", startBeats: 0, lengthBeats: 4)
        var mr = Region(kind: .midi, name: "Keys", startBeats: 4, lengthBeats: 4)
        mr.notes = [MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1, velocity: 100)]
        a1.regions = [ar]; m1.regions = [mr]
        a1.laneHeight = 60; m1.laneHeight = 120; a2.laneHeight = 40; m2.laneHeight = 60
        s.edit("Self-test clip paste") { $0.tracks.append(contentsOf: [a1, m1, a2, m2]) }
        s.automationView = false

        // Copy the audio clip, pick the other audio track, Paste: it lands there at the playhead.
        s.copyRegionToClipboard(ar.id, trackID: a1.id)
        check(s.lastCopySource == .regions, "R CLIP PASTE: Copy on a clip must make ⌘V paste clips")
        s.select(a2.id)
        s.pasteRegion(onTrack: nil, atBeat: 8)
        let onA2 = s.project.track(a2.id)?.regions ?? []
        check(onA2.count == 1 && onA2.first?.startBeats == 8 && onA2.first?.id != ar.id && s.project.track(a1.id)?.regions.count == 1,
              "R CLIP PASTE: an audio clip copied on one track must paste onto the selected audio track at the playhead, the original kept")

        // The same audio clip on a MIDI track: refused, nothing moves elsewhere.
        let before = s.project.tracks.flatMap(\.regions).count
        s.select(m2.id)
        s.pasteRegion(onTrack: nil, atBeat: 12)
        check(s.project.tracks.flatMap(\.regions).count == before, "R CLIP PASTE: an audio clip must not paste onto a MIDI track (nor on another track instead)")

        // MIDI to MIDI: the notes come along with new IDs.
        s.copyRegionToClipboard(mr.id, trackID: m1.id)
        s.select(m2.id)
        s.pasteRegion(onTrack: nil, atBeat: 16)
        let onM2 = s.project.track(m2.id)?.regions.first
        check(onM2?.startBeats == 16 && onM2?.notes.first?.pitch == 60 && onM2?.notes.first?.id != mr.notes.first?.id,
              "R CLIP PASTE: a MIDI clip must paste onto another MIDI track with its notes (new IDs)")
        s.undo()
        check(s.project.track(m2.id)?.regions.isEmpty == true, "R CLIP PASTE: one undo must take the pasted clip back")

        // Two clips copied together (audio on row 0, MIDI on row 1) pasted from AUD2: the MIDI one lands on MID2.
        s.selectedRegionIDs = [ar.id, mr.id]; s.selectedRegionID = ar.id
        s.copyRegionToClipboard(ar.id, trackID: a1.id)
        check(s.regionClipboard?.others.first?.rows == 1, "R CLIP PASTE: a two-track copy must keep the track spacing")
        s.selectedRegionIDs = []; s.selectedRegionID = nil
        s.select(a2.id)
        s.pasteRegion(onTrack: nil, atBeat: 20)
        check(s.project.track(a2.id)?.regions.contains { $0.startBeats == 20 } == true && s.project.track(m2.id)?.regions.contains { $0.startBeats == 24 } == true,
              "R CLIP PASTE: a multi-track paste must keep spacing in time and across tracks from the selected track")

        // Shift-drag across lanes of different heights: the finger's lane, not rows of the source height.
        // AUD1 0–60, MID1 62–182, AUD2 184–224, MID2 226–286.
        check(s.laneRows(from: a1.id, y: 190) == 2, "R CLIP PASTE: a drag from AUD1 to y 190 must land on AUD2 (past the tall MIDI lane)")
        check(s.laneShift(from: a1.id, y: 190) == 184, "R CLIP PASTE: the dragged copy must be drawn sitting in AUD2's lane")
        check(s.laneShift(from: a1.id, y: 900) == nil, "R CLIP PASTE: below the last lane the copy must follow the finger")
        s.copyRegion(ar.id, fromTrack: a1.id, rows: s.laneRows(from: a1.id, y: 190), toBeat: 28)
        check(s.project.track(a2.id)?.regions.contains { $0.startBeats == 28 } == true, "R CLIP PASTE: Shift-drag must copy an audio clip onto the audio track under the finger")
        // And back up: a clip on AUD2 dragged up past the tall MIDI lane lands on AUD1.
        check(s.laneRows(from: a2.id, y: -150) == -2 && s.laneShift(from: a2.id, y: -150) == -184,
              "R CLIP PASTE: a drag up from AUD2 past the tall MIDI lane must land on AUD1, drawn in its lane")
        if let up = s.project.track(a2.id)?.regions.first(where: { $0.startBeats == 28 }) {
            s.copyRegion(up.id, fromTrack: a2.id, rows: s.laneRows(from: a2.id, y: -150), toBeat: 32)
        }
        check(s.project.track(a1.id)?.regions.contains { $0.startBeats == 32 } == true, "R CLIP PASTE: Shift-drag up must copy a clip onto the track above")
        let n = s.project.tracks.flatMap(\.regions).count
        s.copyRegion(ar.id, fromTrack: a1.id, rows: s.laneRows(from: a1.id, y: 100), toBeat: 28)
        check(s.project.tracks.flatMap(\.regions).count == n, "R CLIP PASTE: Shift-drag of an audio clip onto a MIDI lane must be refused")
    }
}
