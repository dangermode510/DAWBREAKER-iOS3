// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Stem Separation inside the cycle (R STEM CYCLE)
//
// Model/StemCycle.swift: which part of a clip is split when Cycle is on, the excerpt of the file
// that part needs, the stem region that plays it, and the original cut and muted at the cycle
// edges. Pure Foundation, so tools/stemcycle/check.sh runs these lines on Linux too.

enum StemCycleSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let near = { (a: Double, b: Double) in abs(a - b) < 1e-9 }
        let map120 = FlexTimeMap(sourceTempo: 120)              // 0.5 s a beat

        var r = Region(kind: .audio, name: "Song", startBeats: 0, lengthBeats: 64, audioClipID: UUID())
        r.offsetBeats = 8; r.fadeInBeats = 1; r.fadeOutBeats = 2

        // Which part.
        check(StemCycle.cut(r, cycleOn: false, start: 16, end: 24).inCycle == false, "R STEM CYCLE: Cycle off splits the whole clip")
        check(StemCycle.cut(r, cycleOn: true, start: 0, end: 128).inCycle == false, "R STEM CYCLE: a cycle around the whole clip splits the whole clip")
        check(StemCycle.cut(r, cycleOn: true, start: 80, end: 96).inCycle == false, "R STEM CYCLE: a cycle that misses the clip splits the whole clip")
        let c = StemCycle.cut(r, cycleOn: true, start: 16, end: 24)
        check(c.inCycle && near(c.region.startBeats, 16) && near(c.region.lengthBeats, 8) && near(c.region.offsetBeats, 24),
              "R STEM CYCLE: Cycle on over part of the clip keeps only bars inside it, audio in place")

        // The excerpt: content beats 24…32 = file 12…16 s, a second each side.
        let span = StemCycle.excerpt(c.region, map: map120, fileSeconds: 60)
        check(span.map { near($0.from, 11) && near($0.to, 17) } == true, "R STEM CYCLE: only the cycle's seconds are split (12…16 s, plus 1 s context each side)")
        let early = StemCycle.cut(r, cycleOn: true, start: 0, end: 4).region
        check(StemCycle.excerpt(early, map: map120, fileSeconds: 60).map { near($0.from, 3) } == true, "R STEM CYCLE: context never reaches before the file")
        var nearEnd = c.region; nearEnd.offsetBeats = 110
        check(StemCycle.excerpt(nearEnd, map: map120, fileSeconds: 60).map { near($0.to, 60) } == true, "R STEM CYCLE: context never runs past the file")
        let most = Region(kind: .audio, name: "Most", startBeats: 0, lengthBeats: 20, audioClipID: UUID())
        check(StemCycle.excerpt(most, map: map120, fileSeconds: 10.5) == nil, "R STEM CYCLE: a part that is most of the file splits the whole file")
        let warped = FlexTimeMap(sourceTempo: 120, markers: [WarpMarker(sourceSeconds: 5, beat: 9)])
        check(StemCycle.excerpt(c.region, map: warped, fileSeconds: 60) == nil, "R STEM CYCLE: warp markers split the whole file")
        var loop = c.region; loop.looped = true; loop.offsetBeats = 116
        check(StemCycle.excerpt(loop, map: map120, fileSeconds: 60) == nil, "R STEM CYCLE: a loop that wraps past the file's end splits the whole file")

        // The stem region plays the same audio at every song beat.
        if let span {
            var withChord = c.region
            withChord.chords = [ChordMark(startBeats: 26, lengthBeats: 2, root: 0, quality: 0), ChordMark(startBeats: 1, lengthBeats: 1, root: 0, quality: 0)]
            let s = StemCycle.excerptRegion(withChord, from: span.from, map: map120)
            var same = true
            for beat in stride(from: 16.0, to: 24.0, by: 0.5) {
                let original = map120.seconds(atBeat: c.region.offsetBeats + beat - c.region.startBeats)
                let stem = span.from + map120.seconds(atBeat: s.offsetBeats + beat - s.startBeats)
                if !near(original, stem) { same = false }
            }
            check(same && near(s.startBeats, 16) && near(s.lengthBeats, 8) && !s.looped, "R STEM CYCLE: the stem region lines up with the original at every beat")
            check(s.chords.count == 1 && near(s.chords[0].startBeats, 4), "R STEM CYCLE: chord marks move with the excerpt")
            let follow = FlexTimeMap(sourceTempo: 90)
            if let fs = StemCycle.excerpt(c.region, map: follow, fileSeconds: 60) {
                let x = StemCycle.excerptRegion(c.region, from: fs.from, map: follow)
                check(near(fs.from + follow.seconds(atBeat: x.offsetBeats), follow.seconds(atBeat: c.region.offsetBeats)),
                      "R STEM CYCLE: Follow Tempo clips map the excerpt at their own tempo")
            } else { check(false, "R STEM CYCLE: a Follow Tempo clip gets an excerpt") }
        }
        check(StemCycle.excerptMarks([10, 12.5, 16.5, 20], from: 11, to: 17) == [1.5, 5.5], "R STEM CYCLE: slice markers inside the excerpt move with it")
        check(StemCycle.excerptMarks(nil, from: 0, to: 1) == nil, "R STEM CYCLE: no slice markers stay none")

        // The original goes quiet only inside the cycle.
        let pieces = StemCycle.mutedPieces(r, start: 16, end: 24)
        check(pieces.count == 3 && pieces.map(\.muted) == [false, true, false], "R STEM CYCLE: the original is cut at the cycle and only the middle is muted")
        if pieces.count == 3 {
            check(pieces[0].id == r.id && Set(pieces.map(\.id)).count == 3, "R STEM CYCLE: the first piece keeps the region's ID, the others get new ones")
            check(near(pieces[0].endBeats, 16) && near(pieces[2].startBeats, 24) && near(pieces[2].endBeats, 64)
                  && near(pieces[1].offsetBeats, 24) && near(pieces[2].offsetBeats, 32), "R STEM CYCLE: the pieces play the same audio as before")
            check(near(pieces[0].fadeInBeats, 1) && near(pieces[0].fadeOutBeats, 0) && near(pieces[1].fadeInBeats + pieces[1].fadeOutBeats, 0)
                  && near(pieces[2].fadeInBeats, 0) && near(pieces[2].fadeOutBeats, 2), "R STEM CYCLE: the fade-in stays first, the fade-out last")
        }
        check(StemCycle.mutedPieces(r, start: 0, end: 8).map(\.muted) == [true, false], "R STEM CYCLE: a cycle over the clip's start makes two pieces")
        let inside = StemCycle.mutedPieces(r, start: 0, end: 128)
        check(inside.count == 1 && inside[0].muted && inside[0].id == r.id && near(inside[0].fadeOutBeats, 2), "R STEM CYCLE: a clip inside the cycle is muted whole")
    }
}
