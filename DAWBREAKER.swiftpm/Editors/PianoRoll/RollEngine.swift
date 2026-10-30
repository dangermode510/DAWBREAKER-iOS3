// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - The real-time engine
//
// Runs on the audio thread (the AUv3's render block, or the standalone app's audio callback).
// It plays the current PlaybackPlan in time with the host (HOST SYNC) or its own transport,
// remaps keys played in through the scale lock, records them, and hands every note out as MIDI
// with a sample offset. Nothing here allocates, waits or frees memory; everything it needs is
// made up front and swapped in through Handoffs.

struct HostTiming {
    var tempo: Double = 0
    var beat: Double = 0          // quarter notes from the host's zero
    var playing = false
    var valid = false
}

final class RollEngine {
    let params = ParamStore()
    let planHandoff = Handoff<PlaybackPlan>()
    let events = EventQueue()
    let record = RecordRing()
    /// Standalone only: the sound you hear while editing (nil in the plug-in; the host's instrument plays).
    var synth: PreviewSynth?

    private(set) var sampleRate: Double = 48_000

    // Read by the faceplate on a timer, written on the audio thread (whole words).
    private(set) var displayTick: Double = 0        // where the playhead is, in the loop
    private(set) var displayPlaying = false
    private(set) var displayRecording = false
    private(set) var displayCountIn: Int = 0        // beats of count-in left (0 = none)
    private(set) var displayTempo: Double = 92
    private(set) var displayHostSeen = false        // a host gave timing this block

    // Main thread writes, audio thread reads.
    private var scaleMask: UInt16 = 0
    private var barTicks: Int32 = Int32(Ticks.bar)
    private var countInBars: Int32 = 1
    private var metronome = true

    // MARK: Audio-thread state

    private var plan: PlaybackPlan?
    private var retiring: PlaybackPlan?
    private var cursor = 0                 // next plan note to schedule
    private var controlCursor = 0
    private var pass: Int64 = 0            // loop pass of the scan cursor
    private var controlPass: Int64 = 0
    private var scanned = false            // the cursors are placed for the current play position

    private var ownPlaying = false
    private var ownTick: Double = 0        // own transport position (continuous)
    private var hostWasPlaying = false
    private var lastBlockEnd: Double = 0   // continuous ticks

    private var recording = false
    private var armed = false
    private var countInTicks: Double = 0

    private struct Pending { var framesUntil: Int32; var lengthFrames: Int32; var pitch: UInt8; var velocity: UInt8; var channel: UInt8; var mpe: UInt8; var tick: Int32 }
    private struct Active { var framesUntil: Int32; var pitch: UInt8; var channel: UInt8; var live: Bool }
    private struct OutEvent { var frame: Int32; var status: UInt8; var d1: UInt8; var d2: UInt8 }

    private let pending: UnsafeMutablePointer<Pending>
    private var pendingCount = 0
    private let pendingCapacity = 1024
    private let active: UnsafeMutablePointer<Active>
    private var activeCount = 0
    private let activeCapacity = 256
    private let out: UnsafeMutablePointer<OutEvent>
    private(set) var midiOutCount = 0
    private let outCapacity = 4096
    /// What a key played in is sounding as: (channel * 128 + pitch) -> mapped pitch + 1, 0 = silent.
    /// What a key played in is sounding as: up to 6 notes per (channel, key) for chord mode.
    private let liveMap: UnsafeMutablePointer<UInt8>
    private let liveCount: UnsafeMutablePointer<UInt8>
    static let liveSlots = 6
    /// Chord mode: one key = one chord of the key. Built on the main thread, handed over.
    let chordHandoff = Handoff<ChordMap>()
    private var chordMap: ChordMap?
    private var retiringChords: ChordMap?

