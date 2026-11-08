// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: plug-in delay compensation (R DELAY COMPENSATION)
//
// The pure plan (Model/DelayCompensation.swift): a latent track makes everything else wait, a
// latent aux lines up a track's direct and send paths, a stack main sums in time, live tracks are
// never delayed, sends to an aux that renders earlier don't count, and the master's own plug-ins
// add to the total. Every path into the master must arrive at the same time. The metronome's line
// delays exactly and clears when its length changes. Runs on Linux too: tools/prism/check.sh.

extension SelfTest {
    static func delayCompensationRegressions(_ check: (Bool, String) -> Void) {
        typealias DC = DelayCompensation
        // Two tracks to the master, one with LINEAR PHASE (2304).
        let a = DC.plan(rack: [2304, 0], targets: [-1, -1], order: [0, 1], sends: [[], []], trackCount: 2,
                        summing: [false, false], live: [false, false], masterRack: 0, sendSlots: 0)
        check(a.output == [0, 2304] && a.total == 2304, "R DELAY COMPENSATION: the other track waits for the latent one (got \(a.output), total \(a.total))")

        // Track 0 plays to the master and sends to aux 2 (latency 100, to the master); track 1 plays to the master.
        let b = DC.plan(rack: [0, 0, 100], targets: [-1, -1, -1], order: [0, 1, 2], sends: [[0], [], []], trackCount: 2,
                        summing: [false, false, true], live: [false, false, false], masterRack: 0, sendSlots: 1)
        let direct0 = 0 + b.output[0], viaAux = 0 + b.sends[0][0] + 100 + b.output[2], direct1 = 0 + b.output[1]
        check(direct0 == 100 && viaAux == 100 && direct1 == 100 && b.total == 100,
              "R DELAY COMPENSATION: direct and send paths meet in time at the master (direct \(direct0), via aux \(viaAux), other \(direct1))")

        // A Summing Stack: tracks 0 (latency 500) and 1 into main 2, which plays to the master with track 3.
        let c = DC.plan(rack: [500, 0, 0, 0], targets: [2, 2, -1, -1], order: [0, 1, 2, 3], sends: [[], [], [], []], trackCount: 4,
                        summing: [false, false, true, false], live: [false, false, false, false], masterRack: 0, sendSlots: 0)
        check(c.output == [0, 500, 0, 500] && c.input[2] == 500 && c.total == 500,
              "R DELAY COMPENSATION: a stack main sums its subtracks in time and the rest waits for it (got \(c.output))")

        // A live track (monitoring) is never delayed; the master's own latency adds to the total.
        let d = DC.plan(rack: [2304, 0], targets: [-1, -1], order: [0, 1], sends: [[], []], trackCount: 2,
                        summing: [false, false], live: [false, true], masterRack: 72, sendSlots: 0)
        check(d.output == [0, 0] && d.total == 2304 + 72, "R DELAY COMPENSATION: a live track is never delayed; the master's plug-ins add (got \(d.output), \(d.total))")

        // A send to an aux that renders before the sender doesn't count; nowhere outputs get nothing.
        let e = DC.plan(rack: [0, 300], targets: [-2, -1], order: [1, 0], sends: [[0], []], trackCount: 1,
                        summing: [false, true], live: [false, false], masterRack: 0, sendSlots: 1)
        check(e.output == [0, 0] && e.sends[0] == [0] && e.total == 300, "R DELAY COMPENSATION: sends backwards and silent outputs are left alone")

        // Nothing latent: nothing delayed. A mismatched table: nothing delayed either.
        let f = DC.plan(rack: [0, 0, 0], targets: [-1, 2, -1], order: [0, 1, 2], sends: [[0], [], []], trackCount: 2,
                        summing: [false, false, true], live: [false, false, false], masterRack: 0, sendSlots: 1)
        check(f.isEmpty, "R DELAY COMPENSATION: without latency nothing is delayed")
        check(DC.plan(rack: [100], targets: [], order: [0], sends: [[]], trackCount: 1, summing: [false], live: [false], masterRack: 0, sendSlots: 0).isEmpty,
              "R DELAY COMPENSATION: a bad table delays nothing")

        // The metronome's line.
        let v = VariableDelay()
        v.setDelay(5)
        var l: [Float] = [1, 0, 0, 0, 0, 0, 0, 0], r: [Float] = [0, 2, 0, 0, 0, 0, 0, 0]
        l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in _ = v.process(lp.baseAddress!, rp.baseAddress!, silent: false, frames: 8) } }
        check(l == [0, 0, 0, 0, 0, 1, 0, 0] && r == [0, 0, 0, 0, 0, 0, 2, 0], "R DELAY COMPENSATION: the click line delays by exactly its length (got \(l))")
        var z: [Float] = [0, 0, 0, 0, 0, 0, 0, 0], z2 = z
        func silence() -> Bool { z.withUnsafeMutableBufferPointer { lp in z2.withUnsafeMutableBufferPointer { rp in v.process(lp.baseAddress!, rp.baseAddress!, silent: true, frames: 8) } } }
        let tail = silence(), drained = silence()
        check(tail && !drained && !v.isBusy, "R DELAY COMPENSATION: the line plays out its tail, then silence costs nothing")
        v.setDelay(3)
        check(v.delay == 3 && !v.isBusy, "R DELAY COMPENSATION: a new length starts the line clean")
    }
}
