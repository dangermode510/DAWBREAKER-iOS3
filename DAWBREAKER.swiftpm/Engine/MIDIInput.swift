// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import CoreMIDI
import Foundation

// MARK: - External MIDI keyboards and controllers
//
// Same CoreMIDI client as MS26: every source on the iPad is connected, bytes are parsed per
// endpoint (running status, SysEx skipped), and channel messages are pushed into a fixed
// ring that the audio thread drains at the start of each block. Notes therefore reach an
// instrument without touching the main thread. Which track receives them is the engine's
// `midiTarget` (the selected track, or the armed one).

final class MIDIInput: ObservableObject {
    @Published private(set) var sourceNames: [String] = []
    @Published private(set) var statusText = "Looking for MIDI…"

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var connectedSources = Set<MIDIEndpointRef>()
    private var parsers: [UInt: MIDIByteParser] = [:]
    private let parserLock = NSLock()

    // The ring the audio thread reads (guarded by ringLock; audio only try-locks).
    private let ringLock = RealtimeLock()
    private var ring: [AUv3Unit.MIDIEventBytes]
    private var ringHead = 0
    private var ringCount = 0
    private let ringCapacity = 1024

    init() {
        ring = Array(repeating: AUv3Unit.MIDIEventBytes(), count: ringCapacity)
        createMIDIClient()
    }

    deinit {
        if inputPort != 0 { MIDIPortDispose(inputPort) }
        if client != 0 { MIDIClientDispose(client) }
    }

    func refresh() { refreshSources() }

    // MARK: Audio thread

    /// Copies up to `capacity` pending events into `into` and returns how many. Never waits.
    @inline(__always) func drain(into: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>, capacity: Int) -> Int {
        guard ringLock.tryLock() else { return 0 }
        var n = 0
        while ringCount > 0 && n < capacity {
            into[n] = ring[ringHead]
            ringHead = (ringHead + 1) % ringCapacity
            ringCount -= 1
            n += 1
        }
        ringLock.unlock()
        return n
    }

    // MARK: CoreMIDI

