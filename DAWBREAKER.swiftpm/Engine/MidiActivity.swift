// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Atomics

// MARK: - What a built-in MIDI FX takes in and sends out (for its face's live screen)
//
// The audio thread writes after every block (MidiModuleBase.process); the face reads at the
// screen's rate. One writer, any number of readers, nothing ever locks or waits:
//   • a ring of the last `capacity` events, each one atomic 64-bit word
//     (frame on the processor's own clock · in or out · status · data 1 · data 2);
//   • how many events have been written (release) and the clock at the end of the last block;
//   • which pitches are held at the input and at the output right now (four 64-bit masks).
// Allocated once with the processor, never resized. Readers hold this object, not the
// processor, so a face can outlive the processor it watched.

final class MidiActivity: @unchecked Sendable {
    /// Events kept (a power of two). CONTROL's fastest sweep sends about 750 a second, so a full
    /// ring is more than five seconds of it; the faces show the last four.
    static let capacity = 4096
    private static let mask = capacity - 1

    struct Event: Equatable {
        /// The processor's clock, in frames.
        let frame: Int64
        /// Sent out (true) or taken in (false).
        let out: Bool
        let status: UInt8
        let data1: UInt8
        let data2: UInt8

        var kind: UInt8 { status & 0xF0 }
        var isNoteOn: Bool { kind == 0x90 && data2 > 0 }
        var isNoteOff: Bool { kind == 0x80 || (kind == 0x90 && data2 == 0) }

        /// frame (40 bits) · out (1) · status (8) · data 1 (7) · data 2 (7).
        var packed: UInt64 {
            UInt64(truncatingIfNeeded: frame & 0xFF_FFFF_FFFF) << 23 | (out ? 1 << 22 : 0)
                | UInt64(status) << 14 | UInt64(data1 & 0x7F) << 7 | UInt64(data2 & 0x7F)
        }
        init(frame: Int64, out: Bool, status: UInt8, data1: UInt8, data2: UInt8) {
            self.frame = frame; self.out = out; self.status = status; self.data1 = data1; self.data2 = data2
        }
        init(packed w: UInt64) {
            frame = Int64(w >> 23); out = w & (1 << 22) != 0
            status = UInt8(truncatingIfNeeded: w >> 14); data1 = UInt8(w >> 7 & 0x7F); data2 = UInt8(w & 0x7F)
        }
    }

