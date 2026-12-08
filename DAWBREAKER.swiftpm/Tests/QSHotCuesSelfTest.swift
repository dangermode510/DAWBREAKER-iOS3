// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test (R QS HOT CUES): Q-Sampler's Hot Cue pads and the LIVE pass
//
// The rules (`QSHotCues`): sixteen pads, empty by default, saved with the patch; a cue dropped
// on an empty pad is also a slice marker (Slice Mode goes to Manual), never on a set pad or
// outside the start / end markers; pads map to keys from Cue Key; cue frames stay inside the
// markers. The real voice engine on a rising ramp: a set pad's key plays from its cue up at the
// root's pitch to the end marker and stops there (no loop); the next pad cuts the last; an empty
// pad's key plays as any other key; LIVE plays from the start marker and Stop ends it; the
// playhead the face drops cues on is the newest voice's, and nothing once the sound has stopped.

enum QSHotCuesSelfTest {
    static func failures() -> [String] {
        var f: [String] = []

        // Patch: sixteen empty pads, kept at sixteen, saved.
        var p = QSPatch()
        if p.hotCues.count != QSHotCues.count || p.hotCues.contains(where: QSHotCues.isSet) { f.append("a new patch has 16 empty pads") }
        if p.hotCuesOn { f.append("HOT CUES starts off") }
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
        rig.publish(e)
        let cue1 = rig.run(note: 84, blocks: 4)
        if !(rises(Array(cue1.dropFirst(80))) && (cue1.dropFirst(80).first ?? 0) >= 0.5 && (cue1.dropFirst(80).first ?? 1) < 0.56) {
            f.append("pad 1 plays up from its cue (first \(cue1.dropFirst(80).first ?? -1))")
        }
        let steps = zip(cue1.dropFirst(100), cue1.dropFirst(101)).map { $1 - $0 }
        if let s = steps.first, abs(s - 1 / Float(n)) > 2e-5 { f.append("a cue plays at the root's pitch (step \(s))") }
        _ = rig.run(note: nil, blocks: 20)
        if rig.engine.deckSounding { f.append("a cue stops at the end marker and never loops") }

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

        init(n: Int) {
            self.n = n
            l = .allocate(capacity: n); r = .allocate(capacity: n)
            for i in 0..<n { l[i] = Float(i) / Float(n); r[i] = l[i] }
            buffer = ClipBuffer(frames: n, left: l, right: r)
            ol = .allocate(capacity: block); or = .allocate(capacity: block)
            engine.prepare(sampleRate: 48_000, maximumFrames: block, clock: HostClockBox())
        }
        func free() { ol.deallocate(); or.deallocate() }

        func publish(_ p: QSPatch) {
            let cues = QSHotCues.frames(p.hotCues, frames: n, start: p.start, end: p.end)
            engine.publish(QSParams(p, frames: n), runtime: QSRuntime(buffer: buffer, sliceFrames: [0], cueFrames: cues))
        }

        /// The left channel over `blocks` blocks, `note` struck at the first frame.
        func run(note: Int?, blocks: Int) -> [Float] {
            var out: [Float] = []
            let events = [AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: 0x90, b1: UInt8(note ?? 0), b2: 127)]
            for b in 0..<blocks {
                let count = b == 0 && note != nil ? 1 : 0
                events.withUnsafeBufferPointer { engine.render(StereoBlock(left: ol, right: or, frames: block), midi: $0.baseAddress!, midiCount: count) }
                for i in 0..<block { out.append(ol[i]) }
            }
            return out
        }
    }
}