    init() {
        pending = .allocate(capacity: pendingCapacity)
        pending.initialize(repeating: Pending(framesUntil: 0, lengthFrames: 0, pitch: 0, velocity: 0, channel: 0, mpe: 64, tick: 0), count: pendingCapacity)
        active = .allocate(capacity: activeCapacity)
        active.initialize(repeating: Active(framesUntil: 0, pitch: 0, channel: 0, live: false), count: activeCapacity)
        out = .allocate(capacity: outCapacity)
        out.initialize(repeating: OutEvent(frame: 0, status: 0, d1: 0, d2: 0), count: outCapacity)
        liveMap = .allocate(capacity: 16 * 128 * RollEngine.liveSlots)
        liveMap.initialize(repeating: 0, count: 16 * 128 * RollEngine.liveSlots)
        liveCount = .allocate(capacity: 16 * 128)
        liveCount.initialize(repeating: 0, count: 16 * 128)
    }

    deinit {
        pending.deallocate(); active.deallocate(); out.deallocate(); liveMap.deallocate(); liveCount.deallocate()
    }

    // MARK: Main thread

    func prepare(sampleRate: Double) {
        self.sampleRate = sampleRate
        synth?.prepare(sampleRate: sampleRate)
    }

    func setScale(mask: UInt16) { scaleMask = mask }
    func setBar(ticks: Int) { barTicks = Int32(max(Ticks.quarter, ticks)) }
    func setCountIn(bars: Int) { countInBars = Int32(max(0, min(bars, 4))) }
    func setMetronome(_ on: Bool) { metronome = on }

    func send(_ event: REvent) { events.push(event) }

    // MARK: Audio thread: MIDI from the host's render block

    @inline(__always)
    func hostMIDI(frame: Int, status: UInt8, data1: UInt8, data2: UInt8) {
        let kind = status & 0xF0
        let channel = status & 0x0F
        switch kind {
        case 0x90 where data2 > 0: liveNoteOn(pitch: data1, velocity: data2, channel: channel, frame: frame)
        case 0x80, 0x90: liveNoteOff(pitch: data1, channel: channel, frame: frame)
        case 0xB0 where data1 == 123 || data1 == 120: allNotesOff(frame: frame)
        default: emit(frame: frame, status: status, d1: data1, d2: data2)     // CC, pitch bend, pressure pass through
        }
    }

    // MARK: Audio thread: the block

    /// Audio thread: first thing in every block, before any MIDI from the host is handed in.
    @inline(__always)
    func beginBlock() { midiOutCount = 0 }

