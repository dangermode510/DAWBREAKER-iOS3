// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Instrument-boundary transposition, after every MIDI FX and chord/scale processor, not on
/// the recorded notes or the Internal MIDI Out bus. Fixed memory owned by a render thread.
final class MasterPitchMIDI {
    typealias Event = AUv3Unit.MIDIEventBytes
    static let keys = 16 * 128
    // Unique old offs, retrigger ons and sustained-only offs, plus up to four CCs/channel.
    static let transitionCapacity = 3 * (keys + MIDIActiveTable.liveCapacity) + 8 * MIDIActiveTable.liveCapacity + 64
    private let held = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let velocities = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let sustained = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let collapsed = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let pendingRelease = UnsafeMutablePointer<UInt8>.allocate(capacity: MasterPitchMIDI.keys)
    private let pedal = UnsafeMutablePointer<UInt8>.allocate(capacity: 16)
    private var lastPitch = 0, collapsedCount = 0, pendingCount = 0
    private let nativeHeld = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
    private let nativePedal = MIDIActiveTable(capacity: MIDIActiveTable.liveCapacity)
    // A retune needs the union of held-note and pedal-only channels for this
    // callback, not an entire persistent note/event table. Two disjoint sets
    // can total 512. High bit marks a previously down pedal.
    private let nativeChannels = UnsafeMutablePointer<UInt32>.allocate(capacity: MIDIActiveTable.liveCapacity * 2)
    private var nativeChannelCount = 0
    private var nativeCollapsed = 0, nativePending = 0

    init() {
        held.initialize(repeating: 0, count: Self.keys)
        velocities.initialize(repeating: 0, count: Self.keys)
        sustained.initialize(repeating: 0, count: Self.keys)
        collapsed.initialize(repeating: 0, count: Self.keys)
        pendingRelease.initialize(repeating: 0, count: Self.keys)
        pedal.initialize(repeating: 0, count: 16)
        nativeChannels.initialize(repeating: 0, count: MIDIActiveTable.liveCapacity * 2)
    }

    deinit {
        held.deallocate(); velocities.deallocate(); sustained.deallocate()
        collapsed.deallocate(); pendingRelease.deallocate(); pedal.deallocate(); nativeChannels.deallocate()
    }

