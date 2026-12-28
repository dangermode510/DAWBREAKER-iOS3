// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The DAW's own MIDI track player
//
// One per MIDI track, carried from snapshot to snapshot (keyed by track ID, like ChannelNode).
// Each block it turns the track's regions into MIDI with sample offsets, folds in live input
// (MIDI keyboards, the typing keyboard, the Play Surface) through Scale Lock, records live
// notes while the transport records, and hands everything to the track's MIDI FX / instrument.
// Nothing here allocates on the audio thread: the plan is an immutable array built on the main
// thread and swapped in with the snapshot; the rings are fixed-size.

/// The DAW's clock as the players and stock instruments see it, per block.
struct HostTiming {
    var tempo: Double = 0
    var beat: Double = 0          // quarter notes from the song start, at the block's first frame
    var playing = false
    var recording = false
    var sampleRate: Double = 48000
    var valid = false
    /// Notes before this beat (the count-in) are not recorded.
    var recordFromBeat: Double = 0
    /// The block's first sample frame on the song timeline. Exact (an integer), so the player
    /// can tell a seek or loop wrap from ordinary playback without comparing fractional beats.
    var frame: Int64 = 0
    /// The engine's running frame clock at the block's first frame (counts while stopped too)
    /// and the transport run (changes on play / stop / locate): Flashback Capture's timing.
    var clock: Int64 = 0
    var run: UInt32 = 0
    /// Bumped on every cycle wrap: Flashback Capture makes each cycle pass its own take.
    var lap: UInt32 = 0
    /// Label Punch: live notes are recorded only in [punchInBeat, punchOutBeat) (−∞ … ∞ when off).
    var punchInBeat: Double = -Double.infinity
    var punchOutBeat: Double = Double.infinity
    /// Plug-in delay compensation: the mix is heard this many beats late, so live notes (played
    /// along with it) are recorded and captured this much earlier.
    var liveShiftBeats: Double = 0
    /// The output route and buffer heard by a performer. Only an external or on-screen key
    /// needs this shift; MIDI forwarded from another track is already on the song clock.
    var midiInputShiftBeats: Double = 0

    /// The audio graph's per-source capture clock. Low Latency Mode determines the
    /// track's *audio* delay path, not whether a person is playing to the audible mix.
    /// Even a normal (compensated) instrument needs the input/output compensation for
    /// the keyboard that actually targets it. Other project sources keep the existing
    /// live-vs-project behavior; internal MIDI clears the hardware shift in playLive.
    @inline(__always) func captureTiming(livePath: Bool, externalInput: Bool) -> HostTiming {
        guard !livePath && !externalInput else { return self }
        var timing = self
        timing.liveShiftBeats = 0
        timing.midiInputShiftBeats = 0
        return timing
    }
}

/// AUv3 MIDI events are scheduled against the same absolute sample clock as the next render.
/// The Immediate sentinel cannot be used as an arithmetic origin for offsets.
enum MIDIEventClock {
    @inline(__always) static func eventTime(blockStart: Double, offset: Int) -> Int64 {
        Int64(blockStart) + Int64(max(0, offset))
    }
}

/// A bounded in-place order for one render block. MIDI FX and AUv3 instruments need the
/// actual sample order when live keys and clip notes land in the same buffer.
enum MIDIEventOrdering {
    @inline(__always) private static func priority(_ event: AUv3Unit.MIDIEventBytes) -> Int {
        let kind = event.b0 & 0xF0
        if kind == 0x80 || (kind == 0x90 && event.b2 == 0) { return 0 }
        if kind == 0x90 { return 2 }
        return 1
    }

    @inline(__always) private static func before(_ lhs: AUv3Unit.MIDIEventBytes, _ rhs: AUv3Unit.MIDIEventBytes) -> Bool {
        lhs.sampleOffset < rhs.sampleOffset ||
        (lhs.sampleOffset == rhs.sampleOffset && priority(lhs) < priority(rhs))
    }

    @inline(__always) static func needsOrdering(_ events: UnsafePointer<AUv3Unit.MIDIEventBytes>, count: Int) -> Bool {
        guard count > 1 else { return false }
        for i in 1..<count where before(events[i], events[i - 1]) { return true }
        return false
    }

    @inline(__always) static func order(_ events: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, count: Int) {
        guard count > 1, needsOrdering(UnsafePointer(events), count: count) else { return }
        // Usually only one live key is out of place, so insertion moves just that event.
        // The buffer is preallocated; this function neither allocates nor takes a lock.
        for i in 1..<count {
            let event = events[i]
            var j = i
            while j > 0 && before(event, events[j - 1]) {
                events[j] = events[j - 1]
                j -= 1
            }
            events[j] = event
        }
    }
}

/// Every note-on and note-off of a track's regions, in song beats, sorted, and their recorded
/// controller data (Model/MidiControls.swift). Immutable once built.
final class MidiPlan {
    struct Event {
        let beat: Double
        let pitch: UInt8
        let velocity: UInt8      // 0 = note off
        /// How often a note-on plays, percent (the step sequencer's CHANCE); 100 = always.
        var chance: UInt8 = 100
        var every: UInt8 = 1
        var phase: UInt8 = 0
        /// The matching note-on beat. Playback reference-counts overlapping notes of one
        /// pitch; this pairs a note-off with the note it ends.
        var noteStartBeat: Double = 0
        /// MIDI channel 0–15 (the step sequencer's per-step / row / pattern channel; 0 = channel 1).
        var channel: UInt8 = 0

        func plays(on lap: UInt32) -> Bool { every <= 1 || lap % UInt32(every) == UInt32(phase) }
    }
    let events: [Event]
    /// Recorded controllers (sustain, wheels, bend, pressure) as channel messages, sorted by beat.
    struct Control {
        let beat: Double
        let b0: UInt8, b1: UInt8, b2: UInt8
        /// Index into the chase table (`MidiTrackPlayer.chase`): 0–119 CCs, 120 bend, 121 pressure.
        let slot: UInt8
    }
    let controls: [Control]
    /// Every chase slot the controls use (the player only chases these on a jump).
    let controlSlots: [UInt8]

    init(events: [Event], controls: [Control] = []) {
        self.events = events.sorted { $0.beat < $1.beat || ($0.beat == $1.beat && $0.velocity < $1.velocity) }
        // Stable: window-end resets added after a window's own controls keep that order.
        self.controls = controls.enumerated().sorted { $0.element.beat < $1.element.beat || ($0.element.beat == $1.element.beat && $0.offset < $1.offset) }.map(\.element)
        controlSlots = Array(Set(controls.map(\.slot))).sorted()
    }

    static let empty = MidiPlan(events: [])

    static func slot(_ controller: Int) -> UInt8 {
        controller == MidiControl.pitchBend ? 120 : (controller == MidiControl.pressure ? 121 : UInt8(max(0, min(119, controller))))
    }

