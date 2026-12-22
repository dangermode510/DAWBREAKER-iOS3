// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Self-test: Shift-drag to copy, the pure rules (Model/CopyDrag.swift), R COPY DRAG
//
// Pure: no Session, no views. Also run on Linux by tools/copydrag/check.sh. The session-level
// checks (regions, automation, plug-ins, channel strips through a Session) are in
// CopyDragSessionSelfTest.

enum CopyDragSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // Notes: a move moves the originals; a copy keeps them and adds copies; flipping back
        // takes the copies away again.
        let a = MidiNote(pitch: 60, startBeats: 0, lengthBeats: 1)
        let b = MidiNote(pitch: 64, startBeats: 1, lengthBeats: 1)
        let other = MidiNote(pitch: 40, startBeats: 4, lengthBeats: 1)
        let originals = [a.id: a, b.id: b]
        var ma = a; ma.pitch = 62; ma.startBeats = 2
        var mb = b; mb.pitch = 66; mb.startBeats = 3
        let moved = [a.id: ma, b.id: mb]
        let ids = [a.id: UUID(), b.id: UUID()]
        let base = [a, b, other]
        let asMove = NoteCopyDrag.notes(base, originals: originals, moved: moved, copyIDs: ids, copy: false)
        check(asMove.count == 3 && asMove.contains(ma) && asMove.contains(mb) && asMove.contains(other),
              "R COPY DRAG: notes dragged without Shift must move (no copies)")
        let asCopy = NoteCopyDrag.notes(asMove, originals: originals, moved: moved, copyIDs: ids, copy: true)
        check(asCopy.count == 5 && asCopy.contains(a) && asCopy.contains(b) && asCopy.contains(other),
              "R COPY DRAG: Shift-dragged notes must leave the originals where they were")
        let copies = asCopy.filter { Set(ids.values).contains($0.id) }
        check(copies.count == 2 && copies.contains { $0.pitch == 62 && $0.startBeats == 2 } && copies.contains { $0.pitch == 66 && $0.startBeats == 3 },
              "R COPY DRAG: the copies must land at the dragged pitch and time")
        let back = NoteCopyDrag.notes(asCopy, originals: originals, moved: moved, copyIDs: ids, copy: false)
        check(back.count == 3 && back.contains(ma) && back.contains(mb),
              "R COPY DRAG: Shift let go before the release must make it a move again (copies gone)")
        let again = NoteCopyDrag.notes(asCopy, originals: originals, moved: moved, copyIDs: ids, copy: true)
        check(again.count == 5, "R COPY DRAG: a copy step repeated must never add the copies twice")

        // A move / copy shifts the whole group by one amount in whole grid steps: the rhythm stays.
        let played = [0.0, 0.5, 1.0 + 1.0 / 3, 1.62, 1.875]          // straight, triplet, loose, sixteenth
        let shift = NoteDragShift.beats(drag: 6.04, step: 0.25, earliestStart: 0)
        check(shift == 6, "R COPY DRAG: a note drag moves by the drag rounded to the nearest grid step")
        let landed = played.map { $0 + shift }
        check(zip(landed, played).allSatisfy { abs(($0 - $1) - 6) < 1e-12 },
              "R COPY DRAG: every dragged note keeps its place against the others (off-grid notes are never snapped)")
        check(NoteDragShift.beats(drag: -0.1, step: 0.25, earliestStart: 2) == 0,
              "R COPY DRAG: a small drag back stays put (no rounding down a whole step)")
        check(NoteDragShift.beats(drag: -5, step: 0.25, earliestStart: 1.62) == -1.62,
              "R COPY DRAG: the group stops at the clip start with its spacing kept")
        check(NoteDragShift.beats(drag: 0.37, step: 0, earliestStart: 0) == 0.37, "R COPY DRAG: with no grid the drag is followed exactly")
        check(NoteDragShift.beats(drag: 0.2, step: 1, earliestStart: 0, snap: .cell, grab: 2.9) == 1
              && NoteDragShift.beats(drag: 0.8, step: 1, earliestStart: 0, snap: .cell, grab: 2.1) == 0,
              "R COPY DRAG: with Cell the notes move as the finger crosses into the next cell")

        // Automation from one parameter onto another: same place in the range, same beats.
        let pts = [AutomationPoint(beat: 4, value: 1), AutomationPoint(beat: 0, value: -1), AutomationPoint(beat: 2, value: 0)]
        let conv = AutomationCopy.converted(pts, from: -1...1, to: 0...1)
        check(conv.map(\.beat) == [0, 2, 4] && conv.map(\.value) == [0, 0.5, 1],
              "R COPY DRAG: a pan curve copied to a 0…1 parameter must keep each point's place in the range")
        check(Set(conv.map(\.id)).isDisjoint(with: Set(pts.map(\.id))), "R COPY DRAG: copied automation points must get new ids")
        let clamped = AutomationCopy.converted([AutomationPoint(beat: 0, value: 9)], from: -60...6, to: 0...1)
        check(clamped.first?.value == 1, "R COPY DRAG: a value past its range must land at the top of the new range")

        // Where a drop lands: the smallest frame under the finger, never the dragged track,
        // nothing under a shield.
        let t = TrackDropTargets()
        let t1 = UUID(), t2 = UUID(), row = UUID(), strip = UUID(), shield = UUID()
        t.set(row, track: t1, frame: CGRect(x: 0, y: 0, width: 400, height: 80))
        t.set(strip, track: t2, frame: CGRect(x: 10, y: 10, width: 50, height: 50))
        check(t.track(at: CGPoint(x: 20, y: 20)) == t2, "R COPY DRAG: the smallest target under the finger must win")
        check(t.track(at: CGPoint(x: 20, y: 20), excluding: t2) == t1, "R COPY DRAG: a drop must never land on the dragged track itself")
        check(t.track(at: CGPoint(x: 500, y: 20)) == nil, "R COPY DRAG: a drop on empty space must land on no track")
        t.setShield(shield, frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        check(t.track(at: CGPoint(x: 20, y: 20)) == nil, "R COPY DRAG: a drop under a window drawn over the tracks must land on no track")
        check(t.track(at: CGPoint(x: 200, y: 20)) == t1, "R COPY DRAG: a shield must only cover its own frame")
        t.remove(shield); t.remove(strip)
        check(t.track(at: CGPoint(x: 20, y: 20)) == t1, "R COPY DRAG: removed targets and shields must be forgotten")
        // Targets are read when a drop asks (nothing is recorded while views scroll): a target
        // that moved is found where it is now; one whose view has gone counts as nothing.
        var laneFrame = CGRect(x: 0, y: 200, width: 300, height: 60)
        var alive = true
        let lane = UUID(), t3 = UUID()
        t.set(lane, track: t3, reader: { alive ? laneFrame : nil })
        check(t.track(at: CGPoint(x: 20, y: 220)) == t3, "R COPY DRAG: a drop on a live target lands on its track")
        laneFrame.origin.y = 500                 // scrolled
        check(t.track(at: CGPoint(x: 20, y: 220)) == nil && t.track(at: CGPoint(x: 20, y: 520)) == t3,
              "R COPY DRAG: a target is found where it is when the drop lands, not where it was")
        alive = false
        check(t.track(at: CGPoint(x: 20, y: 520)) == nil, "R COPY DRAG: a target whose view has gone takes no drop")
    }
}
