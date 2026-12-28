// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Foundation

// MARK: - How notes get from your fingers to the voices
//
//   touch keyboard / MIDI / sequencer ──► MS26PlayState ──(copied at each block)──► MS26VoiceBank
//            (any thread)                 (keys, pedal,                            (audio thread
//                                          wheels, CV)                               only)
//
// The audio thread never waits for anyone. Writers hold MS26PlayState's lock for a moment; the
// audio thread only *tries* that lock at the start of a block, and if a writer happens to hold
// it, plays the block with the copy it already has (the change lands one block later, about
// 3 ms at 128 frames). The voices themselves belong to the audio thread alone, so no other
// thread can make it wait, and nothing on the audio side allocates memory.

/// Everything the player controls that is not a key.
struct MS26PlayControls: Equatable {
    var pitchBendSemis = 0.0
    var modWheel = 0.0
    var controlWheel = 0.0
    var aftertouch = 0.0
    var eg1Loop = false
    var eg1Trigger = false
    var eg2Snappy = false
    var sequencePitchSemis = 0.0
    var sequenceFilterMod = 0.0
    var sequenceMotion = 0.0
    /// Mono: a new top note restarts the envelopes (off: it slides into the ones already open).
    var retrigger = true
    var polyphonic = false
    var microtuning = false
    /// After PANIC the output stays silent until something new happens.
    var muted = false
    var sampleRate = 48_000.0
    /// The sequencer's TEMPO: what LFO SYNC follows when no DAW gives a tempo.
    var lfoTempo = 120.0
    /// Bumped when POLY / MONO changes: every voice lets go.
    var resetCount: UInt32 = 0
}

/// Fixed-size key tables, allocated once. One belongs to MS26PlayState, one to the voice bank.
final class MS26KeyTable {
    static let noteCount = 128
    /// Velocity of each sounding key (held, or held by the sustain pedal). 0 = not sounding.
    let velocity: UnsafeMutablePointer<UInt8>
    /// Sounding gate still uses the old byte table, while DSP reads exact strike level.
    let normalizedVelocity: UnsafeMutablePointer<Double>
    /// Counts the strikes of each key, so a key struck again is heard as a new note.
    let strikes: UnsafeMutablePointer<UInt8>
    /// Microtuning, cents per pitch class (C ... B).
    let tuningCents: UnsafeMutablePointer<Double>
    var controls = MS26PlayControls()
    var revision: UInt64 = 0

    init() {
        velocity = .allocate(capacity: Self.noteCount)
        velocity.initialize(repeating: 0, count: Self.noteCount)
        normalizedVelocity = .allocate(capacity: Self.noteCount)
        normalizedVelocity.initialize(repeating: -1, count: Self.noteCount)
        strikes = .allocate(capacity: Self.noteCount)
        strikes.initialize(repeating: 0, count: Self.noteCount)
        tuningCents = .allocate(capacity: 12)
        tuningCents.initialize(repeating: 0, count: 12)
    }

    deinit {
        velocity.deallocate()
        normalizedVelocity.deallocate()
        strikes.deallocate()
        tuningCents.deallocate()
    }

    /// Copies every value into `other`. Allocates nothing (safe on the audio thread).
    func copy(into other: MS26KeyTable) {
        other.velocity.update(from: velocity, count: Self.noteCount)
        other.normalizedVelocity.update(from: normalizedVelocity, count: Self.noteCount)
        other.strikes.update(from: strikes, count: Self.noteCount)
        other.tuningCents.update(from: tuningCents, count: 12)
        other.controls = controls
        other.revision = revision
    }
}

/// What the player is doing right now. Any thread may change it; the audio thread reads it.
final class MS26PlayState {
    private let lock = MS26UnfairLock()
    private let shared = MS26KeyTable()
    // Which keys are down and which the pedal is holding, for the onscreen keyboard. Only
    // touched under `lock`, never by the audio thread, so growing these is fine.
    private var held: [UInt8: UInt8] = [:]
    private var sustained: [UInt8: UInt8] = [:]
    private var pedalDown = false

    init() {
        held.reserveCapacity(128)
        sustained.reserveCapacity(128)
    }

    // MARK: Keys (any thread). Each returns the keys sounding now, to light the onscreen keybed.