    /// Main thread. Regions → events. A looped region repeats its first `loopLengthBeats` of
    /// content to fill its length; every note is clipped to the region it sits in.
    /// `shape`: the track's Inspector playback parameters (Model/TrackPlayback.swift): notes a
    /// limit keeps out are left out, the rest transposed and offset, everything moved by Delay.
    /// `follow`: Follow Chords (Model/ChordFollow.swift): each note as played moved to fit the
    /// chord at its start (after the shape's transposition).
    static func build(regions: [Region], shape: MidiShape = .neutral, follow: ChordFollowMap? = nil) -> MidiPlan {
        var events: [Event] = []
        var controls: [Control] = []
        let delay = shape.delayBeats
        // Beats on a 1e-9 grid: a note cut in two with Scissors ends where the next piece starts,
        // but start + length can land a hair past the cut in floating point. Unrounded, that
        // note-off sorted after the next piece's note-on and silenced it. Rounded, the two share
        // one beat and the note-off goes first, so every piece retriggers.
        func q(_ b: Double) -> Double { (max(0, b + delay) * 1e9).rounded() / 1e9 }
        for r in regions where r.kind == .midi && !r.muted {
            // The region's own Quantize / playback rows (Model/RegionQuantize.swift) and Delay.
            let played = MidiNote.performed(r.playbackNotes), regionDelay = r.params.delayBeats
            let period = r.looped ? max(r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats, Region.minimumLengthBeats) : .infinity
            var repetition: UInt = 0
            var repeatStart = 0.0
            while repeatStart < r.lengthBeats {
                let windowEnd = min(period, r.lengthBeats - repeatStart)     // content beats visible in this repeat
                for n in played where !n.isMuted {     // a muted note (Ctrl-M in the roll) never plays
                    let s = n.startBeats - r.offsetBeats
                    guard s >= 0, s < windowEnd else { continue }
                    let e = min(n.endBeats - r.offsetBeats, windowEnd)
                    guard e > s else { continue }
                    // Swing (the step sequencer's SWING) moves the off 16ths late as they play.
                    let on = q(GrooveSwing.warp(r.startBeats + repeatStart + s, amount: r.swing, step: r.swingStep) + regionDelay)
                    let off = q(GrooveSwing.warp(r.startBeats + repeatStart + e, amount: r.swing, step: r.swingStep) + regionDelay)
                    let chance = n.chance.map { UInt8(max(0, min(100, ($0 * 100).rounded()))) } ?? 100
                    guard var played = shape.note(pitch: max(0, min(127, n.pitch)), velocity: max(1, min(127, n.velocity))) else { continue }
                    if let follow { played.pitch = follow.pitch(played.pitch, at: r.startBeats + repeatStart + s) }
                    let every = max(n.repeatEvery ?? 1, 1)
                    let pass = min(max(1, n.repeatPass ?? 1), every) - 1
                    let phase = UInt8((UInt(pass) + UInt(every) - repetition % UInt(every)) % UInt(every))
                    let channel = UInt8(max(0, min(15, Int(n.channel ?? 1) - 1)))
                    events.append(Event(beat: on, pitch: UInt8(played.pitch), velocity: UInt8(played.velocity), chance: chance, every: every, phase: phase, noteStartBeat: on, channel: channel))
                    events.append(Event(beat: off, pitch: UInt8(played.pitch), velocity: 0, every: every, phase: phase, noteStartBeat: on, channel: channel))
                }
                if !r.controls.isEmpty {
                    MidiControls.window(r.controls, offset: r.offsetBeats, windowEnd: windowEnd, base: r.startBeats + repeatStart + regionDelay) { beat, c in
                        let (b0, b1, b2) = c.bytes
                        controls.append(Control(beat: q(beat), b0: b0, b1: b1, b2: b2, slot: slot(c.controller)))
                    }
                }
                if period == .infinity { break }
                repetition += 1
                repeatStart += period
            }
        }
        return MidiPlan(events: events, controls: controls)
    }
}

/// Fixed-size single-producer / single-consumer ring of beat-stamped MIDI, audio → main
/// (recording) and main → audio (nothing yet; live keys go through the MIDI input ring).
final class BeatEventRing {
    struct Item { var beat: Double = 0; var status: UInt8 = 0; var data1: UInt8 = 0; var data2: UInt8 = 0 }
    private var items: [Item]
    private var head = 0, tail = 0
    private let capacity: Int
    private let lock = RealtimeLock()

    init(capacity: Int = 2048) {
        self.capacity = capacity
        items = Array(repeating: Item(), count: capacity)
    }

    /// Audio thread: try-lock, drop on contention or full (recording never blocks audio).
    @inline(__always) func push(beat: Double, status: UInt8, data1: UInt8, data2: UInt8) {
        guard lock.tryLock() else { return }
        let next = (tail + 1) % capacity
        if next != head {
            items[tail] = Item(beat: beat, status: status, data1: data1, data2: data2)
            tail = next
        }
        lock.unlock()
    }

    /// Main thread.
    func drain(_ body: (Item) -> Void) {
        lock.lock()
        while head != tail {
            body(items[head])
            head = (head + 1) % capacity
        }
        lock.unlock()
    }
}

/// Fixed-size ring of piano roll auditions, main → audio (Nov 6). The piano roll plays
/// a note it moves, transposes, draws or stamps on THAT note's track, straight to the instrument:
/// not through the MIDI input ring (which goes to the armed / selected track, through Scale Lock,
/// and into recording and Flashback Capture), so a dragged chord is heard at the pitches it lands
/// on even when another track is armed or Scale Lock maps / rejects keys. Main pushes under the
/// lock (a dropped note-off would hang a note); the audio thread only try-locks and picks the
/// events up next block if it can't get it.
final class AuditionRing {
    struct Item { var pitch: UInt8 = 0; var velocity: UInt8 = 0 }    // velocity 0 = note off
    private var items: [Item]
    private var head = 0, count = 0
    private let capacity: Int
    private let lock = RealtimeLock()

    init(capacity: Int = 256) {
        self.capacity = capacity
        items = Array(repeating: Item(), count: capacity)
    }

    /// Main thread.
    func push(pitch: Int, velocity: Int) {
        let item = Item(pitch: UInt8(max(0, min(127, pitch))), velocity: UInt8(max(0, min(127, velocity))))
        lock.withLock {
            guard count < capacity else { return }
            items[(head + count) % capacity] = item
            count += 1
        }
    }

    /// Audio thread: try-lock; at most `limit` events (the rest wait for the next block).
    @inline(__always) func drain(limit: Int, _ body: (Item) -> Void) {
        guard lock.tryLock() else { return }
        var n = 0
        while count > 0 && n < limit {
            body(items[head])
            head = (head + 1) % capacity
            count -= 1
            n += 1
        }
        lock.unlock()
    }
}

/// A MIDI file the Library plays on a track's instrument (Library › MIDI Files › Play): every
/// note-on and note-off in beats from the file's start, in [0, `lengthBeats`), sorted with
/// note-offs before note-ons on the same beat, so a note that ends where the loop starts again
/// releases before the next one sounds. Immutable once built (main thread).
final class MIDIPreviewClip {
    struct Event: Equatable {
        let beat: Double
        let pitch: UInt8
        let velocity: UInt8      // 0 = note off
    }
    let events: [Event]
    /// The loop: the file's length rounded up to whole bars.
    let lengthBeats: Double

    /// `notes`: (pitch, start, length, velocity) in beats. A note past the loop end is cut there;
    /// its note-off lands on beat 0 of the next pass (before that pass's note-ons).
    init(notes: [(pitch: Int, start: Double, length: Double, velocity: Int)], lengthBeats: Double) {
        let length = max(lengthBeats, 1)
        func q(_ b: Double) -> Double { (b * 1e9).rounded() / 1e9 }
        var out: [Event] = []
        out.reserveCapacity(notes.count * 2)
        for n in notes {
            let s = q(n.start)
            guard s >= 0, s < length, n.length > 0 else { continue }
            let e = q(min(n.start + n.length, length))
            let pitch = UInt8(max(0, min(127, n.pitch)))
            out.append(Event(beat: s, pitch: pitch, velocity: UInt8(max(1, min(127, n.velocity)))))
            out.append(Event(beat: e >= length ? 0 : e, pitch: pitch, velocity: 0))
        }
        events = out.sorted { $0.beat < $1.beat || ($0.beat == $1.beat && $0.velocity < $1.velocity) }
        self.lengthBeats = length
    }
}

