// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Flashback Capture (Shift-R, like Logic's Capture Recording)
//
// While no take is recording, everything played is kept in two rolling histories:
//   • MIDI: every MIDI track's player keeps the live notes it received (after Scale Lock) in a
//     `FlashbackMIDIRing`: song beat, the engine's running frame clock, the transport run.
//   • Audio: with the input on, the engine copies every input block into one
//     `FlashbackAudioRing` (about a minute at 48 kHz), marking where the song position jumped
//     (stop / play, locate, cycle wrap) so each stretch of input knows where it was heard.
// Both are fixed-size and allocated off the audio thread; the audio thread only try-locks,
// copies and moves on (it never waits, never allocates). Shift-R (or Capture as Recording on
// the Record button's menu) turns the last performance into regions: `Session.captureRecording`.
//
// What counts as "the last performance", Logic's rules:
//   • Played while the transport ran: everything since that play started (every cycle pass,
//     merged), placed exactly where it was heard.
//   • Played while stopped: the last phrase (after the last silence of `stoppedGapSeconds`),
//     placed at the playhead with its own timing at the project tempo.
// What was captured once is not captured again (each ring remembers how far it was taken).

// MARK: MIDI history

/// One live MIDI event as the player heard it. `run` changes every time the transport starts,
/// stops or jumps by a locate, so a performance is the events that share one run.
struct FlashbackMIDIEvent: Equatable {
    var seq: Int64 = 0            // running count, never reused (what is captured is remembered by it)
    var beat: Double = 0          // song beat (meaningful while `playing`)
    var clock: Int64 = 0          // the engine's frame clock (always running, playing or not)
    var run: UInt32 = 0
    var playing = false
    var status: UInt8 = 0         // 0x90 note on / 0x80 note off / 0xB0 all notes off
    var pitch: UInt8 = 0
    var velocity: UInt8 = 0
}

/// Fixed-size rolling history of a track's live MIDI: the oldest events are overwritten.
/// One writer (the audio thread, try-lock only), one reader (the main thread).
final class FlashbackMIDIRing {
    static let defaultCapacity = 2048
    private var items: [FlashbackMIDIEvent]
    private let capacity: Int
    private var written: Int64 = 0
    private let lock = RealtimeLock()
    /// Main thread: the last `seq` already turned into a region.
    var capturedThrough: Int64 = 0

    init(capacity: Int = FlashbackMIDIRing.defaultCapacity) {
        self.capacity = max(16, capacity)
        items = Array(repeating: FlashbackMIDIEvent(), count: self.capacity)
    }

    /// Audio thread. Drops the event on contention (a capture copying at that instant).
    @inline(__always) func push(beat: Double, clock: Int64, run: UInt32, playing: Bool, status: UInt8, pitch: UInt8, velocity: UInt8) {
        guard lock.tryLock() else { return }
        written += 1
        items[Int((written - 1) % Int64(capacity))] =
            FlashbackMIDIEvent(seq: written, beat: beat, clock: clock, run: run, playing: playing,
                               status: status, pitch: pitch, velocity: velocity)
        lock.unlock()
    }

    /// Main thread. Everything still held, oldest first.
    func snapshot() -> [FlashbackMIDIEvent] {
        lock.lock()
        defer { lock.unlock() }
        let first = max(0, written - Int64(capacity))
        var out: [FlashbackMIDIEvent] = []
        out.reserveCapacity(Int(written - first))
        var s = first
        while s < written { out.append(items[Int(s % Int64(capacity))]); s += 1 }
        return out
    }
}

// MARK: Audio history

/// Fixed-size rolling history of the input (stereo). Storage is allocated by `prepare` on the
/// main thread while the device is stopped (only when the input is first switched on), so a
/// project that never uses the microphone never pays for it.
final class FlashbackAudioRing {
    /// Where one unbroken stretch of input starts: its first frame in the history (`start`, a
    /// running count), the song frame it was heard at, and whether the transport was playing.
    struct Segment: Equatable {
        var start: Int64 = 0
        var songFrame: Int64 = 0
        var playing = false
        var clock: Int64 = 0
    }

    private(set) var capacity = 0
    private var left: UnsafeMutablePointer<Float>?
    private var right: UnsafeMutablePointer<Float>?
    private var written: Int64 = 0
    private static let segmentCapacity = 1024
    private var segments = [Segment](repeating: Segment(), count: FlashbackAudioRing.segmentCapacity)
    private var segmentsWritten = 0
    private let lock = RealtimeLock()
    // Audio thread only.
    private var broken = true
    private var lastPlaying = false
    private var lastSongEnd: Int64 = 0
    /// Main thread: input frames before this are already in a region.
    var capturedThrough: Int64 = 0