    @discardableResult
    func press(_ note: UInt8, velocity: UInt8) -> Set<UInt8> {
        lock.lock()
        pressLocked(note, velocity: velocity)
        let keys = soundingLocked()
        lock.unlock()
        return keys
    }

    @discardableResult
    func release(_ note: UInt8) -> Set<UInt8> {
        lock.lock()
        releaseLocked(note)
        let keys = soundingLocked()
        lock.unlock()
        return keys
    }

    @discardableResult
    func setPedal(_ down: Bool) -> Set<UInt8> {
        lock.lock()
        pedalDown = down
        if !down {
            let released = Array(sustained.keys)
            sustained.removeAll(keepingCapacity: true)
            for note in released { writeVelocityLocked(note) }
        }
        shared.revision &+= 1
        let keys = soundingLocked()
        lock.unlock()
        return keys
    }

    /// One sequencer step, as a single change: the step's CV, the last step's note let go, the
    /// new step's note struck. The audio thread sees all three in the same block.
    @discardableResult
    func sequencerStep(pitch: Double, filter: Double, motion: Double,
                       release previous: UInt8?, press note: UInt8?, velocity: UInt8) -> Set<UInt8> {
        lock.lock()
        shared.controls.sequencePitchSemis = pitch
        shared.controls.sequenceFilterMod = filter
        shared.controls.sequenceMotion = motion
        if let previous { releaseLocked(previous) }
        if let note { pressLocked(note, velocity: velocity) }
        shared.revision &+= 1
        let keys = soundingLocked()
        lock.unlock()
        return keys
    }

    /// Every key and the pedal let go (PANIC, a MIDI keyboard unplugged). `mute` keeps the output
    /// silent until the next note or knob move.
    func releaseAll(mute: Bool) {
        lock.lock()
        held.removeAll(keepingCapacity: true)
        sustained.removeAll(keepingCapacity: true)
        pedalDown = false
        shared.velocity.update(repeating: 0, count: MS26KeyTable.noteCount)
        shared.normalizedVelocity.update(repeating: -1, count: MS26KeyTable.noteCount)
        shared.controls.muted = mute
        shared.revision &+= 1
        lock.unlock()
    }

    /// POLY / MONO: every key lets go and the voices start clean in the new mode.
    func reset(polyphonic: Bool) {
        lock.lock()
        held.removeAll(keepingCapacity: true)
        sustained.removeAll(keepingCapacity: true)
        pedalDown = false
        shared.velocity.update(repeating: 0, count: MS26KeyTable.noteCount)
        shared.normalizedVelocity.update(repeating: -1, count: MS26KeyTable.noteCount)
        shared.controls.polyphonic = polyphonic
        shared.controls.resetCount &+= 1
        shared.controls.muted = false
        shared.revision &+= 1
        lock.unlock()
    }

    /// Wheels, switches, sequencer CV, envelope modes, sample rate...
    func change(_ edit: (inout MS26PlayControls) -> Void) {
        lock.lock()
        edit(&shared.controls)
        shared.revision &+= 1
        lock.unlock()
    }

    func setTuning(_ cents: [Double], enabled: Bool) {
        lock.lock()
        for index in 0..<12 { shared.tuningCents[index] = index < cents.count ? cents[index] : 0 }
        shared.controls.microtuning = enabled
        shared.revision &+= 1
        lock.unlock()
    }

    var controls: MS26PlayControls {
        lock.lock(); defer { lock.unlock() }
        return shared.controls
    }

    var soundingKeys: Set<UInt8> {
        lock.lock(); defer { lock.unlock() }
        return soundingLocked()
    }

    // MARK: Audio thread

    /// Copies the latest state into `copy` if anything changed since `copy` was taken. Never
    /// waits: returns false when nothing changed or a writer holds the lock right now.
    func copyIfChanged(into copy: MS26KeyTable) -> Bool {
        guard lock.tryLock() else { return false }
        let changed = shared.revision != copy.revision
        if changed { shared.copy(into: copy) }
        lock.unlock()
        return changed
    }

    // MARK: Plug-in host: the host's audio thread
    //
    // In a plug-in, notes arrive inside the host's render call, on its realtime thread. These
    // never wait and never allocate: if another thread holds the lock this instant they return
    // false, and the caller keeps the messages and tries again a few samples later.