/// Hands a `MIDIPreviewClip` to a track's player (main → whichever thread renders the track).
/// The main thread keeps every clip the player could still be reading alive, so a clip is never
/// released on the audio thread; the audio thread only try-locks, and picks a change up next
/// block if it can't get the lock.
final class MIDIPreviewSlot {
    private let lock = RealtimeLock()
    /// Main thread: what the player should play next (nil = stop), and whether that is news.
    private var pending: MIDIPreviewClip? = nil
    private var hasNews = false
    /// The clip the player took last (written by the render thread under the lock).
    private var taken: ObjectIdentifier? = nil
    /// Main thread: every clip handed over that the player could still be holding.
    private var kept: [MIDIPreviewClip] = []

    /// Main thread. Play `clip` from its start (nil stops it).
    func set(_ clip: MIDIPreviewClip?) {
        lock.withLock {
            pending = clip
            hasNews = true
            if let clip, !kept.contains(where: { $0 === clip }) { kept.append(clip) }
            // A clip neither waiting nor being played can't be picked up any more: let it go here.
            kept.removeAll { $0 !== pending && ObjectIdentifier($0) != taken }
        }
    }

    /// Render thread. A new clip (or a stop) since the last call: `body` gets it, unretained
    /// past the call (the main thread keeps it alive while it is the one taken).
    @inline(__always) func take(_ body: (MIDIPreviewClip?) -> Void) {
        guard lock.tryLock() else { return }
        if hasNews {
            hasNews = false
            taken = pending.map(ObjectIdentifier.init)
            body(pending)
        }
        lock.unlock()
    }
}

final class MidiTrackPlayer {
    /// Swapped with the snapshot (main thread writes before the snapshot is handed over).
    var plan: MidiPlan = .empty
    var scaleMask: UInt16 = 0           // 0 = Scale Lock off
    /// Scale Lock's root and options (Play Surface › Scale Lock box). Each is a whole-word
    /// write read the next block; together with the mask they drive `MusicScale.liveNote`.
    var scaleRoot = 0
    var mapToWhites = false
    var rejectOut = false
    /// Track Inspector › MIDI Input / MIDI In Channel: the live input this track takes
    /// (Model/MIDIInputRouting.swift). Written at graph build, read next block.
    var inputFilter = MIDIInputFilter.all
    /// Track Inspector › Transpose, Velocity, Key / Velocity Limit, No Reset (Model/TrackPlayback.swift):
    /// the keys played live and the piano roll's auditions sound through it (the plan was shaped
    /// when it was built). Written at graph build, read next block.
    var shape = MidiShape.neutral
    /// Settings › App › Recording › Chase Notes (default on). On a start or locate, every
    /// note still held at the playhead is played again. Off keeps the 50 ms early window.
    /// Written at graph build, read on the next jump.
    var chaseNotes = true
    let recordRing = BeatEventRing()
    /// Flashback Capture: live notes played while no take records them (Engine/Flashback.swift).
    let flashback = FlashbackMIDIRing()

    private var cursor = 0
    /// The next recorded controller in `plan.controls`.
    private var controlCursor = 0
    /// What the plan's controls left set: the pedal down, the bend off centre, pressure on
    /// (stop / locate puts them back so a pedal never hangs).
    private var planPedalDown = false
    private var planBendOff = false
    private var planPressureOn = false
    /// Chase scratch: which slots were found walking back from the playhead (never reallocated).
    private var chaseFound = [Bool](repeating: false, count: 122)
    private var lastPlan: ObjectIdentifier? = nil
    /// The frame where the previous block ended (Int64.min = none). Continuity is checked in
    /// whole frames: the old beat comparison failed on rounding in about a third of all
    /// blocks, and every failure released the sounding notes (recorded notes cut short).
    private var lastBlockEndFrame = Int64.min
    /// The beat, transport run and cycle lap where the previous block ended.
    private var lastBlockEndBeat = 0.0
    private var lastRun: UInt32 = 0
    private var lastLap: UInt32 = 0
    /// A block that starts at most this many frames from where the last one ended, in the same
    /// run and lap, carries on (no seek, held notes ring on): the external clock lock moves the
    /// playhead a few samples at a time (ClockLock.maxNudgeFrames, Model/ClockSync.swift), and
    /// a tempo change rescales the song frame while keeping the beat (so the beat is compared
    /// too). Locates, starts and cycle wraps change the run or the lap and always seek.
    static let jumpToleranceFrames: Int64 = 64
    private var wasPlaying = false
    /// Notes the plan has sounding (so stop / seek can release them).
    private var planSounding = [UInt8](repeating: 0, count: 128)
    private var planSoundingStart = [Double](repeating: -.infinity, count: 128)
    /// Per pitch: the MIDI channel its sounding plan note went out on (its note-off goes there too).
    private var planChannel = [UInt8](repeating: 0, count: 128)
    /// CHANCE: note-ons the roll skipped, per pitch (their note-offs are skipped too), and the roll.
    private var chanceSkipped = [UInt8](repeating: 0, count: 128)
    private var chanceState: UInt64 = 0x2545_F491_4F6C_DD1D
    /// Live notes sounding, keyed by the pitch the player pressed → pitch after Scale Lock.
    /// -1 = not held; `rejected` = held but dropped by Scale Lock (its note-off is dropped too).
    private var liveMap = [Int16](repeating: -1, count: 128)
    private static let rejected: Int16 = -2
    /// The channel (0–15) each held live key came in on: its note and its release keep it, so a
    /// multitimbral instrument (or a track taking this one's MIDI) gets them on the right part.
    private var liveChannel = [UInt8](repeating: 0, count: 128)
    /// The pitch each held live key sounds after the track's shape (-1 = a limit kept it out):
    /// its release and key pressure go to that pitch, while the take keeps what was played.
    private var liveOut = [Int16](repeating: -1, count: 128)
    /// The last live key pressed (-1 = none yet): Scale Lock's tie rule follows the melody's direction.
    private var lastPressed = -1
    /// Piano roll auditions for this track (see `AuditionRing`) and the pitches they hold.
    let audition = AuditionRing()
    /// The pitch each auditioned note sounds (after the shape), -1 = not held.
    private var auditionHeld = [Int16](repeating: -1, count: 128)
    /// Library › MIDI Files › Play: the file the Library plays on this track's instrument.
    let preview = MIDIPreviewSlot()
    /// The clip being played (unretained: the slot's main-thread side keeps it alive while it is
    /// the one taken), the next event, where the next block should start in the clip, the frames
    /// it has played while the transport is stopped, and the pitch each held note sounds (-1 = not held).
    private var previewClip: Unmanaged<MIDIPreviewClip>? = nil
    private var previewCursor = 0
    private var previewNext = -1.0
    private var previewFrames: Int64 = 0
    private var previewWasPlaying = false
    private var previewHeld = [Int16](repeating: -1, count: 128)
    /// Label Punch: pitches (after Scale Lock) whose recorded note-on is still waiting for its
    /// note-off. Only these get one, and punch out ends whatever is still held.
    private var punchHeld = [Bool](repeating: false, count: 128)
    private var punchHeldCount = 0

