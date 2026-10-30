// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation
import os

// MARK: - Handing things to the audio thread without making it wait
//
// The audio thread never blocks and never frees memory. A new playback plan is built on the
// main thread and passed over through a Handoff: the audio thread picks it up with a try-lock
// (if the main thread happens to hold the lock it just tries again on the next block), and
// passes the old one back the same way, so it is released on the main thread.

final class Handoff<T: AnyObject> {
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var pending: T?
    private var retired: T?

    init() {
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    /// Main thread: offer a new value. Anything the audio thread handed back is released here.
    func publish(_ value: T) {
        os_unfair_lock_lock(lock)
        let old = retired
        retired = nil
        let replaced = pending
        pending = value
        os_unfair_lock_unlock(lock)
        _ = old
        _ = replaced
    }

    /// Main thread: release whatever the audio thread handed back.
    func collect() {
        os_unfair_lock_lock(lock)
        let old = retired
        retired = nil
        os_unfair_lock_unlock(lock)
        _ = old
    }

    /// Audio thread: the new value, if there is one and the lock is free.
    func take() -> T? {
        guard os_unfair_lock_trylock(lock) else { return nil }
        let value = pending
        pending = nil
        os_unfair_lock_unlock(lock)
        return value
    }

    /// Audio thread: hand an old value back for the main thread to release. False = try later.
    func retire(_ value: inout T?) -> Bool {
        guard value != nil, os_unfair_lock_trylock(lock) else { return false }
        defer { os_unfair_lock_unlock(lock) }
        if retired != nil { return false }
        swap(&retired, &value)
        return true
    }
}

/// Something for the engine to do, sent from the faceplate, a MIDI port or the host.
struct REvent {
    enum Kind: UInt8 {
        case noteOn        // a: pitch, b: velocity, c: channel
        case noteOff       // a: pitch, c: channel
        case control       // a: controller number, b: value, c: channel (passed straight through)
        case pitchBend     // a: 14-bit value, c: channel
        case play          // own transport: start from the loop start
        case stop
        case record        // a: 1 = arm (count-in then record), 0 = stop recording
        case allOff
        case locate        // value: tick to jump to (own transport)
        case midiStart, midiStop, midiContinue
        case midiClock     // value: time in seconds
        case songPosition  // a: MIDI beats (16ths)
    }
    var kind: Kind
    var a: Int32 = 0
    var b: Int32 = 0
    var c: Int32 = 0
    var value: Double = 0
}

/// Many producers (main thread, MIDI thread), one consumer (the audio thread). Fixed storage.
final class EventQueue {
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private let buffer: UnsafeMutablePointer<REvent>
    private let capacity: Int
    private var head = 0
    private var tail = 0

    init(capacity: Int = 1024) {
        self.capacity = capacity
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        buffer = .allocate(capacity: capacity)
        buffer.initialize(repeating: REvent(kind: .allOff), count: capacity)
    }

    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
        buffer.deinitialize(count: capacity)
        buffer.deallocate()
    }

    /// Any thread.
    func push(_ event: REvent) {
        os_unfair_lock_lock(lock)
        let next = (tail + 1) % capacity
        if next != head {
            buffer[tail] = event
            tail = next
        }
        os_unfair_lock_unlock(lock)
    }

    /// Audio thread: the next event, if any and the lock is free.
    func pop() -> REvent? {
        guard os_unfair_lock_trylock(lock) else { return nil }
        defer { os_unfair_lock_unlock(lock) }
        guard head != tail else { return nil }
        let event = buffer[head]
        head = (head + 1) % capacity
        return event
    }
}

/// One producer (the audio thread), one consumer (the main thread): notes played in while
/// recording, and the notes the roll played (for the keyboard column's lights). Fixed storage.
struct RecordEvent {
    var tick: Int32       // where in the loop (ticks)
    var pitch: UInt8
    var velocity: UInt8   // 0 = note off
    var channel: UInt8
    var live: Bool        // true: played in by a keyboard; false: played by the roll
}

final class RecordRing {
    private let buffer: UnsafeMutablePointer<RecordEvent>
    private let capacity: Int
    private var head = 0     // read by the main thread
    private var tail = 0     // written by the audio thread

    init(capacity: Int = 4096) {
        self.capacity = capacity
        buffer = .allocate(capacity: capacity)
        buffer.initialize(repeating: RecordEvent(tick: 0, pitch: 0, velocity: 0, channel: 0, live: false), count: capacity)
    }

    deinit {
        buffer.deinitialize(count: capacity)
        buffer.deallocate()
    }

    /// Audio thread.
    @inline(__always)
    func push(_ event: RecordEvent) {
        let next = (tail + 1) % capacity
        if next == head { return }     // full: the oldest unread note is kept, this one is dropped
        buffer[tail] = event
        tail = next
    }

    /// Main thread.
    func drain(_ body: (RecordEvent) -> Void) {
        while head != tail {
            body(buffer[head])
            head = (head + 1) % capacity
        }
    }
}

/// A seeded random source (SplitMix64) so a generator seed always gives the same result.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 ..< 1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    /// An integer in the range.
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        guard range.upperBound > range.lowerBound else { return range.lowerBound }
        return range.lowerBound + Int(next() % UInt64(range.upperBound - range.lowerBound + 1))
    }

    mutating func chance(_ probability: Double) -> Bool { unit() < probability }

    mutating func pick<T>(_ items: [T]) -> T { items[int(0...(items.count - 1))] }
}
