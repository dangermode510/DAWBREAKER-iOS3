// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Learn MIDI: taking controller messages off the MIDI thread
//
// `MIDIInput.receive` asks the router about every channel message before it goes into the
// instruments' ring. While Learn is on, every controller, pitch bend and key is taken (it is
// being learned, not played); otherwise only the controls that have an assignment are. Taken
// messages are queued and handed to the main thread once per run-loop turn (Model/MIDILearn.swift
// and Model/Session+MIDILearn.swift do the rest). Never touches the audio thread.

final class MIDIControlRouter {
    private let lock = NSLock()
    private var learning = false
    private var assigned = Set<MIDIControlKey>()
    private var beforeSurface = Set<MIDIControlKey>()
    private var queue: [MIDIControlEvent] = []
    private var scheduled = false
    /// Main thread: the messages taken since the last call, in order.
    var deliver: (([MIDIControlEvent]) -> Void)?
    /// Main thread: release any cue notes held by a controller that was unplugged.
    var sourcesDisconnected: (() -> Void)?

    /// Main thread. Learn on / off and the controls that have assignments.
    func configure(learning: Bool, assigned: Set<MIDIControlKey>, beforeSurface: Set<MIDIControlKey> = []) {
        lock.lock()
        self.learning = learning; self.assigned = assigned; self.beforeSurface = beforeSurface
        lock.unlock()
    }

    var needsBeforeSurface: Bool {
        lock.lock(); defer { lock.unlock() }
        return learning || !beforeSurface.isEmpty
    }

    /// MIDI thread. True when the message is Learn's (it must not reach an instrument).
    func take(status: UInt8, data1: UInt8, data2: UInt8, beforeSurfaceOnly: Bool = false) -> Bool {
        guard let e = MIDILearnRules.event(status: status, data1: data1, data2: data2) else { return false }
        return take(e, beforeSurfaceOnly: beforeSurfaceOnly)
    }

    /// Native absolute values retain their full resolution. The `raw` projection
    /// intentionally stays MIDI1-compatible for existing relative-encoder maps.
    func take(ump: UMPVoice, beforeSurfaceOnly: Bool = false) -> Bool {
        guard let bytes = ump.legacyBytes,
              var e = MIDILearnRules.event(status: bytes.0, data1: bytes.1, data2: bytes.2) else { return false }
        switch ump.kind {
        case 0xB0, 0xE0: e.value = Double(ump.controller32) / Double(UInt32.max)
        case 0x90: e.value = Double(ump.velocity16) / 65535
        default: break
        }
        return take(e, beforeSurfaceOnly: beforeSurfaceOnly)
    }

    private func take(_ e: MIDIControlEvent, beforeSurfaceOnly: Bool) -> Bool {
        lock.lock()
        guard learning || (beforeSurfaceOnly ? beforeSurface.contains(e.key) : assigned.contains(e.key)) else {
            lock.unlock(); return false
        }
        if queue.count < 2048 { queue.append(e) }
        let schedule = !scheduled
        scheduled = true
        lock.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in self?.flush() }
        }
        return true
    }

    private func flush() {
        lock.lock()
        let events = queue
        queue.removeAll(keepingCapacity: true)
        scheduled = false
        lock.unlock()
        if !events.isEmpty { deliver?(events) }
    }
}