    /// A live key other than `except` is sounding this pitch (Scale Lock's "taken" side).
    @inline(__always) private func liveSounding(_ pitch: Int, except: Int) -> Bool {
        for k in 0..<128 where k != except && Int(liveMap[k]) == pitch { return true }
        return false
    }

    @inline(__always) private func emit(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int,
                                        frame: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8) {
        guard n < capacity else { return }
        var e = AUv3Unit.MIDIEventBytes()
        e.sampleOffset = Int32(frame)
        e.length = 3
        e.b0 = b0; e.b1 = b1; e.b2 = b2
        out[n] = e
        n += 1
    }

    /// Audio thread. One block: live input in, live events + plan events out (live events carry
    /// their own offsets; plan events are placed by beat). The live input is recorded as played
    /// (after Scale Lock): the track records at its input.
    @inline(__always)
    func process(frames: Int, host: HostTiming, plan: MidiPlan,
                 incoming: UnsafePointer<AUv3Unit.MIDIEventBytes>, incomingCount: Int,
                 out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int, fromTrack: Bool = false, record: Bool = true) -> Int {
        let n = playLive(frames: frames, host: host, incoming: incoming, incomingCount: incomingCount,
                         out: out, capacity: capacity, fromTrack: fromTrack, record: record)
        let count = playPlan(frames: frames, host: host, plan: plan, out: out, from: n, capacity: capacity)
        MIDIEventOrdering.order(out, count: count)
        return count
    }

    /// The frames in one beat at the block's tempo (0 = no tempo yet).
    @inline(__always) private static func framesPerBeat(_ host: HostTiming) -> Double {
        host.tempo > 0 ? (host.sampleRate * 60 / host.tempo) : 0
    }

    /// Audio thread. The live input for this block through Scale Lock into `out`. `record`: the
    /// events are recorded here (and kept for Flashback Capture). With Record MIDI to Track Here
    /// on a MIDI FX slot the graph passes false and records what that slot puts out instead
    /// (`captureTapped`).
    @inline(__always)
    func playLive(frames: Int, host: HostTiming, incoming: UnsafePointer<AUv3Unit.MIDIEventBytes>, incomingCount: Int,
                  out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int, fromTrack: Bool, record: Bool) -> Int {
        var n = 0
        var captureHost = host
        if fromTrack { captureHost.midiInputShiftBeats = 0 }
        // Internal MIDI In (Model/InternalMIDI.swift): `incoming` is another track's MIDI. Scale
        // Lock still fits and rejects it, but Map to Whites is a keyboard layout: the source's
        // notes are real pitches (and its live keys were already mapped there), so not again.
        let whites = mapToWhites && !fromTrack
        let fpb = MidiTrackPlayer.framesPerBeat(host)

        // A note Scale Lock rejects (Reject Out, or a black key under Map to Whites) is neither
        // played nor recorded, and nor is its note-off.
        for i in 0..<incomingCount {
            let e = incoming[i]
            // MIDI Input / MIDI In Channel: another device's or channel's keys don't play this track
            // (the iPad's own keys always do). Internal MIDI In is the source track's choice.
            if !fromTrack && !inputFilter.accepts(port: e.port, status: e.b0) { continue }
            let kind = e.b0 & 0xF0
            let frame = Int(e.sampleOffset)
            switch kind {
            case 0x90 where e.b2 > 0:
                let pressed = Int(e.b1)
                if liveMap[pressed] >= 0 && liveOut[pressed] >= 0 {       // retrigger: release the old one first
                    emit(out, &n, capacity: capacity, frame: frame, 0x80 | liveChannel[pressed], UInt8(liveOut[pressed]), 0)
                }
                // Record the matching release at the retrigger frame. Otherwise the main-thread
                // take dictionary overwrites this pitch's first onset and the old note vanishes.
                if record && liveMap[pressed] >= 0 {
                    capture(0x80, UInt8(liveMap[pressed]), 0, frame: frame, host: captureHost, framesPerBeat: fpb)
                }
                // Scale Lock fits the note like Fit to Scale: a tie goes to the side not already
                // sounding, then the melody's direction from the last key, then down.
                let previous = lastPressed >= 0 ? lastPressed : nil
                lastPressed = pressed
                // Chord strips have already chosen their exact pitches, including borrowed
                // and altered tones. Scale Lock/Map to Whites must not collapse the voicing.
                let mapped: Int? = !fromTrack && e.port == MIDIPortIDs.chordSurface
                    ? pressed
                    : MusicScale.liveNote(pressed, mask: scaleMask, root: scaleRoot,
                                          mapToWhites: whites, rejectOut: rejectOut,
                                          previous: previous, sounding: { p in liveSounding(p, except: pressed) })
                guard let sounded = mapped else {
                    liveMap[pressed] = MidiTrackPlayer.rejected
                    continue
                }
                liveMap[pressed] = Int16(sounded)
                liveChannel[pressed] = e.b0 & 0x0F
                if let played = shape.note(pitch: sounded, velocity: Int(e.b2)) {
                    liveOut[pressed] = Int16(played.pitch)
                    emit(out, &n, capacity: capacity, frame: frame, 0x90 | liveChannel[pressed], UInt8(played.pitch), UInt8(played.velocity))
                } else {
                    liveOut[pressed] = -1
                }
                if record { capture(0x90, UInt8(sounded), e.b2, frame: frame, host: captureHost, framesPerBeat: fpb) }
            case 0x80, 0x90:
                let pressed = Int(e.b1)
                if liveMap[pressed] == MidiTrackPlayer.rejected { liveMap[pressed] = -1; continue }
                let held = liveMap[pressed] >= 0
                let sounded = held ? Int(liveMap[pressed]) : pressed
                let channel = held ? liveChannel[pressed] : e.b0 & 0x0F
                // A held key releases the pitch it sounded; a stray note-off goes through as shaped.
                let outPitch = held ? Int(liveOut[pressed]) : (shape.pitch(pressed) ?? -1)
                liveMap[pressed] = -1
                liveOut[pressed] = -1
                if outPitch >= 0 { emit(out, &n, capacity: capacity, frame: frame, 0x80 | channel, UInt8(outPitch), 0) }
                if record { capture(0x80, UInt8(sounded), 0, frame: frame, host: captureHost, framesPerBeat: fpb) }
            case 0xA0:                           // key pressure follows the key's note; none for a rejected key
                let held = liveMap[Int(e.b1)]
                if held == MidiTrackPlayer.rejected { continue }
                if held >= 0 {
                    if liveOut[Int(e.b1)] >= 0 { emit(out, &n, capacity: capacity, frame: frame, e.b0, UInt8(liveOut[Int(e.b1)]), e.b2) }
                } else {
                    emit(out, &n, capacity: capacity, frame: frame, e.b0, e.b1, e.b2)
                }
            case 0xB0 where e.b1 == 123 || e.b1 == 120:
                if record { capture(e.b0, e.b1, e.b2, frame: frame, host: captureHost, framesPerBeat: fpb) }
                releaseLive(out, &n, capacity: capacity, frame: frame)
                emit(out, &n, capacity: capacity, frame: frame, e.b0, e.b1, e.b2)
            default:
                emit(out, &n, capacity: capacity, frame: frame, e.b0, e.b1, e.b2)   // CC, bend, pressure pass through
                if record { capture(e.b0, e.b1, e.b2, frame: frame, host: captureHost, framesPerBeat: fpb) }
            }
        }
        if record { closePunch(frames: frames, host: host, framesPerBeat: fpb) }
        return n
    }

