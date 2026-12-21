// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import Atomics
#if canImport(Darwin)
import Darwin
#endif

// MARK: - Render-ahead
//
// The way big desktop DAWs run large sessions: only the tracks that must answer at once (the
// one you play or record on, a monitored input, anything a sidechain or Internal MIDI ties into
// the same block) render inside the audio device's buffer. Every other track's front (its
// regions or instrument and its plug-ins, everything before it meets another channel) is worked
// out a little ahead of the playhead, in bigger blocks, on worker threads (`AheadRenderer`),
// into the track's own ring (`AheadTrack`). When the playhead gets there, the audio thread only
// copies it out and runs the strip (fader, pan, sends) as before.
//
// What that buys: a heavy track (an outside synth, a big rack) no longer has to finish inside
// one small buffer, so it can't make the device miss its deadline; the work is spread over the
// spare cores; and an outside plug-in is called a few times less often, in bigger blocks.
//
// The sound is the same, sample for sample, as rendering live (tools/dspsession checks this):
// every chunk is rendered with the exact song position, beat, transport run and cycle lap the
// playhead will have when it plays, and each chunk carries those values. The audio thread
// compares them with its own before using a chunk; anything that doesn't line up (a locate,
// play / stop, a cycle wrap the worker didn't foresee, a tempo change) throws the rest away and
// the track renders live from there, so a wrong chunk can never be heard.
//
// Hand-overs:
//   • A track is handed to the workers after a block it rendered live, one track per block, while
//     the song plays (stopped, everything renders live: nothing is ahead of a still playhead).
//   • It comes back (drains) when it becomes the track you play, or when the multi-core switch
//     turns off: what was rendered ahead plays out first (about 40 ms), then it renders live from
//     exactly the frame the workers stopped at, so its instrument never hears a note twice. Only
//     a live note on it before that takes it back at once (with the same short fade as below).
//   • If a worker falls behind, the audio thread waits only for the chunk already being
//     rendered, then renders the rest itself; the track is offered again a quarter second later.
//     Whatever the workers had already rendered past that point still plays out first.
//   • Changes from the screen to a track's plug-ins, trim, console, region gate and test tone go
//     through the track's `FrontChangeQueue`, applied by whichever thread renders its front next,
//     so a plug-in is never changed while a worker renders it. A change takes the track's
//     plug-ins back at once: from that block they render live (the change heard in it) and stay
//     live until the controls have been still for a second (`liveHoldSeconds`). Its source does
//     NOT go back in time: the instrument (or regions) already made the next ~40 ms, kept in the
//     source ring, so those frames play from there into the live plug-ins (`replaySource`) and
//     the instrument carries on live from the frame it had reached. Running the instrument again
//     over frames it had already played gave every note in them twice and cut the ones held.
//     The first live block crossfades from what was rendered ahead (`handBackFade` frames),
//     since the plug-ins' state ran a little ahead. A change to the instrument itself is heard
//     once the replayed frames are used up. Fader, pan, sends, mute and solo stay on the audio
//     thread.
//   • Synced plug-ins read the song position from `HostClockBox`, which keeps one set of values
//     per rendering thread (`HostClockBox.Lane`), so a worker's plug-ins see the chunk's time.
//
// Realtime rules (CODE_GUIDE rule 1): the audio thread never allocates or locks here. It may
// spin for a worker only while that worker renders the chunk it needs.

// MARK: Changes to a track's front

/// A change to a track's front from the engine's mailbox (`ChannelNode.applyFrontChanges`).
enum FrontChange {
    case parameter(SlotNode, ParameterID, Double)
    case midiParameter(MidiProcessor, ParameterID, Double)
    case dryWet(SlotNode, Double)
    case bypass(SlotNode, Bool)
    case trim(Double)
    case regionGate(Bool)
    case console(ParameterID, Double, Bool)
    case testTone(enabled: Bool, increment: Double, level: Double)
    case articulation(Int)
}

/// One producer (the audio thread, from the mailbox), one consumer at a time (whichever thread
/// renders the track's front). Fixed size, no locks.
final class FrontChangeQueue {
    static let capacity = 256
    private let items: UnsafeMutablePointer<FrontChange?>
    /// Changes added / applied so far (they only grow).
    private let added = ManagedAtomic<Int>(0)
    private let applied = ManagedAtomic<Int>(0)
    /// A change came in since the track last looked: it must render live (render-ahead).
    private let wantsLive = ManagedAtomic<Bool>(false)

