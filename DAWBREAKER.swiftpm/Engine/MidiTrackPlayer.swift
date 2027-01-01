// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(Atomics)
import Atomics
#elseif os(Linux) && canImport(Synchronization)
import Synchronization
#endif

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
    /// The actual render cycle's sample-aligned bounds and its lap at this run's start.
    /// Without Cycle these stay equal. Compensation may hear the previous lap after
    /// the renderer has wrapped; count-in before the first lap must never fold.
    var captureCycleStartBeat: Double = 0
    var captureCycleEndBeat: Double = 0
    var captureCycleRunLap: UInt32 = 0

    @inline(__always) func midiRecordPosition(frame: Int, framesPerBeat: Double) -> (beat: Double, lap: UInt32?) {
        let unshifted = beat + (framesPerBeat > 0 ? Double(frame) / framesPerBeat : 0)
        let shift = liveShiftBeats + (playing ? midiInputShiftBeats : 0)
        let heard = unshifted - shift
        guard playing, recording, !punchInBeat.isFinite, framesPerBeat > 0,
              captureCycleEndBeat > captureCycleStartBeat else { return (heard, nil) }
        // Work in whole samples as the renderer and visual clock do. A
        // floating-point residual at the exact boundary must not fold twice.
        let cycleStart = Int64((captureCycleStartBeat * framesPerBeat).rounded())
        let cycleEnd = Int64((captureCycleEndBeat * framesPerBeat).rounded())
        let span = cycleEnd - cycleStart
        guard span > 0 else { return (heard, nil) }
        let rawFrame = Int64((beat * framesPerBeat).rounded()) + Int64(frame)
        var heardFrame = rawFrame - Int64((shift * framesPerBeat).rounded())
        var heardLap = lap
        // Only fold laps that really occurred in this run. The initial
        // count-in remains at its original beat even for a long delay.
        if heardFrame < cycleStart && rawFrame >= cycleStart {
            let available = Int64(lap &- captureCycleRunLap)
            let crossed = min(available, (cycleStart - heardFrame - 1) / span + 1)
            if crossed > 0 {
                heardFrame += crossed * span
                heardLap = lap &- UInt32(crossed)
            }
        }
        return (Double(heardFrame) / framesPerBeat, heardLap)
    }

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
    static let regionPort: UInt8 = 0xFF

    @inline(__always) private static func priority(_ event: AUv3Unit.MIDIEventBytes) -> Int {
        // Live input is a FIFO: several physical presses/releases can reach the same audio
        // callback at offset zero. Sorting a live note-off before its own note-on leaves a
        // stuck voice (and can exhaust an AUv3's polyphony). Preserve the order of all live
        // events, including controllers and MIDI 2.0 per-note expression. Only the region
        // stream has synthetic simultaneous events that require release/chase/attack ordering.
        guard event.port == regionPort else { return 2 }
        let kind = event.b0 & 0xF0
        if kind == 0x80 || (kind == 0x90 && event.b2 == 0) { return 0 }
        if kind == 0x90 { return 3 }
        if event.ump?.isNoteAddressed == true && kind != 0xF0 { return 4 }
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
        var umpWord0: UInt32 = 0
        var umpWord1: UInt32 = 0
        var group: UInt8 { UInt8((umpWord0 >> 24) & 15) }
        var address: UInt32 { MIDINoteAddress.packed(port: 0, group: group, status: channel, pitch: pitch) }
        var midi: AUv3Unit.MIDIEventBytes {
            if let native = UMPVoice(word0: umpWord0, word1: umpWord1) { return AUv3Unit.MIDIEventBytes(ump: native) }
            return AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: (velocity > 0 ? 0x90 : 0x80) | channel, b1: pitch, b2: velocity)
        }
        func plays(on lap: UInt32) -> Bool { every <= 1 || lap % UInt32(every) == UInt32(phase) }
    }
    let events: [Event]
    /// Recorded controllers (sustain, wheels, bend, pressure) as channel messages, sorted by beat.
    struct Control {
        let beat: Double
        let b0: UInt8, b1: UInt8, b2: UInt8
        /// Index into the chase table (`MidiTrackPlayer.chase`): 0–119 CCs, 120 bend, 121 pressure.
        let slot: UInt8
        var address: Int = -1
        var canChase = true
        var umpWord0: UInt32 = 0
        var umpWord1: UInt32 = 0
        var midi: AUv3Unit.MIDIEventBytes {
            if let native = UMPVoice(word0: umpWord0, word1: umpWord1) { return AUv3Unit.MIDIEventBytes(ump: native) }
            return AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: b0, b1: b1, b2: b2)
        }
    }
    let controls: [Control]
    /// Main-thread assigned dense chase indices; native lanes are not conflated.
    let controlSlots: [UInt8]         // compatibility/control diagnostics
    let channelChaseSlots: [Int]
    let noteChaseSlots: [Int]
    static let maximumChaseSlots = 4096

    init(events: [Event], controls: [Control] = []) {
        self.events = events.sorted { $0.beat < $1.beat || ($0.beat == $1.beat && $0.velocity < $1.velocity) }
        // Stable: window-end resets added after a window's own controls keep that order.
        var addresses: [Int: Int] = [:]
        self.controls = controls.enumerated().sorted { $0.element.beat < $1.element.beat || ($0.element.beat == $1.element.beat && $0.offset < $1.offset) }.map { pair in
            var c = pair.element
            let key = c.address >= 0 ? c.address : Int(c.slot)
            if !c.canChase { c.address = -1 }
            else if let existing = addresses[key] { c.address = existing }
            else if addresses.count < Self.maximumChaseSlots { c.address = addresses.count; addresses[key] = c.address }
            else { c.address = -1 }
            return c
        }
        controlSlots = Array(Set(controls.map(\.slot))).sorted()
        channelChaseSlots = Array(Set(self.controls.filter { $0.address >= 0 && $0.midi.ump?.isNoteAddressed != true }.map(\.address))).sorted()
        noteChaseSlots = Array(Set(self.controls.filter { $0.address >= 0 && $0.midi.ump?.isNoteAddressed == true }.map(\.address))).sorted()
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
        struct NativeWindow { let start: Double; let end: Double; let pitch: UInt8; let channel: UInt8 }
        func expressionKey(_ u: UMPVoice) -> UInt32 { MIDINoteAddress.packed(port: 0, group: u.group, status: u.status, pitch: u.index) }
        func windowFor(_ time: Double, _ windows: [NativeWindow]) -> NativeWindow? {
            guard !windows.isEmpty else { return nil }
            var lo = 0, hi = windows.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if windows[mid].start <= time + 1e-9 { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0 && time <= windows[lo - 1].end + 1e-9 { return windows[lo - 1] }
            // A controller before an attack can set up that note; after the last
            // attack it still addresses that release tail, not a new chord tone.
            return lo < windows.count ? windows[lo] : windows.last
        }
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
            let addressed = r.controls.contains { $0.voice?.isNoteAddressed == true }
            var repetition: UInt = 0
            var repeatStart = 0.0
            while repeatStart < r.lengthBeats {
                let windowEnd = min(period, r.lengthBeats - repeatStart)     // content beats visible in this repeat
                var nativeWindows: [UInt32: [NativeWindow]] = [:]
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
                    let pitch = UInt8(played.pitch), velocity = UInt8(played.velocity)
                    if addressed, let w0 = n.midi2OnWord0, let w1 = n.midi2OnWord1,
                       let original = UMPVoice(word0: w0, word1: w1), original.isNoteOn {
                        // Expression was recorded against this raw note identity;
                        // pitch/channel edits and Chord Follow affect both its attack
                        // and its expression for the entire note lifetime.
                        nativeWindows[expressionKey(original), default: []].append(NativeWindow(start: s, end: e, pitch: pitch, channel: channel))
                    }
                    var nativeOn = n.recordedVoice?.withPitch(pitch).withChannel(channel)
                    if let u = nativeOn, velocity != UInt8(max(1, min(127, n.velocity))) {
                        nativeOn = u.withVelocity(UInt16(clamping: Int(u.velocity16) + (Int(velocity) - n.velocity) * 512))
                    }
                    let nativeOff = n.recordedRelease?.withPitch(pitch).withChannel(channel) ?? nativeOn?.noteOff()
                    events.append(Event(beat: on, pitch: pitch, velocity: velocity, chance: chance, every: every, phase: phase, noteStartBeat: on, channel: channel,
                                        umpWord0: nativeOn?.word0 ?? 0, umpWord1: nativeOn?.word1 ?? 0))
                    events.append(Event(beat: off, pitch: pitch, velocity: 0, every: every, phase: phase, noteStartBeat: on, channel: channel,
                                        umpWord0: nativeOff?.word0 ?? 0, umpWord1: nativeOff?.word1 ?? 0))
                }
                if addressed {
                    for key in Array(nativeWindows.keys) { nativeWindows[key]?.sort { $0.start < $1.start } }
                }
                if !r.controls.isEmpty {
                    MidiControls.window(r.controls, offset: r.offsetBeats, windowEnd: windowEnd, base: r.startBeats + repeatStart + regionDelay) { beat, c in
                        let (b0, b1, b2) = c.bytes
                        var native = c.voice
                        if let u = native, u.isNoteAddressed {
                            let local = beat - (r.startBeats + repeatStart + regionDelay)
                            if let windows = nativeWindows[expressionKey(u)], let note = windowFor(local, windows) {
                                native = u.withPitch(note.pitch).withChannel(note.channel)
                            } else {
                                guard let pitch = shape.pitch(Int(u.index)) else { return }
                                native = u.withPitch(UInt8(follow?.pitch(pitch, at: beat) ?? pitch))
                            }
                        }
                        let bytes = native?.projection ?? (b0, b1, b2)
                        let address = native.flatMap { $0.isNoteAddressed ? Int($0.word0 & 0x0FFFFFFF) + 1_000_000 : nil } ?? c.addressKey
                        controls.append(Control(beat: q(beat), b0: bytes.0, b1: bytes.1, b2: bytes.2, slot: slot(c.controller),
                                                address: address, canChase: c.canChase,
                                                umpWord0: native?.word0 ?? 0, umpWord1: native?.word1 ?? 0))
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
    struct Item {
        var beat: Double = 0; var status: UInt8 = 0; var data1: UInt8 = 0; var data2: UInt8 = 0
        var port: UInt8 = 0; var umpWord0: UInt32 = 0; var umpWord1: UInt32 = 0
        var sourceKey: UInt32 = 0
        /// The compensated audible pass, not the render pass. A boundary item
        /// closes the previous pass before any new-pass attack or controller.
        var cycleLap: UInt32? = nil
        var cycleBoundary = false
        var voice: UMPVoice? { UMPVoice(word0: umpWord0, word1: umpWord1) }
        var noteKey: UInt32 { sourceKey != 0 ? sourceKey : MIDINoteAddress.packed(port: port, group: voice?.group ?? 0, status: status, pitch: data1) }
    }
    private var items: [Item]
    private var head = 0, tail = 0
    private let capacity: Int
    private let lock = RealtimeLock()

    init(capacity: Int = 2048) {
        self.capacity = capacity
        items = Array(repeating: Item(), count: capacity)
    }

    /// Audio thread: try-lock, drop on contention or full (recording never blocks audio).
    @discardableResult @inline(__always) func push(beat: Double, status: UInt8, data1: UInt8, data2: UInt8,
                                port: UInt8 = 0, umpWord0: UInt32 = 0, umpWord1: UInt32 = 0, sourceKey: UInt32 = 0,
                                cycleLap: UInt32? = nil, cycleBoundary: Bool = false) -> Bool {
        guard lock.tryLock() else { return false }
        let next = (tail + 1) % capacity
        if next != head {
            items[tail] = Item(beat: beat, status: status, data1: data1, data2: data2, port: port,
                               umpWord0: umpWord0, umpWord1: umpWord1, sourceKey: sourceKey,
                               cycleLap: cycleLap, cycleBoundary: cycleBoundary)
            tail = next
            lock.unlock()
            return true
        }
        lock.unlock()
        return false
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

/// A cheap idle check for a main → render mailbox. Its payload still lives under
/// its existing try-lock; the writer and consumer change the flag only under that
/// lock, so a concurrent write cannot be erased by a drain. Older portable Swift
/// test toolchains without atomics keep the original try-lock behaviour.
final class RenderMailboxFlag {
    #if canImport(Atomics)
    private let pending = ManagedAtomic<Bool>(false)
    #elseif os(Linux) && canImport(Synchronization)
    private let pending = Atomic<Bool>(false)
    #endif

    @inline(__always) var mayHaveWork: Bool {
        #if canImport(Atomics) || (os(Linux) && canImport(Synchronization))
        return pending.load(ordering: .acquiring)
        #else
        return true
        #endif
    }

    @inline(__always) func set(_ value: Bool) {
        #if canImport(Atomics) || (os(Linux) && canImport(Synchronization))
        pending.store(value, ordering: .releasing)
        #endif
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
    // Only the final desired state of a pitch can reach a block. A short preview that
    // finished before an inactive/blocked player next renders must never replay later.
    // In particular, a queued on+off at frame zero must not become off+on in MIDI sorting.
    private let work = RenderMailboxFlag()
    private var pendingIndex = [Int](repeating: -1, count: 128)
    private var wanted = [Bool](repeating: false, count: 128)

    init(capacity: Int = 256) {
        self.capacity = max(128, capacity)
        items = Array(repeating: Item(), count: self.capacity)
    }

    private func pushLocked(pitch: Int, velocity: Int) {
        let item = Item(pitch: UInt8(pitch), velocity: UInt8(velocity))
        if pendingIndex[pitch] >= 0 {
            items[pendingIndex[pitch]] = item
        } else {
            // At most one entry per MIDI pitch, so a release can never overflow.
            let index = (head + count) % capacity
            items[index] = item
            pendingIndex[pitch] = index
            count += 1
        }
        wanted[pitch] = velocity > 0
    }

    /// Main thread.
    func push(pitch: Int, velocity: Int) {
        let p = max(0, min(127, pitch)), v = max(0, min(127, velocity))
        lock.withLock { pushLocked(pitch: p, velocity: v); work.set(true) }
    }

    /// Main thread, edit/focus cancellation. Changes only audition notes, never the
    /// live keyboard or arrangement. Pending attacks become releases and held notes
    /// are released on the next playable block, even if focus returns first.
    func cancel() {
        lock.withLock {
            for p in 0..<128 where wanted[p] { pushLocked(pitch: p, velocity: 0) }
            work.set(count > 0)
        }
    }

    /// Audio thread: try-lock; at most `limit` events (the rest wait for the next block).
    @inline(__always) func drain(limit: Int, _ body: (Item) -> Void) {
        guard limit > 0, work.mayHaveWork, lock.tryLock() else { return }
        var n = 0
        while count > 0 && n < limit {
            let item = items[head]
            pendingIndex[Int(item.pitch)] = -1
            body(item)
            head = (head + 1) % capacity
            count -= 1
            n += 1
        }
        work.set(count > 0)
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
        let velocity: UInt8      // 0 = note off (or a native control)
        var voice: UMPVoice? = nil

        var priority: Int {
            if let voice, !voice.isNoteOn && !voice.isNoteOff {
                return voice.isNoteAddressed ? 3 : 1
            }
            return velocity == 0 ? 0 : 2
        }
    }
    let events: [Event]
    /// The loop: the file's length rounded up to whole bars.
    let lengthBeats: Double
    let hasNative: Bool

    /// Keep the existing MIDI 1 preview entry point (and its channel-1 note behavior).
    convenience init(notes: [(pitch: Int, start: Double, length: Double, velocity: Int)], lengthBeats: Double) {
        self.init(fileNotes: notes.map { MidiNote(pitch: $0.pitch, startBeats: $0.start, lengthBeats: $0.length, velocity: $0.velocity) },
                  nativeControls: [], lengthBeats: lengthBeats)
    }

    /// Native attacks carry their group, channel, pitch attribute and 16-bit velocity
    /// unchanged; an actual release keeps its own attribute and velocity. Legacy files
    /// keep their original preview voice (channel 1). MIDI 2 performance controls carry
    /// complete words, not their 7/14-bit compatibility projection.
    init(fileNotes: [MidiNote], nativeControls: [MidiControl], lengthBeats: Double) {
        let length = max(lengthBeats, 1)
        func q(_ b: Double) -> Double { (b * 1e9).rounded() / 1e9 }
        var out: [Event] = []
        out.reserveCapacity(fileNotes.count * 2 + nativeControls.count)
        for n in fileNotes where !n.isMuted {
            let s = q(n.startBeats)
            guard s >= 0, s < length, n.lengthBeats > 0 else { continue }
            let e = q(min(n.endBeats, length))
            guard e > s else { continue }
            let pitch = UInt8(max(0, min(127, n.pitch)))
            let velocity = UInt8(max(1, min(127, n.velocity)))
            let attack = n.recordedVoice
            // Clipping a note early uses a synthetic release, not the later release's
            // expression. A natural end exactly at the loop keeps its recorded release.
            let release = n.endBeats <= length + 1e-9 ? (n.recordedRelease ?? attack?.noteOff()) : attack?.noteOff()
            out.append(Event(beat: s, pitch: pitch, velocity: velocity, voice: attack))
            out.append(Event(beat: e >= length ? 0 : e, pitch: pitch, velocity: 0, voice: release))
        }
        for c in nativeControls {
            // A preview is on the selected instrument, not a preset loader.
            let beat = q(c.beat)
            guard let voice = c.voice, voice.kind != 0xC0, beat >= 0, beat < length else { continue }
            out.append(Event(beat: beat, pitch: voice.index, velocity: 0, voice: voice))
        }
        // Stable source order within a priority at the same beat.
        let sorted = out.enumerated().sorted {
            let a = $0.element, b = $1.element
            if a.beat != b.beat { return a.beat < b.beat }
            if a.priority != b.priority { return a.priority < b.priority }
            if a.voice == nil && b.voice == nil && a.velocity != b.velocity {
                return a.velocity < b.velocity       // original MIDI 1 preview tie order
            }
            return $0.offset < $1.offset
        }.map(\.element)
        events = sorted
        self.lengthBeats = length
        hasNative = sorted.contains { $0.voice != nil }
    }
}

/// Per-audition realtime state: a cached immutable clip may be tried on several
/// tracks, but each playback owns its state. Allocate before publishing to the
/// render worker, only for an active native preview; legacy previews cost no table.
final class MIDIPreviewPlayback {
    let clip: MIDIPreviewClip
    let nativeHeld: MIDIActiveTable?
    let nativeResets: MIDIActiveTable?
    init(_ clip: MIDIPreviewClip) {
        self.clip = clip
        nativeHeld = clip.hasNative ? MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity) : nil
        nativeResets = clip.hasNative ? MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity) : nil
    }
}

/// Hands a `MIDIPreviewClip` to a track's player (main → whichever thread renders the track).
/// The main thread keeps every clip the player could still be reading alive, so a clip is never
/// released on the audio thread; the audio thread only try-locks, and picks a change up next
/// block if it can't get the lock.
final class MIDIPreviewSlot {
    private let lock = RealtimeLock()
    /// Main thread: what the player should play next (nil = stop), and whether that is news.
    private var pending: MIDIPreviewPlayback? = nil
    private var hasNews = false
    private let work = RenderMailboxFlag()
    /// The clip the player took last (written by the render thread under the lock).
    private var taken: ObjectIdentifier? = nil
    /// Main thread: every clip handed over that the player could still be holding.
    private var kept: [MIDIPreviewPlayback] = []

    /// Main thread. Play `clip` from its start (nil stops it).
    func set(_ clip: MIDIPreviewClip?) {
        let playback = clip.map(MIDIPreviewPlayback.init)
        lock.withLock {
            pending = playback
            hasNews = true
            if let playback { kept.append(playback) }
            // A clip neither waiting nor being played can't be picked up any more: let it go here.
            kept.removeAll { $0 !== pending && ObjectIdentifier($0) != taken }
            work.set(true)
        }
    }

    /// Render thread. A new clip (or a stop) since the last call: `body` gets it, unretained
    /// past the call (the main thread keeps it alive while it is the one taken).
    @inline(__always) func take(_ body: (MIDIPreviewPlayback?) -> Void) {
        guard work.mayHaveWork, lock.tryLock() else { return }
        if hasNews {
            hasNews = false
            taken = pending.map(ObjectIdentifier.init)
            body(pending)
        }
        work.set(false)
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
    private var chaseFound = [Bool](repeating: false, count: MidiPlan.maximumChaseSlots)
    private let nativeResets = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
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
    /// Sparse, fixed-size note state keyed by full MIDI address.
    private let planHeld = MIDIActiveTable()
    private let liveHeld = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
    private var chanceState: UInt64 = 0x2545_F491_4F6C_DD1D
    private static let rejected: Int16 = -2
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
    private var previewPlayback: Unmanaged<MIDIPreviewPlayback>? = nil
    private var previewCursor = 0
    private var previewNext = -1.0
    private var previewFrames: Int64 = 0
    private var previewWasPlaying = false
    private var previewRun: UInt32 = 0
    private var previewLap: UInt32 = 0
    private var previewLoopReset = false
    private var previewHeld = [Int16](repeating: -1, count: 128)
    /// Label Punch: pitches (after Scale Lock) whose recorded note-on is still waiting for its
    /// note-off. Only these get one, and punch out ends whatever is still held.
    private let punchHeld = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
    private var recordCycleRun: UInt32?
    private var recordCycleLap: UInt32?

    /// A live key other than `except` is sounding this pitch (Scale Lock's "taken" side).
    @inline(__always) private func liveSounding(_ pitch: Int, except: Int) -> Bool {
        for k in liveHeld.usedSlots where k != except && liveHeld.contains(k) && Int(liveHeld.entries[k].mapped) == pitch { return true }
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

    @inline(__always) private func emit(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int,
                                        frame: Int, event: AUv3Unit.MIDIEventBytes) {
        guard n < capacity else { return }
        var e = event; e.sampleOffset = Int32(frame); out[n] = e; n += 1
    }

    /// Audio thread. One block: live input in, live events + plan events out (live events carry
    /// their own offsets; plan events are placed by beat). The live input is recorded as played
    /// (after Scale Lock): the track records at its input.
    @inline(__always)
    func process(frames: Int, host: HostTiming, plan: MidiPlan,
                 incoming: UnsafePointer<AUv3Unit.MIDIEventBytes>, incomingCount: Int,
                 out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int, fromTrack: Bool = false, record: Bool = true,
                 sharedChase: MIDIActiveTable? = nil) -> Int {
        let n = playLive(frames: frames, host: host, incoming: incoming, incomingCount: incomingCount,
                         out: out, capacity: capacity, fromTrack: fromTrack, record: record)
        let count = playPlan(frames: frames, host: host, plan: plan, out: out, from: n, capacity: capacity, sharedChase: sharedChase)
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
            let key = e.noteAddress.packed
            switch kind {
            case 0x90 where e.b2 > 0:
                let pressed = Int(e.b1)
                guard let slot = liveHeld.acquire(key) else { continue }
                if liveHeld.entries[slot].mapped >= 0 {
                    let previous = liveHeld.entries[slot]
                    if previous.output >= 0 {
                        emit(out, &n, capacity: capacity, frame: frame, event: previous.event.releaseEvent())
                    }
                    if record {
                        captureEvent(e.remappedPitch(UInt8(previous.mapped)).releaseEvent(), sourceKey: key,
                                     frame: frame, host: captureHost, framesPerBeat: fpb)
                    }
                }
                let previous = lastPressed >= 0 ? lastPressed : nil
                lastPressed = pressed
                let mapped: Int? = !fromTrack && e.port == MIDIPortIDs.chordSurface
                    ? pressed
                    : MusicScale.liveNote(pressed, mask: scaleMask, root: scaleRoot,
                                          mapToWhites: whites, rejectOut: rejectOut,
                                          previous: previous, sounding: { p in liveSounding(p, except: slot) })
                guard let sounded = mapped else {
                    liveHeld.entries[slot].mapped = Self.rejected
                    liveHeld.entries[slot].output = -1
                    continue
                }
                liveHeld.entries[slot].mapped = Int16(sounded)
                if let played = shape.note(pitch: sounded, velocity: Int(e.b2)) {
                    let shaped = e.remappedPitch(UInt8(played.pitch), velocity: UInt8(played.velocity))
                    liveHeld.entries[slot].output = Int16(played.pitch)
                    liveHeld.entries[slot].event = shaped
                    emit(out, &n, capacity: capacity, frame: frame, event: shaped)
                } else {
                    liveHeld.entries[slot].output = -1
                }
                if record { captureEvent(e.remappedPitch(UInt8(sounded)), sourceKey: key, frame: frame, host: captureHost, framesPerBeat: fpb) }
            case 0x80, 0x90:
                let slot = liveHeld.find(key)
                if let slot, liveHeld.entries[slot].mapped == Self.rejected {
                    liveHeld.remove(slot); continue
                }
                let entry = slot.map { liveHeld.entries[$0] }
                let sounded = entry.map { Int($0.mapped) } ?? Int(e.b1)
                let outPitch = entry.map { Int($0.output) } ?? (shape.pitch(Int(e.b1)) ?? -1)
                if let slot { liveHeld.remove(slot) }
                // MIDI 2 note-off retains its original release velocity and attribute.
                var off = e
                if kind == 0x90 { off = e.releaseEvent() }
                if outPitch >= 0 { emit(out, &n, capacity: capacity, frame: frame, event: off.remappedPitch(UInt8(outPitch))) }
                if record, sounded >= 0 { captureEvent(off.remappedPitch(UInt8(sounded)), sourceKey: key, frame: frame, host: captureHost, framesPerBeat: fpb) }
            case 0xA0, 0x00, 0x10, 0x60, 0xF0:
                guard kind == 0xA0 || e.ump?.isNoteAddressed == true else { continue }
                // Native per-note controllers follow exactly the same mapped note as
                // the corresponding attack, not another channel's same pitch.
                if let slot = liveHeld.find(key) {
                    let entry = liveHeld.entries[slot]
                    if entry.mapped == Self.rejected { continue }
                    if entry.output >= 0 { emit(out, &n, capacity: capacity, frame: frame, event: e.remappedPitch(UInt8(entry.output))) }
                    if record, entry.mapped >= 0, e.ump != nil { captureEvent(e.remappedPitch(UInt8(entry.mapped)), sourceKey: key, frame: frame, host: captureHost, framesPerBeat: fpb) }
                } else {
                    if let p = shape.pitch(Int(e.b1)) { emit(out, &n, capacity: capacity, frame: frame, event: e.remappedPitch(UInt8(p))) }
                    if record, e.ump != nil { captureEvent(e, sourceKey: key, frame: frame, host: captureHost, framesPerBeat: fpb) }
                }
            case 0xB0 where e.b1 == 123 || e.b1 == 120:
                if record { captureEvent(e, sourceKey: key, frame: frame, host: captureHost, framesPerBeat: fpb) }
                releaseLive(out, &n, capacity: capacity, frame: frame, matching: e.ump != nil ? e.noteAddress : nil)
                emit(out, &n, capacity: capacity, frame: frame, event: e)
            default:
                emit(out, &n, capacity: capacity, frame: frame, event: e)
                if record { captureEvent(e, sourceKey: key, frame: frame, host: captureHost, framesPerBeat: fpb) }
            }
        }
        if record {
            closePunch(frames: frames, host: host, framesPerBeat: fpb)
            finishRecordCycleBlock(frames: frames, host: captureHost, framesPerBeat: fpb)
        }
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
            var e = events[i]
            guard e.length > 0 else { continue }
            if e.b0 & 0xF0 == 0x90 && e.b2 == 0 { e = e.releaseEvent() }
            captureEvent(e, sourceKey: e.noteAddress.packed, frame: Int(e.sampleOffset), host: captureHost, framesPerBeat: fpb)
        }
        closePunch(frames: frames, host: host, framesPerBeat: fpb)
        finishRecordCycleBlock(frames: frames, host: captureHost, framesPerBeat: fpb)
    }

    /// Observe the audible lap before its events, and at the end of a quiet block.
    /// A held note must finish at the old cycle end even when its key goes up
    /// after the wrap or the transport is stopped before any further input.
    @inline(__always) private func observeRecordCycle(_ lap: UInt32?, host: HostTiming) {
        guard let lap else { recordCycleRun = nil; recordCycleLap = nil; return }
        if recordCycleRun == host.run, let old = recordCycleLap, old != lap {
            // If the main-thread drain owns the ring, try the marker again on
            // the next block. Every subsequent event still carries its own lap.
            guard recordRing.push(beat: host.captureCycleEndBeat, status: 0, data1: 0, data2: 0,
                                  cycleLap: lap, cycleBoundary: true) else { return }
        }
        recordCycleRun = host.run
        recordCycleLap = lap
    }

    @inline(__always) private func finishRecordCycleBlock(frames: Int, host: HostTiming, framesPerBeat: Double) {
        guard recordCycleRun != nil || recordCycleLap != nil else { return }
        let end = host.midiRecordPosition(frame: max(0, frames - 1), framesPerBeat: framesPerBeat)
        guard let lap = end.lap else { recordCycleRun = nil; recordCycleLap = nil; return }
        // Non-target and silent players must never produce recurring recording
        // markers simply because the project is recording on another track.
        guard recordCycleRun == host.run, let previous = recordCycleLap, previous != lap else { return }
        observeRecordCycle(lap, host: host)
        // A quiet boundary ends the current capture pass. No more markers
        // until actual captured input initializes this cursor again.
        if recordCycleLap == lap { recordCycleRun = nil; recordCycleLap = nil }
    }

    /// Audio thread. One live event at `frame` of this block into the take (while recording) or
    /// Flashback Capture (while not): a note-on, a note-off (0x80) or a controller.
    @inline(__always)
    private func captureEvent(_ e: AUv3Unit.MIDIEventBytes, sourceKey: UInt32, frame: Int, host: HostTiming, framesPerBeat: Double) {
        let at = host.beat + (framesPerBeat > 0 ? Double(frame) / framesPerBeat : 0)
            - host.liveShiftBeats - (host.playing ? host.midiInputShiftBeats : 0)
        let capture = host.midiRecordPosition(frame: frame, framesPerBeat: framesPerBeat)
        let kind = e.b0 & 0xF0
        let u = e.ump != nil ? e.nativeVoice : nil
        let w0 = u?.word0 ?? 0, w1 = u?.word1 ?? 0
        @inline(__always) func store(_ beat: Double) {
            observeRecordCycle(capture.lap, host: host)
            recordRing.push(beat: beat, status: e.b0, data1: e.b1, data2: e.b2, port: e.port,
                            umpWord0: w0, umpWord1: w1, sourceKey: sourceKey, cycleLap: capture.lap)
        }
        @inline(__always) func remember(_ beat: Double) {
            flashback.push(beat: beat, clock: host.clock + Int64(frame), run: host.run, lap: host.lap, playing: host.playing,
                           status: e.b0, pitch: e.b1, velocity: e.b2, port: e.port,
                           umpWord0: w0, umpWord1: w1, sourceKey: sourceKey)
        }
        if kind == 0x90 && e.b2 > 0 {
            if host.recording && host.playing && host.punchInBeat.isFinite {
                if PunchRange.contains(at, punchIn: host.punchInBeat, punchOut: host.punchOutBeat) && at >= host.recordFromBeat,
                   let slot = punchHeld.acquire(sourceKey) {
                    punchHeld.entries[slot].event = e
                    store(at)
                }
            } else if host.recording && host.playing && capture.beat >= host.recordFromBeat - 1 {
                store(max(capture.beat, host.recordFromBeat))
            } else if !host.recording { remember(at) }
        } else if kind == 0x80 {
            if host.punchInBeat.isFinite {
                if let slot = punchHeld.find(sourceKey) {
                    punchHeld.remove(slot); store(min(at, host.punchOutBeat))
                }
            } else if host.recording && host.playing { store(max(capture.beat, host.recordFromBeat)) }
            remember(at)
        } else if kind == 0xB0 && (e.b1 == 123 || e.b1 == 120) {
            remember(host.beat)
        } else {
            guard u != nil || MidiControl.from(status: e.b0, data1: e.b1, data2: e.b2, beat: 0) != nil else { return }
            if !host.recording { remember(at); return }
            guard host.playing else { return }
            if host.punchInBeat.isFinite {
                if PunchRange.contains(at, punchIn: host.punchInBeat, punchOut: host.punchOutBeat) && at >= host.recordFromBeat { store(at) }
            } else { store(max(capture.beat, host.recordFromBeat)) }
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
        let key = MIDINoteAddress.packed(port: 0, group: 0, status: status, pitch: pitch)
        if status & 0xF0 == 0x90 && velocity > 0 {
            guard at >= host.recordFromBeat - 1e-9 else { return }
            if host.punchInBeat.isFinite {
                guard PunchRange.contains(at, punchIn: host.punchInBeat, punchOut: host.punchOutBeat) else { return }
                guard let slot = punchHeld.acquire(key) else { return }
                punchHeld.entries[slot].event = AUv3Unit.MIDIEventBytes(sampleOffset: 0, length: 3, b0: status, b1: pitch, b2: velocity)
            }
            recordRing.push(beat: at, status: 0x90, data1: pitch, data2: velocity)
        } else if host.punchInBeat.isFinite {
            if let slot = punchHeld.find(key) {
                punchHeld.remove(slot)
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
        guard punchHeld.active > 0 else { return }
        let b0 = host.beat
        let b1 = framesPerBeat > 0 ? b0 + Double(frames) / framesPerBeat : b0
        let push = host.recording && host.punchInBeat.isFinite
        if !push || b1 > host.punchOutBeat || b0 < host.punchInBeat {
            for i in punchHeld.usedSlots where punchHeld.contains(i) {
                let entry = punchHeld.entries[i], off = entry.event.releaseEvent()
                if push { recordRing.push(beat: host.punchOutBeat, status: off.b0, data1: off.b1, data2: off.b2,
                                          port: off.port, umpWord0: off.umpWord0, umpWord1: off.umpWord1, sourceKey: entry.key) }
            }
            punchHeld.clear()
        }
    }

    /// Audio thread. Piano roll auditions and the plan (the track's regions) for this block,
    /// written into `out` after the `from` events already there. Returns the new count.
    @inline(__always)
    /// The plan's (and piano roll auditions') events for this block, after `from`. They carry
    /// `regionPort`, so a MIDI FX can tell written notes from keys being played (the ARP latches
    /// only played keys: a region's notes end when they end).
    func playPlan(frames: Int, host: HostTiming, plan: MidiPlan,
                  out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, from: Int, capacity: Int, sharedChase: MIDIActiveTable? = nil) -> Int {
        let n = planEvents(frames: frames, host: host, plan: plan, out: out, from: from, capacity: capacity,
                           chaseScratch: sharedChase ?? localChaseScratch)
        for i in from..<max(from, n) { out[i].port = MidiTrackPlayer.regionPort }
        return n
    }
    /// The `port` a region's events carry (live input uses 0 … the number of MIDI devices).
    static let regionPort: UInt8 = MIDIEventOrdering.regionPort

    private func planEvents(frames: Int, host: HostTiming, plan: MidiPlan,
                            out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, from: Int, capacity: Int, chaseScratch: MIDIActiveTable?) -> Int {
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
            chaseControls(plan, out, &n, capacity: capacity, perNote: false)
            if let chaseScratch {
                if chaseNotes {
                    chaseHeldNotes(plan.events, at: b0, lap: host.lap, out, &n, capacity: capacity, chaseScratch: chaseScratch)
                } else {
                    pickUpEarlyNotes(plan.events, before: b0, framesPerBeat: framesPerBeat, sampleRate: host.sampleRate,
                                     out, &n, capacity: capacity, chaseScratch: chaseScratch)
                }
            }
            chaseControls(plan, out, &n, capacity: capacity, perNote: true)
        } else if ObjectIdentifier(plan) != lastPlan {
            // A new plan (a note was just recorded, or the region was edited) while playing: find
            // our place in it by its exact song frame. Keeping the old index replayed notes already played — a
            // just-recorded note fired again behind the playhead and choked the one being held.
            cursor = MidiTrackPlayer.firstIndex(in: plan.events, atOrAfterFrame: host.frame, framesPerBeat: framesPerBeat)
            controlCursor = MidiTrackPlayer.firstControl(in: plan.controls, atOrAfterFrame: host.frame, framesPerBeat: framesPerBeat)
            // A note taken out of the clip while it sounds (a step cleared in a sequencer, a note
            // deleted in the piano roll) stops now (Nov 6): its note-off left with it, so
            // it used to ring until the next stop.
            if let chaseScratch { releaseDropped(plan.events, upTo: cursor, out, &n, capacity: capacity, chaseScratch: chaseScratch) }
            else { releasePlan(out, &n, capacity: capacity, frame: 0, reset: !shape.noReset) }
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
            let key = ev.address
            if ev.velocity > 0 {
                guard let slot = planHeld.acquire(key) else { cursor += 1; continue }
                if ev.chance < 100 {
                    chanceState ^= chanceState << 13
                    chanceState ^= chanceState >> 7
                    chanceState ^= chanceState << 17
                    if UInt8(chanceState % 100) >= ev.chance {
                        if planHeld.entries[slot].skipped < .max { planHeld.entries[slot].skipped += 1 }
                        cursor += 1; continue
                    }
                }
                if planHeld.entries[slot].count > 0 {
                    emit(out, &n, capacity: capacity, frame: frame, event: planHeld.entries[slot].event.releaseEvent())
                }
                emit(out, &n, capacity: capacity, frame: frame, event: ev.midi)
                planHeld.entries[slot].event = ev.midi
                if planHeld.entries[slot].count < .max { planHeld.entries[slot].count += 1 }
                planHeld.entries[slot].start = ev.beat
            } else if let slot = planHeld.find(key) {
                if planHeld.entries[slot].skipped > 0 { planHeld.entries[slot].skipped -= 1 }
                else if planHeld.entries[slot].count > 0 {
                    planHeld.entries[slot].count -= 1
                    if planHeld.entries[slot].count == 0 {
                        emit(out, &n, capacity: capacity, frame: frame, event: ev.midi)
                    }
                }
                if planHeld.entries[slot].count == 0 && planHeld.entries[slot].skipped == 0 { planHeld.remove(slot) }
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

    /// Scratch is reused for chase / early pickup / plan replacement, never allocated in render.
    private let localChaseScratch: MIDIActiveTable?
    // The actual audio graph supplies one table per rendering thread. Standalone
    // players/tests keep their own; either path is allocated before rendering.
    init(usesSharedChase: Bool = false) { localChaseScratch = usesSharedChase ? nil : MIDIActiveTable() }
    var noteStateBytes: Int { planHeld.reservedBytes + liveHeld.reservedBytes + punchHeld.reservedBytes + nativeResets.reservedBytes + (localChaseScratch?.reservedBytes ?? 0) }

    @inline(__always) private func countNote(_ ev: MidiPlan.Event, in table: MIDIActiveTable) {
        if ev.velocity > 0 {
            guard let slot = table.acquire(ev.address) else { return }
            if table.entries[slot].count < .max { table.entries[slot].count += 1 }
            table.entries[slot].event = ev.midi; table.entries[slot].start = ev.beat
        } else if let slot = table.find(ev.address), table.entries[slot].count > 0 {
            table.entries[slot].count -= 1
            if table.entries[slot].count == 0 { table.remove(slot) }
        }
    }

    @inline(__always) private func deliverChased(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                                _ n: inout Int, capacity: Int, chaseScratch: MIDIActiveTable) {
        for i in chaseScratch.usedSlots where chaseScratch.contains(i) && chaseScratch.entries[i].count > 0 {
            let entry = chaseScratch.entries[i]
            guard let slot = planHeld.acquire(entry.key) else { continue }
            planHeld.copyValue(entry, at: slot)
            emit(out, &n, capacity: capacity, frame: 0, event: entry.event)
        }
        chaseScratch.clear()
    }

    /// Notes starting a fraction early may be picked up on a jump.
    @inline(__always) private func pickUpEarlyNotes(_ events: [MidiPlan.Event], before beat: Double, framesPerBeat: Double,
                                                    sampleRate: Double, _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                                    _ n: inout Int, capacity: Int, chaseScratch: MIDIActiveTable) {
        guard framesPerBeat > 0, cursor > 0 else { return }
        let windowStart = beat - Self.earlyNoteSeconds * sampleRate / framesPerBeat
        var first = cursor
        while first > 0 && events[first - 1].beat >= windowStart { first -= 1 }
        guard first < cursor else { return }
        chaseScratch.clear()
        for i in first..<cursor { countNote(events[i], in: chaseScratch) }
        var j = cursor
        while j < events.count && events[j].beat <= beat {
            if events[j].velocity == 0 { countNote(events[j], in: chaseScratch) }
            j += 1
        }
        deliverChased(out, &n, capacity: capacity, chaseScratch: chaseScratch)
    }

    /// A locate chases the last attack for each group/channel/pitch and its full
    /// native velocity/attribute, including overlapping notes on different channels.
    @inline(__always) private func chaseHeldNotes(_ events: [MidiPlan.Event], at beat: Double, lap: UInt32,
                                                  _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                                  _ n: inout Int, capacity: Int, chaseScratch: MIDIActiveTable) {
        chaseScratch.clear()
        for i in 0..<min(cursor, events.count) where events[i].plays(on: lap) { countNote(events[i], in: chaseScratch) }
        while cursor < events.count && events[cursor].beat <= beat && events[cursor].velocity == 0 {
            let ev = events[cursor]
            if ev.plays(on: lap) { countNote(ev, in: chaseScratch) }
            cursor += 1
        }
        deliverChased(out, &n, capacity: capacity, chaseScratch: chaseScratch)
    }

    @inline(__always) private func releaseDropped(_ events: [MidiPlan.Event], upTo cursor: Int,
                                                  _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, chaseScratch: MIDIActiveTable) {
        guard planHeld.active > 0 else { return }
        chaseScratch.clear()
        for i in 0..<min(cursor, events.count) { countNote(events[i], in: chaseScratch) }
        for i in planHeld.usedSlots where planHeld.contains(i) {
            let entry = planHeld.entries[i]
            let held = chaseScratch.find(entry.key).map { chaseScratch.entries[$0].count } ?? 0
            if entry.count > held {
                planHeld.entries[i].count = held
                if held == 0 { emit(out, &n, capacity: capacity, frame: 0, event: entry.event.releaseEvent()) }
            }
            if planHeld.entries[i].count == 0 && planHeld.entries[i].skipped == 0 { planHeld.remove(i) }
        }
        chaseScratch.clear()
    }

    @inline(__always) private func releasePlan(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int,
                                               reset: Bool = true) {
        if planHeld.active > 0 {
            for i in planHeld.usedSlots where planHeld.contains(i) && planHeld.entries[i].count > 0 {
                emit(out, &n, capacity: capacity, frame: frame, event: planHeld.entries[i].event.releaseEvent())
            }
            planHeld.clear()
        }
        guard reset else { return }
        if planPedalDown { emit(out, &n, capacity: capacity, frame: frame, 0xB0, 64, 0); planPedalDown = false }
        if planBendOff { emit(out, &n, capacity: capacity, frame: frame, 0xE0, 0, 64); planBendOff = false }
        if planPressureOn { emit(out, &n, capacity: capacity, frame: frame, 0xD0, 0, 0); planPressureOn = false }
        if nativeResets.active > 0 {
            for i in nativeResets.usedSlots where nativeResets.contains(i) {
                emit(out, &n, capacity: capacity, frame: frame, event: nativeResets.entries[i].event)
            }
            nativeResets.clear()
        }
    }

    /// Audio thread. One recorded controller out, keeping track of what it leaves set.
    @inline(__always) private func playControl(_ c: MidiPlan.Control, _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                               _ n: inout Int, capacity: Int, frame: Int) {
        let event = c.midi
        if let u = event.ump {
            let rest: UInt32
            switch u.kind {
            case 0xB0 where u.index == 64: rest = 0
            case 0xE0, 0x60: rest = 0x80000000
            case 0xA0, 0xD0: rest = 0
            default: emit(out, &n, capacity: capacity, frame: frame, event: event); return
            }
            let key = (u.word0 & 0x0FFFFFFF) + 1
            if u.word1 == rest {
                if let slot = nativeResets.find(key) { nativeResets.remove(slot) }
            } else {
                guard let slot = nativeResets.acquire(key) else { return }
                nativeResets.entries[slot].event = AUv3Unit.MIDIEventBytes(ump: u.withControllerValue(rest))
            }
            emit(out, &n, capacity: capacity, frame: frame, event: event)
            return
        }
        emit(out, &n, capacity: capacity, frame: frame, event: event)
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
                                                 _ n: inout Int, capacity: Int, perNote: Bool) {
        let slots = perNote ? plan.noteChaseSlots : plan.channelChaseSlots
        guard !slots.isEmpty, controlCursor > 0 else { return }
        let controls = plan.controls
        var left = slots.count
        var i = controlCursor - 1
        while i >= 0 && left > 0 {
            let c = controls[i]
            let u = c.midi.ump
            let addressed = u?.isNoteAddressed == true
            let s = c.address
            if s >= 0 && addressed == perNote && !chaseFound[s] {
                chaseFound[s] = true
                left -= 1
                if !perNote || (u.map { planHeld.find(MIDINoteAddress.packed(port: 0, group: $0.group, status: $0.status, pitch: $0.index)) != nil } ?? false) {
                    playControl(c, out, &n, capacity: capacity, frame: 0)
                }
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

    @inline(__always) private func releaseLive(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int,
                                               matching address: MIDINoteAddress? = nil) {
        guard liveHeld.active > 0 else { return }
        for i in liveHeld.usedSlots where liveHeld.contains(i) {
            let entry = liveHeld.entries[i]
            if let address {
                // Address is from the incoming channel mode message. Compare the
                // packed input address excluding note number, not the shaped pitch.
                let prefix = (entry.key - 1) >> 7
                let target = (address.packed - 1) >> 7
                if prefix != target { continue }
            }
            if entry.mapped >= 0 && entry.output >= 0 { emit(out, &n, capacity: capacity, frame: frame, event: entry.event.releaseEvent()) }
            liveHeld.remove(i)
        }
        if liveHeld.active == 0 { liveHeld.clear() }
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
        preview.take { playback in
            releasePreview(out, &n, capacity: capacity, frame: 0)
            previewPlayback = playback.map { Unmanaged.passUnretained($0) }
            previewFrames = 0
            previewNext = -1
            previewWasPlaying = host.playing
            previewRun = host.run
            previewLap = host.lap
        }
        guard let playback = previewPlayback?.takeUnretainedValue(), fpb > 0 else { return }
        let clip = playback.clip
        let length = clip.lengthBeats
        // Stopping starts the stopped clock from the clip's top again; play locks it to the bars.
        // A locate by a whole loop still resets held voices even if its modulo beat is identical.
        let changedTransport = host.playing != previewWasPlaying
            || (host.playing && (host.run != previewRun || host.lap != previewLap))
        if host.playing != previewWasPlaying { previewFrames = 0 }
        previewWasPlaying = host.playing
        previewRun = host.run
        previewLap = host.lap
        let raw = host.playing ? host.beat : Double(previewFrames) / fpb
        var b0 = raw - (raw / length).rounded(.down) * length
        if b0 >= length { b0 = 0 }
        if !host.playing { previewFrames += Int64(frames) }
        let events = clip.events
        // The exact next block may be at beat zero while floating-point addition
        // left the preceding block a hair below the loop length. This is the
        // normal boundary: play the stored native release, not a synthetic off.
        if !changedTransport && previewNext >= length - 1e-9 && b0 <= 1e-9 {
            previewNext = 0; previewCursor = 0
            previewLoopReset = clip.hasNative
        }
        if changedTransport || abs(b0 - previewNext) > 1e-6 {
            // Started, located, looped by the song, or played / stopped: what sounds stops, and
            // the clip picks up at the first event from here.
            if previewNext >= 0 { releasePreview(out, &n, capacity: capacity, frame: 0) }
            previewCursor = MidiTrackPlayer.firstPreview(in: events, atOrAfter: b0)
        }
        var left = Double(frames) / fpb        // beats still to play in this block
        var at = 0.0                           // frames into the block where `b0` sits
        while left > 1e-12 {
            if previewLoopReset {
                let frame = max(0, Int((at + 1e-6).rounded(.down)))
                // A round-off sliver of beat time can remain at the end of a block.
                // Keep the boundary reset pending for the next block rather than
                // moving it (and its release/attack) one sample earlier.
                guard frame < frames else { break }
                resetPreviewControllers(out, &n, capacity: capacity, frame: frame)
                previewLoopReset = false
            }
            let end = min(b0 + left, length)
            while previewCursor < events.count && events[previewCursor].beat < end {
                let e = events[previewCursor]
                // A whole frame a hair short in floating point is that frame, not the one before.
                let frame = max(0, Int((at + (e.beat - b0) * fpb + 1e-6).rounded(.down)))
                // Float beat arithmetic can make an event exactly on the next
                // block's first sample compare just below this block's end beat.
                // Reject that offset without consuming the event; it must not be
                // clamped to the final sample of this block.
                guard frame < frames else { break }
                previewCursor += 1
                if let voice = e.voice {
                    playNativePreview(voice, playback: playback, out, &n, capacity: capacity, frame: frame)
                    continue
                }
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
            if end >= length {
                b0 = 0; previewCursor = 0
                previewLoopReset = clip.hasNative
            } else { b0 = end }
        }
        previewNext = b0
    }

    /// Native preview uses the original address as its key, just like live MIDI.
    /// A later track transpose must not make the old attack's release target a
    /// different voice. Do not send per-note controls to rejected notes.
    @inline(__always) private func playNativePreview(_ voice: UMPVoice, playback: MIDIPreviewPlayback,
                                                      _ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                                      _ n: inout Int, capacity: Int, frame: Int) {
        guard let held = playback.nativeHeld, let resets = playback.nativeResets else { return }
        let event = AUv3Unit.MIDIEventBytes(ump: voice, port: Self.regionPort)
        let key = event.noteAddress.packed
        if voice.isNoteOn {
            guard let slot = held.acquire(key) else { return }
            let previous = held.entries[slot]
            guard let played = shape.note(pitch: Int(voice.index), velocity: Int(event.b2)),
                  capacity - n >= (previous.count > 0 ? 2 : 1) else {
                if previous.skipped < .max { held.entries[slot].skipped += 1 }
                return
            }
            if previous.count > 0 {
                // Repeated attacks of one native address retrigger; other groups /
                // channels on the same pitch remain independent. The matching
                // releases finish the address only after the final overlapping note.
                emit(out, &n, capacity: capacity, frame: frame, event: previous.event.releaseEvent())
            }
            let shaped = event.remappedPitch(UInt8(played.pitch), velocity: UInt8(played.velocity))
            held.entries[slot].output = Int16(played.pitch)
            held.entries[slot].event = shaped
            if previous.count < .max { held.entries[slot].count += 1 }
            emit(out, &n, capacity: capacity, frame: frame, event: shaped)
            return
        }
        if voice.isNoteOff {
            guard let slot = held.find(key) else { return }
            let entry = held.entries[slot]
            if entry.skipped > 0 {
                held.entries[slot].skipped -= 1
            } else if entry.count > 0 {
                held.entries[slot].count -= 1
                if entry.count == 1 && entry.output >= 0 {
                    emit(out, &n, capacity: capacity, frame: frame, event: event.remappedPitch(UInt8(entry.output)))
                    held.entries[slot].output = -1
                }
            }
            if held.entries[slot].count == 0 && held.entries[slot].skipped == 0 { held.remove(slot) }
            return
        }
        var shaped = event
        if voice.isNoteAddressed {
            let pitch: Int
            if let slot = held.find(key) {
                pitch = Int(held.entries[slot].output)
            } else {
                // Per-note setup before the attack follows the same pitch limits
                // and transpose as the note, even though it is not held yet.
                pitch = shape.pitch(Int(voice.index)) ?? -1
            }
            guard pitch >= 0 else { return }
            shaped = event.remappedPitch(UInt8(pitch))
        }
        // Only these temporary expression controls have an established rest
        // value (same policy as MidiPlan). Keep full address on rests; don't
        // approximate with a channel-1 reset or alter any project parameter.
        guard let u = shaped.ump, n < capacity else { return }
        let rest: UInt32
        switch u.kind {
        case 0xB0 where u.index == 64: rest = 0
        case 0xE0, 0x60: rest = 0x80000000
        case 0xA0, 0xD0: rest = 0
        default:
            emit(out, &n, capacity: capacity, frame: frame, event: shaped)
            return
        }
        let resetKey = (u.word0 & 0x0FFFFFFF) + 1
        if u.word1 == rest {
            if let slot = resets.find(resetKey) { resets.remove(slot) }
        } else {
            guard let slot = resets.acquire(resetKey) else { return }
            resets.entries[slot].event = AUv3Unit.MIDIEventBytes(ump: u.withControllerValue(rest), port: Self.regionPort)
        }
        emit(out, &n, capacity: capacity, frame: frame, event: shaped)
    }

    @inline(__always) private func resetPreviewControllers(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>,
                                                          _ n: inout Int, capacity: Int, frame: Int) {
        guard let resets = previewPlayback?.takeUnretainedValue().nativeResets, resets.active > 0 else { return }
        for i in resets.usedSlots where resets.contains(i) {
            emit(out, &n, capacity: capacity, frame: frame, event: resets.entries[i].event)
        }
        resets.clear()
    }

    /// Audio thread. Every note the preview holds, off.
    @inline(__always) private func releasePreview(_ out: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, _ n: inout Int, capacity: Int, frame: Int) {
        if let held = previewPlayback?.takeUnretainedValue().nativeHeld, held.active > 0 {
            for i in held.usedSlots where held.contains(i) && held.entries[i].output >= 0 {
                emit(out, &n, capacity: capacity, frame: frame, event: held.entries[i].event.releaseEvent())
            }
            held.clear()
        }
        resetPreviewControllers(out, &n, capacity: capacity, frame: frame)
        previewLoopReset = false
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
