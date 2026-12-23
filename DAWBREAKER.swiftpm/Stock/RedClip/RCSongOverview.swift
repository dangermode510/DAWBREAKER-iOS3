// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from RedClip. Renamed types: see Stock/RedClip/PORT_NOTES.md.
import Foundation

// MARK: - SONG view data
//
// The SONG screen shows the whole song on one fixed timeline. Its layers come from the real audio
// at two points in ClipDSP, both measured on the same samples:
//   - the clip stage: what goes INTO the clipper (after Input, Drive and Red) and what the
//     clipper made of that very sample, at the oversampled rate, with the selected curve. Their
//     difference is the CLIPPED layer; the INPUT layer is the clipper's input;
//   - the final output (after Broil, Fire, Wet / Dry, Output, Unity and Bypass): the OUTPUT
//     layer. Wet / Dry and Output can carry it past the ceiling lines, which mark the clip stage.
// The output leaves the oversampling filters a few samples after the clip stage, so each summary
// carries both delays and every layer is filed under the frame its audio came from.
//
// Live as the knobs turn (like a live analyser): every bin also keeps the untouched input's
// extremes, and SongModel runs those through the same curves the DSP uses (Input, Drive, Red,
// the clipper, Broil, Wet / Dry, Output, Unity) with the current settings. Each of those stages
// works sample by sample and keeps the order of levels, so a bin's loudest input sample is also
// its loudest sample at every later point, and the model gives that sample's real values. The
// picture follows a knob on the very next frame, for the whole song at once. What the model
// leaves out is small and needs the full DSP: the oversampling filters (a little inter-sample
// overshoot) and Fire and Box Tone (about 1 dB of top-end tilt at most). So:
//   - app: the loaded file's peaks come first (a fraction of a second), then SongAnalyzer runs
//     the file through a private ClipDSP (its own SharedState, never the live one) once the
//     controls have been still for a moment. Columns it has covered with the current settings
//     are drawn from that exact pass; while a knob moves they are drawn by the model. A newer
//     job stops an older one;
//   - plug-in: the host owns the song, so Red Clip only knows the audio it has been handed. The
//     audio thread writes 64-frame summaries (with the untouched input) into CaptureRing,
//     stamped with the host's sample position; the UI folds them into the overview. Places
//     never played stay unknown; everything played follows the knobs through the model.

/// Where SharedState.songFrame comes from.
enum SongClock: Int {
    case none = 0       // nothing loaded / no render yet
    case file = 1       // the app's player: frames into the loaded file
    case host = 2       // a DAW's transport: its sample position
    case relative = 3   // a host without a transport: frames processed since Red Clip started
}

/// A fingerprint of every setting that changes what the SONG layers show (all of them except
/// Link, which only couples two knobs on the face). The audio thread stamps each summary with it;
/// the UI compares it with the current one, so audio captured under other settings shows as such.
/// Allocation-free; never 0 (= nothing captured) or -1 (= mixed).
enum SongStamp {
    static let none = 0
    static let mixed = -1

    @inline(__always) static func of(_ p: AtomicFloats) -> Int {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for i in 0..<p.count where i != Param.link.rawValue {
            h = (h ^ UInt64(p[i].bitPattern)) &* 0x0000_0100_0000_01b3
        }
        return Int(truncatingIfNeeded: h >> 2) | 1
    }
}

/// One summary of up to 64 frames (never across two process() calls, so never across a jump in
/// the timeline).
struct CaptureRecord {
    var frame: Int          // timeline frame of the first sample
    var frames: Int
    var clipDelay: Int      // how many frames the clip stage runs behind the input
    var outDelay: Int       // and the output
    var stamp: Int          // SongStamp of the settings it was processed with
    var rawHi: Float, rawLo: Float      // the untouched input's extremes (before any control)
    var preHi: Float, postHi: Float     // most positive sample into the clipper, and the clipper's output for it
    var preLo: Float, postLo: Float     // most negative, likewise
    var outHi: Float, outLo: Float      // final output extremes (either channel)
    var reductionDB: Float              // most gain the clipper took off one sample
}