    init() {
        items = .allocate(capacity: FrontChangeQueue.capacity)
        items.initialize(repeating: nil, count: FrontChangeQueue.capacity)
    }

    deinit {
        items.deinitialize(count: FrontChangeQueue.capacity)
        items.deallocate()
    }

    /// The audio thread. false = full: the mailbox keeps the message for the next block.
    @inline(__always) func push(_ change: FrontChange) -> Bool {
        let a = added.load(ordering: .relaxed)
        guard a - applied.load(ordering: .acquiring) < FrontChangeQueue.capacity else { return false }
        items[a % FrontChangeQueue.capacity] = change      // an empty place: nothing is released here
        added.store(a + 1, ordering: .releasing)
        wantsLive.store(true, ordering: .releasing)
        return true
    }

    /// The thread rendering the front, before it does: true once after any change was added.
    @inline(__always) func takeLiveRequest() -> Bool {
        wantsLive.load(ordering: .relaxed) && wantsLive.exchange(false, ordering: .acquiring)
    }

    /// The thread rendering the front: every change waiting, oldest first. Each place is emptied
    /// here, so the references it held are let go on this thread.
    @inline(__always) func drain(_ body: (FrontChange) -> Void) {
        let from = applied.load(ordering: .relaxed)
        let to = added.load(ordering: .acquiring)
        guard from != to else { return }
        for i in from..<to {
            let k = i % FrontChangeQueue.capacity
            if let c = items[k] { body(c) }
            items[k] = nil
        }
        applied.store(to, ordering: .releasing)
    }
}

// MARK: The song position the workers render at

/// What the transport looks like now (the audio thread publishes it every block): enough for a
/// worker to work out the exact `HostTiming` of any frame ahead, cycle wraps included.
struct AheadTransport: Equatable {
    var sampleRate = 48_000.0
    var tempo = 120.0
    var recording = false
    var cycling = false
    var loopStartFrames: Int64 = 0
    var loopEndFrames: Int64 = 0
    var beatsPerBar = 4
    var recordFromBeat = 0.0
    var punchInBeat = -Double.infinity
    var punchOutBeat = Double.infinity
}

/// Where a chunk starts: the song frame, the engine's running clock, the transport run and lap.
struct AheadPosition: Equatable {
    var clock: Int64 = 0
    var frame: Int64 = 0
    var run: UInt32 = 0
    var lap: UInt32 = 0
}

// MARK: One track's ahead buffer

final class AheadTrack {
    /// Frames each ring holds (about 85 ms at 48 kHz): the lead plus the biggest chunk.
    static let capacity = 4096
    static let chunkCapacity = 128
    /// Frames the hand-back to live crossfades over (about 5 ms at 48 kHz).
    static let handBackFade = 256
    /// A track whose controls move stays live until they have been still this long.
    static let liveHoldSeconds = 1.0

    /// One rendered stretch and the time it was rendered for.
    struct Chunk {
        var at = AheadPosition()
        var frames = 0
        var tempo = 0.0
        var recording = false
    }

    private let ringL: UnsafeMutablePointer<Float>
    private let ringR: UnsafeMutablePointer<Float>
    /// The same frames before the track's plug-ins: what its instrument or regions made. A control
    /// change plays these into the live plug-ins instead of running the source over them again.
    private let sourceL: UnsafeMutablePointer<Float>
    private let sourceR: UnsafeMutablePointer<Float>
    /// The ring's frames are the source the plug-ins play live now (a control change took the
    /// track's plug-ins back while its source had already run ahead).
    private var replaying = false
    private let chunks: UnsafeMutablePointer<Chunk>
    /// What the ring held for the block a live change took the track back in (`fadePending`
    /// frames), faded into the live render (`blendHandBack`).
    private let fadeL: UnsafeMutablePointer<Float>
    private let fadeR: UnsafeMutablePointer<Float>
    private var fadePending = 0

    /// 0 live (the audio thread renders the front), 1 ahead (workers add chunks), 2 draining
    /// (no new chunks; the audio thread plays out what is there).
    private let mode = ManagedAtomic<Int>(0)
    /// A worker is rendering a chunk of this track.
    private let busy = ManagedAtomic<Bool>(false)
    /// Published by the worker (frames and chunks written so far; they only grow).
    private let writtenFrames = ManagedAtomic<Int>(0)
    private let writtenChunks = ManagedAtomic<Int>(0)
    /// Published by the audio thread (frames and chunks it has taken), for the worker's room check.
    private let takenFrames = ManagedAtomic<Int>(0)
    private let takenChunks = ManagedAtomic<Int>(0)
    /// Clock ticks the workers spent on this track, for DSP by Track.
    private let workerTicks = ManagedAtomic<Int>(0)

