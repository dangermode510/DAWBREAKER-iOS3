// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Flashback Capture (Shift-R, capture the last performance)
//
// While no take is recording, everything played is kept in two rolling histories:
//   • MIDI: every MIDI track's player keeps the live notes and controller moves it received
//     (after Scale Lock) in a `FlashbackMIDIRing`: song beat, the engine's running frame clock,
//     the transport run and the cycle lap.
//   • Audio: while the transport plays and the input is on, the engine copies every input block
//     into one `FlashbackAudioRing` (64 s), marking where the song position jumped (play,
//     locate, cycle wrap) so each stretch of input knows where it was heard and which cycle
//     pass it belongs to. Nothing is buffered while stopped (audio needs playback).
// Both are fixed-size and allocated off the audio thread; the audio thread only try-locks,
// copies and moves on (it never waits, never allocates). Shift-R (or Capture as Recording on
// the Capture key beside Record) turns the last performance into regions: `Session.captureRecording`.
//
// What counts as "the last performance":
//   • MIDI played while the transport ran: everything since that play started, placed exactly
//     where it was heard. With Cycle on, every cycle pass that received MIDI is its own take
//     (the session packs them into a take folder); a pass with nothing played makes no take.
//   • MIDI played while stopped: everything since the last playback, except that a pause of
//     `stoppedGapSeconds` (20 s) between events throws away what came before it. The phrase is
//     placed at the playhead with its own timing at the project tempo; notes before a pause of
//     `stoppedHiddenBars` (1.5 bars) or more are kept in the region but before its visible start
//     (drag the left edge to show them). With stop-mode timing off, every note lands on the
//     playhead one tick long.
//   • Audio: only input heard while playing, a playback of at least `audioMinimumSeconds` (4 s),
//     at most the last `audioMaximumSeconds` (1 minute) of input, only where there was signal.
//     Each play (stop, move the playhead, play again) is its own region; with Cycle on, each
//     cycle pass is its own take (packed into a take folder).
// What was captured once is not captured again (each ring remembers how far it was taken).

// MARK: MIDI history

/// One live MIDI event as the player heard it. `run` changes every time the transport starts,
/// stops or jumps by a locate, so a performance is the events that share one run.
struct FlashbackMIDIEvent: Equatable {
    var seq: Int64 = 0            // running count, never reused (what is captured is remembered by it)
    var beat: Double = 0          // song beat (meaningful while `playing`)
    var clock: Int64 = 0          // the engine's frame clock (always running, playing or not)
    var run: UInt32 = 0
    var lap: UInt32 = 0           // bumped on every cycle wrap (a new cycle pass)
    var playing = false
    var status: UInt8 = 0         // 0x90 note on / 0x80 note off / 0xBn controller (120/123: all notes off) / 0xDn / 0xEn
    var pitch: UInt8 = 0          // data 1 (note, controller number)
    var velocity: UInt8 = 0       // data 2 (velocity, controller value)
    var port: UInt8 = 0
    var umpWord0: UInt32 = 0
    var umpWord1: UInt32 = 0
    var sourceKey: UInt32 = 0
    var voice: UMPVoice? { UMPVoice(word0: umpWord0, word1: umpWord1) }
    var noteKey: UInt32 { sourceKey != 0 ? sourceKey : MIDINoteAddress.packed(port: port, group: voice?.group ?? 0, status: status, pitch: pitch) }
}

/// Fixed-size rolling history of a track's live MIDI: the oldest events are overwritten.
/// One writer (the audio thread, try-lock only), one reader (the main thread).
final class FlashbackMIDIRing {
    static let defaultCapacity = 4096
    private var items: [FlashbackMIDIEvent]
    private let capacity: Int
    private var written: Int64 = 0
    private let lock = RealtimeLock()
    /// Main thread: the last `seq` already turned into a region.
    var capturedThrough: Int64 = 0
    /// The `seq` of the newest note-on (written under the lock by the audio thread).
    private var lastNoteOn: Int64 = 0

    /// Main thread. A note was played that has not been captured yet (lights the Capture key).
    var hasNew: Bool { lock.withLock { lastNoteOn > capturedThrough } }

