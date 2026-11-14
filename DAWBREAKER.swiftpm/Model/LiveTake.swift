// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The take being recorded, drawn while it comes in
//
// While a take records, its clip grows in the Tracks area with what is being played drawn as
// it arrives, not only once the take stops (2026-11-14):
//   audio  the waveform (`LiveTakeWave`), also on the mixer's clip tile;
//   MIDI   the clip from the take's first bar to the playhead, and every key held down as a
//          note growing with the playhead (`LiveMidiTake`), in the piano roll too. A note is
//          written into the clip when its key comes up (Model/Session+Record.swift), so the
//          held notes are drawn here until then.
// The views watch one small box (`LiveTakeBox`, Model/LiveBoxes.swift); nothing else redraws.
//
// Nothing new runs on the audio thread: it already copies every input block into the record
// ring (Engine/AudioInput.swift). The session drains that ring on the main thread 30 times a
// second to write the take's file; the same frames are handed here on the way past
// (`append`), which folds them into min / max peaks. The drawing reads only these peaks.
//
// Peaks: per channel the signed minimum and maximum of every 64 frames (level 0), then every
// 256, 1,024 … 262,144 frames (each level 4× the one below), as Int16 on the clip cache's scale
// (Engine/WavePeaks.swift). The block still filling is kept up to date in place, so the newest
// milliseconds show too. A drawing column (`column`) snaps to the grid of the biggest block
// under a quarter of its width and reads whole blocks, so a redraw costs the same at any zoom
// and however long the take runs (≈ 0.16 ms for a full lane, tools/livetake/check.sh).
// Memory: ≈ 11 bytes per 64 frames, all levels (≈ 4.8 MB for ten minutes at 48 kHz), let go
// when the take ends.
// Pure code (no SwiftUI): checked on Linux by tools/livetake/check.sh.

final class LiveTakeWave {
    /// Frames per block at level 0, and how many blocks of one level make a block of the next.
    static let baseBlock = 64
    static let factor = 4
    static let levelCount = 7

    /// The song frame the take's first frame plays at (`RecordingWriter.startFrame`).
    private(set) var startFrame: Int64 = 0
    private(set) var sampleRate: Double = 48_000
    /// Frames taken in so far.
    private(set) var frames = 0
    /// A take is being drawn (begun and not yet ended).
    private(set) var active = false
    /// Left and right differ somewhere (a stereo drawing may split into two lanes).
    private(set) var stereo = false
    /// Counts takes, so a drawing can tell a new take from the last one.
    private(set) var take = 0

    /// One level: four Int16 per block, interleaved minL, maxL, minR, maxR, in memory of its own
    /// (raw pointers: the drawing reads thousands of blocks a redraw with no array checks). The
    /// last block may still be filling.
    private struct Level {
        var data: UnsafeMutablePointer<Int16>? = nil
        var blocks = 0
        var capacity = 0
        let block: Int
    }
    private let levels: UnsafeMutablePointer<Level> = {
        let p = UnsafeMutablePointer<Level>.allocate(capacity: LiveTakeWave.levelCount)
        var block = LiveTakeWave.baseBlock
        for lv in 0..<LiveTakeWave.levelCount {
            (p + lv).initialize(to: Level(block: block))
            block *= LiveTakeWave.factor
        }
        return p
    }()

    deinit {
        for lv in 0..<LiveTakeWave.levelCount { levels[lv].data?.deallocate() }
        levels.deinitialize(count: LiveTakeWave.levelCount)
        levels.deallocate()
    }

    /// Makes room for `blocks` blocks on `level` (main thread; doubles, so it is rare).
    private func reserve(_ lv: Int, blocks: Int) {
        guard blocks > levels[lv].capacity else { return }
        let cap = max(blocks, levels[lv].capacity * 2, 64)
        let fresh = UnsafeMutablePointer<Int16>.allocate(capacity: cap * 4)
        if let old = levels[lv].data {
            fresh.update(from: old, count: levels[lv].blocks * 4)
            old.deallocate()
        }
        levels[lv].data = fresh
        levels[lv].capacity = cap
    }