    // The audio thread's side (or the render worker running this track's front that block).
    private var readFrames = 0
    private var readChunks = 0
    private var readOffset = 0             // frames already taken from the head chunk
    private var cooldown = 0               // frames to wait before offering the track again
    // The worker's side, while the track is ahead (set by the audio thread at the hand-over).
    private var next = AheadPosition()

    init() {
        ringL = .allocate(capacity: AheadTrack.capacity)
        ringR = .allocate(capacity: AheadTrack.capacity)
        ringL.initialize(repeating: 0, count: AheadTrack.capacity)
        ringR.initialize(repeating: 0, count: AheadTrack.capacity)
        sourceL = .allocate(capacity: AheadTrack.capacity)
        sourceR = .allocate(capacity: AheadTrack.capacity)
        sourceL.initialize(repeating: 0, count: AheadTrack.capacity)
        sourceR.initialize(repeating: 0, count: AheadTrack.capacity)
        chunks = .allocate(capacity: AheadTrack.chunkCapacity)
        chunks.initialize(repeating: Chunk(), count: AheadTrack.chunkCapacity)
        fadeL = .allocate(capacity: AheadTrack.handBackFade)
        fadeR = .allocate(capacity: AheadTrack.handBackFade)
        fadeL.initialize(repeating: 0, count: AheadTrack.handBackFade)
        fadeR.initialize(repeating: 0, count: AheadTrack.handBackFade)
    }

    deinit {
        ringL.deallocate(); ringR.deallocate()
        sourceL.deallocate(); sourceR.deallocate()
        fadeL.deallocate(); fadeR.deallocate()
        chunks.deinitialize(count: AheadTrack.chunkCapacity)
        chunks.deallocate()
    }

    /// True while some of the track is rendered ahead or being rendered (tests and the engine).
    var isAhead: Bool { mode.load(ordering: .acquiring) != 0 }

    // MARK: The audio thread

    /// Fills the block from the ring as far as it holds the right frames, and returns how many
    /// it filled (the caller renders the rest: `replaySource` first, then live). `wanted`: the
    /// track may stay ahead; `liveNotes`: notes for it arrived this block, so it must render
    /// live now; `control`: one of its controls moved, so its plug-ins must render live now.
    func serve(into left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, args a: TrackBlockArgs,
               wanted: Bool, liveNotes: Bool, control: Bool) -> Int {
        fadePending = 0
        let m = mode.load(ordering: .acquiring)
        guard a.playing && !liveNotes && !RenderContext.offline else {
            // Stopped (nothing is ahead of a still playhead), played live or an offline render: drop
            // what is ahead.
            if liveNotes && a.playing && (m != 0 || replaying) { keepForFade(a) }
            release()
            return 0
        }
        if m == 0 { return 0 }
        if control {
            // The plug-ins go live this block; the source frames already made are replayed into them.
            keepForFade(a, keepRing: true)
            replaying = true
            return 0
        }
        // Not wanted any more (it became the played track, or the multi-core switch went off):
        // play out what is there, then live from exactly where the workers stopped.
        if m == 1 && !(wanted && a.aheadOn) { mode.store(2, ordering: .sequentiallyConsistent) }
        var done = 0
        var mismatch = false
        take(into: left, right, a, &done, &mismatch)
        if done < a.frames && !mismatch && busy.load(ordering: .acquiring) {
            // The chunk this block needs is being rendered: wait for that one only.
            waitForWorker()
            take(into: left, right, a, &done, &mismatch)
        }
        if done < a.frames {
            // Short, or the wrong time: no new chunks from here. What a chunk finished meanwhile
            // still plays; on the wrong time (a tempo change) the rest is dropped.
            takeBack()
            if !mismatch { take(into: left, right, a, &done, &mismatch) }
            if mismatch { discardRest() } else if readChunks != writtenChunks.load(ordering: .acquiring) { mode.store(2, ordering: .sequentiallyConsistent) }
            cooldown = Int(a.host.sampleRate / 4)
        } else if m == 2 && readChunks == writtenChunks.load(ordering: .acquiring) && !busy.load(ordering: .acquiring) {
            // Drained: live from the next block.
            takeBack()
            if readChunks != writtenChunks.load(ordering: .acquiring) { mode.store(2, ordering: .sequentiallyConsistent) }
        }
        return done
    }

