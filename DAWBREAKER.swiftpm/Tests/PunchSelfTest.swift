// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: Label Punch's pure rules (Model/PunchRecording.swift), R PUNCH
//
// Pure: no Session, no engine. Also run on Linux by tools/punch/check.sh, together with the
// record ring's pass counting (Engine/AudioInput.swift › InputRing). The session-level checks
// (menu toggle, locators, save / open, MIDI player, take folders) are in PunchSessionSelfTest.

enum PunchSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        // The range.
        let r = PunchRange.normalized(12, 4)
        check(r.punchIn == 4 && r.punchOut == 12, "R PUNCH: locators given backwards must be put in order (got \(r))")
        let tiny = PunchRange.normalized(8, 8.1)
        check(tiny.punchOut - tiny.punchIn == PunchRange.minimumBeats, "R PUNCH: a punch range must be at least a sixteenth long (got \(tiny))")
        let neg = PunchRange.normalized(-3, 2)
        check(neg.punchIn == 0 && neg.punchOut == 2, "R PUNCH: punch in must never be before the song start (got \(neg))")
        check(PunchRange.contains(4, punchIn: 4, punchOut: 8) && !PunchRange.contains(8, punchIn: 4, punchOut: 8) && !PunchRange.contains(3.999, punchIn: 4, punchOut: 8),
              "R PUNCH: punch in is inside the range, punch out is not")

        // Audio: frame-exact pieces of a sub-block.
        let pin: Int64 = 96_000, pout: Int64 = 192_000
        check(PunchRange.keptFrames(position: 0, frames: 512, punchIn: pin, punchOut: pout, recordFrom: 0) == nil,
              "R PUNCH: a block before punch in must record nothing")
        let enter = PunchRange.keptFrames(position: 95_900, frames: 512, punchIn: pin, punchOut: pout, recordFrom: 0)
        check(enter?.lower == 96_000 && enter?.upper == 96_412, "R PUNCH: the block that crosses punch in must record from punch in's exact frame (got \(String(describing: enter)))")
        let inside = PunchRange.keptFrames(position: 100_000, frames: 512, punchIn: pin, punchOut: pout, recordFrom: 0)
        check(inside?.lower == 100_000 && inside?.upper == 100_512, "R PUNCH: a block inside the range must record whole")
        let leave = PunchRange.keptFrames(position: 191_800, frames: 512, punchIn: pin, punchOut: pout, recordFrom: 0)
        check(leave?.lower == 191_800 && leave?.upper == 192_000, "R PUNCH: the block that crosses punch out must stop on punch out's exact frame (got \(String(describing: leave)))")
        check(PunchRange.keptFrames(position: 192_000, frames: 512, punchIn: pin, punchOut: pout, recordFrom: 0) == nil,
              "R PUNCH: nothing after punch out may be recorded")
        let counted = PunchRange.keptFrames(position: 95_900, frames: 512, punchIn: pin, punchOut: pout, recordFrom: 96_200)
        check(counted?.lower == 96_200, "R PUNCH: nothing before the take's first frame (the count-in) may be recorded")

        // Where the transport starts.
        check(PunchRange.takeStart(cycleOn: true, cycleStart: 16, playhead: 30, punchIn: 20, beatsPerBar: 4, runUpBars: 2) == 16,
              "R PUNCH: with Cycle on, a punch take must play from the cycle start (the wider loop is the run-up)")
        check(PunchRange.takeStart(cycleOn: false, cycleStart: 0, playhead: 2, punchIn: 20, beatsPerBar: 4, runUpBars: 2) == 12,
              "R PUNCH: with Cycle off, a take must start the Run-Up's bars before punch in")
        check(PunchRange.takeStart(cycleOn: false, cycleStart: 0, playhead: 40, punchIn: 40, beatsPerBar: 3, runUpBars: 4) == 28,
              "R PUNCH: Run-Up bars must follow the metre")
        check(PunchRange.takeStart(cycleOn: false, cycleStart: 0, playhead: 2, punchIn: 20, beatsPerBar: 4, runUpBars: 0) == 2,
              "R PUNCH: Run-Up From Playhead: a playhead before punch in must be where the take starts playing")
        check(PunchRange.takeStart(cycleOn: false, cycleStart: 0, playhead: 24, punchIn: 20, beatsPerBar: 4, runUpBars: 0) == 16,
              "R PUNCH: Run-Up From Playhead with the playhead past punch in: the take must start one bar before punch in")
        check(PunchRange.takeStart(cycleOn: false, cycleStart: 0, playhead: 24, punchIn: 2, beatsPerBar: 4, runUpBars: 8) == 0,
              "R PUNCH: the run-up must never start before the song start")
        let zone = PunchRange.runUpZone(cycleOn: false, cycleStart: 0, playhead: 0, punchIn: 20, beatsPerBar: 4, runUpBars: 1)
        check(zone?.from == 16 && zone?.to == 20, "R PUNCH: the punch ruler must shade the run-up up to punch in (got \(String(describing: zone)))")
        let cycleZone = PunchRange.runUpZone(cycleOn: true, cycleStart: 8, playhead: 0, punchIn: 20, beatsPerBar: 4, runUpBars: 1)
        check(cycleZone?.from == 8 && cycleZone?.to == 20, "R PUNCH: with Cycle on the run-up shaded must be the cycle start to punch in")
        check(PunchRange.runUpZone(cycleOn: true, cycleStart: 24, playhead: 0, punchIn: 20, beatsPerBar: 4, runUpBars: 1) == nil
              && PunchRange.runUpZone(cycleOn: false, cycleStart: 0, playhead: 0, punchIn: 0, beatsPerBar: 4, runUpBars: 2) == nil,
              "R PUNCH: no run-up must be shaded when the take starts at or after punch in")
        check(PunchRunUp.valid(3) == PunchRunUp.defaultBars && PunchRunUp.valid(0) == 0 && PunchRunUp.valid(8) == 8,
              "R PUNCH: Run-Up must keep only its offered choices")

        // The take's phase, as the punch ruler shows it.
        check(PunchPhase.of(recording: false, playing: true, position: 10, punchIn: 8, punchOut: 12) == .idle
              && PunchPhase.of(recording: true, playing: false, position: 10, punchIn: 8, punchOut: 12) == .idle,
              "R PUNCH: no take running must show idle")
        check(PunchPhase.of(recording: true, playing: true, position: 7.99, punchIn: 8, punchOut: 12) == .runUp
              && PunchPhase.of(recording: true, playing: true, position: 8, punchIn: 8, punchOut: 12) == .punching
              && PunchPhase.of(recording: true, playing: true, position: 11.99, punchIn: 8, punchOut: 12) == .punching
              && PunchPhase.of(recording: true, playing: true, position: 12, punchIn: 8, punchOut: 12) == .released,
              "R PUNCH: the phase must be run-up before punch in, punch between the locators (punch in counts) and released from punch out")

        // The locator tabs never sit on each other.
        let wide = PunchTabs.layout(inX: 100, outX: 400, inWidth: 54, outWidth: 62)
        check(!wide.outside && wide.inTab >= 100 && wide.outTab + 62 <= 400 && wide.inTab + 54 <= wide.outTab,
              "R PUNCH: with room, both tabs must sit inside the band without touching (got \(wide))")
        let narrow = PunchTabs.layout(inX: 100, outX: 130, inWidth: 54, outWidth: 62)
        check(narrow.outside && narrow.inTab + 54 <= 100 && narrow.outTab >= 130,
              "R PUNCH: a narrow band must put the tabs outside it, left of punch in and right of punch out (got \(narrow))")
        check(!PunchRange.reachable(cycleOn: true, cycleStart: 0, cycleEnd: 16, punchIn: 20, punchOut: 24)
              && PunchRange.reachable(cycleOn: true, cycleStart: 0, cycleEnd: 16, punchIn: 12, punchOut: 24)
              && PunchRange.reachable(cycleOn: false, cycleStart: 0, cycleEnd: 16, punchIn: 20, punchOut: 24),
              "R PUNCH: a punch range wholly outside the cycle must be reported as never reached")

        // MIDI: a held note ends at punch out.
        check(PunchRange.clippedEnd(start: 6, end: 9, punchOut: 8, minimumLength: 0.01) == 8, "R PUNCH: a note held past punch out must end at punch out")
        check(PunchRange.clippedEnd(start: 6, end: 7, punchOut: 8, minimumLength: 0.01) == 7, "R PUNCH: a note released before punch out keeps its length")

        // The record ring's passes: two punch passes written back to back between two screen
        // ticks must become two files with exactly their own frames.
        let ring = InputRing(capacity: 4096)
        var a = [Float](repeating: 1, count: 300), b = [Float](repeating: 2, count: 200)
        a.withUnsafeBufferPointer { p in ring.push(p.baseAddress!, p.baseAddress!, count: 300) }
        let passTwoStart = ring.pushedTotal
        b.withUnsafeBufferPointer { p in ring.push(p.baseAddress!, p.baseAddress!, count: 200) }
        let published = ring.pushedTotal
        // Writer of pass 1 sees pass 2 published.
        let first = PunchPasses.framesToDrain(writerPass: 1, publishedPass: 2, passStartTotal: passTwoStart, pushedTotal: published, drained: ring.drainedTotal)
        check(first.frames == 300 && first.passEnded, "R PUNCH: a finished pass must take only its own frames (got \(first))")
        var got1: [Float] = []
        ring.drain(chunk: 128, limit: first.frames) { l, _, n in got1 += Array(UnsafeBufferPointer(start: l, count: n)) }
        let more = [Float](repeating: 3, count: 50)       // written after the publish: not drained yet
        more.withUnsafeBufferPointer { p in ring.push(p.baseAddress!, p.baseAddress!, count: 50) }
        ring.discard(upTo: passTwoStart)
        let second = PunchPasses.framesToDrain(writerPass: 2, publishedPass: 2, passStartTotal: passTwoStart, pushedTotal: published, drained: ring.drainedTotal)
        var got2: [Float] = []
        ring.drain(chunk: 128, limit: second.frames) { l, _, n in got2 += Array(UnsafeBufferPointer(start: l, count: n)) }
        check(got1.count == 300 && got1.allSatisfy { $0 == 1 }, "R PUNCH: pass 1's file must hold pass 1's frames only (got \(got1.count))")
        check(got2.count == 200 && got2.allSatisfy { $0 == 2 }, "R PUNCH: pass 2's file must hold pass 2's frames only (got \(got2.count))")
        check(ring.available == 50 && ring.drainedTotal == 500, "R PUNCH: frames written after the publish must wait for the next tick")
        a.removeAll(); b.removeAll()
        ring.clear()
        check(ring.drainedTotal == ring.pushedTotal, "R PUNCH: clearing the ring counts its frames as taken")
    }
}
