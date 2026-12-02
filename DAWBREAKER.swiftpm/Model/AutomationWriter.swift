// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Writing automation while the song plays (Model/Session+AutomationWrite.swift drives it)
//
// The modes (Track.automationMode):
//   READ   the lanes play; moving a control writes nothing.
//   TOUCH  moving a control writes over its lane from where the touch began to where it ends;
//          let go and the lane plays again from there (a point puts its old value back).
//   LATCH  as TOUCH, but after letting go the last value keeps being written until playback stops.
//   WRITE  from the moment playback starts, every lane on the track is written over with its
//          control's value (held, or what a touch moves it to) until playback stops.
//   TRIM   moving a control shifts the lane's existing shape up or down by how far the control
//          moved since the touch began (the shape stays, its level changes), touch to release.
//          A control with no lane yet has nothing to shift: its touch is written as TOUCH.
//
// A pass is one target being written: its lane as it was before (TOUCH returns to it, TRIM
// shifts it), where it began and how far it has got. While a pass runs, the engine does not play
// that lane (the control's own value sounds); when it ends, the written lane plays.
//
// Everything here is plain value maths on a lane, so tools/automationwrite runs it on Linux.

/// One target being written while the song plays.
struct AutomationPass: Equatable {
    var target: AutomationTarget
    var mode: AutomationMode
    /// The lane as it was when the pass began (nil = there was none).
    var original: AutomationLane?
    /// Where the pass began and how far it has written (song beats).
    var startBeat: Double
    var lastBeat: Double
    /// The control's latest value (TRIM: the shift, in the target's units).
    var value: Double
    /// TRIM: the lane's value where the current touch began (the control sat there): the shift
    /// is how far the control has moved from it.
    var reference: Double = 0
    /// A finger (or pointer, or controller) is on the control.
    var touching: Bool
    /// When the control last moved (seconds, the system clock): a controller has no "let go",
    /// so a touch it made counts as released after `AutomationWrite.touchTimeout` of stillness.
    var lastMove: Double = 0
}

enum AutomationWrite {
    /// The smallest gap between two written points (beats): a 128th note. Closer moves replace.
    static let resolution = 1.0 / 32
    /// A touch from a MIDI controller (no finger to lift) ends after this long without a move.
    static let touchTimeout = 0.5

    /// Begins a pass at `beat`: keeps the lane before it exactly as it was by pinning its value
    /// there (a point just before, so the first written value doesn't ramp from far back).
    static func begin(_ lane: inout AutomationLane, at beat: Double) {
        let pin = max(0, beat - resolution / 4)
        guard let before = lane.value(atBeat: pin) else { return }
        lane.points.removeAll { $0.beat > pin - 1e-9 && $0.beat <= beat }
        lane.points.append(AutomationPoint(beat: pin, value: before))
    }

    /// Writes `value` over (`from`, `to`]: what the lane had there goes, one point at `to` stays.
    /// A held value (the same as the last two written) slides the last point instead of adding
    /// one, so a long hold is two points, not hundreds.
    static func overwrite(_ lane: inout AutomationLane, from: Double, to: Double, value: Double) {
        guard to >= from else { return }
        lane.points.removeAll { $0.beat > from + 1e-9 && $0.beat <= to + 1e-9 }
        let written = lane.points.filter { $0.beat <= from + 1e-9 }.sorted { $0.beat < $1.beat }
        if written.count >= 2, let a = written.last, abs(a.value - value) < 1e-12,
           abs(written[written.count - 2].value - value) < 1e-12, a.beat > from - resolution * 64,
           let i = lane.points.firstIndex(where: { $0.id == a.id }) {
            lane.points[i].beat = to
            return
        }
        if let a = written.last, to - a.beat < resolution, let i = lane.points.firstIndex(where: { $0.id == a.id }), a.beat > from - 1e-9 {
            lane.points[i].value = value
            return
        }
        lane.points.append(AutomationPoint(beat: to, value: value))
    }