    func reset() {
        held.update(repeating: 0, count: Self.keys)
        sustained.update(repeating: 0, count: Self.keys)
        collapsed.update(repeating: 0, count: Self.keys)
        pendingRelease.update(repeating: 0, count: Self.keys)
        pedal.update(repeating: 0, count: 16)
        lastPitch = 0; collapsedCount = 0; pendingCount = 0
        nativeHeld.clear(); nativePedal.clear(); nativeChannelCount = 0
        nativeCollapsed = 0; nativePending = 0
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
        if e.ump != nil, let u = e.nativeVoice { return consumeNative(e, voice: u, by: shift) }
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

    @inline(__always) private func channelKey(_ e: Event) -> UInt32 { ((e.noteAddress.packed - 1) >> 7) + 1 }

    @inline(__always) private func consumeNative(_ e: Event, voice u: UMPVoice, by shift: Int) -> Event? {
        let key = e.noteAddress.packed, channel = channelKey(e)
        if u.isNoteOn {
            guard let i = nativeHeld.acquire(key) else { return nil }
            let duplicate = nativeHeld.entries[i].count > 0 && nativeHeld.entries[i].skipped != 0
            if nativeHeld.entries[i].count < .max { nativeHeld.entries[i].count += 1 }
            nativeHeld.entries[i].event = e
            nativeHeld.entries[i].mapped = -1
            if duplicate { return nil }
        } else if u.isNoteOff {
            if let i = nativeHeld.find(key) {
                let wasHeld = nativeHeld.entries[i].count > 0
                if wasHeld { nativeHeld.entries[i].count -= 1 }
                if nativeHeld.entries[i].count == 0 {
                    if nativeHeld.entries[i].skipped != 0 { nativeHeld.entries[i].skipped = 0; nativeCollapsed -= 1 }
                    if wasHeld, let p = nativePedal.find(channel), nativePedal.entries[p].event.b2 >= 64 {
                        nativeHeld.entries[i].mapped = 1
                    } else if nativeHeld.entries[i].output < 0 { nativeHeld.remove(i) }
                } else if nativeHeld.entries[i].skipped != 0 { return nil }
            }
        } else if u.kind == 0xB0 {
            switch u.index {
            case 64:
                if e.b2 >= 64 {
                    guard let i = nativePedal.acquire(channel) else { return nil }
                    nativePedal.entries[i].event = e
                } else {
                    if let i = nativePedal.find(channel) { nativePedal.remove(i) }
                    for i in nativeHeld.entries.indices where nativeHeld.contains(i) && channelKey(nativeHeld.entries[i].event) == channel && nativeHeld.entries[i].count == 0 {
                        if nativeHeld.entries[i].output >= 0 { nativePending -= 1 }
                        nativeHeld.remove(i)
                    }
                }
            case 120, 123:
                for i in nativeHeld.entries.indices where nativeHeld.contains(i) && channelKey(nativeHeld.entries[i].event) == channel {
                    if nativeHeld.entries[i].skipped != 0 { nativeCollapsed -= 1 }
                    if nativeHeld.entries[i].output >= 0 { nativePending -= 1 }
                    nativeHeld.remove(i)
                }
            case 121:
                if let i = nativePedal.find(channel) { nativePedal.remove(i) }
                for i in nativeHeld.entries.indices where nativeHeld.contains(i) && channelKey(nativeHeld.entries[i].event) == channel && nativeHeld.entries[i].count == 0 {
                    if nativeHeld.entries[i].output >= 0 { nativePending -= 1 }
                    nativeHeld.remove(i)
                }
            default: break
            }
        }
        if u.isNoteAddressed {
            guard let note = mapped(e.b1, by: shift) else { return nil }
            return e.remappedPitch(note)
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
        if !changing && shift == 0 && collapsedCount == 0 && pendingCount == 0 && nativeCollapsed == 0 && nativePending == 0 {
            var written = 0
            for i in 0..<count {
                if let event = consume(input[i], by: 0) {
                    if written != i { output[written] = event }
                    written += 1
                } else if written == i && i > 0 { output.update(from: input, count: i) }
            }
            return written == count ? (input, count) : (UnsafePointer(output), written)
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
        func nativeNote(_ index: Int, pitch: Int, on: Bool, frame: Int = 0) {
            let original = nativeHeld.entries[index].event
            guard let n = mapped(original.b1, by: pitch) else { return }
            var event = (on ? original : original.releaseEvent()).remappedPitch(n)
            event.sampleOffset = Int32(frame); append(event)
        }
        func nativeCC(_ key: UInt32, _ controller: UInt8, _ value: UInt8) {
            let address = key - 1
            guard let u = UMPVoice.fromLegacy(status: 0xB0 | UInt8(address & 15), data1: controller, data2: value, group: UInt8((address >> 4) & 15)) else { return }
            append(Event(ump: u, sampleOffset: 0, port: UInt8(address >> 8)))
        }
        func rememberChannel(_ key: UInt32, pedal: Bool) {
            let flag: UInt32 = pedal ? 0x80000000 : 0
            for i in 0..<nativeChannelCount where nativeChannels[i] & 0x7FFFFFFF == key {
                nativeChannels[i] |= flag; return
            }
            guard nativeChannelCount < MIDIActiveTable.liveCapacity * 2 else { return }
            nativeChannels[nativeChannelCount] = key | flag; nativeChannelCount += 1
        }
        if changing {
            nativeChannelCount = 0
            for i in nativeHeld.entries.indices where nativeHeld.contains(i) && (nativeHeld.entries[i].count > 0 || nativeHeld.entries[i].mapped >= 0) {
                nativeNote(i, pitch: lastPitch, on: false)
                let e = nativeHeld.entries[i].event
                rememberChannel(channelKey(e), pedal: false)
                nativeHeld.entries[i].skipped = 0
                nativeHeld.entries[i].output = -1
            }
            nativeCollapsed = 0; nativePending = 0
            // Pedal-only channels also need reset before old notes retire.
            for i in nativePedal.entries.indices where nativePedal.contains(i) {
                let e = nativePedal.entries[i].event
                rememberChannel(channelKey(e), pedal: true)
            }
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
            for i in 0..<nativeChannelCount {
                let entry = nativeChannels[i], key = entry & 0x7FFFFFFF
                if entry & 0x80000000 != 0 { nativeCC(key, 64, 0) }
                nativeCC(key, 120, 0); nativeCC(key, 123, 0)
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
            for i in 0..<nativeChannelCount where nativeChannels[i] & 0x80000000 != 0 {
                if let slot = nativePedal.find(nativeChannels[i] & 0x7FFFFFFF) {
                    var e = nativePedal.entries[slot].event; e.sampleOffset = 0; append(e)
                }
            }
            for index in 0..<Self.keys where held[index] > 0 || sustained[index] != 0 {
                note(index, pitch: shift, on: true)
                if held[index] > 1 { setCollapsed(index, true) }
                if held[index] == 0 && sustained[index] != 0 {
                    pendingRelease[index] = 1; pendingCount += 1
                }
            }
            for i in nativeHeld.entries.indices where nativeHeld.contains(i) && (nativeHeld.entries[i].count > 0 || nativeHeld.entries[i].mapped >= 0) {
                nativeNote(i, pitch: shift, on: true)
                if nativeHeld.entries[i].count > 1 { nativeHeld.entries[i].skipped = 1; nativeCollapsed += 1 }
                if nativeHeld.entries[i].count == 0 { nativeHeld.entries[i].output = 1; nativePending += 1 }
            }
            lastPitch = shift
        }
        // A reconstructed pedal-only note must be released UNDER sustain, after its
        // note-on, to avoid losing the sustained voice or creating a forever-held key.
        // One-frame blocks defer the release to frame zero of the next block.
        let releaseFrame = changing ? 1 : 0
        if (pendingCount > 0 || nativePending > 0) && releaseFrame < frames {
            while cursor < count && read[cursor].sampleOffset < releaseFrame {
                if let e = consume(read[cursor], by: shift) { append(e) }
                cursor += 1
            }
            for index in 0..<Self.keys where pendingRelease[index] != 0 {
                if held[index] == 0 { note(index, pitch: shift, on: false, frame: releaseFrame) }
                pendingRelease[index] = 0
            }
            pendingCount = 0
            for i in nativeHeld.entries.indices where nativeHeld.contains(i) && nativeHeld.entries[i].output >= 0 {
                if nativeHeld.entries[i].count == 0 { nativeNote(i, pitch: shift, on: false, frame: releaseFrame) }
                nativeHeld.entries[i].output = -1
                if nativeHeld.entries[i].count == 0 && nativeHeld.entries[i].mapped < 0 { nativeHeld.remove(i) }
            }
            nativePending = 0
        }
        while cursor < count {
            if let e = consume(read[cursor], by: shift) { append(e) }
            cursor += 1
        }
        // Naturally ordered by construction: no quadratic sorting of transition events.
        return (UnsafePointer(output), written)
    }
}