    /// After a control change: the source frames the instrument or regions already made for this
    /// stretch of the block, into `left` / `right` (the track's front, before its plug-ins).
    /// Returns how many; 0 = none left, the source renders live from here (exactly where it had
    /// got to). Anything out of time (a locate, a cycle wrap, a tempo change) ends the replay.
    func replaySource(into left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, args a: TrackBlockArgs) -> Int {
        guard replaying else { return 0 }
        var done = 0, mismatch = false
        take(into: left, right, a, &done, &mismatch, source: true)
        if mismatch || readChunks == writtenChunks.load(ordering: .acquiring) {
            replaying = false
            discardRest()
        }
        return done
    }

    /// Takes the track back at once, dropping what was rendered ahead (a locate, play or stop,
    /// live notes, render-ahead switched off, an offline render).
    func release() {
        guard mode.load(ordering: .acquiring) != 0 || replaying else { return }
        replaying = false
        takeBack()
        discardRest()
    }

    /// A live change (a knob, a note) takes the track back this block: the ring's frames for the
    /// start of the block are kept to crossfade from. `keepRing` (a knob): the rings stay as they
    /// are, for `replaySource`; otherwise the rest is dropped.
    private func keepForFade(_ a: TrackBlockArgs, keepRing: Bool = false) {
        takeBack()
        let saved = (readFrames, readChunks, readOffset)
        var start = a
        start.frames = min(a.frames, AheadTrack.handBackFade)
        var done = 0, mismatch = false
        take(into: fadeL, fadeR, start, &done, &mismatch)
        if keepRing {
            (readFrames, readChunks, readOffset) = saved
            takenFrames.store(readFrames, ordering: .releasing)
            takenChunks.store(readChunks, ordering: .releasing)
        } else {
            discardRest()
        }
        fadePending = done
    }

    /// After the block was rendered live in `left` / `right`: the first frames fade from what was
    /// rendered ahead into the live render, so taking the track back never clicks.
    @inline(__always) func blendHandBack(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int) {
        let n = min(fadePending, frames)
        fadePending = 0
        guard n > 0 else { return }
        let step = 1 / Float(n + 1)
        for i in 0..<n {
            let g = Float(i + 1) * step
            left[i] = fadeL[i] + (left[i] - fadeL[i]) * g
            right[i] = fadeR[i] + (right[i] - fadeR[i]) * g
        }
    }

    /// A control on the track moved: it stays live (not offered to the workers) for `frames`.
    @inline(__always) func holdLive(frames: Int) { cooldown = max(cooldown, frames) }

    /// The audio thread: no new chunk starts from here, and the one in progress is finished.
    /// Sequentially consistent with the worker's claim (busy, then mode): one of the two sees the
    /// other, so no chunk starts after this without being waited for.
    @inline(__always) private func takeBack() {
        mode.store(0, ordering: .sequentiallyConsistent)
        waitForWorker()
    }

    /// After a block the track rendered live: hands it to the workers from the next frame on
    /// (one track per block, not right after it came back).
    func offerHandoff(after a: TrackBlockArgs, renderer: AheadRenderer) {
        if cooldown > 0 { cooldown -= a.frames; return }
        guard !replaying, mode.load(ordering: .acquiring) == 0, renderer.takeHandoff() else { return }
        discardRest()
        next = AheadPosition(clock: a.host.clock + Int64(a.frames), frame: a.host.frame + Int64(a.frames), run: a.host.run, lap: a.host.lap)
        mode.store(1, ordering: .releasing)
        renderer.kick()
    }

    /// DSP by Track: the workers' time on this track since the last call.
    @inline(__always) func takeWorkerTicks() -> UInt64 {
        UInt64(max(0, workerTicks.exchange(0, ordering: .relaxed)))
    }