    private let ring: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>
    private let written: UnsafeAtomic<Int>
    private let clockNow: UnsafeAtomic<Int>
    private let rate: UnsafeAtomic<Int>
    private let arpStepNow: UnsafeAtomic<Int>
    /// Held pitches: input 0–63, input 64–127, output 0–63, output 64–127.
    private let heldMasks: UnsafeMutablePointer<UnsafeAtomic<UInt64>.Storage>
    /// Audio thread only.
    private var clock: Int64 = 0
    private var count = 0
    private var held: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)

    init() {
        ring = .allocate(capacity: MidiActivity.capacity)
        for i in 0..<MidiActivity.capacity { (ring + i).initialize(to: .init(0)) }
        heldMasks = .allocate(capacity: 4)
        for i in 0..<4 { (heldMasks + i).initialize(to: .init(0)) }
        written = .create(0)
        clockNow = .create(0)
        rate = .create(48_000)
        arpStepNow = .create(-1)
    }

    deinit {
        ring.deinitialize(count: MidiActivity.capacity); ring.deallocate()
        heldMasks.deinitialize(count: 4); heldMasks.deallocate()
        _ = written.destroy(); _ = clockNow.destroy(); _ = rate.destroy(); _ = arpStepNow.destroy()
    }

    // MARK: Audio thread

    func prepare(sampleRate: Double) { rate.store(Int(sampleRate), ordering: .relaxed) }

    /// The actual sounding arpeggio step, or −1 when the gate is closed/stopped.
    /// Set by ARP, not inferred from a UI clock.
    func setArpStep(_ step: Int) { arpStepNow.store(step, ordering: .relaxed) }
    var arpStep: Int { arpStepNow.load(ordering: .relaxed) }

    /// One processed block: its input and output. Note and controller messages only (clock,
    /// sysex and the rest pass through the MIDI FX unseen here).
    func record(frames: Int, input: UnsafePointer<AUv3Unit.MIDIEventBytes>, inputCount: Int,
                output: UnsafePointer<AUv3Unit.MIDIEventBytes>, outputCount: Int) {
        for i in 0..<inputCount { note(input[i], out: false) }
        for i in 0..<outputCount { note(output[i], out: true) }
        clock += Int64(frames)
        publish(0, held.0); publish(1, held.1); publish(2, held.2); publish(3, held.3)
        clockNow.store(Int(clock), ordering: .relaxed)
        written.store(count, ordering: .releasing)
    }

    @inline(__always) private func publish(_ i: Int, _ v: UInt64) {
        UnsafeAtomic<UInt64>(at: heldMasks + i).store(v, ordering: .relaxed)
    }

    @inline(__always) private func note(_ e: AUv3Unit.MIDIEventBytes, out: Bool) {
        let kind = e.b0 & 0xF0
        guard kind >= 0x80 && kind <= 0xE0 else { return }
        let ev = Event(frame: clock + Int64(max(0, e.sampleOffset)), out: out, status: e.b0, data1: e.b1, data2: e.b2)
        UnsafeAtomic<UInt64>(at: ring + (count & MidiActivity.mask)).store(ev.packed, ordering: .relaxed)
        count &+= 1
        guard kind == 0x80 || kind == 0x90 else { return }
        let pitch = Int(e.b1 & 0x7F), bit = UInt64(1) << UInt64(pitch & 63)
        let on = ev.isNoteOn
        switch (out, pitch < 64) {
        case (false, true): held.0 = on ? held.0 | bit : held.0 & ~bit
        case (false, false): held.1 = on ? held.1 | bit : held.1 & ~bit
        case (true, true): held.2 = on ? held.2 | bit : held.2 & ~bit
        case (true, false): held.3 = on ? held.3 | bit : held.3 & ~bit
        }
    }

    // MARK: Any thread (the faces)

    var sampleRate: Double { Double(max(1, rate.load(ordering: .relaxed))) }
    /// The processor's clock at the end of its last block.
    var now: Int64 { Int64(clockNow.load(ordering: .relaxed)) }
    /// Events written so far (grows by one per event; a face compares it to see whether anything happened).
    var total: Int { written.load(ordering: .acquiring) }

    /// Is `pitch` held at the output (or the input)?
    func isHeld(_ pitch: Int, out: Bool) -> Bool {
        guard (0...127).contains(pitch) else { return false }
        let w = UnsafeAtomic<UInt64>(at: heldMasks + (out ? 2 : 0) + (pitch < 64 ? 0 : 1)).load(ordering: .relaxed)
        return w & (UInt64(1) << UInt64(pitch & 63)) != 0
    }

    /// Any note held at the input or the output.
    var anyHeld: Bool {
        (0..<4).contains { UnsafeAtomic<UInt64>(at: heldMasks + $0).load(ordering: .relaxed) != 0 }
    }

    /// Every held pitch, input or output, low to high.
    func heldPitches(out: Bool) -> [Int] {
        let lo = UnsafeAtomic<UInt64>(at: heldMasks + (out ? 2 : 0)).load(ordering: .relaxed)
        let hi = UnsafeAtomic<UInt64>(at: heldMasks + (out ? 3 : 1)).load(ordering: .relaxed)
        return (0..<128).filter { ($0 < 64 ? lo : hi) & (UInt64(1) << UInt64($0 & 63)) != 0 }
    }

    /// The events of the last `seconds`, oldest first. Never more than three quarters of the
    /// ring, so the writer cannot be overwriting what is being read.
    func recent(seconds: Double) -> [Event] {
        let end = total
        let start = max(0, end - MidiActivity.capacity * 3 / 4)
        let oldest = now - Int64(seconds * sampleRate)
        var out: [Event] = []
        out.reserveCapacity(min(end - start, 512))
        var i = end - 1
        while i >= start {
            let e = Event(packed: UnsafeAtomic<UInt64>(at: ring + (i & MidiActivity.mask)).load(ordering: .relaxed))
            if e.frame < oldest { break }
            out.append(e)
            i -= 1
        }
        return out.reversed()
    }
}