    init(capacity: Int = FlashbackMIDIRing.defaultCapacity) {
        self.capacity = max(16, capacity)
        items = Array(repeating: FlashbackMIDIEvent(), count: self.capacity)
    }

    /// Audio thread. Drops the event on contention (a capture copying at that instant).
    @inline(__always) func push(beat: Double, clock: Int64, run: UInt32, lap: UInt32 = 0, playing: Bool, status: UInt8, pitch: UInt8, velocity: UInt8,
                                           port: UInt8 = 0, umpWord0: UInt32 = 0, umpWord1: UInt32 = 0, sourceKey: UInt32 = 0) {
        guard lock.tryLock() else { return }
        written += 1
        if status & 0xF0 == 0x90 && velocity > 0 { lastNoteOn = written }
        items[Int((written - 1) % Int64(capacity))] =
            FlashbackMIDIEvent(seq: written, beat: beat, clock: clock, run: run, lap: lap, playing: playing,
                               status: status, pitch: pitch, velocity: velocity, port: port,
                               umpWord0: umpWord0, umpWord1: umpWord1, sourceKey: sourceKey)
        lock.unlock()
    }

    /// Main thread. Everything held so far counts as captured (Step Input's notes are already in
    /// the song, so the Capture key never offers them again).
    func markAllCaptured() {
        let through = lock.withLock { written }
        if through > capturedThrough { capturedThrough = through }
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
        /// The transport run (one play, until stop or a locate) and the cycle pass it was heard in.
        var run: UInt32 = 0
        var lap: UInt32 = 0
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
    private var lastRun: UInt32 = 0
    private var lastLap: UInt32 = 0
    /// Main thread: input frames before this are already in a region.
    var capturedThrough: Int64 = 0
    /// The history frame just after the last sample above the silence level (written by the
    /// audio thread under the lock): lights the Capture key only when there was signal.
    private var loudThrough: Int64 = 0

    /// Main thread. Input with signal in it arrived after history frame `from`.
    func hasSignal(after from: Int64) -> Bool { lock.withLock { loudThrough > from } }

    /// Main thread, device stopped. `frames` of history (a minute at 48 kHz = 2 880 000).
    func prepare(frames: Int) {
        guard left == nil, frames > 0 else { return }
        let l = UnsafeMutablePointer<Float>.allocate(capacity: frames); l.initialize(repeating: 0, count: frames)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: frames); r.initialize(repeating: 0, count: frames)
        lock.withLock { left = l; right = r; capacity = frames }
    }

    /// Explicit project sample-rate change only. Old history is a different time unit; discard
    /// it rather than mislabelling its samples. Hardware route changes never call this.
    func resetForRate(frames: Int) {
        guard frames > 0 else { return }
        lock.withLock {
            left?.deallocate(); right?.deallocate()
            let l = UnsafeMutablePointer<Float>.allocate(capacity: frames); l.initialize(repeating: 0, count: frames)
            let r = UnsafeMutablePointer<Float>.allocate(capacity: frames); r.initialize(repeating: 0, count: frames)
            left = l; right = r; capacity = frames
            written = 0; segmentsWritten = 0; capturedThrough = 0; loudThrough = 0; broken = true
        }
    }

    deinit { left?.deallocate(); right?.deallocate() }

    /// Audio thread. The next push starts a new stretch (input skipped: a take recorded it).
    @inline(__always) func markBreak() { broken = true }

