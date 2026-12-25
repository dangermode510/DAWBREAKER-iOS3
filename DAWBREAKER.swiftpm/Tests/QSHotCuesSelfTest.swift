// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test (R QS HOT CUES): Q-Sampler's Hot Cue pads and the LIVE pass
//
// The rules (`QSHotCues`): sixteen pads, empty by default, saved with the patch; a cue dropped
// on an empty pad is also a slice marker (Slice Mode goes to Manual), never on a set pad or
// outside the start / end markers; pads map to keys from Cue Key; cue frames stay inside the
// markers. The real voice engine on a rising ramp: a set pad's key plays from its cue up at the
// root's pitch to the next cue (or the end marker for the last cue) and stops there (no loop);
// the next pad cuts the last; an empty pad's key plays as any other key; LIVE plays from the
// playhead the face drops cues on is the newest voice's, and nothing once the sound has stopped.
// Editing a pad (`QSPadSettings`): its own end (the next cue until set), start / end moves kept
// in order and inside the markers, arrow nudges that Snap never holds still, delete and Clear All
// putting its settings back, saved with the patch; and in the engine a pad stops at its own end,
// plays at its own pitch, Hold releases on the lift while Trigger plays on, and its filter cuts.

enum QSHotCuesSelfTest {
    static func failures() -> [String] {
        var f: [String] = []

        // Patch: sixteen empty pads, kept at sixteen, saved.
        var p = QSPatch()
        if p.hotCues.count != QSHotCues.count || p.hotCues.contains(where: QSHotCues.isSet) { f.append("a new patch has 16 empty pads") }
        if p.hotCuesOn { f.append("HOT CUES starts off") }
        if p.cuePads != QSPadSettings.none || p.cuePads.count != 16 { f.append("a new patch has 16 pads with new settings") }
        if p.cueStartKey != 84 { f.append("Cue Key starts on C6 (84), above the slices' keys") }
        p.hotCues = [0.5, .nan, 2]
        p.sanitize()
        if p.hotCues.count != 16 || p.hotCues[0] != 0.5 || QSHotCues.isSet(p.hotCues[1]) || QSHotCues.isSet(p.hotCues[2]) {
            f.append("sanitize keeps 16 pads and empties points outside the file")
        }
        p.cueStartKey = 127
        p.sanitize()
        if p.cueStartKey + QSHotCues.count - 1 > 127 { f.append("Cue Key keeps all 16 pads on MIDI keys") }

        // Dropping a cue: also a slice marker, Slice Mode to Manual.
        var d = QSPatch()
        d.mode = .slice; d.sliceMode = .transient; d.slices = [0.1, 0.6]
        if !QSHotCues.drop(&d, pad: 3, at: 0.3) { f.append("an empty pad takes a cue") }
        if d.hotCues[3] != 0.3 { f.append("the cue lands on its pad") }
        if d.slices != [0.1, 0.3, 0.6] { f.append("the cue is a slice marker too (\(d.slices))") }
        if d.sliceMode != .manual { f.append("a dropped cue turns Slice Mode to Manual, so slicing again keeps it") }
        if QSHotCues.drop(&d, pad: 3, at: 0.4) || d.hotCues[3] != 0.3 { f.append("a set pad never moves by a drop") }
        d.start = 0.2; d.end = 0.9
        if QSHotCues.drop(&d, pad: 4, at: 0.1) || QSHotCues.drop(&d, pad: 4, at: 0.95) { f.append("no cue outside the start / end markers") }
        if !QSHotCues.drop(&d, pad: 5, at: 0.6) || d.slices.filter({ abs($0 - 0.6) < 1e-9 }).count != 1 { f.append("a cue on a slice marker adds no second marker") }
        QSHotCues.clear(&d, pad: 3)
        if QSHotCues.isSet(d.hotCues[3]) || !d.slices.contains(0.3) { f.append("clearing a pad keeps its slice marker") }
        d.hotCuesOn = true
        if let data = try? JSONEncoder().encode(d), let back = try? JSONDecoder().decode(QSPatch.self, from: data) {
            if back.hotCues != d.hotCues || !back.hotCuesOn || back.cueStartKey != d.cueStartKey { f.append("Hot Cues save with the patch") }
        } else { f.append("the patch encodes") }

        // Editing a pad: its end, moves, nudges, delete, save.
        var e2 = QSPatch()
        e2.start = 0.1; e2.end = 0.9
        e2.hotCues = QSHotCues.sanitized([0.3, 0.5])
        e2.sanitize()
        if QSHotCues.end(of: e2, pad: 0) != 0.5 || QSHotCues.end(of: e2, pad: 1) != 0.9 || QSHotCues.end(of: e2, pad: 2) != nil {
            f.append("an unset pad ends at the next cue, the final pad at the end marker; an empty pad has none")
        }
        if !QSHotCues.move(&e2, pad: 0, edge: .end, to: 0.4) || e2.cuePads[0].end != 0.4 || QSHotCues.end(of: e2, pad: 0) != 0.4 { f.append("a pad's end moves") }
        QSHotCues.move(&e2, pad: 0, edge: .start, to: 0.6)
        if !(e2.hotCues[0] < 0.4 && e2.hotCues[0] >= 0.4 - QSPadSettings.shortest - 1e-12) { f.append("a pad's start stays before its end (\(e2.hotCues[0]))") }
        QSHotCues.move(&e2, pad: 0, edge: .start, to: 0.0)
        if e2.hotCues[0] != 0.1 { f.append("a pad's start stays inside the start marker (\(e2.hotCues[0]))") }
        QSHotCues.move(&e2, pad: 0, edge: .end, to: 0.05)
        if e2.cuePads[0].end <= e2.hotCues[0] { f.append("a pad's end stays after its start") }
        QSHotCues.move(&e2, pad: 0, edge: .end, to: 0.99)
        if e2.cuePads[0].end != 0.9 { f.append("a pad's end stays inside the end marker (\(e2.cuePads[0].end))") }
        if QSHotCues.move(&e2, pad: 3, edge: .start, to: 0.5) { f.append("an empty pad has no markers to move") }
        e2.end = 0.7
        e2.sanitize()
        if QSHotCues.end(of: e2, pad: 0) != 0.7 { f.append("an end past the end marker plays to the end marker") }
        // Cue order is temporal, independent of pad number. Unset ends follow edits, while a
        // manually placed end keeps its saved position even when another cue is added.
        var ordered = QSPatch()
        ordered.start = 0.1; ordered.end = 0.9
        ordered.hotCues = QSHotCues.sanitized([0.6, 0.2, 0.4])
        ordered.sanitize()
        if QSHotCues.end(of: ordered, pad: 0) != 0.9 || QSHotCues.end(of: ordered, pad: 1) != 0.4 || QSHotCues.end(of: ordered, pad: 2) != 0.6 {
            f.append("default ends follow the next cue in time, not the next pad number")
        }
        let initialPlays = QSHotCues.plays(ordered, frames: 1_000)
        if initialPlays[0].end != -1 || initialPlays[1].end != 400 || initialPlays[2].end != 600 {
            f.append("playback frames match the automatic next-cue ends")
        }
        if !QSHotCues.drop(&ordered, pad: 3, at: 0.3) || QSHotCues.end(of: ordered, pad: 1) != 0.3 {
            f.append("dropping a cue shortens the preceding unset pad")
        }
        QSHotCues.clear(&ordered, pad: 3)
        if QSHotCues.end(of: ordered, pad: 1) != 0.4 { f.append("clearing a cue restores the next automatic end") }
        if !QSHotCues.move(&ordered, pad: 2, edge: .start, to: 0.5) || QSHotCues.end(of: ordered, pad: 1) != 0.5 {
            f.append("moving a cue updates the preceding unset pad")
        }
        if !QSHotCues.move(&ordered, pad: 1, edge: .end, to: 0.7) || QSHotCues.end(of: ordered, pad: 1) != 0.7 {
            f.append("a manual end takes priority over the next cue")
        }
        if let data = try? JSONEncoder().encode(ordered), let recalled = try? JSONDecoder().decode(QSPatch.self, from: data) {
            if QSHotCues.end(of: recalled, pad: 1) != 0.7 || QSHotCues.end(of: recalled, pad: 2) != 0.6 {
                f.append("manual and automatic cue ends survive project recall")
            }
        } else { f.append("cue end settings encode and decode") }
        // Nudges: a step each way; Snap only when it still moves the marker that way.
        if QSHotCues.nudged(from: 0.5, steps: 1, step: 0.01, snap: { _ in 0.5 }) != 0.51 { f.append("Snap never holds a nudged marker still") }
        if QSHotCues.nudged(from: 0.5, steps: -1, step: 0.01, snap: { _ in 0.488 }) != 0.488 { f.append("a nudge lands on the zero crossing that way") }
        if QSHotCues.nudged(from: 0.5, steps: 1, step: 0.01, snap: { _ in 0.49 }) != 0.51 { f.append("Snap never moves a nudge backwards") }
        // Settings kept in range, saved, put back by delete and Clear All.
        e2.cuePads[1].name = "  Vocal chop one two three four five six  "
        e2.cuePads[1].pitch = 40.4; e2.cuePads[1].filter = -3; e2.cuePads[1].attack = -1; e2.cuePads[1].release = .nan
        e2.cuePads[1].color = "teal"; e2.cuePads[1].hold = true
        e2.sanitize()
        let s1 = e2.cuePads[1]
        if s1.name != "Vocal chop one two three" || s1.pitch != 24 || s1.filter != -1 || s1.attack != 0.0001 || s1.release != 0.02 {
            f.append("a pad's settings stay in range (\(s1))")
        }
        if let data = try? JSONEncoder().encode(e2), let back = try? JSONDecoder().decode(QSPatch.self, from: data) {
            if back.cuePads != e2.cuePads { f.append("pad settings save with the patch") }
        } else { f.append("the patch with pads encodes") }
        if let old = try? JSONDecoder().decode(QSPatch.self, from: Data("{\"hotCuesOn\":true}".utf8)), old.cuePads != QSPadSettings.none {
            f.append("a song saved before pad settings opens with new ones")
        }
        QSHotCues.clear(&e2, pad: 1)
        if e2.cuePads[1] != QSPadSettings() { f.append("deleting a pad puts its settings back") }
        e2.cuePads[0].color = "red"
        QSHotCues.clearAll(&e2)
        if e2.cuePads != QSPadSettings.none || e2.hotCues.contains(where: QSHotCues.isSet) { f.append("Clear All empties every pad and its settings") }
        if QSPadSettings.filter(0).mode != 0 || QSPadSettings.filter(-1).mode != 1 || abs(QSPadSettings.filter(-1).hz - 80) > 0.01
            || QSPadSettings.filter(1).mode != 2 || abs(QSPadSettings.filter(1).hz - 8_000) > 0.01 || QSPadSettings.filter(-0.005).mode != 0 {
            f.append("FILTER: low-pass down to 80 Hz left, high-pass up to 8 kHz right, off in the middle")
        }
        // As the voices play it.
        var e3 = QSPatch()
        e3.hotCues = QSHotCues.sanitized([0.5, 0.2])
        e3.cuePads[0].end = 0.6; e3.cuePads[0].pitch = 12; e3.cuePads[0].fine = 50
        e3.sanitize()
        let plays = QSHotCues.plays(e3, frames: 1_000)
        if plays[0].start != 500 || plays[0].end != 600 || plays[0].pitch != 12.5 || plays[1].end != 500 || plays[2].start != -1 {
            f.append("each pad's frames, end and pitch reach the voices (\(plays.prefix(3)))")
        }

        // Keys and frames.
        if QSHotCues.pad(forNote: 84, startKey: 84) != 0 || QSHotCues.pad(forNote: 99, startKey: 84) != 15
            || QSHotCues.pad(forNote: 100, startKey: 84) != nil || QSHotCues.pad(forNote: 83, startKey: 84) != nil {
            f.append("pads 1–16 sit on Cue Key and the 15 keys up")
        }
        let fr = QSHotCues.frames([0.1, 0.5, 0.99] + Array(repeating: -1, count: 13), frames: 1_000, start: 0.2, end: 0.9)
        if fr[0] != 200 || fr[1] != 500 || fr[2] != 898 || fr[3] != -1 { f.append("cue frames stay inside the markers (\(fr.prefix(4)))") }

        // Direct events.
        for e in [QSDirect.noteEvent(86, velocity: 100, on: true), QSDirect.noteEvent(86, velocity: 0, on: false)] {
            if case .note(86, _, _) = QSDirect.decode(e) {} else { f.append("a face pad's note comes back as a note") }
        }
        if QSDirect.decode(QSDirect.live) != .liveStart || QSDirect.decode(QSDirect.stop) != .deckStop { f.append("LIVE and Stop come back as themselves") }

        // The engine: a 0 … 1 ramp of 4,000 frames, Classic with a loop on (a cue never loops).
        let n = 4_000
        let rig = Rig(n: n)
        defer { rig.free() }
        var e = QSPatch()
        e.mode = .classic; e.loop = .forward; e.loopStart = 0.25; e.loopEnd = 0.75
        e.ampEnv.attack = 0; e.ampEnv.release = 0
        e.hotCuesOn = true
        e.hotCues = QSHotCues.sanitized([0.5, 0.8])
        e.cuePads[0].release = 0.001
        rig.publish(e)
        let cue1 = rig.run(note: 84, blocks: 4)
        if !(rises(Array(cue1.dropFirst(80))) && (cue1.dropFirst(80).first ?? 0) >= 0.5 && (cue1.dropFirst(80).first ?? 1) < 0.56) {
            f.append("pad 1 plays up from its cue (first \(cue1.dropFirst(80).first ?? -1))")
        }
        let steps = zip(cue1.dropFirst(100), cue1.dropFirst(101)).map { $1 - $0 }
        if let s = steps.first, abs(s - 1 / Float(n)) > 2e-5 { f.append("a cue plays at the root's pitch (step \(s))") }
        let cueTail = rig.run(note: nil, blocks: 20)
        let cuePeak = max(cue1.max() ?? 0, cueTail.max() ?? 0)
        if cuePeak <= 0.75 || cuePeak >= 0.801 || rig.engine.deckSounding {
            f.append("an unset cue ends at the next cue, not at the sample end (peak \(cuePeak))")
        }

        // The next pad cuts the last.
        _ = rig.run(note: 84, blocks: 1)
        _ = rig.run(note: 85, blocks: 2)
        if rig.engine.heads.read().count != 1 { f.append("the next pad cuts the last (\(rig.engine.heads.read().count) sounding)") }
        _ = rig.run(note: nil, blocks: 30)

        // An empty pad's key plays as any other key (here: transposed by 3 octaves up, so short).
        let empty = rig.run(note: 86, blocks: 1)
        if empty.allSatisfy({ $0 == 0 }) { f.append("an empty pad's key still plays the sample") }
        if rig.engine.deckSounding { f.append("an empty pad's key is not a cue") }
        rig.engine.allNotesOff()        // a Classic key held with the loop on plays on

        // LIVE from the start marker; Stop ends it.
        rig.engine.direct(QSDirect.live)
        let live = rig.run(note: nil, blocks: 2)
        if !rig.engine.deckSounding || (live.dropFirst(80).first ?? 1) > 0.06 { f.append("LIVE plays from the start marker (first \(live.dropFirst(80).first ?? -1))") }
        let heads = rig.engine.heads
        let now = QSPlayheads.now()
        if let at = QSHotCues.playhead(heads.read(), stamp: heads.stamp, blockSeconds: heads.blockSeconds, now: now) {
            if at < 0.05 || at > 0.1 { f.append("the playhead is the LIVE voice's (\(at))") }
        } else { f.append("a playhead while LIVE plays") }
        rig.engine.direct(QSDirect.stop)
        _ = rig.run(note: nil, blocks: 2)
        if rig.engine.deckSounding { f.append("Stop ends LIVE") }
        if QSHotCues.playhead(heads.read(), stamp: heads.stamp, blockSeconds: heads.blockSeconds, now: now + 1) != nil {
            f.append("no playhead once the sound has stopped")
        }

        // A pad stops at its own end, plays at its own pitch.
        var pe = e
        pe.hotCues = QSHotCues.sanitized([0.5, 0.2, 0.2, 0.2])
        pe.cuePads[0].end = 0.6; pe.cuePads[0].release = 0.001     // the shortest fade into its end
        pe.cuePads[1].pitch = 12; pe.cuePads[1].time.mode = .tape // This ramp tests the linked resampling slope; HQ modes are tested separately.
        pe.cuePads[2].hold = true; pe.cuePads[2].release = 0.001
        pe.cuePads[3].hold = false; pe.cuePads[3].release = 0.001
        pe.sanitize()
        rig.publish(pe)
        let own = rig.run(note: 84, blocks: 30)
        if (own.max() ?? 1) > 0.601 || (own.max() ?? 0) < 0.58 { f.append("a pad stops at its own end (peak \(own.max() ?? -1))") }
        if rig.engine.deckSounding { f.append("a pad's voice ends at its own end") }
        var faded = pe
        faded.cuePads[0].release = 0.02     // Trigger: the release fades into the pad's end (at most half the pad)
        rig.publish(faded)
        let fadedOut = rig.run(note: 84, blocks: 30)
        if (fadedOut.max() ?? 1) > 0.56 { f.append("a Trigger pad's release fades into its end (peak \(fadedOut.max() ?? -1))") }
        rig.publish(pe)
        let up = rig.run(note: 85, blocks: 2)
        let upSteps = zip(up.dropFirst(100), up.dropFirst(101)).map { $1 - $0 }
        if let st = upSteps.first, abs(st - 2 / Float(n)) > 4e-5 { f.append("a pad plays at its own pitch (step \(st), wants \(2 / Float(n)))") }
        _ = rig.run(note: nil, blocks: 30)
        // Hold releases on the lift; Trigger plays on.
        _ = rig.run(note: 86, blocks: 2)
        let lifted = rig.run(note: nil, off: 86, blocks: 2)
        if rig.engine.deckSounding || (lifted.suffix(64).map(abs).max() ?? 1) > 1e-3 { f.append("a Hold pad releases on the lift") }
        _ = rig.run(note: 87, blocks: 2)
        _ = rig.run(note: nil, off: 87, blocks: 2)
        if !rig.engine.deckSounding { f.append("a Trigger pad plays on after the lift") }
        rig.engine.direct(QSDirect.stop)
        _ = rig.run(note: nil, blocks: 2)

        // A pad's filter: deep low-pass on a Nyquist buzz, deep high-pass on a steady level.
        let buzz = Rig(n: n) { i in i % 2 == 0 ? 0.5 : -0.5 }
        defer { buzz.free() }
        var fe = QSPatch()
        fe.ampEnv.attack = 0; fe.hotCuesOn = true
        fe.hotCues = QSHotCues.sanitized([0.1, 0.1])
        fe.cuePads[1].filter = -1
        fe.sanitize()
        buzz.publish(fe)
        let dry = buzz.run(note: 84, blocks: 6).suffix(256).map(abs).max() ?? 0
        buzz.engine.direct(QSDirect.stop); _ = buzz.run(note: nil, blocks: 2)
        let wet = buzz.run(note: 85, blocks: 6).suffix(256).map(abs).max() ?? 1
        if !(dry > 0.4 && wet < dry * 0.01) { f.append("a pad's low-pass cuts the top (\(dry) → \(wet))") }
        buzz.engine.direct(QSDirect.stop); _ = buzz.run(note: nil, blocks: 2)
        let level = Rig(n: n) { _ in 0.5 }
        defer { level.free() }
        fe.cuePads[1].filter = 1
        level.publish(fe)
        let flat = level.run(note: 84, blocks: 6).suffix(256).map(abs).max() ?? 0
        level.engine.direct(QSDirect.stop); _ = level.run(note: nil, blocks: 2)
        let cut = level.run(note: 85, blocks: 6).suffix(256).map(abs).max() ?? 1
        if !(flat > 0.4 && cut < flat * 0.05) { f.append("a pad's high-pass cuts the bottom (\(flat) → \(cut))") }

        // Hot Cues off: the pads' keys are plain keys.
        e.hotCuesOn = false
        rig.publish(e)
        _ = rig.run(note: 84, blocks: 1)
        if rig.engine.deckSounding { f.append("with HOT CUES off a pad's key is a plain key") }
        return f
    }