    /// A new take: drawn from song frame `startFrame`. Room for `reserveSeconds` is set aside
    /// at once, so the first minutes never grow the memory.
    func begin(startFrame: Int64, sampleRate: Double, reserveSeconds: Double = 120) {
        self.startFrame = startFrame
        self.sampleRate = max(1, sampleRate)
        frames = 0
        stereo = false
        active = true
        take &+= 1
        let frames0 = Int(self.sampleRate * reserveSeconds)
        for lv in 0..<LiveTakeWave.levelCount {
            levels[lv].blocks = 0
            reserve(lv, blocks: frames0 / levels[lv].block + 1)
        }
    }

    /// The take ended (its clip is in the song now): nothing more is drawn, the memory goes.
    func end() {
        active = false
        frames = 0
        for lv in 0..<LiveTakeWave.levelCount {
            levels[lv].data?.deallocate()
            levels[lv].data = nil
            levels[lv].blocks = 0
            levels[lv].capacity = 0
        }
    }

    /// Main thread: the next `count` frames of the take (the same frames its file gets).
    func append(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int) {
        guard active, count > 0 else { return }
        var i = 0
        let b0 = LiveTakeWave.baseBlock
        while i < count {
            // One stretch inside a single level-0 block.
            let n = min(count - i, b0 - frames % b0)
            var loL = l[i], hiL = l[i], loR = r[i], hiR = r[i]
            var same = !stereo
            for k in i..<(i + n) {
                let a = l[k], b = r[k]
                if a < loL { loL = a }
                if a > hiL { hiL = a }
                if b < loR { loR = b }
                if b > hiR { hiR = b }
                if same && a != b { same = false }
            }
            if !same && !stereo { stereo = true }
            let q = (WavePeaks.down(loL), WavePeaks.up(hiL), WavePeaks.down(loR), WavePeaks.up(hiR))
            for lv in 0..<LiveTakeWave.levelCount { fold(lv, index: frames / levels[lv].block, q) }
            frames += n
            i += n
        }
    }

    /// Folds one stretch's peaks into block `index` of `level` (the block after the last starts a new one).
    @inline(__always) private func fold(_ lv: Int, index: Int, _ q: (Int16, Int16, Int16, Int16)) {
        if index >= levels[lv].blocks {
            reserve(lv, blocks: index + 1)
            let d = levels[lv].data! + index * 4
            d[0] = q.0; d[1] = q.1; d[2] = q.2; d[3] = q.3
            levels[lv].blocks = index + 1
            return
        }
        let d = levels[lv].data! + index * 4
        if q.0 < d[0] { d[0] = q.0 }
        if q.1 > d[1] { d[1] = q.1 }
        if q.2 < d[2] { d[2] = q.2 }
        if q.3 > d[3] { d[3] = q.3 }
    }

    /// Min / max of frames a ..< b of the take. channel 0 = left, 1 = right, -1 = both. Ranges
    /// finer than 64 frames read the 64-frame block they fall in. Empty outside the take.
    func span(channel: Int, from a: Int, to b: Int) -> WaveSpan {
        var s = WaveSpan()
        let a = max(0, a), b = min(frames, b)
        guard b > a else { return s }
        var top = LiveTakeWave.levelCount - 1
        while top > 0 && levels[top].block > b - a { top -= 1 }
        var lo = Int16.max, hi = Int16.min
        collect(&lo, &hi, channel, a, b, top)
        s.lo = WavePeaks.value(lo); s.hi = WavePeaks.value(hi)
        // Counted so `isEmpty` is false; RMS is not kept for a live take (peaks only).
        s.count = Double(b - a)
        return s
    }

    /// One drawing column's peaks, frames a ..< b. Wide columns start and end on the grid of the
    /// biggest block under a quarter of the column (a shift no one can see), so they read whole
    /// blocks and no loose edges: a column costs a few reads at any zoom and any take length.
    /// Neighbouring columns snap the same way, so they still meet and no peak falls between.
    func column(channel: Int, from a: Int, to b: Int) -> WaveSpan {
        var g = 0
        for lv in 0..<LiveTakeWave.levelCount where levels[lv].block * 4 <= b - a { g = levels[lv].block }
        guard g > 0 else { return span(channel: channel, from: a, to: b) }
        let sa = a - ((a % g) + g) % g
        let sb = b >= frames ? b : b - ((b % g) + g) % g
        return span(channel: channel, from: sa, to: max(sb, sa + 1))
    }