    /// Copies ring frames that belong exactly where the block is (from `done` on) into it.
    /// `source`: from the source ring (before the plug-ins) instead of the finished sound.
    private func take(into left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ a: TrackBlockArgs,
                      _ done: inout Int, _ mismatch: inout Bool, source: Bool = false) {
        let written = writtenChunks.load(ordering: .acquiring)
        while done < a.frames && readChunks < written {
            let c = chunks[readChunks % AheadTrack.chunkCapacity]
            let clock = a.host.clock + Int64(done), frame = a.host.frame + Int64(done)
            guard c.at.run == a.host.run, c.at.lap == a.host.lap, c.tempo == a.host.tempo, c.recording == a.host.recording,
                  c.at.clock + Int64(readOffset) == clock, c.at.frame + Int64(readOffset) == frame else {
                mismatch = true
                return
            }
            let n = min(a.frames - done, c.frames - readOffset)
            copyOut(from: readFrames, count: n, ringL: source ? sourceL : ringL, ringR: source ? sourceR : ringR,
                    into: left + done, right + done)
            done += n
            readFrames += n
            readOffset += n
            if readOffset == c.frames { readChunks += 1; readOffset = 0 }
        }
        takenFrames.store(readFrames, ordering: .releasing)
        takenChunks.store(readChunks, ordering: .releasing)
    }

    private func copyOut(from start: Int, count n: Int, ringL: UnsafeMutablePointer<Float>, ringR: UnsafeMutablePointer<Float>,
                         into l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>) {
        let at = start % AheadTrack.capacity
        let first = min(n, AheadTrack.capacity - at)
        l.update(from: ringL + at, count: first); r.update(from: ringR + at, count: first)
        if first < n {
            (l + first).update(from: ringL, count: n - first); (r + first).update(from: ringR, count: n - first)
        }
    }

    /// The audio thread, with no worker on the track: the ring is emptied.
    private func discardRest() {
        readFrames = writtenFrames.load(ordering: .acquiring)
        readChunks = writtenChunks.load(ordering: .acquiring)
        readOffset = 0
        takenFrames.store(readFrames, ordering: .releasing)
        takenChunks.store(readChunks, ordering: .releasing)
    }

    @inline(__always) private func waitForWorker() {
        var spins = 0
        while busy.load(ordering: .sequentiallyConsistent) {
            spins += 1
            if spins & 1023 == 0 { sched_yield() }
        }
    }

    // MARK: A worker

    /// Frames rendered ahead and not yet played.
    @inline(__always) private var lead: Int { writtenFrames.load(ordering: .relaxed) - takenFrames.load(ordering: .acquiring) }

    /// Less than two buffers in hand (just handed over): small chunks until it has caught up.
    @inline(__always) func isShort(buffer: Int) -> Bool { lead < 2 * buffer }

    /// Claims the track for one chunk when it is ahead and under `leadFrames`. The caller must
    /// call `finishChunk` (or `abandonChunk`) after.
    func claimChunk(leadFrames: Int) -> Bool {
        guard mode.load(ordering: .acquiring) == 1, lead < leadFrames,
              writtenChunks.load(ordering: .relaxed) - takenChunks.load(ordering: .acquiring) < AheadTrack.chunkCapacity else { return false }
        guard busy.compareExchange(expected: false, desired: true, ordering: .sequentiallyConsistent).exchanged else { return false }
        // The audio thread may have taken it back between the two looks.
        if mode.load(ordering: .sequentiallyConsistent) != 1 { busy.store(false, ordering: .releasing); return false }
        return true
    }

    /// The claimed chunk: where it starts (after a cycle wrap the worker applies) and how long it
    /// may be (`want` frames, cut at the cycle end and to the room left in the ring).
    func plan(want: Int, transport t: AheadTransport) -> (at: AheadPosition, frames: Int) {
        var at = next
        if t.cycling && t.loopEndFrames > t.loopStartFrames && at.frame >= t.loopEndFrames {
            at.frame = t.loopStartFrames + (at.frame - t.loopEndFrames) % (t.loopEndFrames - t.loopStartFrames)
            at.lap &+= 1
        }
        var n = min(want, AheadTrack.capacity - lead)
        if t.cycling && t.loopEndFrames > t.loopStartFrames && at.frame < t.loopEndFrames {
            n = min(n, Int(t.loopEndFrames - at.frame))
        }
        return (at, max(0, n))
    }