    /// Notes, pitch bend (±2 semitones, like a MIDI keyboard here) and the sustain pedal, in
    /// order. Each message is status | data1 << 8 | data2 << 16.
    func tryApplyHostMIDI(_ messages: UnsafePointer<UInt64>, count: Int) -> Bool {
        guard lock.tryLock() else { return false }
        var index = 0
        while index < count {
            let message = messages[index]
            let status = UInt8(truncatingIfNeeded: message) & 0xF0
            let native = message & (UInt64(1) << 31) != 0
            let nativeValue = UInt32(truncatingIfNeeded: message >> 32)
            let data1 = UInt8(truncatingIfNeeded: message >> 8) & 0x7F
            let data2 = UInt8(truncatingIfNeeded: message >> 16) & 0x7F
            switch status {
            case 0x80:
                releaseLocked(data1)
            case 0x90:
                if data2 == 0 && !native { releaseLocked(data1) }
                else { pressLocked(data1, velocity: data2, normalized: native ? Double(nativeValue >> 16) / 65535 : nil) }
            case 0xE0:
                let raw = Int(data1) | (Int(data2) << 7)
                let bend = native ? Double(Int64(nativeValue) - 0x80000000) / 2147483648.0 : Double(raw - 8192) / 8192.0
                shared.controls.pitchBendSemis = (bend < -1 ? -1 : (bend > 1 ? 1 : bend)) * 2
                shared.revision &+= 1
            case 0xB0 where data1 == 64:
                pedalLocked(data2 >= 64)
            default:
                break
            }
            index += 1
        }
        lock.unlock()
        return true
    }

    /// One sequencer step from the plug-in's host-synced clock (see `sequencerStep`).
    func trySequencerStep(pitch: Double, filter: Double, motion: Double,
                          release previous: UInt8?, press note: UInt8?, velocity: UInt8) -> Bool {
        guard lock.tryLock() else { return false }
        shared.controls.sequencePitchSemis = pitch
        shared.controls.sequenceFilterMod = filter
        shared.controls.sequenceMotion = motion
        if let previous { releaseLocked(previous) }
        if let note { pressLocked(note, velocity: velocity) }
        shared.revision &+= 1
        lock.unlock()
        return true
    }

    /// The end of a sequencer step's gate, from the plug-in's host-synced clock.
    func tryRelease(_ note: UInt8) -> Bool {
        guard lock.tryLock() else { return false }
        releaseLocked(note)
        lock.unlock()
        return true
    }

    // MARK: Helpers (lock held)

    /// The sustain pedal without copying the held keys (setPedal copies them, which allocates).
    private func pedalLocked(_ down: Bool) {
        pedalDown = down
        if !down && !sustained.isEmpty {
            var note = 0
            while note < MS26KeyTable.noteCount {
                let key = UInt8(note)
                if sustained.removeValue(forKey: key) != nil { writeVelocityLocked(key) }
                note += 1
            }
        }
        shared.revision &+= 1
    }

    private func pressLocked(_ note: UInt8, velocity: UInt8, normalized: Double? = nil) {
        guard Int(note) < MS26KeyTable.noteCount else { return }
        let level = velocity == 0 ? 1 : velocity
        held[note] = level
        sustained.removeValue(forKey: note)
        shared.velocity[Int(note)] = level
        shared.normalizedVelocity[Int(note)] = normalized ?? Double(level) / 127
        shared.strikes[Int(note)] &+= 1
        shared.controls.muted = false
        shared.revision &+= 1
    }

    private func releaseLocked(_ note: UInt8) {
        guard Int(note) < MS26KeyTable.noteCount else { return }
        if let level = held.removeValue(forKey: note), pedalDown { sustained[note] = level }
        writeVelocityLocked(note)
        shared.revision &+= 1
    }

    private func writeVelocityLocked(_ note: UInt8) {
        shared.velocity[Int(note)] = held[note] ?? sustained[note] ?? 0
        if shared.velocity[Int(note)] == 0 { shared.normalizedVelocity[Int(note)] = -1 }
    }

    private func soundingLocked() -> Set<UInt8> {
        Set(held.keys).union(sustained.keys)
    }
}

// MARK: - The voices (audio thread)

