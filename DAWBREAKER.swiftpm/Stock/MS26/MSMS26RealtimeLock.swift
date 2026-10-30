// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import os

/// A small lock that is safe to share with the audio render thread.
///
/// `os_unfair_lock` hands its priority to whichever thread holds it, so if the main thread is
/// in the middle of a (tiny) parameter write when the realtime audio thread arrives, the main
/// thread is boosted and gets out of the way immediately. `NSLock` does not do that, which is
/// how a busy UI moment (switching presets) could make the audio thread miss its deadline.
///
/// The lock lives on the heap because an `os_unfair_lock` must never move in memory.
final class MS26UnfairLock {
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
}