    /// The claimed chunk is rendered in `l` / `r` (its source, before the plug-ins, in `sl` /
    /// `sr`): it goes into the rings and is published.
    func finishChunk(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, source sl: UnsafePointer<Float>, _ sr: UnsafePointer<Float>,
                     at: AheadPosition, frames n: Int, transport t: AheadTransport, ticks: UInt64) {
        let w = writtenFrames.load(ordering: .relaxed)
        let pos = w % AheadTrack.capacity
        let first = min(n, AheadTrack.capacity - pos)
        func write(_ into: UnsafeMutablePointer<Float>, _ from: UnsafePointer<Float>) {
            (into + pos).update(from: from, count: first)
            if first < n { into.update(from: from + first, count: n - first) }
        }
        write(ringL, l); write(ringR, r); write(sourceL, sl); write(sourceR, sr)
        let c = writtenChunks.load(ordering: .relaxed)
        chunks[c % AheadTrack.chunkCapacity] = Chunk(at: at, frames: n, tempo: t.tempo, recording: t.recording)
        next = AheadPosition(clock: at.clock + Int64(n), frame: at.frame + Int64(n), run: at.run, lap: at.lap)
        writtenFrames.store(w + n, ordering: .releasing)
        writtenChunks.store(c + 1, ordering: .releasing)
        workerTicks.wrappingIncrement(by: Int(truncatingIfNeeded: ticks), ordering: .relaxed)
        busy.store(false, ordering: .releasing)
    }

    /// The claimed chunk was not rendered (no room, or nothing to render).
    func abandonChunk() { busy.store(false, ordering: .releasing) }
}

// MARK: The workers

final class AheadRenderer {
    /// Frames rendered ahead of the playhead per track (at least about 40 ms, or four buffers).
    private let leadFrames = ManagedAtomic<Int>(2048)
    /// The chunk the workers render once a track has a buffer's worth in hand.
    static let bigChunk = 1024
    private let bufferFrames = ManagedAtomic<Int>(256)

    let workerCount: Int
    /// Clock ticks all workers spent rendering since the audio thread last took them: the
    /// multi-core switch counts them as the mix's work (left out, the mix looked light as soon
    /// as the tracks went ahead, the switch went off, every track came back live, and on again).
    private let workTicks = ManagedAtomic<Int>(0)
    private let wake = DispatchSemaphore(value: 0)
    private let alive = ManagedAtomic<Bool>(true)
    /// One track handed over per block (the first chunk of each must be ready a buffer later).
    private let handoffFree = ManagedAtomic<Bool>(true)
    /// The snapshot the workers render from (its address; 0 = none) and, per worker, the one it is
    /// using right now, so the main thread never frees a snapshot under a worker.
    private let snapshotBits = ManagedAtomic<Int>(0)
    private let inUse: [ManagedAtomic<Int>]
    /// The transport, double-buffered behind a version (the audio thread writes it only when it
    /// changes; a worker that reads it while it changes reads again).
    private var transports = [AheadTransport](repeating: AheadTransport(), count: 2)
    private let transportVersion = ManagedAtomic<Int>(0)
    private var lastTransport = AheadTransport()
    let clock: HostClockBox
    private var threads: [Thread] = []
    #if canImport(Darwin)
    private let portsLock = NSLock()
    private var ports: [mach_port_t] = []
    private var chunkSeconds = Double(AheadRenderer.bigChunk) / 48_000
    #endif

    /// Main thread. `workers` nil = the device's cores − 1, at most 4 (and at most the host
    /// clock's lanes − 1).
    init(clock: HostClockBox, workers: Int? = nil) {
        self.clock = clock
        let cores = ProcessInfo.processInfo.activeProcessorCount
        workerCount = max(1, min(4, HostClockBox.laneCount - 1, workers ?? (cores - 1)))
        inUse = (0..<workerCount).map { _ in ManagedAtomic<Int>(0) }
        #if canImport(Darwin)
        RealtimeCalls.prepare()
        #endif
        for k in 0..<workerCount {
            let t = Thread { self.workerLoop(index: k) }
            t.name = "DAWBREAKER ahead \(k + 1)"
            t.qualityOfService = .userInteractive
            t.stackSize = 512 * 1024
            threads.append(t)
            t.start()
        }
    }

    /// Main thread. Ends the workers (each finishes its chunk first).
    func stop() {
        guard alive.exchange(false, ordering: .acquiringAndReleasing) else { return }
        for _ in threads { wake.signal() }
    }

    /// Main thread. The device buffer: the lead is at least four of them (and 2,048 frames).
    func setBuffer(frames: Int, seconds: Double) {
        let f = max(16, min(frames, 2048))
        bufferFrames.store(f, ordering: .relaxed)
        leadFrames.store(min(AheadTrack.capacity - AheadRenderer.bigChunk, max(2048, 4 * f)), ordering: .relaxed)
        #if canImport(Darwin)
        guard seconds > 0 else { return }
        let chunk = seconds * Double(max(f, AheadRenderer.bigChunk)) / Double(max(1, frames))
        portsLock.lock()
        guard abs(chunk - chunkSeconds) > 1e-6 else { portsLock.unlock(); return }
        chunkSeconds = chunk
        let all = ports
        portsLock.unlock()
        for p in all { AheadRenderer.schedule(port: p, chunkSeconds: chunk) }
        #endif
    }