    private func createMIDIClient() {
        var newClient = MIDIClientRef()
        let clientStatus = MIDIClientCreateWithBlock("DAWBREAKER" as CFString, &newClient) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshSources() }
        }
        guard clientStatus == noErr else {
            statusText = "MIDI client error: \(clientStatus)"
            return
        }
        client = newClient

        var newPort = MIDIPortRef()
        let portStatus = MIDIInputPortCreateWithBlock(client, "DAWBREAKER MIDI Input" as CFString, &newPort) { [weak self] packetList, sourceReference in
            self?.receive(packetList, source: UInt(bitPattern: sourceReference))
        }
        guard portStatus == noErr else {
            statusText = "MIDI input error: \(portStatus)"
            return
        }
        inputPort = newPort
        refreshSources()
    }

    private func refreshSources() {
        guard inputPort != 0 else { return }
        let sourceCount = MIDIGetNumberOfSources()
        var names: [String] = []
        var currentlyVisible = Set<MIDIEndpointRef>()
        for index in 0..<sourceCount {
            let source = MIDIGetSource(index)
            guard source != 0 else { continue }
            currentlyVisible.insert(source)
            names.append(displayName(for: source, fallbackIndex: index + 1))
            if !connectedSources.contains(source) {
                let status = MIDIPortConnectSource(inputPort, source, UnsafeMutableRawPointer(bitPattern: UInt(source)))
                if status == noErr { connectedSources.insert(source) }
            }
        }
        let disappeared = connectedSources.subtracting(currentlyVisible)
        for source in disappeared {
            MIDIPortDisconnectSource(inputPort, source)
            connectedSources.remove(source)
        }
        if !disappeared.isEmpty {
            // A keyboard unplugged while keys were down never sends their note-offs.
            push(status: 0xB0, data1: 123, data2: 0)   // All Notes Off, channel 1
        }
        DispatchQueue.main.async { [weak self] in
            self?.sourceNames = names
            self?.statusText = names.isEmpty ? "No external MIDI detected" : (names.count == 1 ? "MIDI: \(names[0])" : "MIDI: \(names.count) inputs")
        }
    }

    private func displayName(for endpoint: MIDIEndpointRef, fallbackIndex: Int) -> String {
        var unmanagedName: Unmanaged<CFString>?
        let status = MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &unmanagedName)
        if status == noErr, let unmanagedName { return unmanagedName.takeRetainedValue() as String }
        return "MIDI Input \(fallbackIndex)"
    }

    private func receive(_ packetList: UnsafePointer<MIDIPacketList>, source: UInt) {
        parserLock.lock()
        var parser = parsers[source] ?? MIDIByteParser()
        var messages: [MIDIMessage] = []
        let packetOffset = MemoryLayout<MIDIPacketList>.offset(of: \.packet)!
        let dataOffset = MemoryLayout<MIDIPacket>.offset(of: \.data)!
        var packet = UnsafeRawPointer(packetList).advanced(by: packetOffset).assumingMemoryBound(to: MIDIPacket.self)
        for _ in 0..<packetList.pointee.numPackets {
            let data = UnsafeRawPointer(packet).advanced(by: dataOffset).assumingMemoryBound(to: UInt8.self)
            let bytes = Array(UnsafeBufferPointer(start: data, count: Int(packet.pointee.length)))
            messages.append(contentsOf: parser.consume(bytes))
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
        parsers[source] = parser
        parserLock.unlock()
        for m in messages { push(status: m.status, data1: m.data1, data2: m.data2) }
    }

    /// Any thread. Drops the event if the ring is full (the audio thread drains it every block).
    func push(status: UInt8, data1: UInt8, data2: UInt8) {
        let command = status & 0xF0
        let length = (command == 0xC0 || command == 0xD0) ? 2 : 3
        ringLock.withLock {
            guard ringCount < ringCapacity else { return }
            var e = AUv3Unit.MIDIEventBytes()
            e.sampleOffset = 0
            e.length = length
            e.b0 = status; e.b1 = data1; e.b2 = data2
            ring[(ringHead + ringCount) % ringCapacity] = e
            ringCount += 1
        }
    }
}

struct MIDIMessage: Hashable {
    let status: UInt8
    let data1: UInt8
    let data2: UInt8
}

/// Retains incomplete messages across packets; realtime bytes never consume data.
/// Each MIDI endpoint owns an independent instance. (From MS26.)
struct MIDIByteParser {
    private var runningStatus: UInt8 = 0
    private var pending: [UInt8] = []
    private var systemRemaining = 0
    private var inSysEx = false

    mutating func consume(_ bytes: [UInt8]) -> [MIDIMessage] {
        var result: [MIDIMessage] = []
        for byte in bytes {
            if byte >= 0xF8 { continue }
            if inSysEx {
                if byte == 0xF7 { inSysEx = false }
                continue
            }
            if byte >= 0x80 {
                pending.removeAll(keepingCapacity: true)
                if byte < 0xF0 {
                    runningStatus = byte
                    systemRemaining = 0
                } else {
                    runningStatus = 0
                    inSysEx = byte == 0xF0
                    systemRemaining = byte == 0xF2 ? 2 : ((byte == 0xF1 || byte == 0xF3) ? 1 : 0)
                }
                continue
            }
            if systemRemaining > 0 { systemRemaining -= 1; continue }
            guard runningStatus >= 0x80 && runningStatus < 0xF0 else { continue }
            pending.append(byte)
            let command = runningStatus & 0xF0
            let length = command == 0xC0 || command == 0xD0 ? 1 : 2
            if pending.count == length {
                result.append(MIDIMessage(status: runningStatus, data1: pending[0], data2: length == 2 ? pending[1] : 0))
                pending.removeAll(keepingCapacity: true)
            }
        }
        return result
    }
}
