// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Instrument-boundary transposition, after every MIDI FX and chord/scale processor, not on
/// the recorded notes or the Internal MIDI Out bus. Fixed memory owned by a render thread.
final class MasterPitchMIDI {
    typealias Event = AUv3Unit.MIDIEventBytes
    static let keys = 16 * 128
    // Unique old offs, retrigger ons and sustained-only offs, plus up to four CCs/channel.
    static let transitionCapacity = 3 * keys + 64
    private let held = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let velocities = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let sustained = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let collapsed = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let pendingRelease = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let pedal = UnsafeMutablePointer<UInt8>.allocate(capacity: 16)
    private var lastPitch = 0, collapsedCount = 0, pendingCount = 0

    init() {
        held.initialize(repeating: 0, count: Self.keys)
        velocities.initialize(repeating: 0, count: Self.keys)
        sustained.initialize(repeating: 0, count: Self.keys)
        collapsed.initialize(repeating: 0, count: Self.keys)
        pendingRelease.initialize(repeating: 0, count: Self.keys)
        pedal.initialize(repeating: 0, count: 16)
    }

    deinit {
        held.deallocate(); velocities.deallocate(); sustained.deallocate()
        collapsed.deallocate(); pendingRelease.deallocate(); pedal.deallocate()
    }

    func reset() {
        held.update(repeating: 0, count: Self.keys)
        sustained.update(repeating: 0, count: Self.keys)
        collapsed.update(repeating: 0, count: Self.keys)
        pendingRelease.update(repeating: 0, count: Self.keys)
        pedal.update(repeating: 0, count: 16)
        lastPitch = 0; collapsedCount = 0; pendingCount = 0
    }

    @inline(__always) private func mapped(_ note: UInt8, by pitch: Int) -> UInt8? {
        let value = Int(note) + pitch
        return (0...127).contains(value) ? UInt8(value) : nil
    }

    @inline(__always) private func setCollapsed(_ index: Int, _ on: Bool) {
        let value: UInt8 = on ? 1 : 0
        guard collapsed[index] != value else { return }
        collapsed[index] = value
        collapsedCount += on ? 1 : -1
    }

    /// Keep the logical depressed/pedal-held state. Following a retune, an overlapping key
    /// was reconstructed with one voice. Keep that voice until its final release instead
    /// of restarting multiple old attacks or leaving a duplicate voice stuck.
    @inline(__always) private func consume(_ event: Event, by shift: Int) -> Event? {
        var e = event
        guard e.length >= 3 else { return e }
        let status = e.b0 & 0xF0, channel = Int(e.b0 & 15), base = channel * 128
        if (status == 0x90 || status == 0x80 || status == 0xA0), e.b1 < 128 {
            let index = base + Int(e.b1)
            if status == 0x90 && e.b2 > 0 {
                let duplicate = held[index] > 0 && collapsed[index] != 0
                held[index] = min(254, held[index]) + 1
                velocities[index] = e.b2
                sustained[index] = 0
                if duplicate { return nil }
            } else if status == 0x80 || status == 0x90 {
                let wasHeld = held[index] > 0
                if wasHeld { held[index] -= 1 }
                if held[index] == 0 {
                    setCollapsed(index, false)
                    if wasHeld { sustained[index] = pedal[channel] >= 64 ? 1 : 0 }
                } else if collapsed[index] != 0 { return nil }
            }
            guard let note = mapped(e.b1, by: shift) else { return nil }
            e.b1 = note
        } else if status == 0xB0 {
            switch e.b1 {
            case 64:
                pedal[channel] = e.b2
                if e.b2 < 64 { (sustained + base).update(repeating: 0, count: 128) }
            case 120, 123:
                for index in base..<(base+128) {
                    held[index] = 0; sustained[index] = 0; setCollapsed(index, false)
                }
            case 121:
                pedal[channel] = 0
                (sustained + base).update(repeating: 0, count: 128)
            default: break
            }
        }
        return e
    }