    /// Advances the roll by `frames`. `host` is the DAW's timing (nil in standalone). Call
    /// `beginBlock()` first; afterwards `forEachMIDIOut` has every message for this block.
    func process(frames: Int, host: HostTiming?) {
        pickUpPlan()
        pickUpChords()
        drainEvents()

        let follow = host != nil && host!.valid && params.get(.hostSync) > 0.5
        displayHostSeen = host?.valid ?? false
        var tempo = Double(params.get(.tempo))
        if let host, host.valid, host.tempo > 0 { tempo = host.tempo }
        tempo = max(20, min(300, tempo))
        displayTempo = tempo
        let ticksPerFrame = tempo / 60 * Double(Ticks.ppq) / sampleRate
        let framesPerTick = 1 / ticksPerFrame

        var playing: Bool
        var blockStart: Double
        if follow, let host {
            playing = host.playing
            let hostTick = host.beat * Double(Ticks.ppq)
            if playing != hostWasPlaying {
                stopAll(frame: 0); scanned = false
                // DAWBREAKER: the DAW's transport is the record switch. Armed + host starts =
                // recording; host stops = recording ends.
                if playing && armed { recording = true; armed = false; displayRecording = true }
                if !playing && recording { recording = false; displayRecording = false }
            }
            hostWasPlaying = playing
            // Keep the stream continuous while the host's clock agrees with ours; a jump is a seek.
            if abs(hostTick - lastBlockEnd) > Double(Ticks.ppq) / 2 || !scanned {
                blockStart = hostTick
                relocate(to: hostTick)
            } else {
                blockStart = lastBlockEnd
            }
            if ownPlaying { ownPlaying = false }
        } else {
            playing = ownPlaying
            blockStart = ownTick
            if !scanned, playing { relocate(to: ownTick) }
        }

        let blockEnd = blockStart + Double(frames) * ticksPerFrame
        guard let plan else {
            displayPlaying = playing
            lastBlockEnd = blockEnd
            if !follow, playing { ownTick = blockEnd }
            releasePending(frames: frames)
            releaseActive(frames: frames)
            return
        }
        let loopLen = Double(plan.loopEnd - plan.loopStart)

        if playing {
            // Count-in: the transport runs but the roll waits (own transport only).
            var scanStart = blockStart
            var scanEnd = blockEnd
            var counting = false
            if countInTicks > 0 {
                counting = true
                let used = min(countInTicks, blockEnd - blockStart)
                countInTicks -= used
                displayCountIn = Int((countInTicks / Double(Ticks.quarter)).rounded(.up))
                if countInTicks > 0 {
                    scanEnd = scanStart        // nothing from the roll this block
                } else {
                    // The roll starts where the count-in ended.
                    displayCountIn = 0
                    let remaining = blockEnd - blockStart - used
                    ownTick = Double(plan.loopStart)
                    relocate(to: ownTick)
                    scanStart = ownTick
                    scanEnd = ownTick + remaining
                    recording = armed
                    armed = false
                    displayRecording = recording
                    blockStart = scanStart - (Double(frames) * ticksPerFrame - remaining)
                }
            }
            if scanEnd > scanStart {
                scheduleNotes(plan, from: scanStart, to: scanEnd, framesPerTick: framesPerTick, blockStart: blockStart, loopLen: loopLen)
                fireControls(plan, from: scanStart, to: scanEnd, framesPerTick: framesPerTick, blockStart: blockStart, loopLen: loopLen)
            }
            if metronome && (recording || counting) {
                click(from: blockStart, to: blockEnd, framesPerTick: framesPerTick, quarterOffset: Double(plan.loopStart))
            }
            if !follow { ownTick = blockEnd }
            displayTick = localTick(blockEnd, plan: plan, loopLen: loopLen)
        } else {
            if countInTicks > 0 { countInTicks = 0; displayCountIn = 0 }
        }
        displayPlaying = playing
        lastBlockEnd = blockEnd

        releasePending(frames: frames)
        releaseActive(frames: frames)
    }

    /// Audio thread: the messages this block, in frame order.
    func forEachMIDIOut(_ body: (Int, UInt8, UInt8, UInt8) -> Void) {
        for i in 0..<midiOutCount {
            let e = out[i]
            body(Int(e.frame), e.status, e.d1, e.d2)
        }
    }

    // MARK: Internals (audio thread)

    private func pickUpPlan() {
        _ = planHandoff.retire(&retiring)
        guard retiring == nil, let next = planHandoff.take() else { return }
        let changed = plan.map { $0 !== next } ?? true
        swap(&retiring, &plan)
        plan = next
        _ = planHandoff.retire(&retiring)
        if changed {
            // Keep the position and re-place the cursors; notes already queued or sounding play out.
            scanned = false
        }
    }

    private func pickUpChords() {
        _ = chordHandoff.retire(&retiringChords)
        guard retiringChords == nil, let next = chordHandoff.take() else { return }
        swap(&retiringChords, &chordMap)
        chordMap = next
        _ = chordHandoff.retire(&retiringChords)
    }