/// The mono voice, the six poly voices and the short fade-outs of stolen voices. After `init`
/// (main thread), only the render callback touches this. The voices render four at a time
/// (`MS26VoiceLanes`): every sounding voice and every fading one, grouped by their wave shapes.
final class MS26VoiceBank {
    static let polyphony = 6
    /// Voices that are fading out after being stolen or switched off: one per voice, so a chord
    /// struck over the last one's release tails fades every tail out (with fewer, the extra
    /// tails were cut off in one sample, a click on every big chord change).
    private static let fadeSlots = polyphony
    /// How long a stolen voice takes to fade out. Cutting it off in one sample was a click.
    static let stealFadeSeconds = 0.004
    private static let poolSize = 1 + polyphony + fadeSlots

    private struct Slot {
        /// Position of the slot's voice in `pool`.
        var voice: Int
        var note = -1
        var age: UInt64 = 0
    }

    /// Every voice, in one block of memory. The mono voice, the slots and the fades hold
    /// positions in it, so handing a voice to a fade swaps two numbers and moves no voice.
    private let pool: UnsafeMutablePointer<MS26Voice>
    private var mono = 0
    private var slots: [Slot]
    /// Positions in `pool` of the voices that fade out (`MS26Voice.fadeFrames` > 0 while they do).
    private var fades: [Int]
    /// This block's voices to render, and one group of up to four of them.
    private let renderList: UnsafeMutablePointer<UnsafeMutablePointer<MS26Voice>>
    private let group: UnsafeMutablePointer<UnsafeMutablePointer<MS26Voice>>
    /// The audio thread's copy of the player state.
    private let keys = MS26KeyTable()
    /// Strike counts already acted on.
    private let heard: UnsafeMutablePointer<UInt8>
    private var currentNote = -1
    private var polyphonic = false
    private var resetCount: UInt32 = 0
    private var age: UInt64 = 0
    private var sampleRate = 0.0
    private var fadeLength = 192
    /// Tests turn this off to measure what a steal sounded like before (an instant cut).
    var stealFadeEnabled = true
    /// Plug-in, set before each stretch: the DAW's tempo (0 = none) and song position in beats
    /// while it plays (nan otherwise), for LFO SYNC.
    var hostLFOTempo = 0.0
    var hostLFOBeat = Double.nan

    init(maxFrames: Int) {
        pool = .allocate(capacity: Self.poolSize)
        // Separate voices, each with its own tables (one shared copy would have to be copied
        // on the audio thread at the first write).
        for index in 0..<Self.poolSize { (pool + index).initialize(to: MS26Voice()) }
        slots = (0..<Self.polyphony).map { Slot(voice: 1 + $0) }
        fades = (0..<Self.fadeSlots).map { 1 + Self.polyphony + $0 }
        renderList = .allocate(capacity: Self.poolSize)
        renderList.initialize(repeating: pool, count: Self.poolSize)
        group = .allocate(capacity: MS26VoiceLanes.width)
        group.initialize(repeating: pool, count: MS26VoiceLanes.width)
        keys.revision = .max          // differs from any real revision: the first block copies
        heard = .allocate(capacity: MS26KeyTable.noteCount)
        heard.initialize(repeating: 0, count: MS26KeyTable.noteCount)
    }

    deinit {
        pool.deinitialize(count: Self.poolSize)
        pool.deallocate()
        renderList.deallocate()
        group.deallocate()
        heard.deallocate()
    }

    var isPolyphonic: Bool { polyphonic }
    /// PANIC: the output stays silent until something new happens.
    var muted: Bool { keys.controls.muted }

    /// The output level for the number of voices sounding (more voices, a little quieter each).
    var outputGainTarget: Double {
        guard polyphonic else { return 0.6 }
        var sounding = 0
        var index = 0
        while index < slots.count {
            if slots[index].note >= 0 || pool[slots[index].voice].active { sounding += 1 }
            index += 1
        }
        return 0.72 / (Double(sounding > 1 ? sounding : 1)).squareRoot()
    }

    /// What FOLLOW hears right now, for the INPUT LEVEL lamps: the loudest EXT IN sample of any
    /// voice since the last call (each voice's peak is cleared as it is read).
    func takeFollowInputPeak() -> Double {
        var level = pool[mono].followInputPeak
        pool[mono].followInputPeak = 0
        var index = 0
        while index < slots.count {
            let voice = slots[index].voice
            if pool[voice].followInputPeak > level { level = pool[voice].followInputPeak }
            pool[voice].followInputPeak = 0
            index += 1
        }
        return level
    }