    /// Main thread, device stopped. `frames` of history (a minute at 48 kHz = 2 880 000).
    func prepare(frames: Int) {
        guard left == nil, frames > 0 else { return }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames); l.initialize(repeating: 0, count: frames)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: frames); r.initialize(repeating: 0, count: frames)
        lock.withLock { left = l; right = r; capacity = frames }
    }

    deinit { left?.deallocate(); right?.deallocate() }

    /// Audio thread. The next push starts a new stretch (input skipped: a take recorded it).
    @inline(__always) func markBreak() { broken = true }

    /// Audio thread. `count` input frames heard at `songFrame` (`playing` or not). A stretch
    /// continues while the transport state stays and (playing) the song frames follow on.
    @inline(__always) func push(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int,
                                songFrame: Int64, playing: Bool, clock: Int64) {
        guard count > 0, lock.tryLock() else { broken = true; return }
        guard let left, let right, capacity > 0 else { lock.unlock(); return }
        let continuous = !broken && segmentsWritten > 0 && lastPlaying == playing && (!playing || songFrame == lastSongEnd)
        if !continuous {
            segments[segmentsWritten % FlashbackAudioRing.segmentCapacity] =
                Segment(start: written, songFrame: songFrame, playing: playing, clock: clock)
            segmentsWritten += 1
        }
        let n = min(count, capacity)
        var at = Int(written % Int64(capacity))
        var done = 0
        while done < n {
            let run = min(n - done, capacity - at)
            (left + at).update(from: l + done, count: run)
            (right + at).update(from: r + done, count: run)
            done += run
            at = (at + run) % capacity
        }
        written += Int64(n)
        lastPlaying = playing
        lastSongEnd = songFrame + Int64(n)
        broken = false
        lock.unlock()
    }

    /// Main thread. The stretches still (partly) held, their ends, and the history's span.
    func layout() -> (segments: [Segment], written: Int64, oldest: Int64) {
        lock.withLock {
            let oldest = max(0, written - Int64(capacity))
            let firstSeg = max(0, segmentsWritten - FlashbackAudioRing.segmentCapacity)
            var segs: [Segment] = []
            for i in firstSeg..<segmentsWritten { segs.append(segments[i % FlashbackAudioRing.segmentCapacity]) }
            return (segs, written, oldest)
        }
    }

    /// Main thread. Copies history frames [from, to) out (frames already overwritten are left
    /// out: the copy starts at the oldest frame still held). Returns the first frame copied.
    func copy(from: Int64, to: Int64) -> (start: Int64, left: [Float], right: [Float]) {
        lock.withLock {
            guard let left, let right, capacity > 0 else { return (from, [], []) }
            let lo = max(from, written - Int64(capacity)), hi = min(to, written)
            guard hi > lo else { return (lo, [], []) }
            let n = Int(hi - lo)
            var outL = [Float](repeating: 0, count: n), outR = [Float](repeating: 0, count: n)
            var at = Int(lo % Int64(capacity)), done = 0
            outL.withUnsafeMutableBufferPointer { lp in outR.withUnsafeMutableBufferPointer { rp in
                while done < n {
                    let run = min(n - done, capacity - at)
                    (lp.baseAddress! + done).update(from: left + at, count: run)
                    (rp.baseAddress! + done).update(from: right + at, count: run)
                    done += run
                    at = (at + run) % capacity
                }
            } }
            return (lo, outL, outR)
        }
    }
}

// MARK: The capture rules (pure; checked by the self-test, also on Linux)

enum FlashbackCapture {
    /// While stopped, a silence this long (nothing held) starts a new phrase.
    static let stoppedGapSeconds = 8.0
    /// Audio quieter than this is silence (−54 dBFS).
    static let silenceLevel: Float = 0.002
    /// Kept before the first and after the last audible frame.
    static let audioPreRollSeconds = 0.03
    static let audioTailSeconds = 0.4
    /// A cycle pass shorter than this (the playhead just wrapped) gives way to the pass before.
    static let shortPassSeconds = 1.0

    struct Note: Equatable {
        var pitch: Int
        var start: Double      // song beats
        var length: Double
        var velocity: Int
    }

    struct MIDITake: Equatable {
        var notes: [Note]
        var throughSeq: Int64
        var playing: Bool
        var lastClock: Int64
        var start: Double { notes.map(\.start).min() ?? 0 }
        var end: Double { notes.map { $0.start + $0.length }.max() ?? 0 }
    }

