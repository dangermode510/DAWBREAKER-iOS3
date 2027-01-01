// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: trimming a clip's edges (Region.trimmingStart / trimmingEnd), R CLIP TRIM
//
// A trim moves only the grabbed edge: the other edge stays, the clip never slides, and every
// note plays on the same song beat as before, including when the start is pulled earlier than
// the clip's first content (the notes used to ride along with the edge). Live drags apply the
// trim step by step, so a drag out and back must land where it started. Pure enough to run on
// Linux: tools/cliptrim/check.sh.

enum ClipTrimSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        edges(check)
        notesStay(check)
        liveDrag(check)
        groupDeltas(check)
        looped(check)
        audio(check)
        grabZone(check)
        placement(check)
        noteRepeats(check)
        sequencerWindows(check)
    }

    private static func placement(_ check: (Bool, String) -> Void) {
        func read(_ text: String) -> Double? { ClipPlacement.beats(text, limit: 32) { $0 / 24_000 } }
        check(read(" 48001f ") == 48_001.0 / 24_000 && read("2.0003") == 2.0003, "R PLACEMENT: fractional beats and exact frames")
        check(["-1", "nan", "1e309", "33", "2.5f", ""].allSatisfy { read($0) == nil }, "R PLACEMENT: invalid entries leave the song alone")
        var loop = clip()
        loop.looped = true; loop.loopLengthBeats = 4; loop.offsetBeats = 0.5
        let original = loop
        let incoming = MidiNote(pitch: 37, startBeats: 9.25, lengthBeats: 0.5)
        check(loop.overdub(notes: [incoming], controls: [.init(beat: 9.5, controller: 64, value: 127)])
              && loop.notes.last?.id == incoming.id && loop.notes.last?.startBeats == 1.75
              && loop.controls.contains(where: { $0.beat == 2 }) && loop.notes.dropLast() == original.notes[...],
              "R CAPTURE OVERDUB: wrap into trimmed loop and retain original notes")
        let before = loop
        check(!loop.overdub(notes: [.init(pitch: 40, startBeats: 15, lengthBeats: 1)], controls: []) && loop == before,
              "R CAPTURE OVERDUB: reject outside notes atomically")
        var left = clip(), right = clip()
        left.startBeats = 4; left.lengthBeats = 2; right.startBeats = 7; right.lengthBeats = 5
        let swap = ClipPlacement.swapped(left: left, right: right)
        check(swap?.leftStart == 10 && swap?.rightStart == 4, "R PLACEMENT: shuffle keeps gap and outside boundaries")
        right.startBeats = 5
        check(ClipPlacement.swapped(left: left, right: right) == nil, "R PLACEMENT: overlapping takes cannot shuffle")
    }

    private static func noteRepeats(_ check: (Bool, String) -> Void) {
        var r = clip()
        var hat = MidiNote(pitch: 42, startBeats: 0, lengthBeats: 1, velocity: 100)
        hat.ratchetBeats = 1.0 / 12; hat.ratchetEndLevel = 0.5; hat.chance = 0.75
        hat.repeatEvery = 2; hat.repeatPass = 2
        r.notes = [hat]
        let events = MidiPlan.build(regions: [r]).events
        let hits = events.filter { $0.velocity > 0 }
        check(r.notes.count == 1 && hits.count == 12 && events.count == 24, "R NOTE REPEATS: a quarter note yields twelve triplet hits")
        check(hits.first?.velocity == 100 && hits.last?.velocity == 50 && hits.allSatisfy { $0.chance == 75 }, "R NOTE REPEATS: velocity ramp and probability")
        check(events.allSatisfy { !$0.plays(on: 0) && $0.plays(on: 1) }, "R NOTE REPEATS: on and off share a pass condition")
        check(zip(hits.indices, hits).allSatisfy { near($1.beat, r.startBeats + Double($0) / 12) }, "R NOTE REPEATS: triplet spacing")
        check((try? JSONEncoder().encode(hat)).flatMap { try? JSONDecoder().decode(MidiNote.self, from: $0) } == hat, "R NOTE REPEATS: settings survive save and reload")
        let plain = MidiNote(pitch: 42, startBeats: 0, lengthBeats: 1)
        check(MidiNote.performed([plain]) == [plain], "R NOTE REPEATS: ordinary notes retain their identities")
        hat.lengthBeats = 1e30
        check(MidiNote.performed([hat]).count == 128, "R NOTE REPEATS: bounded expansion")
    }

    private static func sequencerWindows(_ check: (Bool, String) -> Void) {
        var song = Region(kind: .midi, name: "Conditional", startBeats: 0, lengthBeats: 16,
                          looped: true, loopLengthBeats: 4)
        var conditional = MidiNote(pitch: 60, startBeats: 1, lengthBeats: 1.5)
        conditional.repeatEvery = 3; conditional.repeatPass = 2
        song.notes = [conditional, MidiNote(pitch: 61, startBeats: 3, lengthBeats: 2)]
        song.controls = [MidiControl(beat: 0.5, controller: 64, value: 127)]
        guard let captured = song.sequencerSlice(from: 5.5, to: 14) else {
            check(false, "R SEQ WINDOW: complex slice exists"); return
        }
        let expected = MidiPlan.build(regions: [song]).events.filter { $0.beat >= 5.5 && $0.beat < 14 && $0.velocity > 0 }
        let got = MidiPlan.build(regions: [captured]).events.filter { $0.beat > 5.5 && $0.velocity > 0 }
        check(got.count == expected.count && zip(got, expected).allSatisfy { a,b in
            a.beat == b.beat && a.pitch == b.pitch && a.velocity == b.velocity
                && (0..<6).allSatisfy { a.plays(on: UInt32($0)) == b.plays(on: UInt32($0)) }
        }, "R SEQ WINDOW: original repeat conditions and note positions survive slicing")
        let plan = MidiPlan.build(regions: [captured])
        check(plan.events.contains { $0.beat == 5.5 && $0.pitch == 60 && $0.velocity > 0 && $0.plays(on: 0) },
              "R SEQ WINDOW: held note retriggers at captured boundary with original condition")
        check(captured.controls.contains { $0.beat == 0 && $0.controller == 64 && $0.value == 127 }
              && captured.controls.contains { $0.beat == 2.5 && $0.controller == 64 && $0.value == 0 },
              "R SEQ WINDOW: sustain state chases and resets at repeat boundary")
        check(captured.notes.allSatisfy { $0.endBeats <= captured.lengthBeats + 1e-9 }
              && Set(captured.notes.map(\.id)).count == captured.notes.count,
              "R SEQ WINDOW: every new editable piece remains bounded with unique note IDs")
        check((try? JSONEncoder().encode(captured)).flatMap { try? JSONDecoder().decode(Region.self, from: $0) } == captured,
              "R SEQ WINDOW: exact slice and condition recall")
    }

    private static func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    /// A 2-bar MIDI clip at bar 2 (beat 4) with notes on song beats 4, 6 and 9.
    private static func clip() -> Region {
        var r = Region(kind: .midi, name: "SNARE", startBeats: 4, lengthBeats: 8)
        r.notes = [MidiNote(pitch: 38, startBeats: 0, lengthBeats: 0.5),
                   MidiNote(pitch: 38, startBeats: 2, lengthBeats: 0.5),
                   MidiNote(pitch: 38, startBeats: 5, lengthBeats: 0.5)]
        r.controls = [MidiControl(beat: 1, controller: 64, value: 127)]
        r.midiTakes = [MidiRegionTake(name: "Take 1", notes: r.notes, controls: r.controls)]
        return r
    }

    private static func songBeats(_ r: Region) -> [Double] { r.playedNotes().map(\.startBeats).sorted() }

    private static func edges(_ check: (Bool, String) -> Void) {
        let o = clip()
        let a = o.trimmingStart(to: 6)
        check(near(a.startBeats, 6) && near(a.endBeats, 12) && near(a.offsetBeats, 2),
              "R CLIP TRIM: dragging the start later must move only the start (got \(a.startBeats)…\(a.endBeats))")
        let b = o.trimmingStart(to: 1)
        check(near(b.startBeats, 1) && near(b.endBeats, 12),
              "R CLIP TRIM: dragging the start earlier must keep the end where it was (got \(b.startBeats)…\(b.endBeats))")
        let c = o.trimmingEnd(to: 7)
        check(near(c.startBeats, 4) && near(c.endBeats, 7) && c.notes == o.notes && near(c.offsetBeats, 0),
              "R CLIP TRIM: dragging the end must move only the end (got \(c.startBeats)…\(c.endBeats))")
        let d = o.trimmingEnd(to: 20)
        check(near(d.startBeats, 4) && near(d.endBeats, 20),
              "R CLIP TRIM: dragging the end later must lengthen the clip, start unchanged")
        let e = o.trimmingStart(to: -3)
        check(near(e.startBeats, 0) && near(e.endBeats, 12),
              "R CLIP TRIM: the start never goes before bar 1")
        let f = o.trimmingStart(to: 30)
        check(near(f.endBeats, 12) && near(f.lengthBeats, Region.minimumLengthBeats),
              "R CLIP TRIM: the start never passes the end")
        let g = o.trimmingEnd(to: 2)
        check(near(g.startBeats, 4) && near(g.lengthBeats, Region.minimumLengthBeats),
              "R CLIP TRIM: the end never passes the start")
    }

    private static func notesStay(_ check: (Bool, String) -> Void) {
        let o = clip()
        let before = songBeats(o)
        let early = o.trimmingStart(to: 1)
        check(songBeats(early) == before,
              "R CLIP TRIM: opening the start earlier must leave every note on its song beat (was \(before), now \(songBeats(early)))")
        check(early.controls.map(\.beat) == [4] && early.midiTakes.first?.notes.map(\.startBeats) == [3, 5, 8],
              "R CLIP TRIM: controls and takes must move with the notes when the start opens earlier")
        let late = o.trimmingStart(to: 5)
        check(songBeats(late) == [6, 9], "R CLIP TRIM: trimming the start past a note must drop only that note, the rest stay")
        let back = late.trimmingStart(to: 2)
        check(songBeats(back) == before && near(back.endBeats, 12),
              "R CLIP TRIM: trimming in and back out must bring the same notes back on the same beats")
    }

    /// A live drag: one trim per finger move, each from the clip as the last move left it.
    private static func liveDrag(_ check: (Bool, String) -> Void) {
        let o = clip()
        let before = songBeats(o)
        var r = o
        var ok = true
        for x in [3.5, 2, 1, 0, -2, 0.5, 3, 5, 7, 4.5, 2, 4] {
            r = r.trimmingStart(to: x)
            let want = before.filter { $0 >= r.startBeats - 1e-9 }
            if !near(r.endBeats, 12) || songBeats(r) != want { ok = false }
        }
        check(ok && near(r.startBeats, 4) && songBeats(r) == before,
              "R CLIP TRIM: a start drag out past the content and back must never slide the notes or the end (now \(songBeats(r)), \(r.startBeats)…\(r.endBeats))")
        var e = o
        for x in [10.0, 14, 18, 9, 6, 12] { e = e.trimmingEnd(to: x) }
        check(near(e.startBeats, 4) && near(e.endBeats, 12) && songBeats(e) == before,
              "R CLIP TRIM: an end drag back and forth must never move the start or the notes")
    }

    /// Real group delta math runs against the actual Region trim operations on every
    /// combination of edge, direction, start and length, including clips at bar 1.
    private static func groupDeltas(_ check: (Bool, String) -> Void) {
        let a = clip()
        for start in [0.0, 0.25, 2.5, 16.125] {
            for length in [0.25, 0.5, 1.25, 3.0, 12.5] {
                var b = a
                b.id = UUID(); b.startBeats = start; b.lengthBeats = length
                for requested in [-18.25, -4.0, -0.125, 0, 0.125, 1.75, 10.5] {
                    for atStart in [true, false] {
                        let d = Region.midiGroupTrimDelta(requested, originals: [a, b], atStart: atStart)
                        let expected = atStart
                            ? min(min(a.lengthBeats, b.lengthBeats) - Region.minimumLengthBeats,
                                  max(-min(a.startBeats, b.startBeats), requested))
                            : max(Region.minimumLengthBeats - min(a.lengthBeats, b.lengthBeats), requested)
                        let results = [a, b].map {
                            atStart ? $0.trimmingStart(to: $0.startBeats + d) : $0.trimmingEnd(to: $0.endBeats + d)
                        }
                        let geometry = zip([a,b], results).allSatisfy { o, r in
                            near(atStart ? r.startBeats - o.startBeats : r.endBeats - o.endBeats, d)
                            && near(atStart ? r.endBeats : r.startBeats, atStart ? o.endBeats : o.startBeats)
                            && r.startBeats >= 0 && r.lengthBeats >= Region.minimumLengthBeats - 1e-9
                            && r.notes.map(\.id) == o.notes.map(\.id)
                            && r.controls.count == o.controls.count && r.midiTakes.count == o.midiTakes.count
                        }
                        check(near(d, expected) && geometry,
                              "R MIDI GROUP TRIM: common legal delta \(requested) (start \(start), length \(length), left \(atStart))")
                    }
                }
            }
        }
        var tiny = a; tiny.lengthBeats = 0.125
        check(Region.midiGroupTrimDelta(-0.05, originals: [a, tiny], atStart: true) == 0
              && Region.midiGroupTrimDelta(0.05, originals: [a, tiny], atStart: false) == 0
              && Region.midiGroupTrimDelta(-0.5, originals: [a, tiny], atStart: true) == -0.5
              && Region.midiGroupTrimDelta(0.5, originals: [a, tiny], atStart: false) == 0.5,
              "R MIDI GROUP TRIM: a subminimum slice may extend far enough, never jumps or shrinks")
        var audio = a; audio.kind = .audio
        check(Region.midiGroupTrimDelta(1, originals: [a, audio], atStart: true) == 0
              && Region.midiGroupTrimDelta(.nan, originals: [a], atStart: false) == 0,
              "R MIDI GROUP TRIM: audio and nonfinite geometry cannot enter MIDI group math")
    }

    private static func looped(_ check: (Bool, String) -> Void) {
        var o = Region(kind: .midi, name: "LOOP", startBeats: 4, lengthBeats: 8)
        o.notes = [MidiNote(pitch: 36, startBeats: 0, lengthBeats: 0.5), MidiNote(pitch: 36, startBeats: 1, lengthBeats: 0.5)]
        o.looped = true
        o.loopLengthBeats = 4
        let before = songBeats(o)
        let early = o.trimmingStart(to: 2)
        check(songBeats(early) == before && near(early.endBeats, 12),
              "R CLIP TRIM: opening a looped clip's start earlier must keep every repeat on its beats (was \(before), now \(songBeats(early)))")
        // The loop carries on earlier: a note in the repeat's last beat now also plays one repeat early.
        var w = o
        w.notes.append(MidiNote(pitch: 36, startBeats: 3, lengthBeats: 0.5))
        let wide = w.trimmingStart(to: 2)
        check(songBeats(wide) == [3, 4, 5, 7, 8, 9, 11] && near(wide.loopLengthBeats, 4),
              "R CLIP TRIM: a looped clip opened earlier must loop on into the new room, same repeat length (got \(songBeats(wide)))")
        var live = w
        for x in [3.0, 1, 0, 2.5, 5, 4] { live = live.trimmingStart(to: x) }
        check(songBeats(live) == songBeats(w) && near(live.endBeats, 12),
              "R CLIP TRIM: a looped clip's start dragged out and back must play as before (got \(songBeats(live)))")
    }

    private static func audio(_ check: (Bool, String) -> Void) {
        var o = Region(kind: .audio, name: "VOX", startBeats: 4, lengthBeats: 8)
        o.offsetBeats = 1
        let a = o.trimmingStart(to: 0)
        check(near(a.startBeats, 3) && near(a.offsetBeats, 0) && near(a.endBeats, 12),
              "R CLIP TRIM: an audio clip's start stops at its file's start (got \(a.startBeats), offset \(a.offsetBeats))")
        let b = o.trimmingStart(to: 6)
        check(near(b.startBeats, 6) && near(b.offsetBeats, 3) && near(b.endBeats, 12),
              "R CLIP TRIM: trimming an audio clip's start keeps the audio where it plays")
    }

    private static func grabZone(_ check: (Bool, String) -> Void) {
        // The recording: a grab ~20 pt in from the left edge, just right of the grip line, moved the clip.
        check(RegionEdge.hit(x: 20, width: 300) == .start && RegionEdge.hit(x: 280, width: 300) == .end
              && RegionEdge.hit(x: 150, width: 300) == .middle && RegionEdge.hit(x: 10, width: 24) == .middle,
              "R CLIP TRIM: a grab within 24 pt of a clip's edge must trim it, the middle must still move it")
    }
}