    /// The incoming assembled MIDI chain has the ordinary sample ordering. For a changed
    /// pitch, prepend naturally ordered old note-offs, old pedal resets/All Sound Off,
    /// real frame-zero controllers and new note-ons, then merge frame-one sustain releases
    /// with the remaining ordered input in a single pass. Never insertion-sort the enlarged
    /// transition. Only an already-disordered *original* block uses the existing baseline
    /// ordering step; the transition itself is linear, bounded and allocates/locks nothing.
    func events(_ input: UnsafePointer<Event>, count: Int, semitones: Int, frames: Int,
                output: UnsafeMutablePointer<Event>, capacity: Int) -> (UnsafePointer<Event>, Int) {
        let shift = max(-12, min(12, semitones))
        let changing = shift != lastPitch
        if !changing && shift == 0 && collapsedCount == 0 && pendingCount == 0 {
            for i in 0..<count { _ = consume(input[i], by: 0) }
            return (input, count)
        }
        var read = input
        // Sorting only real input events is the existing scheduler's baseline. Keep its
        // scratch at the far end so compact writes and transition merges never alias unread data.
        if MIDIEventOrdering.needsOrdering(input, count: count) {
            let tail = output + (capacity - count)
            tail.update(from: input, count: count)
            MIDIEventOrdering.order(tail, count: count)
            read = UnsafePointer(tail)
        }
        var written = 0, cursor = 0
        @inline(__always) func append(_ e: Event) {
            guard written < capacity else { return }
            output[written] = e; written += 1
        }
        func note(_ index: Int, pitch: Int, on: Bool, frame: Int = 0) {
            guard let value = mapped(UInt8(index % 128), by: pitch) else { return }
            var e = Event()
            e.length = 3; e.sampleOffset = Int32(frame)
            e.b0 = (on ? 0x90 : 0x80) | UInt8(index / 128)
            e.b1 = value; e.b2 = on ? velocities[index] : 0
            append(e)
        }
        func cc(_ channel: Int, _ controller: UInt8, _ value: UInt8) {
            var e = Event()
            e.length = 3; e.b0 = 0xB0 | UInt8(channel); e.b1 = controller; e.b2 = value
            append(e)
        }
        if changing {
            var oldChannels: UInt16 = 0
            var oldPedal: UInt16 = 0
            for index in 0..<Self.keys where held[index] > 0 || sustained[index] != 0 {
                note(index, pitch: lastPitch, on: false)
                oldChannels |= UInt16(1) << (index / 128)
            }
            // All Sound Off also retires repeated note-ons already stacked inside an AUv3.
            // Do not leave a pedal holding a voice at the *old* pitch. Save its logical state.
            for ch in 0..<16 {
                if pedal[ch] >= 64 {
                    oldPedal |= UInt16(1) << ch
                    cc(ch, 64, 0)
                }
                if oldChannels & (UInt16(1) << ch) != 0 { cc(ch, 120, 0); cc(ch, 123, 0) }
            }
            collapsed.update(repeating: 0, count: Self.keys); collapsedCount = 0
            pendingRelease.update(repeating: 0, count: Self.keys); pendingCount = 0
            // Consume the actual frame-zero note events before rebuilding the held chord.
            // Their state is represented by the new retriggers; sending both would duplicate it.
            while cursor < count && read[cursor].sampleOffset == 0 {
                let original = read[cursor]; cursor += 1
                let status = original.b0 & 0xF0
                if let mapped = consume(original, by: shift), status != 0x80 && status != 0x90 { append(mapped) }
            }
            for ch in 0..<16 where oldPedal & (UInt16(1) << ch) != 0 { cc(ch, 64, pedal[ch]) }
            for index in 0..<Self.keys where held[index] > 0 || sustained[index] != 0 {
                note(index, pitch: shift, on: true)
                if held[index] > 1 { setCollapsed(index, true) }
                if held[index] == 0 && sustained[index] != 0 {
                    pendingRelease[index] = 1; pendingCount += 1
                }
            }
            lastPitch = shift
        }
        // A reconstructed pedal-only note must be released UNDER sustain, after its
        // note-on, to avoid losing the sustained voice or creating a forever-held key.
        // One-frame blocks defer the release to frame zero of the next block.
        let releaseFrame = changing ? 1 : 0
        if pendingCount > 0 && releaseFrame < frames {
            while cursor < count && read[cursor].sampleOffset < releaseFrame {
                if let e = consume(read[cursor], by: shift) { append(e) }
                cursor += 1
            }
            for index in 0..<Self.keys where pendingRelease[index] != 0 {
                if held[index] == 0 { note(index, pitch: shift, on: false, frame: releaseFrame) }
                pendingRelease[index] = 0
            }
            pendingCount = 0
        }
        while cursor < count {
            if let e = consume(read[cursor], by: shift) { append(e) }
            cursor += 1
        }
        // Naturally ordered by construction: no quadratic sorting of transition events.
        return (UnsafePointer(output), written)
    }
}