    /// Audio thread. Record MIDI to Track Here: what the MIDI FX up to the record point put out
    /// this block is the take (and Flashback Capture's), by the same rules as played keys.
    @inline(__always)
    func captureTapped(_ events: UnsafePointer<AUv3Unit.MIDIEventBytes>, count: Int, frames: Int, host: HostTiming, fromTrack: Bool = false) {
        let fpb = MidiTrackPlayer.framesPerBeat(host)
        var captureHost = host
        if fromTrack { captureHost.midiInputShiftBeats = 0 }
        for i in 0..<count {
            let e = events[i]
            guard e.length > 0 else { continue }
            let kind = e.b0 & 0xF0
            if kind == 0x90 && e.b2 > 0 { capture(0x90, e.b1, e.b2, frame: Int(e.sampleOffset), host: captureHost, framesPerBeat: fpb) }
            else if kind == 0x80 || kind == 0x90 { capture(0x80, e.b1, 0, frame: Int(e.sampleOffset), host: captureHost, framesPerBeat: fpb) }
            else if kind != 0xA0 { capture(e.b0, e.b1, e.b2, frame: Int(e.sampleOffset), host: captureHost, framesPerBeat: fpb) }
        }
        closePunch(frames: frames, host: host, framesPerBeat: fpb)
    }

    /// Audio thread. One live event at `frame` of this block into the take (while recording) or
    /// Flashback Capture (while not): a note-on, a note-off (0x80) or a controller.
    @inline(__always)
    private func capture(_ status: UInt8, _ d1: UInt8, _ d2: UInt8, frame: Int, host: HostTiming, framesPerBeat: Double) {
        let at = host.beat + (framesPerBeat > 0 ? Double(frame) / framesPerBeat : 0)
            - host.liveShiftBeats - (host.playing ? host.midiInputShiftBeats : 0)
        let kind = status & 0xF0
        if kind == 0x90 {
            // Notes played up to one beat early (a hair before the downbeat at the end of the
            // count-in) are kept and placed on the first beat; earlier count-in
            // playing is not recorded.
            if host.recording && host.playing && host.punchInBeat.isFinite {
                // Label Punch: only notes that start between the punch locators are kept.
                if PunchRange.contains(at, punchIn: host.punchInBeat, punchOut: host.punchOutBeat) && at >= host.recordFromBeat {
                    recordRing.push(beat: at, status: 0x90, data1: d1, data2: d2)
                    if !punchHeld[Int(d1)] { punchHeld[Int(d1)] = true; punchHeldCount += 1 }
                }
            } else if host.recording && host.playing && at >= host.recordFromBeat - 1 {
                recordRing.push(beat: max(at, host.recordFromBeat), status: 0x90, data1: d1, data2: d2)
            } else if !host.recording {      // a take's count-in is neither recorded nor kept
                flashback.push(beat: at, clock: host.clock + Int64(frame), run: host.run, lap: host.lap, playing: host.playing,
                               status: 0x90, pitch: d1, velocity: d2)
            }
        } else if kind == 0x80 {
            if host.punchInBeat.isFinite {
                // Label Punch: a kept note ends here, or at punch out if that came first.
                if punchHeld[Int(d1)] {
                    punchHeld[Int(d1)] = false; punchHeldCount -= 1
                    recordRing.push(beat: min(at, host.punchOutBeat), status: 0x80, data1: d1, data2: 0)
                }
            } else if host.recording && host.playing {
                recordRing.push(beat: max(at, host.recordFromBeat), status: 0x80, data1: d1, data2: 0)
            }
            // Flashback gets every note-off (one it never saw the note-on of is ignored there).
            flashback.push(beat: at, clock: host.clock + Int64(frame), run: host.run, lap: host.lap, playing: host.playing,
                           status: 0x80, pitch: d1, velocity: 0)
        } else if kind == 0xB0 && (d1 == 123 || d1 == 120) {
            flashback.push(beat: host.beat, clock: host.clock + Int64(frame), run: host.run, lap: host.lap, playing: host.playing,
                           status: status, pitch: d1, velocity: d2)
        } else {
            // Recorded too (Model/MidiControls.swift): the pedal, wheels and bend go into the take.
            // Moves during the count-in are kept at the take's first beat (the last one wins),
            // so a pedal held down before the downbeat is down in the recording.
            guard MidiControl.from(status: status, data1: d1, data2: d2, beat: 0) != nil else { return }
            // Flashback Capture keeps controller moves too (pedal, wheels, any CC), playing or stopped.
            if !host.recording {
                flashback.push(beat: at, clock: host.clock + Int64(frame), run: host.run, lap: host.lap, playing: host.playing,
                               status: status, pitch: d1, velocity: d2)
                return
            }
            guard host.playing else { return }
            if host.punchInBeat.isFinite {
                if PunchRange.contains(at, punchIn: host.punchInBeat, punchOut: host.punchOutBeat) && at >= host.recordFromBeat {
                    recordRing.push(beat: at, status: status, data1: d1, data2: d2)
                }
            } else {
                recordRing.push(beat: max(at, host.recordFromBeat), status: status, data1: d1, data2: d2)
            }
        }
    }

    /// Audio thread. A note the track's instrument played by itself (BreaKing's LOOP hits) into the
    /// take while recording. It is placed on the song's own beat (it plays in time with the song,
    /// so no live shift), nothing from the count-in is kept, and Flashback Capture leaves it out.
    /// `closeOwnNotes` follows the block's last one.
    @inline(__always)
    func captureOwnNote(frame: Int, status: UInt8, pitch: UInt8, velocity: UInt8, host: HostTiming) {
        guard host.recording, host.playing, pitch < 128 else { return }
        let fpb = MidiTrackPlayer.framesPerBeat(host)
        let at = host.beat + (fpb > 0 ? Double(frame) / fpb : 0)
        let p = Int(pitch)
        if status & 0xF0 == 0x90 && velocity > 0 {
            guard at >= host.recordFromBeat - 1e-9 else { return }
            if host.punchInBeat.isFinite {
                guard PunchRange.contains(at, punchIn: host.punchInBeat, punchOut: host.punchOutBeat) else { return }
                if !punchHeld[p] { punchHeld[p] = true; punchHeldCount += 1 }
            }
            recordRing.push(beat: at, status: 0x90, data1: pitch, data2: velocity)
        } else if host.punchInBeat.isFinite {
            if punchHeld[p] {
                punchHeld[p] = false; punchHeldCount -= 1
                recordRing.push(beat: min(at, host.punchOutBeat), status: 0x80, data1: pitch, data2: 0)
            }
        } else {
            recordRing.push(beat: max(at, host.recordFromBeat), status: 0x80, data1: pitch, data2: 0)
        }
    }

    /// Audio thread, after a block's `captureOwnNote`s: Label Punch ends what is held at punch out.
    @inline(__always) func closeOwnNotes(frames: Int, host: HostTiming) {
        closePunch(frames: frames, host: host, framesPerBeat: MidiTrackPlayer.framesPerBeat(host))
    }

    /// Label Punch: notes still held when the playhead reaches punch out (or leaves the range
    /// by a cycle wrap or a locate) end at punch out; the key can stay down, the take is over.
    @inline(__always) private func closePunch(frames: Int, host: HostTiming, framesPerBeat: Double) {
        guard punchHeldCount > 0 else { return }
        let b0 = host.beat
        let b1 = framesPerBeat > 0 ? b0 + Double(frames) / framesPerBeat : b0
        let push = host.recording && host.punchInBeat.isFinite
        if !push || b1 > host.punchOutBeat || b0 < host.punchInBeat {
            for p in 0..<128 where punchHeld[p] {
                punchHeld[p] = false
                if push { recordRing.push(beat: host.punchOutBeat, status: 0x80, data1: UInt8(p), data2: 0) }
            }
            punchHeldCount = 0
        }
    }