    private func collect(_ lo: inout Int16, _ hi: inout Int16, _ channel: Int, _ a: Int, _ b: Int, _ lv: Int) {
        guard b > a else { return }
        let level = levels[lv]
        let blk = level.block
        // Level 0 is the finest there is: the blocks the range touches, edges included.
        let i0 = lv == 0 ? a / blk : (a + blk - 1) / blk
        let i1 = lv == 0 ? (b + blk - 1) / blk : b / blk
        guard i1 > i0 else { collect(&lo, &hi, channel, a, b, lv - 1); return }
        if lv > 0 { collect(&lo, &hi, channel, a, i0 * blk, lv - 1) }
        if let d = level.data {
            let first = channel == 1 ? 2 : 0, last = channel == 0 ? 0 : 2
            for i in i0..<min(i1, level.blocks) {
                var c = first
                while c <= last {
                    let o = i * 4 + c
                    if d[o] < lo { lo = d[o] }
                    if d[o + 1] > hi { hi = d[o + 1] }
                    c += 2
                }
            }
        }
        if lv > 0 { collect(&lo, &hi, channel, i1 * blk, b, lv - 1) }
    }

    /// Bytes the peaks hold now (for the memory check).
    var bytes: Int { (0..<LiveTakeWave.levelCount).reduce(0) { $0 + levels[$1].blocks * 4 * MemoryLayout<Int16>.size } }

    // MARK: Where the take sits in the song

    /// Song beat the take starts at, at `tempo` (the same sum the finished clip's region uses).
    func startBeat(tempo: Double) -> Double { Double(startFrame) / sampleRate * tempo / 60 }

    /// Beats the take covers so far.
    func lengthBeats(tempo: Double) -> Double { Double(frames) / sampleRate * tempo / 60 }
}

/// Which channel of the take an armed track's drawing shows (Model/AudioTrackInput.swift):
/// Input 1 → left, Input 2 → right, Input 1-2 → both (two lanes when tall and stereo).
enum LiveTakeLanes {
    /// One channel per lane: [0, 1] = left lane over right lane, [-1] = both in one lane.
    static func channels(input: InputChannels, stereo: Bool, height: Double, splitHeight: Double) -> [Int] {
        switch input {
        case .left: return [0]
        case .right: return [1]
        case .stereo: return stereo && height >= splitHeight ? [0, 1] : [-1]
        }
    }
}

// MARK: - MIDI: the keys held down while a take records

/// A key down during a MIDI take, not yet written into the clip (its key is still held).
struct LiveHeldNote: Equatable {
    var pitch: Int
    /// Song beat it started on.
    var startBeat: Double
    var velocity: Int
}

enum LiveMidiTake {
    /// Where the growing clip starts: the bar the pass starts in (punch in with Label Punch, the
    /// cycle start with Cycle on, else the take's start), the bar `Session.takeRegion` gives a
    /// new region.
    static func bandStart(punch: Bool, punchIn: Double, cycling: Bool, cycleStart: Double, takeStart: Double, beatsPerBar: Double) -> Double {
        let pass = punch ? punchIn : (cycling ? cycleStart : takeStart)
        let bar = max(beatsPerBar, 1e-9)
        return floor(max(0, pass) / bar) * bar
    }

    /// The held notes, lowest pitch first (one per key), from the session's open-note table.
    static func held(_ open: [Int: (Double, Int)]) -> [LiveHeldNote] {
        open.map { LiveHeldNote(pitch: $0.key, startBeat: $0.value.0, velocity: $0.value.1) }.sorted { $0.pitch < $1.pitch }
    }

    /// The rows a clip's notes are drawn in (Tracks area): lowest pitch to highest + 1, at least
    /// an octave. A clip being recorded counts its held keys too, so a held note and the notes
    /// already written sit on the same rows.
    static func pitchRange(_ pitches: [Int]) -> (lo: Int, hi: Int)? {
        guard let lo = pitches.min(), let top = pitches.max() else { return nil }
        return (lo, max(top + 1, lo + 12))
    }

    /// Where a held note ends on screen: at the playhead, never before its start (a cycle wrap
    /// or a locate puts the playhead behind it until the key comes up).
    static func heldEnd(start: Double, head: Double) -> Double { max(start, head) }
}