    /// Audio thread. `count` input frames heard at `songFrame` (`playing` or not). A stretch
    /// continues while the transport state stays and (playing) the song frames follow on.
    @inline(__always) func push(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, count: Int,
                                songFrame: Int64, playing: Bool, clock: Int64, run: UInt32 = 0, lap: UInt32 = 0) {
        guard count > 0, lock.tryLock() else { broken = true; return }
        guard let left, let right, capacity > 0 else { lock.unlock(); return }
        let continuous = !broken && segmentsWritten > 0 && lastPlaying == playing && lastRun == run && lastLap == lap
            && (!playing || songFrame == lastSongEnd)
        if !continuous {
            segments[segmentsWritten % FlashbackAudioRing.segmentCapacity] =
                Segment(start: written, songFrame: songFrame, playing: playing, clock: clock, run: run, lap: lap)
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
        // Signal (anything above the silence level): remember where the last of it ended.
        var k = n - 1
        while k >= 0 {
            if abs(l[k]) >= FlashbackCapture.silenceLevel || abs(r[k]) >= FlashbackCapture.silenceLevel { loudThrough = written + Int64(k) + 1; break }
            k -= 1
        }
        written += Int64(n)
        lastPlaying = playing
        lastRun = run
        lastLap = lap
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
    /// While stopped, a pause this long between two events throws away everything before it.
    static let stoppedGapSeconds = 20.0
    /// While stopped, a pause of this many bars (or more) hides what came before it: the notes stay
    /// in the region, before its visible start (drag the left edge to show them).
    static let stoppedHiddenBars = 1.5
    /// One tick (960 per quarter note): a note's length with stop-mode timing off.
    static let tickBeats = 1.0 / 960
    /// Audio quieter than this is silence (−54 dBFS).
    static let silenceLevel: Float = 0.002
    /// Audio needs at least this much playback and keeps at most this much input.
    static let audioMinimumSeconds = 4.0
    static let audioMaximumSeconds = 60.0
    /// A captured audio region starts this much before the first signal and ends this much after
    /// the last (so the attack and the tail are kept).
    static let audioLeadSeconds = 0.1
    static let audioTailSeconds = 0.25

    /// What a track is to Capture Recording.
    enum TrackRole { case midi, audio, other }

    /// The tracks a capture writes to.
    struct Targets<ID: Hashable>: Equatable {
        var midi: [ID]
        var audio: [ID]
        var isEmpty: Bool { midi.isEmpty && audio.isEmpty }
    }

    /// Capture Recording works on the selected tracks only, in track order: the MIDI tracks
    /// among them take their own new notes, the audio tracks among them take the input. A track
    /// that is not selected is never written to, armed or not, however recent its notes.
    static func targets<ID: Hashable>(selected: [ID], role: (ID) -> TrackRole) -> Targets<ID> {
        Targets(midi: selected.filter { role($0) == .midi }, audio: selected.filter { role($0) == .audio })
    }

    struct Note: Equatable {
        var pitch: Int
        var start: Double      // song beats
        var length: Double
        var velocity: Int
        var channel: UInt8 = 0
        var on: UMPVoice? = nil
        var off: UMPVoice? = nil
    }

    /// A controller move (sustain, wheels, any CC, bend, pressure) as received, at a song beat.
    struct Control: Equatable {
        var beat: Double
        var status: UInt8
        var data1: UInt8
        var data2: UInt8
        var voice: UMPVoice? = nil
    }

    /// The cycle range (song beats) while Cycle is on.
    struct CycleSpan: Equatable {
        var start: Double
        var end: Double
        var length: Double { end - start }
    }

    /// One take: a whole performance, or one cycle pass of it.
    struct MIDITake: Equatable {
        var notes: [Note]
        var controls: [Control] = []
        /// The cycle pass it was played in (the engine's lap counter; 0 with Cycle off).
        var lap: UInt32 = 0
        var start: Double { notes.map(\.start).min() ?? 0 }
        var end: Double { notes.map { $0.start + $0.length }.max() ?? 0 }
    }

    /// What Shift-R captures from one track's MIDI history.
    struct MIDICapture: Equatable {
        /// One take per cycle pass that received notes (oldest first); one take with Cycle off or stopped.
        var takes: [MIDITake]
        var throughSeq: Int64
        var playing: Bool
        var lastClock: Int64
        /// The transport run it was played in (its controller and mixer moves share it).
        var run: UInt32 = 0
        /// Stopped: the song beat where the region's visible part starts (the playhead); notes
        /// before it were played before a pause of 1.5 bars or more. nil = every note is visible.
        var visibleFrom: Double? = nil
        /// Every note of every take (the counts the session reports).
        var noteCount: Int { takes.reduce(0) { $0 + $1.notes.count } }
        var start: Double { takes.map(\.start).min() ?? 0 }
        var end: Double { takes.map(\.end).max() ?? 0 }
    }

    @inline(__always) static func isNoteOn(_ e: FlashbackMIDIEvent) -> Bool { e.status & 0xF0 == 0x90 && e.velocity > 0 }
    @inline(__always) static func isAllNotesOff(_ e: FlashbackMIDIEvent) -> Bool {
        e.status & 0xF0 == 0xB0 && (e.pitch == 123 || e.pitch == 120)
    }

    /// The last performance in a track's MIDI history, as takes of notes in song beats. nil =
    /// nothing new. `playhead`: where a performance played while stopped is placed (its first
    /// visible note). `cycle`: the cycle range while Cycle is on (each pass its own take; a note
    /// held across a wrap ends at the cycle end). `stopModeTiming` false: notes played while
    /// stopped all land on the playhead, one tick long.
    static func midi(_ all: [FlashbackMIDIEvent], after captured: Int64, sampleRate: Double, tempo: Double,
                     beatsPerBar: Double = 4, playhead: Double, cycle: CycleSpan?, stopModeTiming: Bool = true,
                     minimumLength: Double = 1.0 / 64) -> MIDICapture? {
        let fresh = all.filter { $0.seq > captured }
        guard sampleRate > 0, tempo > 0, let last = fresh.last(where: isNoteOn) else { return nil }
        // The run of the last note played (runs only grow, so it is one block at the end).
        var events = fresh.filter { $0.run == last.run }
        let through = fresh.last!.seq, lastClock = fresh.last!.clock
        let framesPerBeat = sampleRate * 60 / tempo

        if !last.playing {
            // Stopped: a pause of 20 s between events discards everything before it.
            let gap = Int64(stoppedGapSeconds * sampleRate)
            var from = 0
            for i in 1..<max(1, events.count) where events[i].clock - events[i - 1].clock > gap { from = i }
            events = Array(events[from...])
            guard let firstOn = events.first(where: isNoteOn) else { return nil }
            if !stopModeTiming {
                // Pitches only: every note on the playhead, one tick long (the last velocity of a pitch wins).
                var byKey: [UInt32: FlashbackMIDIEvent] = [:]
                for e in events where isNoteOn(e) { byKey[e.noteKey] = e }
                let notes = byKey.values.sorted { $0.pitch < $1.pitch || ($0.pitch == $1.pitch && $0.noteKey < $1.noteKey) }.map {
                    Note(pitch: Int($0.pitch), start: playhead, length: tickBeats, velocity: Int($0.velocity),
                         channel: $0.status & 15, on: $0.voice, off: $0.voice?.noteOff())
                }
                return MIDICapture(takes: [MIDITake(notes: notes)], throughSeq: through, playing: false, lastClock: lastClock, run: last.run)
            }
            // A pause of 1.5 bars (nothing held) before a note: what came before is hidden. The
            // first note after the last such pause lands on the playhead.
            let hiddenGap = Int64(stoppedHiddenBars * max(1, beatsPerBar) * framesPerBeat)
            var held = Set<UInt32>()
            var anchor = firstOn.clock
            var hidden = false
            var prevClock = events[0].clock
            for (i, e) in events.enumerated() {
                if isNoteOn(e) && held.isEmpty && i > 0 && e.clock - prevClock >= hiddenGap && e.clock > firstOn.clock {
                    anchor = e.clock; hidden = true
                }
                apply(e, to: &held)
                prevClock = e.clock
            }
            let position: (FlashbackMIDIEvent) -> Double = { playhead + Double($0.clock - anchor) / framesPerBeat }
            let take = build(events, position: position, closeOpenAt: nil, minimumLength: minimumLength)
            guard !take.notes.isEmpty else { return nil }
            return MIDICapture(takes: [take], throughSeq: through, playing: false, lastClock: lastClock, run: last.run,
                               visibleFrom: hidden ? playhead : nil)
        }

        // Playing: notes where they were heard. With Cycle on, each pass is a take of its own.
        let position: (FlashbackMIDIEvent) -> Double = { $0.beat }
        guard let cycle, cycle.length > 0 else {
            let take = build(events, position: position, closeOpenAt: nil, minimumLength: minimumLength)
            return take.notes.isEmpty ? nil : MIDICapture(takes: [take], throughSeq: through, playing: true, lastClock: lastClock, run: last.run)
        }
        let firstLap = events[0].lap
        var groups: [(lap: UInt32, events: [FlashbackMIDIEvent])] = []
        for var e in events {
            var lap = e.lap
            // Timed a hair across the wrap (plug-in delay compensation, or a block that wrapped
            // part way): the event belongs to the pass it was heard in.
            if e.beat >= cycle.end - 1e-9 && e.beat < cycle.end + cycle.length { e.beat -= cycle.length; lap &+= 1 }
            else if e.beat < cycle.start - 1e-9 && e.beat > cycle.start - cycle.length && lap != firstLap { e.beat += cycle.length; lap &-= 1 }
            if let k = groups.lastIndex(where: { $0.lap == lap }) { groups[k].events.append(e) } else { groups.append((lap, [e])) }
        }
        var takes: [MIDITake] = []
        for (i, g) in groups.enumerated() {
            // A note still held when the pass ends ends at the cycle end (its note-off is in the next pass).
            var take = build(g.events, position: position, closeOpenAt: i < groups.count - 1 ? cycle.end : nil, minimumLength: minimumLength)
            take.lap = g.lap
            if !take.notes.isEmpty { takes.append(take) }
        }
        return takes.isEmpty ? nil : MIDICapture(takes: takes, throughSeq: through, playing: true, lastClock: lastClock, run: last.run)
    }

    /// Events as notes and controller moves. Notes still open at the end close at `closeOpenAt`
    /// (a cycle pass's end), else at the last thing played and at least a 16th long.
    private static func build(_ events: [FlashbackMIDIEvent], position: (FlashbackMIDIEvent) -> Double,
                              closeOpenAt: Double?, minimumLength: Double) -> MIDITake {
        var open: [UInt32: (Double, FlashbackMIDIEvent)] = [:]
        var notes: [Note] = []
        var controls: [Control] = []
        func close(_ key: UInt32, at end: Double, off: UMPVoice? = nil) {
            guard let o = open.removeValue(forKey: key) else { return }
            var e = end
            if e <= o.0 { e = o.0 + 0.25 }
            let on = o.1.voice
            notes.append(Note(pitch: Int(o.1.pitch), start: o.0, length: max(minimumLength, e - o.0),
                              velocity: Int(o.1.velocity), channel: o.1.status & 15, on: on, off: off ?? on?.noteOff()))
        }
        for e in events {
            let at = position(e), key = e.noteKey
            switch e.status & 0xF0 {
            case 0x90 where e.velocity > 0:
                close(key, at: at)
                open[key] = (at, e)
            case 0x80, 0x90:
                close(key, at: at, off: e.voice)
            case 0xB0 where isAllNotesOff(e):
                let prefix = (key - 1) >> 7
                for p in Array(open.keys) where e.voice == nil || (p - 1) >> 7 == prefix { close(p, at: at) }
            default:
                if e.voice != nil || [UInt8(0xB0), 0xD0, 0xE0].contains(e.status & 0xF0) {
                    controls.append(Control(beat: at, status: e.status, data1: e.pitch, data2: e.velocity, voice: e.voice))
                }
            }
        }
        let lastAt = events.map(position).max() ?? 0
        for p in open.keys.sorted() {
            if let o = open[p] {
                if let end = closeOpenAt { close(p, at: max(end, o.0 + minimumLength)) } else { close(p, at: max(lastAt, o.0 + 0.25)) }
            }
        }
        notes.sort { $0.start < $1.start || ($0.start == $1.start && $0.pitch < $1.pitch) }
        // Controller moves only within the notes' span (a wheel left moving after the last note is noise).
        if let first = notes.first?.start, let lastEnd = notes.map({ $0.start + $0.length }).max() {
            controls = controls.filter { $0.beat >= first - 4 && $0.beat <= lastEnd }
        } else {
            controls = []
        }
        return MIDITake(notes: notes, controls: controls)
    }

    private static func apply(_ e: FlashbackMIDIEvent, to held: inout Set<UInt32>) {
        switch e.status & 0xF0 {
        case 0x90 where e.velocity > 0: held.insert(e.noteKey)
        case 0x80, 0x90: held.remove(e.noteKey)
        case 0xB0 where isAllNotesOff(e):
            if e.voice == nil { held.removeAll() }
            else { held = held.filter { ($0 - 1) >> 7 != (e.noteKey - 1) >> 7 } }
        default: break
        }
    }

    // MARK: Smart Tempo (Adapt)

    /// The tempo of a performance from its note starts (seconds, louder notes weigh more): an
    /// onset envelope at 100 frames a second, autocorrelated over 60…190 BPM, preferring tempos
    /// near `around` (the project's). nil when there is too little to tell (under 4 notes or 3 s).
    static func midiTempo(onsets: [(seconds: Double, weight: Double)], around: Double = 120,
                          range: ClosedRange<Double> = 60...190) -> Double? {
        let starts = onsets.map(\.seconds).sorted()
        guard starts.count >= 4, let first = starts.first, let last = starts.last, last - first >= 3 else { return nil }
        let rate = 100.0
        let n = Int((last - first) * rate) + 3
        var env = [Double](repeating: 0, count: n)
        for o in onsets {
            let x = (o.seconds - first) * rate
            let i = Int(x), f = x - Double(i)
            let w = max(0.05, o.weight)
            if i >= 0 && i < n { env[i] += w * (1 - f) }
            if i + 1 >= 0 && i + 1 < n { env[i + 1] += w * f }
        }
        // Widen each onset a little so near-misses still line up.
        var e = [Double](repeating: 0, count: n)
        for i in 0..<n { e[i] = 0.25 * env[max(0, i - 1)] + 0.5 * env[i] + 0.25 * env[min(n - 1, i + 1)] }
        let minLag = rate * 60 / range.upperBound, maxLag = rate * 60 / range.lowerBound
        let lagLimit = min(n - 1, Int(4 * maxLag) + 2)
        guard lagLimit > Int(minLag) + 2 else { return nil }
        var ac = [Double](repeating: 0, count: lagLimit + 1)
        for lag in 0...lagLimit {
            var s = 0.0
            var i = 0
            while i + lag < n { s += e[i] * e[i + lag]; i += 1 }
            ac[lag] = s
        }
        guard ac[0] > 0 else { return nil }
        func acAt(_ p: Double) -> Double {
            let i = Int(p), f = p - Double(i)
            guard i + 1 <= lagLimit else { return 0 }
            return ac[i] * (1 - f) + ac[i + 1] * f
        }
        let centre = min(max(around, range.lowerBound), range.upperBound)
        var best = 0.0, bestScore = -Double.greatestFiniteMagnitude
        var p = minLag
        while p <= maxLag {
            let bpm = 60 * rate / p
            let octaves = log2(bpm / centre)
            let prior = exp(-0.5 * octaves * octaves / 0.25)
            var sum = 0.0, count = 0.0
            for k in 1...4 where Double(k) * p + 1 <= Double(lagLimit) { sum += acAt(Double(k) * p); count += 1 }
            let score = count > 0 ? prior * sum / count : 0
            if score > bestScore { bestScore = score; best = bpm }
            p += 0.01
        }
        guard best > 0, acAt(60 * rate / best) / ac[0] > 0.05 else { return nil }
        if abs(best - best.rounded()) < 0.3 { best = best.rounded() }
        return (best * 10).rounded() / 10
    }

    /// The capture timed at a new tempo: every beat moves away from `anchor` by `factor`
    /// (new tempo ÷ old), so each note keeps its moment in seconds.
    static func retimed(_ c: MIDICapture, factor: Double, anchor: Double) -> MIDICapture {
        guard factor > 0, factor != 1 else { return c }
        var out = c
        func at(_ b: Double) -> Double { anchor + (b - anchor) * factor }
        out.takes = c.takes.map { t in
            var x = t
            x.notes = t.notes.map { var n = $0; n.start = at(n.start); n.length *= factor; return n }
            x.controls = t.controls.map { var m = $0; m.beat = at(m.beat); return m }
            return x
        }
        out.visibleFrom = c.visibleFrom.map(at)
        return out
    }

    // MARK: Mixer and plug-in moves (Record Automation with MIDI Regions)

    /// Volume, pan and plug-in moves made while playing, as automation points for the captured
    /// takes: per target, sorted by beat, one point per 64th (the last move there wins).
    static func automationPoints<T: Hashable>(_ moves: [FlashbackMove<T>]) -> [T: [(beat: Double, value: Double)]] {
        var out: [T: [(beat: Double, value: Double)]] = [:]
        for m in moves { out[m.target, default: []].append((m.beat, m.value)) }
        for (k, v) in out {
            // Stable sort by beat (moves at the same beat keep the order they were made in).
            let order: [Int] = Array(v.indices).sorted { (a: Int, b: Int) -> Bool in
                v[a].beat != v[b].beat ? v[a].beat < v[b].beat : a < b
            }
            var kept: [(beat: Double, value: Double)] = []
            for i in order {
                let p = v[i]
                if let l = kept.last, abs(l.beat - p.beat) < 1.0 / 64 { kept[kept.count - 1] = p } else { kept.append(p) }
            }
            out[k] = kept
        }
        return out
    }

    // MARK: Audio

    /// One cycle pass (or a whole play with Cycle off) of the audio history: history frames
    /// [from, to) and the song frame its first frame was heard at.
    struct AudioLap: Equatable {
        var from: Int64
        var to: Int64
        var songFrame: Int64
        var lap: UInt32
        var frames: Int64 { to - from }
    }

    /// One play of the transport (play → stop, or a locate): its passes, oldest first.
    struct AudioPass: Equatable {
        var run: UInt32
        var laps: [AudioLap]
        var to: Int64 { laps.map(\.to).max() ?? 0 }
    }

    /// The audio worth capturing, oldest play first. Only input heard while playing; a play that
    /// lasted under 4 s gives nothing; only the last minute of input not captured yet. Each play is
    /// its own pass. `lapFrames` (Cycle on): the cycle's length in frames, so each cycle pass is a
    /// lap of its own; a full pass is always kept, a partial one (begun, cut by the minute or by
    /// stopping) only when it is at least 4 s or half a pass long. With Cycle off a play's stretch
    /// needs 4 s. The session keeps the laps that have signal in them.
    static func audioPasses(segments: [FlashbackAudioRing.Segment], written: Int64, oldest: Int64,
                            captured: Int64, sampleRate: Double, lapFrames: Int64? = nil) -> [AudioPass] {
        guard sampleRate > 0 else { return [] }
        let minimum = Int64(audioMinimumSeconds * sampleRate), maximum = Int64(audioMaximumSeconds * sampleRate)
        let floor = max(captured, oldest, written - maximum)
        // Each stretch's end is where the next starts.
        var spans: [(seg: FlashbackAudioRing.Segment, end: Int64)] = []
        for (i, s) in segments.enumerated() {
            let end = i + 1 < segments.count ? segments[i + 1].start : written
            if end > s.start { spans.append((s, end)) }
        }
        var passes: [AudioPass] = []
        var i = 0
        while i < spans.count {
            guard spans[i].seg.playing else { i += 1; continue }
            // One play: the stretches that share its run, back to back.
            let run = spans[i].seg.run
            var j = i
            while j + 1 < spans.count && spans[j + 1].seg.playing && spans[j + 1].seg.run == run { j += 1 }
            let stretches = Array(spans[i...j])
            i = j + 1
            let played = stretches.reduce(Int64(0)) { $0 + ($1.end - $1.seg.start) }
            guard played >= minimum, (stretches.last?.end ?? 0) > floor else { continue }
            // Passes (laps): the longest stretch of each lap (a lap is split only when input was skipped).
            var laps: [AudioLap] = []
            for st in stretches {
                let from = max(st.seg.start, floor)
                guard st.end > from else { continue }
                let lap = AudioLap(from: from, to: st.end, songFrame: st.seg.songFrame + (from - st.seg.start), lap: st.seg.lap)
                if let k = laps.lastIndex(where: { $0.lap == lap.lap }) {
                    if lap.frames > laps[k].frames { laps[k] = lap }
                } else {
                    laps.append(lap)
                }
            }
            let cycling = lapFrames.map { $0 > 0 } == true && Set(stretches.map(\.seg.lap)).count > 1
            if cycling, let lapFrames {
                let full = lapFrames - Int64(0.01 * sampleRate)
                let partial = min(minimum, lapFrames / 2)
                laps = laps.filter { $0.frames >= full || $0.frames >= partial }
            } else {
                // Cycle off (or the play never wrapped): one stretch, the newest, at least 4 s of it.
                laps = laps.suffix(1).filter { $0.frames >= minimum }
            }
            if !laps.isEmpty { passes.append(AudioPass(run: run, laps: laps)) }
        }
        return passes
    }

    /// True when any of the audio is above the silence level (the track was receiving signal).
    static func hasSignal(left: [Float], right: [Float]) -> Bool { signalSpan(left: left, right: right) != nil }

    /// The part of the audio from its first to its last sample above the silence level, widened
    /// by `lead` / `tail` frames (kept inside the audio). nil = silence.
    static func signalSpan(left: [Float], right: [Float], lead: Int = 0, tail: Int = 0) -> Range<Int>? {
        let n = min(left.count, right.count)
        var first = -1, last = -1
        for k in 0..<n where abs(left[k]) >= silenceLevel || abs(right[k]) >= silenceLevel { first = k; break }
        guard first >= 0 else { return nil }
        var k = n - 1
        while k >= first { if abs(left[k]) >= silenceLevel || abs(right[k]) >= silenceLevel { last = k; break }; k -= 1 }
        return max(0, first - lead)..<min(n, last + 1 + tail)
    }
}

// MARK: Mixer and plug-in move history (main thread)

/// One volume / pan / plug-in parameter move made on a track while the transport played, with
/// the run and cycle pass it was made in (the same counters as the MIDI history).
struct FlashbackMove<Target: Hashable> {
    var seq: Int64
    var track: UUID
    var target: Target
    var value: Double
    var beat: Double
    var run: UInt32
    var lap: UInt32
}

/// Rolling history of control moves (main thread only: the controls are moved there). Oldest
/// overwritten. Flashback Capture writes the moves that belong to the captured MIDI as automation.
struct FlashbackMoveHistory<Target: Hashable> {
    let capacity: Int
    private(set) var items: [FlashbackMove<Target>] = []
    private var written: Int64 = 0
    /// Per track: moves up to this `seq` are already captured.
    var capturedThrough: [UUID: Int64] = [:]

    init(capacity: Int = 4096) { self.capacity = max(16, capacity) }

    mutating func record(track: UUID, target: Target, value: Double, beat: Double, run: UInt32, lap: UInt32) {
        written += 1
        let m = FlashbackMove(seq: written, track: track, target: target, value: value, beat: beat, run: run, lap: lap)
        if items.count < capacity { items.append(m) } else { items[Int((written - 1) % Int64(capacity))] = m }
    }

    /// The moves on `track` in transport run `run` (and cycle pass `lap`, when given) not captured yet.
    func moves(track: UUID, run: UInt32, lap: UInt32? = nil) -> [FlashbackMove<Target>] {
        let after = capturedThrough[track] ?? 0
        return items.filter { $0.track == track && $0.run == run && $0.seq > after && (lap == nil || $0.lap == lap!) }
            .sorted { $0.seq < $1.seq }
    }

    /// Everything on `track` so far counts as captured.
    mutating func markCaptured(track: UUID) { capturedThrough[track] = written }
}