    /// TRIM over (`from`, `to`]: the original lane's points there, each moved by `shift`, plus
    /// the shifted value at `to`, held inside `range`.
    static func trim(_ lane: inout AutomationLane, original: AutomationLane, from: Double, to: Double,
                     shift: Double, range: ClosedRange<Double>) {
        guard to >= from else { return }
        lane.points.removeAll { $0.beat > from + 1e-9 && $0.beat <= to + 1e-9 }
        func held(_ v: Double) -> Double { min(range.upperBound, max(range.lowerBound, v)) }
        for p in original.points where p.beat > from + 1e-9 && p.beat < to - 1e-9 {
            var q = p
            q.id = UUID()
            q.value = held(p.value + shift)
            lane.points.append(q)
        }
        if let v = original.value(atBeat: to) { lane.points.append(AutomationPoint(beat: to, value: held(v + shift))) }
    }

    /// Ends a pass at `beat`: the original lane takes over again from just after it (TOUCH,
    /// TRIM), so what was there after the pass is unchanged.
    static func end(_ lane: inout AutomationLane, original: AutomationLane?, at beat: Double) {
        guard let original, let back = original.value(atBeat: beat + resolution / 2) else { return }
        // Only when the original goes on after the pass (else the written value simply holds).
        guard original.points.contains(where: { $0.beat > beat }) || abs((lane.value(atBeat: beat) ?? back) - back) > 1e-12 else { return }
        let at = beat + resolution / 2
        lane.points.removeAll { $0.beat > beat + 1e-9 && $0.beat <= at + 1e-9 }
        lane.points.append(AutomationPoint(beat: at, value: back))
    }

    /// One step of a pass to `beat` (main thread, every display frame while playing): writes
    /// what the mode says over the stretch since the last step. `range` holds a TRIM inside the
    /// target's range. A jump back (a cycle) starts a new stretch where the playhead landed.
    static func step(_ pass: inout AutomationPass, lane: inout AutomationLane, to beat: Double, range: ClosedRange<Double>) {
        if beat < pass.lastBeat - 1e-9 {
            // The cycle came round: this lap ends where it got to, and the next writes from its
            // start over what this one wrote (TRIM keeps shifting the lane as it was at first).
            end(&lane, original: pass.original, at: pass.lastBeat)
            if pass.mode != .trim { pass.original = lane }
            begin(&lane, at: beat)
            pass.lastBeat = beat
            return
        }
        switch pass.mode {
        case .trim:
            // A TRIM pass always has a lane to shift (with none, the touch is written as TOUCH).
            if let original = pass.original { trim(&lane, original: original, from: pass.lastBeat, to: beat, shift: pass.value, range: range) }
        default:
            overwrite(&lane, from: pass.lastBeat, to: beat, value: pass.value)
        }
        pass.lastBeat = beat
    }

    /// Does a pass in `mode` keep writing after the control is let go?
    static func holdsAfterRelease(_ mode: AutomationMode) -> Bool { mode == .latch || mode == .write }
}

// MARK: - Self-test (R AUTOMATION WRITE)

enum AutomationWriteSelfTest {
    /// Runs one pass the way the session does: begins at `from`, steps every 1/20 beat to `to`
    /// with `value(beat)` (nil = let go at that beat), then ends (unless `end` is false).
    static func run(_ lane: inout AutomationLane, mode: AutomationMode, from: Double, to: Double,
                    range: ClosedRange<Double> = 0...1, end: Bool = true, value: (Double) -> Double?) -> AutomationPass {
        let original = lane.points.isEmpty ? nil : lane
        let start = value(from) ?? 0
        let reference = original?.value(atBeat: from) ?? start
        var pass = AutomationPass(target: lane.target, mode: mode, original: original, startBeat: from, lastBeat: from,
                                  value: mode == .trim ? start - reference : start, reference: reference, touching: true)
        AutomationWrite.begin(&lane, at: from)
        AutomationWrite.step(&pass, lane: &lane, to: from, range: range)
        var b = from
        while b < to - 1e-9 {
            b = min(to, b + 0.05)
            if let v = value(b) { pass.value = mode == .trim ? v - pass.reference : v } else { pass.touching = false }
            AutomationWrite.step(&pass, lane: &lane, to: b, range: range)
        }
        if end { AutomationWrite.end(&lane, original: pass.original, at: pass.lastBeat) }
        return pass
    }