    /// The last performance in a track's MIDI history, as notes in song beats. nil = nothing new.
    /// `playhead`: where a performance played while stopped is placed (its first note).
    /// `cycleEnd`: a note held across a cycle wrap ends there.
    static func midi(_ all: [FlashbackMIDIEvent], after captured: Int64, sampleRate: Double, tempo: Double,
                     playhead: Double, cycleEnd: Double?, minimumLength: Double = 1.0 / 64) -> MIDITake? {
        let fresh = all.filter { $0.seq > captured }
        guard sampleRate > 0, tempo > 0,
              let last = fresh.last(where: { $0.status & 0xF0 == 0x90 && $0.velocity > 0 }) else { return nil }
        // The run of the last note played (runs only grow, so it is one block at the end).
        var events = fresh.filter { $0.run == last.run }
        if !last.playing {
            // Stopped: start after the last long silence with nothing held.
            let gap = Int64(stoppedGapSeconds * sampleRate)
            var held = Set<UInt8>()
            var start = 0
            var prevClock = events[0].clock
            for (i, e) in events.enumerated() {
                if held.isEmpty && i > 0 && e.clock - prevClock > gap && e.status & 0xF0 == 0x90 && e.velocity > 0 { start = i }
                apply(e, to: &held)
                prevClock = e.clock
            }
            events = Array(events[start...])
        }
        let firstClock = events.first(where: { $0.status & 0xF0 == 0x90 && $0.velocity > 0 })?.clock ?? events[0].clock
        let beatsPerFrame = tempo / 60 / sampleRate
        func position(_ e: FlashbackMIDIEvent) -> Double {
            e.playing ? e.beat : playhead + Double(e.clock - firstClock) * beatsPerFrame
        }
        var open: [UInt8: (Double, Int)] = [:]
        var notes: [Note] = []
        func close(_ pitch: UInt8, at end: Double) {
            guard let o = open.removeValue(forKey: pitch) else { return }
            var e = end
            if e <= o.0 { e = cycleEnd.map { max($0, o.0 + minimumLength) } ?? (o.0 + 0.25) }   // held across a wrap
            notes.append(Note(pitch: Int(pitch), start: o.0, length: max(minimumLength, e - o.0), velocity: o.1))
        }
        for e in events {
            let at = position(e)
            switch e.status & 0xF0 {
            case 0x90 where e.velocity > 0:
                close(e.pitch, at: at)                           // retrigger
                open[e.pitch] = (at, Int(e.velocity))
            case 0x80, 0x90:
                close(e.pitch, at: at)
            case 0xB0:
                for p in Array(open.keys) { close(p, at: at) }
            default: break
            }
        }
        // Still held when captured: they end at the last thing played, at least a 16th long.
        let lastAt = events.map(position).max() ?? 0
        for p in open.keys.sorted() {
            if let o = open[p] { close(p, at: max(lastAt, o.0 + 0.25)) }
        }
        guard !notes.isEmpty else { return nil }
        notes.sort { $0.start < $1.start || ($0.start == $1.start && $0.pitch < $1.pitch) }
        return MIDITake(notes: notes, throughSeq: fresh.last!.seq, playing: last.playing, lastClock: fresh.last!.clock)
    }

    private static func apply(_ e: FlashbackMIDIEvent, to held: inout Set<UInt8>) {
        switch e.status & 0xF0 {
        case 0x90 where e.velocity > 0: held.insert(e.pitch)
        case 0x80, 0x90: held.remove(e.pitch)
        case 0xB0: held.removeAll()
        default: break
        }
    }

    /// The stretches of the audio history worth trying, newest first, each as history frames
    /// [from, to) and the stretch (where its first frame was heard). A cycle pass that only just
    /// began gives way to the pass before it. The session takes the first one with anything
    /// audible, so stopping and then capturing still finds what was played while playing.
    static func audioCandidates(segments: [FlashbackAudioRing.Segment], written: Int64, oldest: Int64,
                                captured: Int64, sampleRate: Double, limit: Int = 3)
        -> [(from: Int64, to: Int64, segment: FlashbackAudioRing.Segment)] {
        var out: [(from: Int64, to: Int64, segment: FlashbackAudioRing.Segment)] = []
        let floor = max(captured, oldest)
        var i = segments.count - 1
        while i >= 0 && out.count < limit {
            let s = segments[i]
            let end = i + 1 < segments.count ? segments[i + 1].start : written
            if end <= floor { break }                       // everything older is gone or captured
            let from = max(s.start, floor)
            let shortPass = s.playing && i > 0 && segments[i - 1].playing && out.isEmpty
                && Double(end - from) < shortPassSeconds * sampleRate
            if end > from && !shortPass { out.append((from, end, s)) }
            i -= 1
        }
        return out
    }

    /// The audible part of captured audio (frame indices into the arrays, [start, end)): leading
    /// and trailing silence trimmed, with a short pre-roll and tail. `phraseGap` (stopped): only
    /// the last phrase, after the last silence at least that long. nil = all silence.
    static func audibleSpan(left: [Float], right: [Float], sampleRate: Double, phraseGap: Double?) -> (start: Int, end: Int)? {
        let n = min(left.count, right.count)
        guard n > 0, sampleRate > 0 else { return nil }
        let window = max(1, Int(sampleRate * 0.01))                 // 10 ms windows
        var firstLoud = -1, lastLoud = -1
        var lastLoudEnd = -1
        let gapFrames = phraseGap.map { Int($0 * sampleRate) }
        var w = 0
        while w < n {
            let e = min(n, w + window)
            var peak: Float = 0
            for i in w..<e { peak = max(peak, abs(left[i]), abs(right[i])) }
            if peak >= silenceLevel {
                if firstLoud < 0 { firstLoud = w }
                else if let g = gapFrames, w - lastLoudEnd >= g { firstLoud = w }   // a new phrase
                lastLoud = w
                lastLoudEnd = e
            }
            w = e
        }
        guard firstLoud >= 0, lastLoud >= 0 else { return nil }
        let start = max(0, firstLoud - Int(audioPreRollSeconds * sampleRate))
        let end = min(n, lastLoudEnd + Int(audioTailSeconds * sampleRate))
        return end > start ? (start, end) : nil
    }
}