    /// Audio thread. Piano roll auditions and the plan (the track's regions) for this block,
    /// written into `out` after the `from` events already there. Returns the new count.
    @inline(__always)
    /// The plan's (and piano roll auditions') events for this block, after `from`. They carry
    /// `regionPort`, so a MIDI FX can tell written notes from keys being played (the ARP latches
    /// only played keys: a region's notes end when they end).
    func playPlan(frames: Int, host: HostTiming, plan: MidiPlan,
                  out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, from: Int, capacity: Int) -> Int {
        let n = planEvents(frames: frames, host: host, plan: plan, out: out, from: from, capacity: capacity)
        for i in from..<max(from, n) { out[i].port = MidiTrackPlayer.regionPort }
        return n
    }
    /// The `port` a region's events carry (live input uses 0 … the number of MIDI devices).
    static let regionPort: UInt8 = 0xFF

    private func planEvents(frames: Int, host: HostTiming, plan: MidiPlan,
                            out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, from: Int, capacity: Int) -> Int {
        var n = from
        let framesPerBeat = MidiTrackPlayer.framesPerBeat(host)
        let b0 = host.beat

        // Piano roll auditions: straight to the instrument at the note's own pitch (no Scale
        // Lock, never recorded or captured). A pitch played again stops first, so it retriggers.
        // They sound through the track's shape, as the note plays.
        audition.drain(limit: max(0, (capacity - n) / 4)) { a in     // each can be 2 events; room left for the plan
            let p = Int(a.pitch)
            if a.velocity > 0 {
                if auditionHeld[p] >= 0 { emit(out, &n, capacity: capacity, frame: 0, 0x80, UInt8(auditionHeld[p]), 0) }
                if let played = shape.note(pitch: p, velocity: Int(a.velocity)) {
                    emit(out, &n, capacity: capacity, frame: 0, 0x90, UInt8(played.pitch), UInt8(played.velocity))
                    auditionHeld[p] = Int16(played.pitch)
                } else {
                    auditionHeld[p] = -1
                }
            } else if auditionHeld[p] >= 0 {
                emit(out, &n, capacity: capacity, frame: 0, 0x80, UInt8(auditionHeld[p]), 0)
                auditionHeld[p] = -1
            }
        }

        playPreview(frames: frames, host: host, framesPerBeat: framesPerBeat, out: out, &n, capacity: capacity)

        // The plan.
        if !host.playing || framesPerBeat <= 0 {
            if wasPlaying { releasePlan(out, &n, capacity: capacity, frame: 0, reset: !shape.noReset) }
            wasPlaying = false
            lastBlockEndFrame = Int64.min
            return n
        }
        let continuous = wasPlaying && lastBlockEndFrame != Int64.min && host.run == lastRun && host.lap == lastLap
            && (abs(host.frame - lastBlockEndFrame) <= MidiTrackPlayer.jumpToleranceFrames
                || abs(host.beat - lastBlockEndBeat) * framesPerBeat <= Double(MidiTrackPlayer.jumpToleranceFrames))
        if !continuous {
            // Seek, loop wrap or start: release what was sounding and find the first event at/after this song frame.
            // The note-offs go out first, at frame 0, so a note that ends on the cycle end and
            // one that starts on the cycle start (same pitch or not) never cancel each other.
            releasePlan(out, &n, capacity: capacity, frame: 0, reset: !shape.noReset)
            cursor = MidiTrackPlayer.firstIndex(in: plan.events, atOrAfterFrame: host.frame, framesPerBeat: framesPerBeat)
            controlCursor = MidiTrackPlayer.firstControl(in: plan.controls, atOrAfterFrame: host.frame, framesPerBeat: framesPerBeat)
            chaseControls(plan, out, &n, capacity: capacity)
            if chaseNotes {
                chaseHeldNotes(plan.events, at: b0, lap: host.lap, out, &n, capacity: capacity)
            } else {
                pickUpEarlyNotes(plan.events, before: b0, framesPerBeat: framesPerBeat, sampleRate: host.sampleRate,
                                 out, &n, capacity: capacity)
            }
        } else if ObjectIdentifier(plan) != lastPlan {
            // A new plan (a note was just recorded, or the region was edited) while playing: find
            // our place in it by its exact song frame. Keeping the old index replayed notes already played — a
            // just-recorded note fired again behind the playhead and choked the one being held.
            cursor = MidiTrackPlayer.firstIndex(in: plan.events, atOrAfterFrame: host.frame, framesPerBeat: framesPerBeat)
            controlCursor = MidiTrackPlayer.firstControl(in: plan.controls, atOrAfterFrame: host.frame, framesPerBeat: framesPerBeat)
            // A note taken out of the clip while it sounds (a step cleared in a sequencer, a note
            // deleted in the piano roll) stops now (Nov 6): its note-off left with it, so
            // it used to ring until the next stop.
            releaseDropped(plan.events, upTo: cursor, out, &n, capacity: capacity)
        }
        lastPlan = ObjectIdentifier(plan)
        wasPlaying = true
        let events = plan.events
        let controls = plan.controls
        // Events are placed by their own song frame, not by their distance from the block's
        // first beat, so a note lands on the same sample whatever the block size (render-ahead
        // renders in bigger chunks than the live buffer and must sound the same).
        let end = host.frame + Int64(frames)
        while true {
            // Recorded controllers, merged in time order (one at the same beat as a note goes first:
            // the pedal is down before the chord it holds).
            if controlCursor < controls.count {
                let c = controls[controlCursor]
                let at = MidiTrackPlayer.songFrame(c.beat, framesPerBeat)
                if at < end && (cursor >= events.count || c.beat <= events[cursor].beat) {
                    let frame = max(0, min(frames - 1, Int(at - host.frame)))
                    playControl(c, out, &n, capacity: capacity, frame: frame)
                    controlCursor += 1
                    continue
                }
            }
            guard cursor < events.count else { break }
            let ev = events[cursor]
            let at = MidiTrackPlayer.songFrame(ev.beat, framesPerBeat)
            if at >= end { break }
            let frame = max(0, min(frames - 1, Int(at - host.frame)))
            if !ev.plays(on: host.lap) { cursor += 1; continue }
            if ev.velocity > 0 && ev.chance < 100 {
                // CHANCE: roll for this pass (xorshift, no allocation). A skipped note's note-off goes too.
                chanceState ^= chanceState << 13
                chanceState ^= chanceState >> 7
                chanceState ^= chanceState << 17
                if UInt8(chanceState % 100) >= ev.chance {
                    chanceSkipped[Int(ev.pitch)] &+= 1
                    cursor += 1
                    continue
                }
            } else if ev.velocity == 0 && chanceSkipped[Int(ev.pitch)] > 0 {
                chanceSkipped[Int(ev.pitch)] -= 1
                cursor += 1
                continue
            }
            if ev.velocity > 0 {
                if planSounding[Int(ev.pitch)] > 0 {
                    // Same pitch still ringing: retrigger the attack, but keep the older
                    // note in the count. A shorter stacked note must not erase it.
                    emit(out, &n, capacity: capacity, frame: frame, 0x80 | planChannel[Int(ev.pitch)], ev.pitch, 0)
                }
                emit(out, &n, capacity: capacity, frame: frame, 0x90 | ev.channel, ev.pitch, ev.velocity)
                planChannel[Int(ev.pitch)] = ev.channel
                planSounding[Int(ev.pitch)] += 1
                planSoundingStart[Int(ev.pitch)] = ev.beat
            } else if planSounding[Int(ev.pitch)] > 0 {
                // One voice of this pitch ended. Silence it only when none remain, so a
                // short note stacked on a longer one does not cut the longer one off.
                planSounding[Int(ev.pitch)] -= 1
                if planSounding[Int(ev.pitch)] == 0 {
                    emit(out, &n, capacity: capacity, frame: frame, 0x80 | planChannel[Int(ev.pitch)], ev.pitch, 0)
                    planSoundingStart[Int(ev.pitch)] = -.infinity
                }
            }
            cursor += 1
        }
        lastBlockEndFrame = host.frame + Int64(frames)
        lastBlockEndBeat = host.beat + Double(frames) / framesPerBeat
        lastRun = host.run
        lastLap = host.lap
        return n
    }

