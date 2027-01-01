// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Keys held right now, from every live source
//
// The typing keyboard, MIDI keyboards and the Play Surface all push their notes through
// `MIDIInput.push`, which tells this box too, so the Play Surface can light every key that is
// down wherever it was pressed (2026-11-05). Pitches are the keys pressed, before Scale Lock, so
// under Map to Whites the white key you pressed lights (labelled with the note it plays).
//
// Never touched by the audio thread: `push` runs on the main thread (typing keyboard, Play
// Surface) and CoreMIDI's thread (keyboards). Changes are coalesced into one main-thread
// notification per run-loop turn; the Play Surface's keyboard view listens and redraws.

final class HeldKeys {
    static let changed = Notification.Name("DAWBREAKER.HeldKeysChanged")

    private let lock = NSLock()
    private var counts = [UInt8](repeating: 0, count: 128)
    private var notifyPending = false
    private var lastPerformanceInput = -Double.infinity
    static let performanceTail: TimeInterval = 2
    /// Where change notifications go: the main queue in the app, inline in tests.
    var deliver: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

    /// Any thread (never audio). One MIDI message as `MIDIInput.push` receives it.
    func note(status: UInt8, data1: UInt8, data2: UInt8, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let command = status & 0xF0
        let p = Int(data1 & 0x7F)
        var changed = false
        lock.lock()
        switch command {
        case 0x90 where data2 > 0:
            lastPerformanceInput = now
            if counts[p] < 255 { counts[p] += 1 }
            changed = counts[p] == 1
        case 0x80, 0x90:
            if counts[p] > 0 { lastPerformanceInput = now; counts[p] -= 1; changed = counts[p] == 0 }
        case 0xB0 where data1 == 123 || data1 == 120:      // All Notes / All Sound Off
            changed = counts.contains { $0 > 0 }
            if changed { lastPerformanceInput = now }
            for i in 0..<128 { counts[i] = 0 }
        default:
            break
        }
        let post = changed && !notifyPending
        if post { notifyPending = true }
        lock.unlock()
        if post {
            deliver { [weak self] in
                guard let self else { return }
                self.lock.lock(); self.notifyPending = false; self.lock.unlock()
                NotificationCenter.default.post(name: HeldKeys.changed, object: self)
            }
        }
    }

    /// Non-audio threads only. Held notes take priority over background work, even with the
    /// transport stopped; the release grace period protects sounding instrument tails.
    func performanceStatus(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> (active: Bool, resumeAfter: TimeInterval?) {
        lock.lock(); defer { lock.unlock() }
        if counts.contains(where: { $0 > 0 }) { return (true, nil) }
        let remaining = Self.performanceTail - (now - lastPerformanceInput)
        return remaining > 0 ? (true, remaining) : (false, nil)
    }

    /// Any thread. Is this key down from any source?
    func isHeld(_ pitch: Int) -> Bool {
        guard (0...127).contains(pitch) else { return false }
        lock.lock(); defer { lock.unlock() }
        return counts[pitch] > 0
    }

    /// Any thread. Every key down, low to high.
    func held() -> [Int] {
        lock.lock(); defer { lock.unlock() }
        return (0..<128).filter { counts[$0] > 0 }
    }
}