    static func failures() -> [String] {
        var f: [String] = []
        func near(_ a: Double?, _ b: Double, _ tol: Double = 0.01) -> Bool { a.map { abs($0 - b) <= tol } ?? false }
        let flat = AutomationLane(target: .volume, points: [AutomationPoint(beat: 0, value: 0.5), AutomationPoint(beat: 16, value: 0.5)])
        let ramp = AutomationLane(target: .volume, points: [AutomationPoint(beat: 0, value: 0), AutomationPoint(beat: 16, value: 0.8)])

        // The modes: which write, which keep writing after the control is let go.
        if AutomationMode.allCases.filter(\.records) != [.touch, .latch, .write, .trim] { f.append("TOUCH, LATCH, WRITE and TRIM write; OFF and READ don't") }
        if AutomationMode.allCases.filter({ AutomationWrite.holdsAfterRelease($0) }) != [.latch, .write] { f.append("only LATCH and WRITE keep writing after letting go") }

        // TOUCH: a move from 0.8 down to 0.2 over beats 4 … 8 replaces the lane there, and the
        // lane plays as before on both sides.
        var touch = flat
        _ = run(&touch, mode: .touch, from: 4, to: 8) { 0.8 - 0.6 * ($0 - 4) / 4 }
        if !near(touch.value(atBeat: 2), 0.5, 1e-9) || !near(touch.value(atBeat: 3.9), 0.5, 1e-9) { f.append("TOUCH must leave the lane before the touch as it was") }
        if !near(touch.value(atBeat: 4.1), 0.785) || !near(touch.value(atBeat: 6), 0.5) || !near(touch.value(atBeat: 8), 0.2) { f.append("TOUCH must write the move (\(touch.value(atBeat: 4.1) ?? -1), \(touch.value(atBeat: 6) ?? -1), \(touch.value(atBeat: 8) ?? -1))") }
        if !near(touch.value(atBeat: 8.1), 0.5, 1e-9) || !near(touch.value(atBeat: 16), 0.5, 1e-9) { f.append("TOUCH must give the lane back after letting go") }
        if touch.points.count > 120 { f.append("TOUCH writes at most one point a 128th (\(touch.points.count) for 4 beats)") }

        // A value held still is two points, not hundreds.
        var held = AutomationLane(target: .volume)
        _ = run(&held, mode: .touch, from: 0, to: 8) { _ in 0.3 }
        if held.points.count > 4 || !near(held.value(atBeat: 7.5), 0.3, 1e-9) { f.append("a held value must be a few points (\(held.points.count))") }

        // TOUCH on a control with no lane: the written value stays after the touch.
        if !near(held.value(atBeat: 12), 0.3, 1e-9) { f.append("a new lane keeps its last written value") }

        // LATCH: let go at beat 6, the last value goes on being written until playback stops at
        // 12; the lane after the stop is unchanged.
        var latch = flat
        _ = run(&latch, mode: .latch, from: 4, to: 12) { $0 <= 6 ? 0.9 : nil }
        if !near(latch.value(atBeat: 5), 0.9, 1e-9) || !near(latch.value(atBeat: 11.9), 0.9, 1e-9) { f.append("LATCH must hold the last value until the stop") }
        if !near(latch.value(atBeat: 12.1), 0.5, 1e-9) { f.append("LATCH gives the lane back after the stop") }
        // TOUCH, let go at the same beat 6: the lane is back at once.
        var letGo = flat
        _ = run(&letGo, mode: .touch, from: 4, to: 6) { _ in 0.9 }
        if !near(letGo.value(atBeat: 7), 0.5, 1e-9) { f.append("TOUCH must stop at the let-go") }

        // WRITE: from the start of playback, the lane's ramp is written over with the held value.
        var write = ramp
        let startValue = ramp.value(atBeat: 2) ?? 0
        _ = run(&write, mode: .write, from: 2, to: 10) { _ in startValue }
        if !near(write.value(atBeat: 6), startValue, 1e-9) || !near(write.value(atBeat: 9.9), startValue, 1e-9) { f.append("WRITE must write over the lane") }
        if !near(write.value(atBeat: 1), ramp.value(atBeat: 1) ?? -1, 1e-9) { f.append("WRITE must leave the lane before playback started") }
        if !near(write.value(atBeat: 14), ramp.value(atBeat: 14) ?? -1, 1e-9) { f.append("WRITE gives the lane back after the stop") }

        // TRIM: the control moves +0.2 from where the lane was; the ramp's shape stays, 0.2 higher,
        // and it never passes the top of the range.
        var trim = ramp
        let r4 = ramp.value(atBeat: 4) ?? 0
        _ = run(&trim, mode: .trim, from: 4, to: 8) { _ in r4 + 0.2 }
        for b in [5.0, 6, 7.5] where !near(trim.value(atBeat: b), (ramp.value(atBeat: b) ?? 0) + 0.2) { f.append("TRIM must shift the shape (beat \(b): \(trim.value(atBeat: b) ?? -1))") }
        if !near(trim.value(atBeat: 3), ramp.value(atBeat: 3) ?? -1, 1e-9) || !near(trim.value(atBeat: 12), ramp.value(atBeat: 12) ?? -1, 1e-9) { f.append("TRIM leaves the lane outside the touch") }
        var top = ramp
        let r12 = ramp.value(atBeat: 12) ?? 0
        _ = run(&top, mode: .trim, from: 12, to: 15) { _ in r12 + 0.5 }
        if !near(top.value(atBeat: 14), 1, 1e-9) { f.append("TRIM stays inside the range (\(top.value(atBeat: 14) ?? -1))") }
        // TRIM keeps the original's own points (shifted), not a resampled copy.
        var bumpy = AutomationLane(target: .volume, points: [AutomationPoint(beat: 0, value: 0.2), AutomationPoint(beat: 5, value: 0.6), AutomationPoint(beat: 6, value: 0.1), AutomationPoint(beat: 16, value: 0.2)])
        let b4 = bumpy.value(atBeat: 4) ?? 0
        _ = run(&bumpy, mode: .trim, from: 4, to: 8) { _ in b4 - 0.1 }
        if !bumpy.points.contains(where: { abs($0.beat - 5) < 1e-9 && abs($0.value - 0.5) < 1e-9 }) || !bumpy.points.contains(where: { abs($0.beat - 6) < 1e-9 && abs($0.value - 0.0) < 1e-9 }) {
            f.append("TRIM must move the lane's own points")
        }

        // A cycle: the playhead jumps back from 8 to 4; the next lap writes from 4 without
        // touching what the first lap wrote after 8.
        var lap = flat
        var pass = AutomationPass(target: .volume, mode: .latch, original: flat, startBeat: 4, lastBeat: 4, value: 0.9, touching: true)
        AutomationWrite.begin(&lap, at: 4)
        for i in 1...80 { AutomationWrite.step(&pass, lane: &lap, to: 4 + Double(i) * 0.05, range: 0...1) }
        AutomationWrite.step(&pass, lane: &lap, to: 4, range: 0...1)
        if pass.lastBeat != 4 { f.append("a cycle must start a new stretch where the playhead lands") }
        if !near(lap.value(atBeat: 9), 0.5) { f.append("the first lap must give the lane back where the cycle jumped (\(lap.value(atBeat: 9) ?? -1))") }
        pass.value = 0.1
        for i in 1...40 { AutomationWrite.step(&pass, lane: &lap, to: 4 + Double(i) * 0.05, range: 0...1) }
        AutomationWrite.end(&lap, original: pass.original, at: pass.lastBeat)
        if !near(lap.value(atBeat: 5.5), 0.1) || !near(lap.value(atBeat: 7.5), 0.9) || !near(lap.value(atBeat: 9), 0.5) {
            f.append("the second lap writes over the first only where it plays (\(lap.value(atBeat: 5.5) ?? -1), \(lap.value(atBeat: 7.5) ?? -1), \(lap.value(atBeat: 9) ?? -1))")
        }

        // Points stay in beat order once sorted, and none are written before the pass began.
        for l in [touch, latch, write, trim] where l.sorted.contains(where: { $0.beat < 0 }) { f.append("no point before the song's start") }
        return f
    }
}