    /// The same nearest-frame grid as the transport, audio region bounds and metronome.
    @inline(__always) static func songFrame(_ beat: Double, _ framesPerBeat: Double) -> Int64 {
        Int64((beat * framesPerBeat).rounded())
    }

    /// How far before a jump point (the cycle start after a wrap, a locate, pressing play) a note
    /// may start and still be played on the jump point: 50 ms, used only when Chase Notes is off.
    /// Covers notes played or quantised a hair early (just before the cycle start) and the last
    /// fraction of a frame lost when the block's beat is worked out from its frame. A note that
    /// started earlier than that is not picked up.
    static let earlyNoteSeconds = 0.05

    /// Per pitch: notes the pick-up window left on, and the velocity of the last one.
    private var pickupOn = [Int16](repeating: 0, count: 128)
    private var pickupVelocity = [UInt8](repeating: 0, count: 128)
    /// Chase Notes scratch (never reallocated): overlapping notes still held at a jump.
    private var chaseOn = [Int16](repeating: 0, count: 128)
    private var chaseVelocity = [UInt8](repeating: 0, count: 128)
    private var chaseStart = [Double](repeating: 0, count: 128)

    /// Audio thread, on a jump only. Notes that start within `earlyNoteSeconds` before `beat` and
    /// are still held at `beat` sound at frame 0; their note-offs come later in the plan and are
    /// played as usual (the cursor is already past their note-ons).
    @inline(__always) private func pickUpEarlyNotes(_ events: [MidiPlan.Event], before beat: Double, framesPerBeat: Double,
                                                    sampleRate: Double, _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                                    _ n: inout Int, capacity: Int) {
        guard framesPerBeat > 0, cursor > 0 else { return }
        let windowStart = beat - MidiTrackPlayer.earlyNoteSeconds * sampleRate / framesPerBeat
        var first = cursor
        while first > 0 && events[first - 1].beat >= windowStart { first -= 1 }
        guard first < cursor else { return }
        for i in first..<cursor {
            let ev = events[i]
            let p = Int(ev.pitch)
            if ev.velocity > 0 {
                pickupOn[p] += 1
                pickupVelocity[p] = ev.velocity
            } else if pickupOn[p] > 0 {
                pickupOn[p] -= 1
            }
        }
        // A note that ends exactly on the jump point is over: no blip at frame 0.
        var j = cursor
        while j < events.count && events[j].beat <= beat {
            if events[j].velocity == 0 && pickupOn[Int(events[j].pitch)] > 0 { pickupOn[Int(events[j].pitch)] -= 1 }
            j += 1
        }
        for i in first..<cursor {
            let p = Int(events[i].pitch)
            guard pickupOn[p] > 0 else { continue }
            planChannel[p] = events[i].channel
            emit(out, &n, capacity: capacity, frame: 0, 0x90 | planChannel[p], UInt8(p), pickupVelocity[p])
            planSounding[p] += 1
            planSoundingStart[p] = events[i].beat
            pickupOn[p] = 0
        }
        for i in first..<cursor { pickupOn[Int(events[i].pitch)] = 0 }
    }

    /// Audio thread, on a jump, when Chase Notes is on. Every note that started before `beat`
    /// and is still held there plays at frame 0. `planSounding` keeps how many overlapping
    /// notes of that pitch are held, so a later short note-off cannot silence a longer one.
    /// A note-off that lands exactly on `beat` is already over: it is consumed here, so it
    /// does not blip on for one sample and then cut a note that is still held.
    @inline(__always) private func chaseHeldNotes(_ events: [MidiPlan.Event], at beat: Double, lap: UInt32,
                                                  _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                                  _ n: inout Int, capacity: Int) {
        for p in 0..<128 { chaseOn[p] = 0 }
        let upTo = min(cursor, events.count)
        for i in 0..<upTo {
            let ev = events[i]
            guard ev.plays(on: lap) else { continue }
            let p = Int(ev.pitch)
            if ev.velocity > 0 {
                chaseOn[p] += 1
                chaseVelocity[p] = ev.velocity
                planChannel[p] = ev.channel
                chaseStart[p] = ev.beat
            } else if chaseOn[p] > 0 {
                chaseOn[p] -= 1
            }
        }
        while cursor < events.count && events[cursor].beat <= beat && events[cursor].velocity == 0 {
            let ev = events[cursor]
            if ev.plays(on: lap), chaseOn[Int(ev.pitch)] > 0 { chaseOn[Int(ev.pitch)] -= 1 }
            cursor += 1
        }
        for p in 0..<128 where chaseOn[p] > 0 {
            emit(out, &n, capacity: capacity, frame: 0, 0x90 | planChannel[p], UInt8(p), chaseVelocity[p])
            planSounding[p] = UInt8(min(Int(chaseOn[p]), 255))
            planSoundingStart[p] = chaseStart[p]
            chaseOn[p] = 0
        }
    }

    /// Per pitch: how many notes the new plan holds at the playhead (scratch, never reallocated).
    private var heldInPlan = [UInt8](repeating: 0, count: 128)

    /// Audio thread, on a new plan while playing. Every pitch the player has sounding that the new
    /// plan does not hold at the playhead (its note-on before `cursor` with no note-off yet) is
    /// turned off at frame 0. Notes the plan still holds keep sounding untouched.
    @inline(__always) private func releaseDropped(_ events: [MidiPlan.Event], upTo cursor: Int,
                                                  _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int) {
        guard planSounding.contains(where: { $0 > 0 }) else { return }
        for p in 0..<128 { heldInPlan[p] = 0 }
        for i in 0..<min(cursor, events.count) {
            let p = Int(events[i].pitch)
            if events[i].velocity > 0 { heldInPlan[p] &+= 1 } else if heldInPlan[p] > 0 { heldInPlan[p] -= 1 }
        }
        for p in 0..<128 where planSounding[p] > heldInPlan[p] {
            planSounding[p] = heldInPlan[p]
            if heldInPlan[p] == 0 {
                emit(out, &n, capacity: capacity, frame: 0, 0x80 | planChannel[p], UInt8(p), 0)
                planSoundingStart[p] = -.infinity
            }
        }
    }