    #if canImport(Darwin)
    /// The workers' scheduling: realtime, but on the chunk's period, not the device buffer's.
    /// They have the whole lead (~40 ms) to finish a chunk, so the audio thread and the live
    /// render workers (deadline: one buffer) always go first, and a big chunk never runs past a
    /// buffer-sized time budget (the system demotes a realtime thread that overruns its budget,
    /// and a demoted worker is what left the audio thread waiting). They don't join the device's
    /// workgroup either: that is for threads that must finish inside each buffer.
    static func schedule(port: mach_port_t, chunkSeconds: Double) {
        RenderWorkers.makeRealtime(port: port, periodSeconds: chunkSeconds, computationShare: 0.5)
    }
    #endif

    // MARK: The audio thread

    /// The snapshot the audio thread plays from now on. Called before the old one is parked for
    /// the main thread to free.
    func publish(_ snapshot: GraphSnapshot?) {
        let bits = snapshot.map { Int(bitPattern: Unmanaged.passUnretained($0).toOpaque()) } ?? 0
        snapshotBits.store(bits, ordering: .sequentiallyConsistent)
    }

    /// Every block: the transport as it is now.
    func setTransport(_ t: AheadTransport) {
        guard t != lastTransport else { return }
        lastTransport = t
        let v = transportVersion.load(ordering: .relaxed)
        transportVersion.store(v + 1, ordering: .releasing)          // odd: being written
        transports[(v / 2 + 1) % 2] = t
        transportVersion.store(v + 2, ordering: .releasing)
    }

    /// The start of every block: one more track may be handed over, and the workers top up.
    func beginBlock(tracks: Int) {
        handoffFree.store(true, ordering: .relaxed)
        for _ in 0..<min(workerCount, tracks) { wake.signal() }
    }

    /// The audio thread, once a buffer: the workers' rendering time since the last call.
    @inline(__always) func takeWorkTicks() -> UInt64 {
        UInt64(max(0, workTicks.exchange(0, ordering: .relaxed)))
    }

    @inline(__always) func takeHandoff() -> Bool {
        handoffFree.exchange(false, ordering: .acquiringAndReleasing)
    }

    /// A track was just handed over: a worker starts on it now.
    @inline(__always) func kick() { wake.signal() }

    // MARK: The main thread

    /// True while a worker is rendering from `snapshot` (it must not be freed yet).
    func isInUse(_ snapshot: GraphSnapshot) -> Bool {
        let bits = Int(bitPattern: Unmanaged.passUnretained(snapshot).toOpaque())
        if snapshotBits.load(ordering: .sequentiallyConsistent) == bits { return true }
        for u in inUse where u.load(ordering: .sequentiallyConsistent) == bits { return true }
        return false
    }

    // MARK: A worker

    private func readTransport() -> AheadTransport {
        while true {
            let v = transportVersion.load(ordering: .acquiring)
            if v & 1 != 0 { continue }
            let t = transports[(v / 2) % 2]
            if transportVersion.load(ordering: .acquiring) == v { return t }
        }
    }

    private func workerLoop(index: Int) {
        #if canImport(Darwin)
        let port = pthread_mach_thread_np(pthread_self())
        portsLock.lock()
        ports.append(port)
        let seconds = chunkSeconds
        portsLock.unlock()
        AheadRenderer.schedule(port: port, chunkSeconds: seconds)
        #endif
        HostClockBox.Lane.adopt(index + 1)
        let scratch = RenderScratch()
        let chunkL = UnsafeMutablePointer<Float>.allocate(capacity: AheadRenderer.bigChunk * 4)
        let chunkR = UnsafeMutablePointer<Float>.allocate(capacity: AheadRenderer.bigChunk * 4)
        let sourceL = UnsafeMutablePointer<Float>.allocate(capacity: AheadRenderer.bigChunk * 4)
        let sourceR = UnsafeMutablePointer<Float>.allocate(capacity: AheadRenderer.bigChunk * 4)
        let silence = UnsafeMutablePointer<Float>.allocate(capacity: AheadRenderer.bigChunk * 4)
        silence.initialize(repeating: 0, count: AheadRenderer.bigChunk * 4)
        let noMIDI = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
        noMIDI.initialize(to: AUv3Unit.MIDIEventBytes())
        defer {
            chunkL.deallocate(); chunkR.deallocate(); sourceL.deallocate(); sourceR.deallocate()
            silence.deallocate(); noMIDI.deallocate()
        }
        while true {
            wake.wait()
            guard alive.load(ordering: .acquiring) else { return }
            DenormalGuard.flushToZero()
            while alive.load(ordering: .relaxed)
                    && renderPass(index: index, scratch: scratch, chunkL, chunkR, source: sourceL, sourceR,
                                  silence: silence, noMIDI: noMIDI) {}
        }
    }

