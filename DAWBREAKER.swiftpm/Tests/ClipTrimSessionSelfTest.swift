// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Real Session entry points for group edge drags. Also run on Linux with the actual editing
// methods lifted into a minimal host scaffold (tools/cliptrim/check.sh).
@MainActor extension SelfTest {
    static func midiGroupTrimRegressions(_ check: (Bool, String) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-MIDIGROUPTRIM-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let s = Session(engine: AudioEngine(), store: ProjectStore(root: folder))
        var a = Region(kind: .midi, name: "A", startBeats: 4, lengthBeats: 4)
        a.notes = [.init(pitch: 60, startBeats: 0, lengthBeats: 0.5),
                   .init(pitch: 64, startBeats: 2, lengthBeats: 0.5)]
        a.controls = [.init(beat: 1, controller: 64, value: 127)]
        a.midiTakes = [.init(name: "A take", notes: a.notes, controls: a.controls)]
        var b = Region(kind: .midi, name: "B loop", startBeats: 2.25, lengthBeats: 2)
        b.notes = [.init(pitch: 48, startBeats: 0, lengthBeats: 0.25)]
        b.looped = true; b.loopLengthBeats = 1
        let neighbour = Region(kind: .midi, name: "Adjacent, not selected", startBeats: 8, lengthBeats: 4)
        let audio = Region(kind: .audio, name: "Selected audio, not a MIDI clip", startBeats: 3, lengthBeats: 4)
        var ta = Track(name: "A", kind: .midi), tb = Track(name: "B", kind: .midi), tc = Track(name: "Audio", kind: .audio)
        ta.regions = [a, neighbour]; tb.regions = [b]; tc.regions = [audio]
        s.edit("MIDI group trim fixture") { $0.lengthBars = 2; $0.tracks.append(contentsOf: [ta,tb,tc]) }
        s.selectedRegionIDs = [a.id, b.id, audio.id]; s.selectedRegionID = a.id
        let picked = s.selectedRegionIDs
        guard let originals = s.midiTrimOrigins(containing: a.id) else {
            check(false, "R MIDI GROUP TRIM: the selected MIDI anchor must capture the other MIDI clip")
            return
        }
        check(Set(originals.keys) == [a.id,b.id]
              && s.midiTrimOrigins(containing: audio.id) == nil
              && s.midiTrimOrigins(containing: neighbour.id) == nil,
              "R MIDI GROUP TRIM: only explicitly selected MIDI clips join a MIDI edge drag")
        s.selectedRegionIDs = [a.id, audio.id]; s.selectedRegionID = a.id
        check(s.midiTrimOrigins(containing: a.id) == nil,
              "R MIDI GROUP TRIM: one MIDI clip among audio clips keeps its single clip trim behavior")
        s.selectedRegionIDs = picked; s.selectedRegionID = a.id
        func A() -> Region? { s.project.track(ta.id)?.region(a.id) }
        func B() -> Region? { s.project.track(tb.id)?.region(b.id) }
        func othersIntact() -> Bool { s.project.track(ta.id)?.region(neighbour.id) == neighbour && s.project.track(tc.id)?.region(audio.id) == audio }
        func near(_ x: Double?, _ y: Double) -> Bool { x.map { abs($0 - y) < 1e-9 } ?? false }
        let baseline = s.history.undoCount
        let bars = s.project.lengthBars

        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: 8, commit: false)
        check(near(A()?.startBeats, 5.75) && near(B()?.startBeats, 4)
              && near(A()?.endBeats, 8) && near(B()?.endBeats, 4.25) && othersIntact(),
              "R MIDI GROUP TRIM: shortest clip holds both left edges back, opposite edges fixed")
        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: 0, commit: false)
        check(near(A()?.startBeats, 1.75) && near(B()?.startBeats, 0)
              && near(A()?.endBeats, 8) && near(B()?.endBeats, 4.25)
              && A()?.playedNotes().map(\.startBeats).sorted() == a.playedNotes().map(\.startBeats).sorted(),
              "R MIDI GROUP TRIM: bar 1 holds both left edges; existing MIDI notes retain their song beats")
        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: a.startBeats, commit: false)
        check(A() == a && B() == b && s.history.undoCount == baseline,
              "R MIDI GROUP TRIM: returning the live drag to the start restores exact notes, loop and takes")
        s.trimRegionGroup(originals, anchor: a.id, rightEdgeTo: 12, commit: false)
        check(s.project.lengthBars == bars && othersIntact()
              && s.history.undoCount == baseline, "R MIDI GROUP TRIM: live extension cannot grow the song or add history")
        s.cancelLiveEdit()
        check(A() == a && B() == b && othersIntact() && s.history.undoCount == baseline,
              "R MIDI GROUP TRIM: scroll/cancel restores every clip without an undo entry")

        s.dragEditMode = .grid; s.arrangeSnap = .beat
        s.trimRegionGroup(originals, anchor: a.id, rightEdgeTo: 8.6, commit: false)
        check(near(A()?.endBeats, 8.6) && near(B()?.endBeats, 4.85),
              "R MIDI GROUP TRIM: both right edges follow the unsnapped preview")
        s.trimRegionGroup(originals, anchor: a.id, rightEdgeTo: 8.6, commit: true)
        let afterA = A(), afterB = B()
        check(near(afterA?.endBeats, 9) && near(afterB?.endBeats, 5.25)
              && near(afterA?.startBeats, a.startBeats) && near(afterB?.startBeats, b.startBeats)
              && othersIntact() && s.selectedRegionIDs == picked
              && afterA?.notes == a.notes && afterA?.controls == a.controls && afterA?.midiTakes == a.midiTakes
              && afterB?.notes == b.notes && s.project.lengthBars == 3
              && s.history.undoCount == baseline + 1,
              "R MIDI GROUP TRIM: one snapped anchor delta, MIDI spacing intact, one committed edit including Song End")
        s.undo()
        check(A() == a && B() == b && othersIntact() && s.project.lengthBars == bars && s.history.undoCount == baseline,
              "R MIDI GROUP TRIM: undo returns group, notes, and original song length in one step")
        s.redo()
        check(A() == afterA && B() == afterB && othersIntact() && s.project.lengthBars == 3,
              "R MIDI GROUP TRIM: redo restores the entire committed edit")
        s.undo()
        s.dragEditMode = .grid; s.arrangeSnap = .beat
        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: 4.6, commit: false)
        check(near(A()?.startBeats, 4.6) && near(B()?.startBeats, 2.85),
              "R MIDI GROUP TRIM: left edges share the live unsnapped delta")
        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: 4.6, commit: true)
        check(near(A()?.startBeats, 5) && near(B()?.startBeats, 3.25)
              && near(A()?.endBeats, 8) && near(B()?.endBeats, 4.25)
              && s.history.undoCount == baseline + 1 && othersIntact(),
              "R MIDI GROUP TRIM: the right-hand edge spacing stays fixed on a snapped left trim")
        s.undo()
        s.dragEditMode = .slip
        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: 4.75, commit: false)
        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: 4.75, commit: true)
        check(near(A()?.startBeats, 4.75) && near(B()?.startBeats, 3)
              && near(A()?.endBeats, 8) && near(B()?.endBeats, 4.25)
              && A()?.notes == a.notes && B()?.loopLengthBeats == b.loopLengthBeats
              && B()?.playedNotes().map(\.startBeats) == b.playedNotes().map(\.startBeats).filter { $0 >= 3 }
              && othersIntact() && s.history.undoCount == baseline + 1,
              "R MIDI GROUP TRIM: Slip commits the exact common left-edge delta and retains loop phase")
        s.undo()
        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: 3.5, commit: false)
        s.trimRegionGroup(originals, anchor: a.id, leftEdgeTo: a.startBeats, commit: true)
        check(A() == a && B() == b && othersIntact() && s.history.undoCount == baseline,
              "R MIDI GROUP TRIM: a drag ending at the original edge makes no edit or history entry")
    }
}