    /// `reset`: the controllers the plan left set go back to rest too (No Reset leaves them on a
    /// stop or locate; a panic always resets).
    @inline(__always) private func releasePlan(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int,
                                               reset: Bool = true) {
        for p in 0..<128 where chanceSkipped[p] > 0 { chanceSkipped[p] = 0 }
        for p in 0..<128 where planSounding[p] > 0 {
            emit(out, &n, capacity: capacity, frame: frame, 0x80 | planChannel[p], UInt8(p), 0)
            planSounding[p] = 0
            planSoundingStart[p] = -.infinity
        }
        // What the recorded controllers left set goes back to rest (after the note-offs).
        guard reset else { return }
        if planPedalDown { emit(out, &n, capacity: capacity, frame: frame, 0xB0, 64, 0); planPedalDown = false }
        if planBendOff { emit(out, &n, capacity: capacity, frame: frame, 0xE0, 0, 64); planBendOff = false }
        if planPressureOn { emit(out, &n, capacity: capacity, frame: frame, 0xD0, 0, 0); planPressureOn = false }
    }

    /// Audio thread. One recorded controller out, keeping track of what it leaves set.
    @inline(__always) private func playControl(_ c: MidiPlan.Control, _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                               _ n: inout Int, capacity: Int, frame: Int) {
        emit(out, &n, capacity: capacity, frame: frame, c.b0, c.b1, c.b2)
        switch c.slot {
        case 64: planPedalDown = c.b2 >= 64
        case 120: planBendOff = c.b1 != 0 || c.b2 != 64
        case 121: planPressureOn = c.b1 != 0
        default: break
        }
    }

    /// Audio thread, on a jump only (start, locate, cycle wrap). Every controller the plan uses is
    /// sent at the value it has at the playhead (its last move before it), like the chase:
    /// start in the middle of a held pedal and the pedal is down. Walks back from the cursor and
    /// stops once every controller has been found.
    @inline(__always) private func chaseControls(_ plan: MidiPlan, _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                                 _ n: inout Int, capacity: Int) {
        let slots = plan.controlSlots
        guard !slots.isEmpty, controlCursor > 0 else { return }
        let controls = plan.controls
        var left = slots.count
        var i = controlCursor - 1
        while i >= 0 && left > 0 {
            let c = controls[i]
            let s = Int(c.slot)
            if !chaseFound[s] {
                chaseFound[s] = true
                left -= 1
                playControl(c, out, &n, capacity: capacity, frame: 0)
            }
            i -= 1
        }
        for s in slots { chaseFound[Int(s)] = false }
    }

    @inline(__always) private static func firstControl(in controls: [MidiPlan.Control], atOrAfterFrame frame: Int64, framesPerBeat: Double) -> Int {
        var lo = 0, hi = controls.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if songFrame(controls[mid].beat, framesPerBeat) < frame { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    @inline(__always) private func releaseLive(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int) {
        for p in 0..<128 where liveMap[p] != -1 {
            if liveMap[p] >= 0 && liveOut[p] >= 0 { emit(out, &n, capacity: capacity, frame: frame, 0x80 | liveChannel[p], UInt8(liveOut[p]), 0) }
            liveMap[p] = -1
            liveOut[p] = -1
        }
    }

    /// Audio thread. The Library's MIDI file preview for this block (`MIDIPreviewSlot`), at the
    /// project tempo, through the track's shape like an audition, never recorded or captured.
    /// While the song plays it is locked to the bars (clip beat = song beat modulo its length,
    /// so it plays in time with the song, the same on a render-ahead worker as live); stopped,
    /// it runs from its own start on a frame count. Either way it loops until stopped.
    /// Sample-accurate: each event lands on its own frame in the block.
    @inline(__always)
    private func playPreview(frames: Int, host: HostTiming, framesPerBeat fpb: Double,
                             out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int) {
        preview.take { clip in
            releasePreview(out, &n, capacity: capacity, frame: 0)
            previewClip = clip.map { Unmanaged.passUnretained($0) }
            previewFrames = 0
            previewNext = -1
            previewWasPlaying = host.playing
        }
        guard let clip = previewClip?.takeUnretainedValue(), fpb > 0 else { return }
        let length = clip.lengthBeats
        // Stopping starts the stopped clock from the clip's top again; play locks it to the bars.
        if host.playing != previewWasPlaying { previewWasPlaying = host.playing; previewFrames = 0 }
        let raw = host.playing ? host.beat : Double(previewFrames) / fpb
        var b0 = raw - (raw / length).rounded(.down) * length
        if b0 >= length { b0 = 0 }
        if !host.playing { previewFrames += Int64(frames) }
        let events = clip.events
        if abs(b0 - previewNext) > 1e-6 {
            // Started, located, looped by the song, or played / stopped: what sounds stops, and
            // the clip picks up at the first event from here.
            if previewNext >= 0 { releasePreview(out, &n, capacity: capacity, frame: 0) }
            previewCursor = MidiTrackPlayer.firstPreview(in: events, atOrAfter: b0)
        }
        var left = Double(frames) / fpb        // beats still to play in this block
        var at = 0.0                           // frames into the block where `b0` sits
        while left > 1e-12 {
            let end = min(b0 + left, length)
            while previewCursor < events.count && events[previewCursor].beat < end {
                let e = events[previewCursor]
                previewCursor += 1
                // A whole frame a hair short in floating point is that frame, not the one before.
                let frame = min(frames - 1, max(0, Int((at + (e.beat - b0) * fpb + 1e-6).rounded(.down))))
                let p = Int(e.pitch)
                if e.velocity > 0 {
                    if previewHeld[p] >= 0 { emit(out, &n, capacity: capacity, frame: frame, 0x80, UInt8(previewHeld[p]), 0) }
                    if let played = shape.note(pitch: p, velocity: Int(e.velocity)) {
                        emit(out, &n, capacity: capacity, frame: frame, 0x90, UInt8(played.pitch), UInt8(played.velocity))
                        previewHeld[p] = Int16(played.pitch)
                    } else {
                        previewHeld[p] = -1
                    }
                } else if previewHeld[p] >= 0 {
                    emit(out, &n, capacity: capacity, frame: frame, 0x80, UInt8(previewHeld[p]), 0)
                    previewHeld[p] = -1
                }
            }
            let used = end - b0
            left -= used
            at += used * fpb
            if end >= length { b0 = 0; previewCursor = 0 } else { b0 = end }
        }
        previewNext = b0
    }

    /// Audio thread. Every note the preview holds, off.
    @inline(__always) private func releasePreview(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int) {
        for p in 0..<128 where previewHeld[p] >= 0 {
            emit(out, &n, capacity: capacity, frame: frame, 0x80, UInt8(previewHeld[p]), 0)
            previewHeld[p] = -1
        }
    }

    @inline(__always) private static func firstPreview(in events: [MIDIPreviewClip.Event], atOrAfter beat: Double) -> Int {
        var lo = 0, hi = events.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if events[mid].beat < beat { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Audio thread. Everything off (track removed from the MIDI target, instrument swapped).
    @inline(__always) func panic(out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        var n = 0
        releasePreview(out, &n, capacity: capacity, frame: 0)
        releasePlan(out, &n, capacity: capacity, frame: 0)
        releaseLive(out, &n, capacity: capacity, frame: 0)
        for p in 0..<128 where auditionHeld[p] >= 0 {
            emit(out, &n, capacity: capacity, frame: 0, 0x80, UInt8(auditionHeld[p]), 0)
            auditionHeld[p] = -1
        }
        return n
    }

    @inline(__always) private static func firstIndex(in events: [MidiPlan.Event], atOrAfterFrame frame: Int64, framesPerBeat: Double) -> Int {
        var lo = 0, hi = events.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if songFrame(events[mid].beat, framesPerBeat) < frame { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