/// Audio thread -> UI: fixed ring of CaptureRecords. Every field is atomic and the count is
/// published with release ordering after the record is written, so the reader never waits and
/// the writer never allocates. A reader that falls a whole ring behind loses the oldest records
/// (that stretch of the timeline simply stays unknown).
final class CaptureRing: @unchecked Sendable {
    static let defaultCapacity = 8192           // ~11 s of 48 kHz audio in 64-frame summaries
    static let tickFrames = 64

    let capacity: Int
    private let mask: Int
    private let frame, frames, delays, stamp: AtomicInts
    private let rawHi, rawLo, preHi, postHi, preLo, postLo, outHi, outLo, reduction: AtomicFloats
    let written = AtomicInt(0)                  // records written so far (never wraps), published

    init(capacity wanted: Int) {
        var c = 64
        while c < wanted { c <<= 1 }
        capacity = c
        mask = c - 1
        frame = AtomicInts(count: c); frames = AtomicInts(count: c)
        delays = AtomicInts(count: c); stamp = AtomicInts(count: c)
        rawHi = AtomicFloats(count: c); rawLo = AtomicFloats(count: c)
        preHi = AtomicFloats(count: c); postHi = AtomicFloats(count: c)
        preLo = AtomicFloats(count: c); postLo = AtomicFloats(count: c)
        outHi = AtomicFloats(count: c); outLo = AtomicFloats(count: c)
        reduction = AtomicFloats(count: c)
    }

    deinit {
        for a in [frame, frames, delays, stamp] { a.deallocate() }
        for a in [rawHi, rawLo, preHi, postHi, preLo, postLo, outHi, outLo, reduction] { a.deallocate() }
        written.deallocate()
    }

    /// Audio thread (the only writer).
    @inline(__always) func push(frame f: Int, frames n: Int, delays d: Int, stamp s: Int,
                                rawHi x: Float, rawLo z: Float, preHi a: Float, postHi b: Float, preLo c: Float, postLo e: Float,
                                outHi g: Float, outLo h: Float, reductionDB r: Float) {
        let w = written.value
        let i = w & mask
        frame[i] = f; frames[i] = n; delays[i] = d; stamp[i] = s
        rawHi[i] = x; rawLo[i] = z
        preHi[i] = a; postHi[i] = b; preLo[i] = c; postLo[i] = e
        outHi[i] = g; outLo[i] = h; reduction[i] = r
        written.publish(w &+ 1)
    }

    /// Reader: every record after `cursor`, oldest first; moves the cursor on. Returns how many
    /// records were lost because the reader fell behind (or were being overwritten while read).
    @discardableResult
    func drain(_ cursor: inout Int, _ body: (CaptureRecord) -> Void) -> Int {
        let w = written.acquire()
        var start = cursor
        var lost = 0
        if w - start > capacity { lost = w - start - capacity; start = w - capacity }
        if w < start { start = w }                      // a ring that started again
        var batch: [CaptureRecord] = []
        batch.reserveCapacity(w - start)
        for k in start..<w {
            let i = k & mask
            let d = delays[i]
            batch.append(CaptureRecord(frame: frame[i], frames: frames[i], clipDelay: d & 0xff, outDelay: (d >> 8) & 0xff,
                                       stamp: stamp[i], rawHi: rawHi[i], rawLo: rawLo[i], preHi: preHi[i], postHi: postHi[i], preLo: preLo[i], postLo: postLo[i],
                                       outHi: outHi[i], outLo: outLo[i], reductionDB: reduction[i]))
        }
        // anything the writer may have started overwriting while it was copied is dropped
        let safeFrom = written.acquire() - capacity + 1
        let skip = min(batch.count, max(0, safeFrom - start))
        lost += skip
        for r in batch.dropFirst(skip) { body(r) }
        cursor = w
        return lost
    }
}

// MARK: - Whole-file analysis (app)

/// "3:42"; "1:02:05" past an hour.
enum SongTime {
    static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "-:--" }
        let s = Int(seconds)
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
