// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import os

/// A small lock that is safe to share with the audio render thread (same design as MS26).
///
/// `os_unfair_lock` hands its priority to whichever thread holds it, so if the main thread is
/// in the middle of a tiny write when the realtime audio thread arrives, the main thread is
/// boosted and gets out of the way immediately. The audio thread only ever calls `tryLock`
/// and carries on with its last copy if the lock is busy. It never waits.
///
/// The lock lives on the heap because an `os_unfair_lock` must never move in memory.
final class RealtimeLock {
    private let pointer: UnsafeMutablePointer<os_unfair_lock>

    init() {
        pointer = .allocate(capacity: 1)
        pointer.initialize(to: os_unfair_lock())
    }

    deinit {
        pointer.deinitialize(count: 1)
        pointer.deallocate()
    }

    @inline(__always) func lock() { os_unfair_lock_lock(pointer) }
    @inline(__always) func unlock() { os_unfair_lock_unlock(pointer) }
    /// Never waits. The audio thread uses this and falls back to its last snapshot.
    @inline(__always) func tryLock() -> Bool { os_unfair_lock_trylock(pointer) }

    /// Main-thread convenience.
    @inline(__always) func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock()
        defer { unlock() }
        return try body()
    }
}

/// A fixed-size block of floats that is allocated once and never resized. Audio nodes own
/// these; the render loop only reads and writes through `pointer`.
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>

    init(capacity: Int) {
        self.capacity = max(capacity, 1)
        pointer = .allocate(capacity: self.capacity)
        pointer.initialize(repeating: 0, count: self.capacity)
    }

    deinit { pointer.deallocate() }

    @inline(__always) func clear(_ frames: Int) {
        pointer.update(repeating: 0, count: min(frames, capacity))
    }

    @inline(__always) func copy(from other: SampleBuffer, frames: Int) {
        pointer.update(from: other.pointer, count: min(frames, capacity, other.capacity))
    }
}

/// A plain delay of a whole number of samples, used to hold the dry path back by a module's
/// reported latency so Dry/Wet mixes stay time-aligned. Zero latency is a straight copy.
final class SampleDelay {
    private let ring: SampleBuffer
    private var writeIndex = 0
    let delay: Int

    init(delaySamples: Int) {
        delay = max(0, delaySamples)
        ring = SampleBuffer(capacity: delay + 1)
    }

    func reset() {
        ring.clear(ring.capacity)
        writeIndex = 0
    }

    /// `output[i] = input[i - delay]`. `input` and `output` may be the same buffer.
    @inline(__always) func process(input: UnsafeMutablePointer<Float>, output: UnsafeMutablePointer<Float>, frames: Int) {
        if delay == 0 {
            if input != output { output.update(from: input, count: frames) }
            return
        }
        let size = ring.capacity
        let r = ring.pointer
        var w = writeIndex
        for i in 0..<frames {
            let x = input[i]
            var readIndex = w - delay
            if readIndex < 0 { readIndex += size }
            output[i] = r[readIndex]
            r[w] = x
            w += 1
            if w == size { w = 0 }
        }
        writeIndex = w
    }
}