    /// FOLLOW envelope for the meter.
    var followLevel: Double {
        guard polyphonic else { return pool[mono].espEnvelope }
        var level = 0.0
        var index = 0
        while index < slots.count {
            let voice = pool[slots[index].voice]
            if voice.active && voice.espEnvelope > level { level = voice.espEnvelope }
            index += 1
        }
        return level
    }

    // MARK: Block start

    /// Takes the player's latest keys and controls (never waits) and turns them into note starts
    /// and releases. A started poly voice is set up with `parameters` and `routing`.
    func follow(_ player: MS26PlayState, parameters: [Float], routing: PanelRouting,
                flags: PanelRoutingFlags, espNeeded: Bool) {
        guard player.copyIfChanged(into: keys) else { return }
        let controls = keys.controls
        if controls.sampleRate != sampleRate { setSampleRate(controls.sampleRate) }
        if controls.resetCount != resetCount || controls.polyphonic != polyphonic {
            letGoOfEverything()
            resetCount = controls.resetCount
            polyphonic = controls.polyphonic
            // Voices handed back by the fades carry older settings: give every voice the current ones.
            prepare(mono, parameters: parameters, routing: routing, flags: flags, espNeeded: espNeeded)
            var slot = 0
            while slot < slots.count {
                prepare(slots[slot].voice, parameters: parameters, routing: routing, flags: flags, espNeeded: espNeeded)
                slot += 1
            }
        }
        applyControls(to: mono)
        var index = 0
        while index < slots.count {
            applyControls(to: slots[index].voice)
            index += 1
        }
        if polyphonic {
            followPoly(parameters: parameters, routing: routing, flags: flags, espNeeded: espNeeded)
        } else {
            followMono()
        }
        heard.update(from: keys.strikes, count: MS26KeyTable.noteCount)
    }

    /// Anything to render this block?
    func needsRendering(initialGainOn: Bool, flags: PanelRoutingFlags) -> Bool {
        var index = 0
        while index < fades.count {
            if pool[fades[index]].fadeFrames > 0 { return true }
            index += 1
        }
        if polyphonic {
            index = 0
            while index < slots.count {
                if slots[index].note >= 0 || pool[slots[index].voice].active { return true }
                index += 1
            }
            return false
        }
        // A silent mono voice can still make sound by itself: a drone or trigger cords. (FOLLOW
        // only hears notes that are playing, so it can't start one.)
        return pool[mono].active || initialGainOn || flags.canSoundWithoutKeys
    }

    /// New knob values / cords for the voices that are about to render.
    func prepareVoices(parameters: [Float]?, routing: PanelRouting?, flags: PanelRoutingFlags, espNeeded: Bool) {
        if polyphonic {
            var index = 0
            while index < slots.count {
                if slots[index].note >= 0 || pool[slots[index].voice].active {
                    prepare(slots[index].voice, parameters: parameters, routing: routing, flags: flags, espNeeded: espNeeded)
                }
                index += 1
            }
        } else {
            prepare(mono, parameters: parameters, routing: routing, flags: flags, espNeeded: espNeeded)
        }
        var index = 0
        while index < fades.count {
            if pool[fades[index]].fadeFrames > 0 { pool[fades[index]].prepareForRenderBlock() }
            index += 1
        }
    }

    /// Every voice's smoothed controls jump to their targets (any thread that owns the bank; no
    /// allocation). tools/knobtaper uses it as the instant reference a turned knob is timed against.
    func skipGlide() {
        for i in 0..<Self.poolSize { pool[i].snapSmoothing() }
    }

    /// Keeps the silent mono voice up to date, so its next note starts with the latest knobs.
    func prepareIdle(parameters: [Float]?, routing: PanelRouting?, flags: PanelRoutingFlags, espNeeded: Bool) {
        prepare(mono, parameters: parameters, routing: routing, flags: flags, espNeeded: espNeeded)
    }

