// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Control surfaces: taking their messages off the MIDI thread
//
// `MIDIInput.receive` asks this router first, per source name. A port that belongs to a control
// surface is decoded here (Model/SurfaceCodecs.swift) and its inputs go to the main thread, where
// the session moves faders, presses keys and so on (Model/Session+ControlSurfaces.swift). Its
// messages never reach an instrument, except what the surface plays on purpose (a pad keyboard's
// keys, a learned surface's unlearned controls). While a control of a learned surface is being
// learned, the next message from its port is handed over to be learned instead. Never touches the
// audio thread.

final class ControlSurfaceRouter {
    enum Delivery {
        case inputs(UUID, [SurfaceInput])
        case learned(UUID, MIDIMessage)
    }

    private struct Unit {
        let id: UUID
        var decoder: SurfaceDecoder
    }

    private let lock = NSLock()
    private var units: [String: Unit] = [:]
    private var learningPort: String?
    private var learningID: UUID?
    /// Main thread: inputs from one surface, in the order they arrived.
    var deliver: ((Delivery) -> Void)?

    /// Main thread. The surfaces switched on, by their input port's name (the first one wins a port),
    /// and the learned surface listening for its next control (nil = none).
    func configure(_ surfaces: [SurfaceConfig], learning: UUID?) {
        var map: [String: Unit] = [:]
        var port: String?
        for s in surfaces where s.enabled && !s.input.isEmpty && map[s.input] == nil && s.model?.proto != .recordLight {
            map[s.input] = Unit(id: s.id, decoder: SurfaceDecoder(s))
            if s.id == learning { port = s.input }
        }
        lock.lock(); units = map; learningPort = port; learningID = port == nil ? nil : learning; lock.unlock()
    }

    /// MIDI thread. Takes the surface's messages from a batch read off `port`; returns the ones that
    /// still play as usual (all of them when the port is no surface's).
    func take(port: String, messages: [MIDIMessage], sysex: [[UInt8]]) -> [MIDIMessage] {
        lock.lock()
        guard var unit = units[port] else { lock.unlock(); return messages }
        if learningPort == port, let id = learningID,
           let m = messages.first(where: { SurfaceKey($0) != nil && !($0.status & 0xF0 == 0x80) && !($0.status & 0xF0 == 0x90 && $0.data2 == 0) }) {
            learningPort = nil; learningID = nil
            lock.unlock()
            DispatchQueue.main.async { [weak self] in self?.deliver?(.learned(id, m)) }
            return []
        }
        var inputs: [SurfaceInput] = []
        var rest: [MIDIMessage] = []
        for bytes in sysex { unit.decoder.decode(sysex: bytes, into: &inputs) }
        for m in messages where !unit.decoder.decode(m, into: &inputs) { rest.append(m) }
        units[port] = unit
        lock.unlock()
        if !inputs.isEmpty {
            let id = unit.id
            DispatchQueue.main.async { [weak self] in self?.deliver?(.inputs(id, inputs)) }
        }
        return rest
    }

    /// MIDI thread. Whether `port` belongs to a surface (its SysEx then goes to `take`, not to the
    /// transport buttons).
    func owns(_ port: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return units[port] != nil
    }
}

#if canImport(CoreMIDI)
import CoreMIDI

/// The surfaces' MIDI out: one output port, messages sent to a destination by its name.
final class ControlSurfaceOutput {
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var byName: [String: MIDIEndpointRef] = [:]
    private var buffer = [UInt8](repeating: 0, count: 65_536)

    init() {
        guard MIDIClientCreateWithBlock("DAWBREAKER Surfaces" as CFString, &client, { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }) == noErr else { return }
        MIDIOutputPortCreate(client, "DAWBREAKER Surfaces Out" as CFString, &port)
        refresh()
    }

    deinit {
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
    }

    /// Main thread. Every destination's name (Settings lists them).
    private(set) var destinationNames: [String] = []