    private static func rises(_ x: [Float]) -> Bool { zip(x, x.dropFirst()).allSatisfy { $1 >= $0 - 1e-4 } && (x.last ?? 0) > (x.first ?? 0) }

    /// A sampler on a rising ramp, rendered 128 frames at a time.
    private final class Rig {
        let engine = QuickSamplerEngine()
        let n: Int
        let buffer: ClipBuffer
        let block = 128
        let l: UnsafeMutablePointer<Float>, r: UnsafeMutablePointer<Float>
        let ol: UnsafeMutablePointer<Float>, or: UnsafeMutablePointer<Float>

        /// A rising ramp, or `fill`'s samples.
        init(n: Int, fill: ((Int) -> Float)? = nil) {
            self.n = n
            l = .allocate(capacity: n); r = .allocate(capacity: n)
            for i in 0..<n { l[i] = fill?(i) ?? Float(i) / Float(n); r[i] = l[i] }
            buffer = ClipBuffer(frames: n, left: l, right: r)
            ol = .allocate(capacity: block); or = .allocate(capacity: block)
            engine.prepare(sampleRate: 48_000, maximumFrames: block, clock: HostClockBox())
        }
        func free() { ol.deallocate(); or.deallocate() }

        func publish(_ p: QSPatch) {
            engine.publish(QSParams(p, frames: n), runtime: QSRuntime(buffer: buffer, sliceFrames: [0], pads: QSHotCues.plays(p, frames: n)))
        }

        /// The left channel over `blocks` blocks, `note` struck (or `off` lifted) at the first frame.
        func run(note: Int?, off: Int? = nil, blocks: Int) -> [Float] {
            var out: [Float] = []
            let events = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: off != nil ? 0x80 : 0x90, b1: UInt8(off ?? note ?? 0), b2: off != nil ? 0 : 127)]
            for b in 0..<blocks {
                let count = b == 0 && (note != nil || off != nil) ? 1 : 0
                events.withUnsafeBufferPointer { engine.render(StereoBlock(left: ol, right: or, frames: block), midi: $0.baseAddress!, midiCount: count) }
                for i in 0..<block { out.append(ol[i]) }
            }
            return out
        }
    }
}