    /// Adds frames `start..<end` of every sounding voice (and fading stolen voices) into the mix,
    /// four voices of the same wave shapes at a time.
    func render(start: Int, end: Int, panPatched: Bool,
                left: UnsafeMutablePointer<Double>, right: UnsafeMutablePointer<Double>) {
        guard end > start else { return }
        var count = 0
        if polyphonic {
            var index = 0
            while index < slots.count {
                if slots[index].note >= 0 || pool[slots[index].voice].active {
                    renderList[count] = pool + slots[index].voice
                    count += 1
                }
                index += 1
            }
        } else {
            renderList[count] = pool + mono
            count += 1
        }
        var index = 0
        while index < fades.count {
            if pool[fades[index]].fadeFrames > 0 {
                renderList[count] = pool + fades[index]
                count += 1
            }
            index += 1
        }
        var taken: UInt32 = 0
        var first = 0
        while first < count {
            if taken & (1 << UInt32(first)) == 0 {
                let shape = renderList[first].pointee.laneShape
                var members = 0
                var next = first
                while next < count && members < MS26VoiceLanes.width {
                    if taken & (1 << UInt32(next)) == 0 && renderList[next].pointee.laneShape == shape {
                        group[members] = renderList[next]
                        members += 1
                        taken |= 1 << UInt32(next)
                    }
                    next += 1
                }
                MS26VoiceLanes.render(group, count: members, start: start, end: end, panPatched: panPatched,
                                      left: left, right: right)
            }
            first += 1
        }
    }

    // MARK: Notes

    private func followMono() {
        var top = -1
        var note = MS26KeyTable.noteCount - 1
        while note >= 0 {
            if keys.velocity[note] > 0 { top = note; break }
            note -= 1
        }
        if top >= 0 {
            let frequency = self.frequency(for: top)
            let velocity = keys.normalizedVelocity[top] >= 0 ? keys.normalizedVelocity[top] : Double(keys.velocity[top]) / 127
            if top != currentNote {
                // A new top note: restart the envelopes, or slide into the open ones.
                if currentNote >= 0 && !keys.controls.retrigger {
                    pool[mono].retuneWithoutRetrigger(freqHz: frequency, velocity: velocity)
                } else {
                    pool[mono].noteOn(freqHz: frequency, velocity: velocity)
                }
            } else if keys.strikes[top] != heard[top] && keys.controls.retrigger {
                pool[mono].noteOn(freqHz: frequency, velocity: velocity)   // the same top key struck again
            }
            currentNote = top
        } else if currentNote >= 0 {
            pool[mono].noteOff()
            currentNote = -1
        }
    }

    private func followPoly(parameters: [Float], routing: PanelRouting, flags: PanelRoutingFlags, espNeeded: Bool) {
        // Let go first, so a slot freed now can take a new note in the same block.
        var index = 0
        while index < slots.count {
            let note = slots[index].note
            if note >= 0 && keys.velocity[note] == 0 {
                pool[slots[index].voice].noteOff()
                slots[index].note = -1
            }
            index += 1
        }
        var note = 0
        while note < MS26KeyTable.noteCount {
            if keys.velocity[note] > 0 && keys.strikes[note] != heard[note] {
                startPolyNote(note, parameters: parameters, routing: routing, flags: flags, espNeeded: espNeeded)
            }
            note += 1
        }
    }

    private func startPolyNote(_ note: Int, parameters: [Float], routing: PanelRouting, flags: PanelRoutingFlags, espNeeded: Bool) {
        let frequency = self.frequency(for: note)
        let level = keys.normalizedVelocity[note] >= 0 ? keys.normalizedVelocity[note] : Double(keys.velocity[note]) / 127

        // The same key again: retrigger the voice that is already playing it.
        var index = 0
        while index < slots.count {
            if slots[index].note == note {
                pool[slots[index].voice].noteOn(freqHz: frequency, velocity: level)
                age &+= 1
                slots[index].age = age
                return
            }
            index += 1
        }

        // A silent slot, else one that is releasing, else the oldest note.
        var chosen = -1
        index = 0
        while index < slots.count && chosen < 0 {
            if slots[index].note < 0 && !pool[slots[index].voice].active { chosen = index }
            index += 1
        }
        index = 0
        while index < slots.count && chosen < 0 {
            if slots[index].note < 0 { chosen = index }
            index += 1
        }
        if chosen < 0 {
            chosen = 0
            index = 1
            while index < slots.count {
                if slots[index].age < slots[chosen].age { chosen = index }
                index += 1
            }
        }

        // Whatever that slot was still playing fades out over a few milliseconds.
        fadeOut(&slots[chosen].voice)

        // Start clean, exactly like a brand-new voice, with the current knobs and cords.
        let voice = slots[chosen].voice
        pool[voice].restartClean()
        prepare(voice, parameters: parameters, routing: routing, flags: flags, espNeeded: espNeeded)
        pool[voice].noteOn(freqHz: frequency, velocity: level)
        age &+= 1
        slots[chosen].note = note
        slots[chosen].age = age
    }