    private func drainEvents() {
        while let e = events.pop() {
            switch e.kind {
            case .noteOn: liveNoteOn(pitch: UInt8(e.a & 0x7F), velocity: UInt8(max(1, e.b & 0x7F)), channel: UInt8(e.c & 0x0F), frame: 0)
            case .noteOff: liveNoteOff(pitch: UInt8(e.a & 0x7F), channel: UInt8(e.c & 0x0F), frame: 0)
            case .control: emit(frame: 0, status: 0xB0 | UInt8(e.c & 0x0F), d1: UInt8(e.a & 0x7F), d2: UInt8(e.b & 0x7F))
            case .pitchBend: emit(frame: 0, status: 0xE0 | UInt8(e.c & 0x0F), d1: UInt8(e.a & 0x7F), d2: UInt8((e.a >> 7) & 0x7F))
            case .play:
                startOwn(countIn: false)
            case .stop:
                ownPlaying = false
                recording = false; armed = false
                countInTicks = 0
                displayCountIn = 0
                displayRecording = false
                stopAll(frame: 0)
                if let plan { ownTick = Double(plan.loopStart); displayTick = ownTick }
            case .record:
                if e.a == 1 {
                    if ownPlaying || hostWasPlaying { recording = true; armed = false; displayRecording = true }
                    else if params.get(.hostSync) > 0.5 { armed = true }      // wait for the DAW's transport
                    else { armed = true; startOwn(countIn: true) }
                } else {
                    recording = false; armed = false; displayRecording = false
                }
            case .allOff:
                stopAll(frame: 0)
            case .locate:
                ownTick = e.value
                stopAll(frame: 0)
                scanned = false
                displayTick = e.value
            case .midiStart:
                ownTick = Double(plan?.loopStart ?? 0)
                startOwn(countIn: false)
            case .midiContinue:
                if !ownPlaying { ownPlaying = true; scanned = false }
            case .midiStop:
                ownPlaying = false; recording = false; armed = false
                stopAll(frame: 0)
                displayRecording = false
            case .midiClock, .songPosition:
                break
            }
        }
    }

    private func startOwn(countIn: Bool) {
        let start = Double(plan?.loopStart ?? 0)
        ownTick = start
        stopAll(frame: 0)
        scanned = false
        countInTicks = countIn ? Double(countInBars) * Double(barTicks) : 0
        if countInTicks > 0 {
            ownTick = start - countInTicks      // the clock runs up to the loop start
        } else if armed {
            recording = true                    // no count-in: record from the first beat
            armed = false
            displayRecording = true
        }
        ownPlaying = true
        hostWasPlaying = false
        displayCountIn = countIn ? Int(countInBars) * 4 : 0
    }

    /// Places the scan cursors for a continuous tick position.
    private func relocate(to tick: Double) {
        guard let plan else { return }
        let loopLen = Double(plan.loopEnd - plan.loopStart)
        let rel = tick - Double(plan.loopStart)
        pass = Int64((rel / loopLen).rounded(.down))
        controlPass = pass
        let local = Int32(rel - Double(pass) * loopLen) + plan.loopStart
        cursor = firstIndex(in: plan.notes, atOrAfter: local)
        controlCursor = firstControl(in: plan.controls, atOrAfter: local)
        pendingCount = 0
        scanned = true
    }