    /// One pass over the tracks rendering ahead: at most one chunk each. false = nothing to do.
    private func renderPass(index: Int, scratch: RenderScratch, _ chunkL: UnsafeMutablePointer<Float>, _ chunkR: UnsafeMutablePointer<Float>,
                            source sourceL: UnsafeMutablePointer<Float>, _ sourceR: UnsafeMutablePointer<Float>,
                            silence: UnsafeMutablePointer<Float>, noMIDI: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>) -> Bool {
        let bits = snapshotBits.load(ordering: .sequentiallyConsistent)
        guard bits != 0 else { return false }
        inUse[index].store(bits, ordering: .sequentiallyConsistent)
        defer { inUse[index].store(0, ordering: .sequentiallyConsistent) }
        // Swapped meanwhile: the old one may be on its way out; look again from the new one.
        guard snapshotBits.load(ordering: .sequentiallyConsistent) == bits,
              let raw = UnsafeRawPointer(bitPattern: bits) else { return true }
        let snap = Unmanaged<GraphSnapshot>.fromOpaque(raw).takeUnretainedValue()
        let lead = leadFrames.load(ordering: .relaxed)
        let buffer = bufferFrames.load(ordering: .relaxed)
        var worked = false
        for ti in snap.aheadTracks {
            guard let track = snap.tracks[ti].ahead, track.claimChunk(leadFrames: lead) else { continue }
            let t = readTransport()
            // Automated tracks keep the live buffer's size, so their lanes move as often as live.
            let small = track.isShort(buffer: buffer) || snap.tracks[ti].automation != nil
            let want = min(AheadRenderer.bigChunk * 4, snap.maximumFrames, small ? buffer : max(buffer, AheadRenderer.bigChunk))
            let (at, n) = track.plan(want: want, transport: t)
            guard n > 0 else { track.abandonChunk(); continue }
            let started = DSPClock.now()
            let beat = Double(at.frame) / t.sampleRate * t.tempo / 60
            let beatsPerFrame = t.tempo / (max(t.sampleRate, 1) * 60)
            clock.set(HostClockBox.Values(tempo: t.tempo, beat: beat, playing: true, recording: t.recording, cycling: t.cycling,
                                          cycleStartBeat: Double(t.loopStartFrames) * beatsPerFrame,
                                          cycleEndBeat: Double(t.loopEndFrames) * beatsPerFrame,
                                          beatsPerBar: Double(t.beatsPerBar), sampleRate: t.sampleRate, run: at.run, lap: at.lap),
                      lane: index + 1)
            let host = HostTiming(tempo: t.tempo, beat: beat, playing: true, recording: t.recording, sampleRate: t.sampleRate, valid: true,
                                  recordFromBeat: t.recordFromBeat, frame: at.frame, clock: at.clock, run: at.run, lap: at.lap,
                                  punchInBeat: t.punchInBeat, punchOutBeat: t.punchOutBeat, liveShiftBeats: 0)
            let args = TrackBlockArgs(frames: n, playing: true, host: host, positionFrames: at.frame, midi: noMIDI, midiCount: 0,
                                      midiTarget: nil, inputL: silence, inputR: silence, capture: nil, monitorInput: false, aheadOn: true)
            let node = snap.tracks[ti].node
            node.renderFront(into: chunkL, chunkR)
            snap.renderFrontAhead(ti, args, scratch: scratch, sourceL: sourceL, sourceR: sourceR)
            node.renderFrontHome()
            let ticks = DSPClock.now() &- started
            track.finishChunk(chunkL, chunkR, source: sourceL, sourceR, at: at, frames: n, transport: t, ticks: ticks)
            workTicks.wrappingIncrement(by: Int(truncatingIfNeeded: ticks), ordering: .relaxed)
            worked = true
        }
        return worked
    }
}