    func refresh() {
        var map: [String: MIDIEndpointRef] = [:]
        var names: [String] = []
        for i in 0..<MIDIGetNumberOfDestinations() {
            let d = MIDIGetDestination(i)
            guard d != 0 else { continue }
            let name = MIDIClockOutput.name(of: d, fallback: "MIDI Output \(i + 1)")
            if map[name] == nil { map[name] = d; names.append(name) }
        }
        byName = map
        destinationNames = names
    }

    /// Main thread. Sends `messages` to the destination called `name`, each in its own packet
    /// (packet lists hold at most 64 KB; anything past that waits for the next frame).
    func send(_ messages: [[UInt8]], to name: String) {
        guard port != 0, !messages.isEmpty, let dest = byName[name] else { return }
        if MIDIUMPApple.endpointProtocol(dest) == ._1_0 {
            // Existing proprietary surface feedback and SysEx on explicit MIDI1 endpoints
            // have a byte-level contract; retain that compatibility transport exactly.
            buffer.withUnsafeMutableBytes { raw in
                let list = raw.baseAddress!.assumingMemoryBound(to: MIDIPacketList.self)
                var packet = MIDIPacketListInit(list)
                var used = MemoryLayout<UInt32>.size
                for m in messages where !m.isEmpty {
                    let need = MemoryLayout<MIDITimeStamp>.size + MemoryLayout<UInt16>.size + m.count + 4
                    guard used + need <= raw.count else { break }
                    packet = MIDIPacketListAdd(list, raw.count, packet, 0, m.count, m)
                    used += need
                }
                MIDISend(port, dest, list)
            }
            return
        }
        // Surface templates still speak their documented MIDI1 control/SysEx semantics. UMP
        // delivers them losslessly to MIDI2 destinations where the OS handles protocol translation.
        buffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            let list = base.assumingMemoryBound(to: MIDIEventList.self)
            var packet = MIDIEventListInit(list, ._1_0)
            var used = MemoryLayout<MIDIEventList>.offset(of: \.packet) ?? 8
            func append(_ w0: UInt32, _ w1: UInt32 = 0, count: Int = 1) {
                var words = (w0, w1)
                withUnsafeBytes(of: &words) { b in
                    packet = MIDIEventListAdd(list, raw.count, packet, 0, count,
                                              b.baseAddress!.assumingMemoryBound(to: UInt32.self))
                }
                // Upper bound assuming a separate header/alignment for every message.
                used += 16 + count * 4
            }
            for m in messages where !m.isEmpty {
                if m[0] == 0xF0 {
                    guard m.count >= 2, m.last == 0xF7,
                          m.dropFirst().dropLast().allSatisfy({ $0 < 0x80 }) else { continue }
                    let bytes = m.count - 2
                    let segments = max(1, (bytes + 5) / 6)
                    guard segments <= (raw.count - used) / 24 else { break }
                    for i in 0..<segments {
                        let first = i * 6
                        let count = min(6, bytes - first)
                        let status: UInt32 = segments == 1 ? 0 : (i == 0 ? 1 : (i == segments - 1 ? 3 : 2))
                        func byte(_ k: Int) -> UInt32 { k < count ? UInt32(m[1 + first + k]) : 0 }
                        let w0 = 0x30000000 | (status << 20) | (UInt32(count) << 16) | (byte(0) << 8) | byte(1)
                        let w1 = (byte(2) << 24) | (byte(3) << 16) | (byte(4) << 8) | byte(5)
                        append(w0, w1, count: 2)
                    }
                } else {
                    guard m.count <= 3, m[0] >= 0x80, m.dropFirst().allSatisfy({ $0 < 0x80 }) else { continue }
                    guard used + 20 <= raw.count else { break }
                    append(MIDIUMPApple.legacyWord(m[0], m.count > 1 ? m[1] : 0, m.count > 2 ? m[2] : 0))
                }
            }
            MIDISendEventList(port, dest, list)
        }
    }
}
#endif
