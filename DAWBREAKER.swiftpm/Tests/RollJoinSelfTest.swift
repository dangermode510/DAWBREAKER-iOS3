// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: several picked clips in the piano roll at once (Model/RollJoin.swift)
//
// R ROLL JOIN: two or more picked MIDI clips on the track are edited together (one picked, or
// clips on other tracks / audio clips, are not); every picked clip's notes show at their song
// places with their own ids; an edit that changes nothing leaves every clip exactly as it was;
// an edit to one note changes only its clip; a note moved into another clip goes to that clip;
// a new note goes to the clip under it; a deleted note leaves only its clip; trimmed-away notes
// are kept and never shown; clips cut from one clip (shared ids) show each note once; a note in
// a gap stays with the clip before it; the Pencil's gaps; offsets.
// Pure enough to run on Linux: tools/rolljoin/check.sh.

enum RollJoinSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        func clip(_ name: String, at start: Double, length: Double, notes: [(Int, Double)], offset: Double = 0) -> Region {
            var r = Region(kind: .midi, name: name, startBeats: start, lengthBeats: length)
            r.offsetBeats = offset
            r.notes = notes.map { MidiNote(pitch: $0.0, startBeats: $0.1, lengthBeats: 0.5) }
            return r
        }
        // Four clips of two bars (8 beats) each, like bars 1–9 picked on one track.
        let a = clip("A", at: 0, length: 8, notes: [(60, 0), (62, 4)])
        let b = clip("B", at: 8, length: 8, notes: [(64, 0), (65, 2)])
        let c = clip("C", at: 16, length: 8, notes: [(67, 1)])
        let d = clip("D", at: 24, length: 8, notes: [(69, 6)])
        var t = Track(name: "Hats", kind: .midi)
        t.regions = [c, a, d, b]
        var other = Track(name: "Keys", kind: .midi)
        other.regions = [clip("K", at: 0, length: 8, notes: [(48, 0)])]

        // Who is picked.
        check(RollJoin.members(of: t, picked: [a.id]) == nil, "R ROLL JOIN: one picked clip is edited on its own, as before")
        check(RollJoin.members(of: t, picked: [a.id, other.regions[0].id]) == nil, "R ROLL JOIN: clips picked on other tracks don't join this track's roll")
        let picked: Set<UUID> = [a.id, b.id, c.id, d.id]
        guard let members = RollJoin.members(of: t, picked: picked) else { check(false, "R ROLL JOIN: four picked clips are edited together"); return }
        check(members.map(\.name) == ["A", "B", "C", "D"], "R ROLL JOIN: the picked clips are taken in song order")

        // What shows.
        let joined = RollJoin.join(members)
        check(joined.region.id == RollJoin.id && joined.region.startBeats == 0 && joined.region.endBeats == 32,
              "R ROLL JOIN: the roll spans the first picked clip's start to the last one's end")
        let shown = joined.region.notes.map { "\($0.pitch)@\($0.startBeats)" }
        check(shown == ["60@0.0", "62@4.0", "64@8.0", "65@10.0", "67@17.0", "69@30.0"],
              "R ROLL JOIN: every picked clip's notes show as real notes at their song places")
        check(Set(joined.region.notes.map(\.id)) == Set(members.flatMap(\.notes).map(\.id)), "R ROLL JOIN: each note keeps its own id (selection works across clips)")

        // No change → nothing changes.
        var same = members
        RollJoin.split(joined.region.notes, into: &same)
        check(same == members, "R ROLL JOIN: an edit that changes nothing leaves every clip exactly as it was")

        // One note's pitch → only its clip.
        var edited = joined.region.notes
        if let i = edited.firstIndex(where: { $0.pitch == 65 }) { edited[i].pitch = 66 }
        var m1 = members
        RollJoin.split(edited, into: &m1)
        check(m1[1].notes.map(\.pitch) == [64, 66] && m1[0] == members[0] && m1[2] == members[2] && m1[3] == members[3],
              "R ROLL JOIN: editing a note changes only the clip it is in")

        // Moved from A (beat 4) into C (beat 20) → C, at C's content beat 4.
        edited = joined.region.notes
        if let i = edited.firstIndex(where: { $0.pitch == 62 }) { edited[i].startBeats = 20 }
        var m2 = members
        RollJoin.split(edited, into: &m2)
        check(m2[0].notes.map(\.pitch) == [60] && m2[2].notes.map(\.pitch) == [67, 62] && m2[2].notes.last?.startBeats == 4,
              "R ROLL JOIN: a note moved into another picked clip goes to that clip, at the same song place")
        check(m2[2].notes.last?.id == members[0].notes[1].id, "R ROLL JOIN: a note moved to another clip stays selected (same id)")

        // New notes → the clip under each.
        edited = joined.region.notes
        let inB = MidiNote(pitch: 70, startBeats: 12, lengthBeats: 1), inD = MidiNote(pitch: 71, startBeats: 25, lengthBeats: 1)
        edited += [inB, inD]
        var m3 = members
        RollJoin.split(edited, into: &m3)
        check(m3[1].notes.last == MidiNote(id: inB.id, pitch: 70, startBeats: 4, lengthBeats: 1) && m3[3].notes.last?.startBeats == 1,
              "R ROLL JOIN: a new note goes into the clip under it")

        // Delete one note → only its clip.
        edited = joined.region.notes.filter { $0.pitch != 67 }
        var m4 = members
        RollJoin.split(edited, into: &m4)
        check(m4[2].notes.isEmpty && m4[1] == members[1], "R ROLL JOIN: deleting a note takes it from its own clip only")

        // Offsets and trimmed-away notes.
        let trimmed = clip("T", at: 8, length: 4, notes: [(50, 0), (52, 3), (53, 9)], offset: 2)   // shows 52 at song 9
        let first = clip("F", at: 0, length: 4, notes: [(48, 1)])
        var t2 = Track(name: "Bass", kind: .midi)
        t2.regions = [first, trimmed]
        guard let m5 = RollJoin.members(of: t2, picked: [first.id, trimmed.id]) else { check(false, "R ROLL JOIN: two picked clips on one track must join"); return }
        let j5 = RollJoin.join(m5)
        check(j5.region.notes.map { "\($0.pitch)@\($0.startBeats)" } == ["48@1.0", "52@9.0"],
              "R ROLL JOIN: a trimmed clip shows only what it plays, at its song place")
        var k5 = m5
        RollJoin.split(j5.region.notes, into: &k5)
        check(k5 == m5, "R ROLL JOIN: trimmed-away notes are kept untouched")

        // A gap: no Pencil there; a note dragged into it stays (shown) with the clip before it.
        check(!RollJoin.covers(6, m5) && RollJoin.covers(2, m5) && RollJoin.covers(9, m5), "R ROLL JOIN: the gap between picked clips is not a clip (no Pencil there)")
        var e5 = j5.region.notes
        e5[0].startBeats = 6
        RollJoin.split(e5, into: &k5)
        check(k5[0].notes.first?.startBeats == 6 && RollJoin.join(k5).region.notes.contains { $0.pitch == 48 && $0.startBeats == 6 },
              "R ROLL JOIN: a note left in a gap stays with the clip before it and still shows")

        // Clips cut from one clip share note ids: each note shows once, in the half that plays it.
        var whole = clip("W", at: 0, length: 8, notes: [(60, 1), (62, 5)])
        var tw = Track(name: "Lead", kind: .midi)
        tw.regions = [whole]
        tw.split(at: 4)
        whole = tw.regions[0]
        guard let halves = RollJoin.members(of: tw, picked: Set(tw.regions.map(\.id))) else { check(false, "R ROLL JOIN: the two halves of a split clip must join"); return }
        let jw = RollJoin.join(halves)
        check(jw.region.notes.map { "\($0.pitch)@\($0.startBeats)" } == ["60@1.0", "62@5.0"] && Set(jw.region.notes.map(\.id)).count == 2,
              "R ROLL JOIN: clips cut from one clip show each note once")
        // The right half's note dragged into the left half: the left half's hidden copy takes a new id.
        var ew = jw.region.notes
        ew[1].startBeats = 2
        var kw = halves
        RollJoin.split(ew, into: &kw)
        let leftIDs = kw[0].notes.map(\.id)
        check(Set(leftIDs).count == leftIDs.count && kw[0].notes.contains { $0.id == jw.region.notes[1].id && $0.startBeats == 2 },
              "R ROLL JOIN: a note moved into a clip holding a hidden twin keeps its id; the twin takes a new one")

        // Ids made for twins are the same at every join (selection holds across redraws).
        check(RollJoin.mixed(a.id, b.id) == RollJoin.mixed(a.id, b.id) && RollJoin.mixed(a.id, b.id) != a.id,
              "R ROLL JOIN: a twin's id is the same at every join")
    }
}