    private func firstIndex(in notes: [PlaybackPlan.PlanNote], atOrAfter tick: Int32) -> Int {
        var lo = 0, hi = notes.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if notes[mid].onTick < tick { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func firstControl(in controls: [PlaybackPlan.PlanControl], atOrAfter tick: Int32) -> Int {
        var lo = 0, hi = controls.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if controls[mid].tick < tick { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    @inline(__always)
    private func localTick(_ continuous: Double, plan: PlaybackPlan, loopLen: Double) -> Double {
        let rel = continuous - Double(plan.loopStart)
        let wrapped = rel - (rel / loopLen).rounded(.down) * loopLen
        return Double(plan.loopStart) + wrapped
    }

    /// Looks ahead a little (so a flam can play early) and queues notes with their frame offsets.
    private func scheduleNotes(_ plan: PlaybackPlan, from start: Double, to end: Double, framesPerTick: Double, blockStart: Double, loopLen: Double) {
        let lookahead = displayTempo / 60 * Double(Ticks.ppq) * 0.25     // 250 ms of ticks
        let scanEnd = end + lookahead
        let msToFrames = sampleRate / 1000
        let notes = plan.notes
        var guardCount = 0
        while guardCount < 4096 {
            guardCount += 1
            if cursor >= notes.count || notes[cursor].onTick >= plan.loopEnd {
                // Next pass of the loop.
                pass += 1
                cursor = firstIndex(in: notes, atOrAfter: plan.loopStart)
                if cursor >= notes.count || notes[cursor].onTick >= plan.loopEnd {
                    // Nothing in the loop at all; stop when the scan window is behind us.
                    if Double(plan.loopStart) + Double(pass) * loopLen > scanEnd { pass -= 1; cursor = notes.count; break }
                    continue
                }
            }
            let n = notes[cursor]
            let effective = Double(n.onTick) + Double(pass) * loopLen
            if effective >= scanEnd { break }
            cursor += 1
            if effective < start - lookahead { continue }     // long gone (after a seek)
            let frames = (effective - blockStart) * framesPerTick + Double(n.onMs) * msToFrames
            guard pendingCount < pendingCapacity else { continue }
            let length = Int32(max(1, (Double(n.offTick - n.onTick) * framesPerTick).rounded()))
            pending[pendingCount] = Pending(framesUntil: Int32(max(0, frames.rounded())), lengthFrames: length,
                                            pitch: n.pitch, velocity: n.velocity, channel: n.channel, mpe: n.mpe, tick: n.onTick)
            pendingCount += 1
        }
    }

    private func fireControls(_ plan: PlaybackPlan, from start: Double, to end: Double, framesPerTick: Double, blockStart: Double, loopLen: Double) {
        let controls = plan.controls
        guard !controls.isEmpty else { return }
        var guardCount = 0
        while guardCount < 4096 {
            guardCount += 1
            if controlCursor >= controls.count || controls[controlCursor].tick >= plan.loopEnd {
                controlPass += 1
                controlCursor = firstControl(in: controls, atOrAfter: plan.loopStart)
                if controlCursor >= controls.count || controls[controlCursor].tick >= plan.loopEnd {
                    if Double(plan.loopStart) + Double(controlPass) * loopLen > end { controlPass -= 1; controlCursor = controls.count; break }
                    continue
                }
            }
            let c = controls[controlCursor]
            let effective = Double(c.tick) + Double(controlPass) * loopLen
            if effective >= end { break }
            controlCursor += 1
            if effective < start { continue }
            emit(frame: Int(((effective - blockStart) * framesPerTick).rounded()), status: c.status, d1: c.d1, d2: c.d2)
        }
    }

    /// Fires the queued notes whose time comes in this block; the rest move `frames` closer.
    private func releasePending(frames: Int) {
        var i = 0
        while i < pendingCount {
            if Int(pending[i].framesUntil) < frames {
                let p = pending[i]
                let frame = Int(p.framesUntil)
                emit(frame: frame, status: 0xB0 | p.channel, d1: 74, d2: p.mpe)
                noteOn(frame: frame, pitch: p.pitch, velocity: p.velocity, channel: p.channel, lengthFrames: p.lengthFrames + p.framesUntil, live: false)
                record.push(RecordEvent(tick: p.tick, pitch: p.pitch, velocity: p.velocity, channel: p.channel, live: false))
                pendingCount -= 1
                pending[i] = pending[pendingCount]
            } else {
                pending[i].framesUntil -= Int32(frames)
                i += 1
            }
        }
    }

    private func releaseActive(frames: Int) {
        var i = 0
        while i < activeCount {
            if !active[i].live && Int(active[i].framesUntil) < frames {
                let a = active[i]
                emit(frame: Int(a.framesUntil), status: 0x80 | a.channel, d1: a.pitch, d2: 64)
                record.push(RecordEvent(tick: 0, pitch: a.pitch, velocity: 0, channel: a.channel, live: false))
                activeCount -= 1
                active[i] = active[activeCount]
            } else {
                if !active[i].live { active[i].framesUntil -= Int32(frames) }
                i += 1
            }
        }
    }

    /// A note-on, ending any copy of the same pitch on the same channel first.
    private func noteOn(frame: Int, pitch: UInt8, velocity: UInt8, channel: UInt8, lengthFrames: Int32, live: Bool) {
        var i = 0
        while i < activeCount {
            if active[i].pitch == pitch && active[i].channel == channel {
                emit(frame: frame, status: 0x80 | channel, d1: pitch, d2: 64)
                activeCount -= 1
                active[i] = active[activeCount]
            } else { i += 1 }
        }
        guard activeCount < activeCapacity else { return }
        emit(frame: frame, status: 0x90 | channel, d1: pitch, d2: velocity)
        active[activeCount] = Active(framesUntil: lengthFrames, pitch: pitch, channel: channel, live: live)
        activeCount += 1
    }

    private func liveNoteOn(pitch: UInt8, velocity: UInt8, channel: UInt8, frame: Int) {
        let key = Int(channel) * 128 + Int(pitch)
        if liveCount[key] != 0 { liveNoteOff(pitch: pitch, channel: channel, frame: frame) }
        let transpose = Int(params.get(.transpose).rounded())
        let base = key * RollEngine.liveSlots
        var count = 0
        if params.get(.chordMode) > 0.5, let map = chordMap {
            // One key, one chord: the map already has the chord in the key.
            let n = Int(map.count[Int(pitch)])
            for i in 0..<n {
                let p = min(127, max(0, Int(map.notes[Int(pitch) * ChordMap.slots + i]) + transpose))
                liveMap[base + count] = UInt8(p); count += 1
            }
        } else {
            var mapped = Int(pitch)
            if params.get(.scaleLock) > 0.5 { mapped = MusicScale.snap(mapped, mask: scaleMask) }
            liveMap[base] = UInt8(min(127, max(0, mapped + transpose))); count = 1
        }
        liveCount[key] = UInt8(count)
        let tick = recordTick(frame: frame)
        for i in 0..<count {
            let p = liveMap[base + i]
            noteOn(frame: frame, pitch: p, velocity: velocity, channel: channel, lengthFrames: Int32.max, live: true)
            record.push(RecordEvent(tick: tick, pitch: p, velocity: velocity, channel: channel, live: true))
        }
    }

    private func liveNoteOff(pitch: UInt8, channel: UInt8, frame: Int) {
        let key = Int(channel) * 128 + Int(pitch)
        let count = Int(liveCount[key])
        guard count > 0 else { return }
        liveCount[key] = 0
        let base = key * RollEngine.liveSlots
        let tick = recordTick(frame: frame)
        for s in 0..<count {
            let mapped = liveMap[base + s]
            var i = 0
            while i < activeCount {
                if active[i].live && active[i].pitch == mapped && active[i].channel == channel {
                    emit(frame: frame, status: 0x80 | channel, d1: mapped, d2: 64)
                    activeCount -= 1
                    active[i] = active[activeCount]
                } else { i += 1 }
            }
            record.push(RecordEvent(tick: tick, pitch: mapped, velocity: 0, channel: channel, live: true))
        }
    }

    /// Where in the loop a live note lands (-1 when not recording).
    @inline(__always)
    private func recordTick(frame: Int) -> Int32 {
        guard recording, let plan else { return -1 }
        let loopLen = Double(plan.loopEnd - plan.loopStart)
        return Int32(localTick(lastBlockEnd + Double(frame) * (displayTempo / 60 * Double(Ticks.ppq) / sampleRate), plan: plan, loopLen: loopLen))
    }

    private func allNotesOff(frame: Int) {
        for i in 0..<activeCount {
            let a = active[i]
            emit(frame: frame, status: 0x80 | a.channel, d1: a.pitch, d2: 64)
        }
        activeCount = 0
        for i in 0..<(16 * 128) { liveCount[i] = 0 }
    }

    /// Everything off: sounding notes, queued notes.
    private func stopAll(frame: Int) {
        allNotesOff(frame: frame)
        pendingCount = 0
        record.push(RecordEvent(tick: -2, pitch: 0, velocity: 0, channel: 0, live: false))   // "all lights off"
    }

    /// Metronome clicks on every quarter crossed in the block (standalone preview synth).
    private func click(from start: Double, to end: Double, framesPerTick: Double, quarterOffset: Double) {
        guard let synth else { return }
        let q = Double(Ticks.quarter)
        var quarter = Int64(((start - quarterOffset) / q).rounded(.up))
        if Double(quarter) * q + quarterOffset < start { quarter += 1 }
        while Double(quarter) * q + quarterOffset < end {
            let tick = Double(quarter) * q + quarterOffset
            let frame = Int(((tick - start) * framesPerTick).rounded())
            let beatInBar = ((quarter % Int64(barTicks / Int32(Ticks.quarter))) + Int64(barTicks / Int32(Ticks.quarter))) % Int64(barTicks / Int32(Ticks.quarter))
            synth.click(frame: max(0, frame), accent: beatInBar == 0)
            quarter += 1
        }
    }

    @inline(__always)
    private func emit(frame: Int, status: UInt8, d1: UInt8, d2: UInt8) {
        guard midiOutCount < outCapacity else { return }
        out[midiOutCount] = OutEvent(frame: Int32(max(0, frame)), status: status, d1: d1, d2: d2)
        midiOutCount += 1
    }

    /// Sorts this block's messages by frame so hosts get them in order (small lists; insertion sort, no allocation).
    func sortMIDIOut() {
        guard midiOutCount > 1 else { return }
        for i in 1..<midiOutCount {
            let e = out[i]
            var j = i - 1
            while j >= 0, out[j].frame > e.frame {
                out[j + 1] = out[j]
                j -= 1
            }
            out[j + 1] = e
        }
    }
}

/// Chord mode's table: for each incoming key, the chord it plays (built on the main thread).
final class ChordMap {
    static let slots = 6
    let notes: UnsafeMutablePointer<UInt8>
    let count: UnsafeMutablePointer<UInt8>

    init(chords: [[Int]]) {
        notes = .allocate(capacity: 128 * ChordMap.slots)
        notes.initialize(repeating: 0, count: 128 * ChordMap.slots)
        count = .allocate(capacity: 128)
        count.initialize(repeating: 0, count: 128)
        for key in 0..<min(128, chords.count) {
            let pitches = chords[key].filter { (0...127).contains($0) }.prefix(ChordMap.slots)
            for (i, p) in pitches.enumerated() { notes[key * ChordMap.slots + i] = UInt8(p) }
            count[key] = UInt8(pitches.count)
        }
    }

    deinit { notes.deallocate(); count.deallocate() }

    /// C3 (48) = the I chord of the key, D3 = ii, E3 = iii ... B3 = vii, C4 = I an octave up, and so
    /// on either way. Black keys play the chord of the white key below with a 7th added.
    static func build(scale: MusicScale, root: Int, type: ChordType, voicing: Voicing) -> ChordMap {
        let whiteOffsets = [0, 2, 4, 5, 7, 9, 11]
        var chords: [[Int]] = Array(repeating: [], count: 128)
        for key in 0..<128 {
            let octaveFromC3 = Int((Double(key - 48) / 12).rounded(.down))
            let pc = ((key - 48) % 12 + 12) % 12
            let whiteIndex = whiteOffsets.lastIndex { $0 <= pc } ?? 0
            let black = !whiteOffsets.contains(pc)
            let degree = whiteIndex + 1 + octaveFromC3 * 7          // 1 = I at C3; 8 = I at C4
            var kind = type
            if black { kind = type == .triad ? .seventh : (type == .seventh ? .ninth : type) }
            // The chord the key gives on that degree, its root an octave above C3 per octave of keys.
            let count = scale.steps.count
            let d = degree - 1
            let octaves = Int((Double(d) / Double(count)).rounded(.down))
            let index = ((d % count) + count) % count
            chords[key] = ChordBuilder.pitches(scale: scale, root: root, degree: index + 1, type: kind, voicing: voicing, octave: 3 + octaves)
        }
        return ChordMap(chords: chords)
    }
}