    private func frequency(for note: Int) -> Double {
        let base = 440.0 * pow(2, (Double(note) - 69.0) / 12.0)
        guard keys.controls.microtuning else { return base }
        return base * pow(2, keys.tuningCents[note % 12] / 1200.0)
    }

    /// POLY / MONO switch: every voice lets go; the ones still sounding fade out.
    private func letGoOfEverything() {
        fadeOut(&mono)
        pool[mono].noteOff()
        currentNote = -1
        var index = 0
        while index < slots.count {
            fadeOut(&slots[index].voice)
            pool[slots[index].voice].noteOff()
            slots[index].note = -1
            index += 1
        }
    }

    // MARK: Fades

    private func freeFadeSlot() -> Int {
        var best = 0
        var index = 0
        while index < fades.count {
            if pool[fades[index]].fadeFrames <= 0 { return index }
            if pool[fades[index]].fadeFrames < pool[fades[best]].fadeFrames { best = index }
            index += 1
        }
        return best   // all busy: reuse the one closest to silence
    }

    /// Hands a sounding voice to a fade slot (swapping two pool positions) and gives back a
    /// cleaned voice in its place. A voice that has not rendered a sample since it started (a
    /// note stolen in the block it was struck) has made no sound: nothing to fade.
    private func fadeOut(_ voice: inout Int) {
        guard stealFadeEnabled, pool[voice].active, pool[voice].sounded else { return }
        let fade = freeFadeSlot()
        swap(&voice, &fades[fade])
        pool[fades[fade]].beginFade(frames: fadeLength)
        pool[voice].restartClean()
    }

    // MARK: Voice settings

    private func setSampleRate(_ rate: Double) {
        sampleRate = rate
        fadeLength = Int((Self.stealFadeSeconds * rate).rounded())
        if fadeLength < 1 { fadeLength = 1 }
        var index = 0
        while index < Self.poolSize { pool[index].setSampleRate(rate); index += 1 }
        index = 0
        while index < fades.count { pool[fades[index]].beginFade(frames: 0); index += 1 }
    }

    private func applyControls(to voice: Int) {
        let controls = keys.controls
        pool[voice].midiPitchBendSemis = controls.pitchBendSemis
        pool[voice].midiModWheel = controls.modWheel
        pool[voice].controlWheel = controls.controlWheel
        pool[voice].midiAftertouch = controls.aftertouch
        pool[voice].eg1Loop = controls.eg1Loop
        pool[voice].eg1TriggerMode = controls.eg1Trigger
        pool[voice].eg2Snappy = controls.eg2Snappy
        pool[voice].sequencePitchSemis = controls.sequencePitchSemis
        pool[voice].sequenceFilterMod = controls.sequenceFilterMod
        pool[voice].sequenceMotion = controls.sequenceMotion
    }

    private func prepare(_ voice: Int, parameters: [Float]?, routing: PanelRouting?,
                         flags: PanelRoutingFlags, espNeeded: Bool) {
        if let parameters { pool[voice].apply(parameters: parameters) }
        if let routing { pool[voice].setRouting(routing) }
        pool[voice].routingActive = flags.hasPatches
        pool[voice].espProcessingEnabled = espNeeded
        applyControls(to: voice)
        pool[voice].setLFOClock(tempo: hostLFOTempo > 0 ? hostLFOTempo : keys.controls.lfoTempo, beat: hostLFOBeat)
        pool[voice].prepareForRenderBlock()
    }

    // MARK: Tests

    /// For the self-test and bench: the slots' notes (-1 = free) and whether each voice sounds.
    var slotSummary: [(note: Int, active: Bool)] { slots.map { ($0.note, pool[$0.voice].active) } }
    var monoActive: Bool { pool[mono].active }
    var fadesActive: Int { fades.filter { pool[$0].fadeFrames > 0 }.count }
}
