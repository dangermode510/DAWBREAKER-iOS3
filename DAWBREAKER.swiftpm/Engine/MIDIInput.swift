// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Atomics
import Combine
import CoreMIDI
import Foundation

// MARK: - External MIDI keyboards and controllers
//
// Same CoreMIDI client as MS26: every source on the iPad is connected, bytes are parsed per
// endpoint (running status; short SysEx kept for MIDI Machine Control), and channel messages are pushed into a fixed
// ring that the audio thread drains at the start of each block. Notes therefore reach an
// instrument without touching the main thread. Which track receives them is the engine's
// `midiTarget` (the selected track, or the armed one).
//
// Any class-compliant device: USB keyboards, Bluetooth LE MIDI (paired in Settings › MIDI ›
// Bluetooth MIDI Devices, CoreAudioKit's pairing screen), network sessions (RTP-MIDI over
// Wi-Fi: `setNetworkSessionEnabled`, Settings › MIDI › Network MIDI) and other apps' virtual
// ports. CoreMIDI tells the client when anything is added or removed, and the list is read
// again, so devices plugged in while the app runs are connected at once. Every source is
// merged; each event carries its device's port number (Model/MIDIInputRouting.swift) so a
// track can take one device or one channel only.
//
// Settings › App › MIDI:
//   In/Out                 a port switched off there is still listed but its notes are ignored.
//   Articulation Switches  with MIDI Remote on, the 12 keys from the octave offset (on the chosen
//                          channel) pick the target track's articulation instead of playing.
//   Transport Buttons      a keyboard's rewind / forward / stop / play / record (MIDI Machine
//                          Control or the transport CC map) and learned buttons press the
//                          control bar's keys (Model/TransportButtons.swift).
// Settings › Project › Synchronization › External MIDI Clock: Start / Stop / Continue / Song
// Position / clock ticks from any enabled port go to `clockFollower`.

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
    /// The Projects page shows: only releases reach the ring (`setNotesBlocked`).
    private var notesBlocked = false

    // Settings (main thread writes under `parserLock`; the MIDI thread reads under it).
    private var disabledNames = Set<String>()
    private var sourceNamesByRef: [UInt: String] = [:]
    private var sourcePortsByRef: [UInt: UInt8] = [:]
    private var portIDs = MIDIPortIDs()
    private var remote = ArticulationRemote()
    /// Main thread: a remote key was pressed (its note number).
    var onArticulationKey: ((Int) -> Void)?
    /// Keys held right now from every source that pushes here (typing keyboard, MIDI keyboards,
    /// Play Surface): the Play Surface lights them.
    let heldKeys = HeldKeys()
    /// External MIDI Clock (set once by the engine).
    weak var clockFollower: MIDIClockFollower?
    /// Learn MIDI (⌘L): controller assignments and Learn itself take their messages here.
    let controlRouter = MIDIControlRouter()
    /// A keyboard's transport buttons (MMC, the transport CC map, learned buttons).
    let transportRouter = TransportButtonRouter()
    /// Control surfaces (Model/ControlSurfaces.swift): a surface's port is decoded there first.
    let surfaceRouter = ControlSurfaceRouter()

    /// Main thread. Ports switched off in Settings › App › MIDI › In/Out (by name).
    func setDisabledSources(_ names: Set<String>) {
        parserLock.lock(); disabledNames = names; parserLock.unlock()
    }

    /// Step Input (Model/Session+StepInput.swift): while a sink is set, every note and the sustain
    /// pedal pushed here is also handed to it on the main thread. `stepTapOn` is the only part
    /// another thread reads; the sink itself is set and called on the main thread only.
    private let stepTapOn = ManagedAtomic<Bool>(false)
    private var stepSink: ((UInt8, UInt8, UInt8) -> Void)?

    /// Main thread. nil = Step Input off.
    func setStepTap(_ sink: ((UInt8, UInt8, UInt8) -> Void)?) {
        stepSink = sink
        stepTapOn.store(sink != nil, ordering: .relaxed)
    }

    /// Main thread. The articulation keys for the track the MIDI goes to now.
    func setArticulationRemote(_ r: ArticulationRemote) {
        parserLock.lock(); remote = r; parserLock.unlock()
    }

    private let connectHardware: Bool

    init(connectHardware: Bool) {
        self.connectHardware = connectHardware
        ring = Array(repeating: AUv3Unit.MIDIEventBytes(), count: ringCapacity)
        if connectHardware { createMIDIClient() }
    }

    deinit {
        if inputPort != 0 { MIDIPortDispose(inputPort) }
        if client != 0 { MIDIClientDispose(client) }
    }

    func refresh() { refreshSources() }

    /// Main thread. A device's port number (Track Inspector › MIDI Input), made now if the device
    /// hasn't been seen yet, so a track set to it hears it the moment it is plugged in.
    func portID(named name: String) -> UInt8 {
        parserLock.lock(); defer { parserLock.unlock() }
        return portIDs.id(for: name)
    }

    // MARK: Network MIDI

    @Published private(set) var networkEnabled = false
    @Published private(set) var networkName = ""
    @Published private(set) var networkConnections: [String] = []

    /// Main thread. Network MIDI (RTP-MIDI over Wi-Fi): the iPad's session is on and takes
    /// connections from anyone on the network (a Mac's Audio MIDI Setup › Network, rtpMIDI on
    /// Windows). Its MIDI arrives through the "Network Session 1" source like any keyboard.
    func setNetworkSessionEnabled(_ on: Bool) {
        guard connectHardware else { return }
        let session = MIDINetworkSession.default()
        guard session.isEnabled != on else { refreshNetworkStatus(); return }
        session.isEnabled = on
        session.connectionPolicy = on ? .anyone : .noOne
        refreshNetworkStatus()
        refreshSources()
    }

    func refreshNetworkStatus() {
        guard connectHardware else { return }
        let session = MIDINetworkSession.default()
        networkEnabled = session.isEnabled
        networkName = session.networkName
        networkConnections = session.connections().map { $0.host.name }.sorted()
    }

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
        // Any setup change (a device plugged in or out, a Bluetooth keyboard connecting, a network
        // session joining) reads the sources again: hot-plugging needs nothing from the player.
        let clientStatus = MIDIClientCreateWithBlock("DAWBREAKER" as CFString, &newClient) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshSources(); self?.refreshNetworkStatus() }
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
        var byRef: [UInt: String] = [:]
        var portsByRef: [UInt: UInt8] = [:]
        parserLock.lock()
        for index in 0..<sourceCount {
            let source = MIDIGetSource(index)
            guard source != 0 else { continue }
            portsByRef[UInt(source)] = portIDs.id(for: displayName(for: source, fallbackIndex: index + 1))
        }
        parserLock.unlock()
        var currentlyVisible = Set<MIDIEndpointRef>()
        for index in 0..<sourceCount {
            let source = MIDIGetSource(index)
            guard source != 0 else { continue }
            currentlyVisible.insert(source)
            let name = displayName(for: source, fallbackIndex: index + 1)
            // DAWBREAKER's own clock output (Engine/MIDIClock.swift) is never an input: following
            // our own clock would feed back on itself.
            if name == MIDIClockOutput.virtualName { currentlyVisible.remove(source); continue }
            names.append(name)
            byRef[UInt(source)] = name
            if !connectedSources.contains(source) {
                let status = MIDIPortConnectSource(inputPort, source, UnsafeMutableRawPointer(bitPattern: UInt(source)))
                if status == noErr { connectedSources.insert(source) }
            }
        }
        parserLock.lock(); sourceNamesByRef = byRef; sourcePortsByRef = portsByRef; parserLock.unlock()
        let disappeared = connectedSources.subtracting(currentlyVisible)
        for source in disappeared {
            MIDIPortDisconnectSource(inputPort, source)
            connectedSources.remove(source)
        }
        if !disappeared.isEmpty {
            // A keyboard unplugged while keys (or the pedal, or the bend wheel) were down never
            // sends their release: pedal up, bend centred, all notes off on every channel.
            for (b0, b1, b2) in MIDIInputRouting.releaseMessages() { push(status: b0, data1: b1, data2: b2) }
            DispatchQueue.main.async { [weak self] in self?.controlRouter.sourcesDisconnected?() }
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
        // A port switched off in Settings › App › MIDI › In/Out: ignored entirely.
        if let name = sourceNamesByRef[source], disabledNames.contains(name) {
            parserLock.unlock()
            return
        }
        let remote = self.remote
        let port = sourcePortsByRef[source] ?? MIDIPortIDs.onScreen
        let sourceName = sourceNamesByRef[source]
        var messages: [MIDIMessage] = []
        var system: [(MIDIMessage, UInt64)] = []
        var sysex: [[UInt8]] = []
        let packetOffset = MemoryLayout<MIDIPacketList>.offset(of: \.packet)!
        let dataOffset = MemoryLayout<MIDIPacket>.offset(of: \.data)!
        var packet = UnsafeRawPointer(packetList).advanced(by: packetOffset).assumingMemoryBound(to: MIDIPacket.self)
        for _ in 0..<packetList.pointee.numPackets {
            let data = UnsafeRawPointer(packet).advanced(by: dataOffset).assumingMemoryBound(to: UInt8.self)
            let bytes = UnsafeBufferPointer(start: data, count: Int(packet.pointee.length))
            let stamp = packet.pointee.timeStamp
            // Mutate this endpoint's parser in place: copying it out of the dictionary would
            // share its pending/SysEx Array storage and trigger copy-on-write on each packet.
            parsers[source, default: MIDIByteParser()].consume(
                bytes, message: { messages.append($0) },
                system: { system.append(($0, stamp)) }, sysex: { sysex.append($0) })
            packet = UnsafePointer(MIDIPacketNext(packet))
        }
        parserLock.unlock()
        if let follower = clockFollower {
            for (m, stamp) in system { follower.handle(status: m.status, data1: m.data1, data2: m.data2, timeStamp: stamp) }
        }
        // Learn and saved Hot Cue pads take only their own messages before a configured
        // control surface can consume them. Other surface controls retain their normal route.
        if controlRouter.needsBeforeSurface {
            messages = messages.filter { !controlRouter.take(status: $0.status, data1: $0.data1,
                                                             data2: $0.data2, beforeSurfaceOnly: true) }
        }
        // A control surface's port: its faders, buttons and SysEx are the surface's; only what it
        // plays on purpose goes on.
        if let sourceName, surfaceRouter.owns(sourceName) {
            messages = surfaceRouter.take(port: sourceName, messages: messages, sysex: sysex)
            sysex = []
        }
        // Transport buttons: MIDI Machine Control, and Start / Continue / Stop bytes learned onto a key.
        for bytes in sysex { transportRouter.take(sysex: bytes) }
        for (m, _) in system where m.status >= 0xFA && m.status <= 0xFC { transportRouter.take(realtime: m.status) }
        for m in messages {
            // Articulation remote keys pick the articulation; they never play or record.
            let command = m.status & 0xF0
            if command == 0x90 || command == 0x80, remote.isRemoteKey(Int(m.data1), channel: Int(m.status & 0x0F)) {
                if command == 0x90 && m.data2 > 0 {
                    let note = Int(m.data1)
                    DispatchQueue.main.async { [weak self] in self?.onArticulationKey?(note) }
                }
                continue
            }
            // A controller with a Learn MIDI assignment (or Learn listening) drives its target
            // on the main thread instead of playing.
            if controlRouter.take(status: m.status, data1: m.data1, data2: m.data2) { continue }
            // A keyboard's transport button presses a control-bar key instead of playing.
            if transportRouter.take(status: m.status, data1: m.data1, data2: m.data2) { continue }
            push(status: m.status, data1: m.data1, data2: m.data2, port: port)
        }
    }

    /// Main thread. While the Projects page shows, nothing plays: every key, pad, wheel and pedal
    /// from any source is dropped, and only releases get through. Turning it on lets go of
    /// whatever was sounding (pedal up, bend centred, all notes off), so no note hangs on under
    /// the page or carries into the song that opens next.
    func setNotesBlocked(_ on: Bool) {
        let changed = ringLock.withLock { () -> Bool in
            guard notesBlocked != on else { return false }
            notesBlocked = on
            return true
        }
        guard changed, on else { return }
        for (b0, b1, b2) in MIDIInputRouting.releaseMessages() { enqueue(status: b0, data1: b1, data2: b2, port: MIDIPortIDs.onScreen) }
    }

    /// Any thread. Drops the event if the ring is full (the audio thread drains it every block).
    /// `port`: the device it came from (0 = the iPad's own keys, which every track takes).
    func push(status: UInt8, data1: UInt8, data2: UInt8, port: UInt8 = MIDIPortIDs.onScreen) {
        if ringLock.withLock({ notesBlocked }) && !MIDIInputRouting.isRelease(status: status, data1: data1, data2: data2) { return }
        if stepTapOn.load(ordering: .relaxed), StepInput.listens(status: status, data1: data1) {
            DispatchQueue.main.async { [weak self] in self?.stepSink?(status, data1, data2) }
            // The sustain pedal is Step Input's rest key: pressing it never sustains while Step Input
            // is on (lifting it still reaches the instrument, so a pedal held from before lets go).
            if StepInput.isRestPedal(status: status, data1: data1) && data2 >= 64 { return }
        }
        enqueue(status: status, data1: data1, data2: data2, port: port)
    }

    /// Control/UI thread: enqueue the complete voicing under one lock, so the audio
    /// callback cannot observe only the first note of a chord between individual pushes.
    @discardableResult
    func pushChord(_ pitches: [Int], velocity: Int, on: Bool) -> Bool {
        let notes = Array(Set(pitches.filter { (0...127).contains($0) })).sorted()
        guard !notes.isEmpty else { return true }
        let status: UInt8 = on ? 0x90 : 0x80
        let v = on ? UInt8(max(1, min(127, velocity))) : 0
        let queued = ringLock.withLock { () -> Bool in
            guard (!notesBlocked || !on), ringCapacity - ringCount >= notes.count else { return false }
            for pitch in notes {
                var event = AUv3Unit.MIDIEventBytes()
                event.length = 3
                event.b0 = status; event.b1 = UInt8(pitch); event.b2 = v
                event.port = MIDIPortIDs.chordSurface
                ring[(ringHead + ringCount) % ringCapacity] = event
                ringCount += 1
            }
            return true
        }
        guard queued else { return false }
        for pitch in notes { heldKeys.note(status: status, data1: UInt8(pitch), data2: v) }
        if stepTapOn.load(ordering: .relaxed) {
            DispatchQueue.main.async { [weak self] in
                for pitch in notes where StepInput.listens(status: status, data1: UInt8(pitch)) {
                    self?.stepSink?(status, UInt8(pitch), v)
                }
            }
        }
        return true
    }

    private func enqueue(status: UInt8, data1: UInt8, data2: UInt8, port: UInt8) {
        let command = status & 0xF0
        let length = (command == 0xC0 || command == 0xD0) ? 2 : 3
        // Make the note available to the render thread before updating the Play Surface's
        // key lights. That UI update takes its own lock and may schedule a main-queue redraw;
        // neither belongs ahead of a live note. A rejected event must not light a held key.
        let queued = ringLock.withLock { () -> Bool in
            // The Projects page can become visible between push's early check and this write.
            // Check again under the same lock that publishes the blocked state, so a late
            // note-on cannot slip in after the page's All Notes Off messages.
            guard !notesBlocked || MIDIInputRouting.isRelease(status: status, data1: data1, data2: data2) else {
                return false
            }
            guard ringCount < ringCapacity else { return false }
            var e = AUv3Unit.MIDIEventBytes()
            e.sampleOffset = 0
            e.length = length
            e.b0 = status; e.b1 = data1; e.b2 = data2
            e.port = port
            ring[(ringHead + ringCount) % ringCapacity] = e
            ringCount += 1
            return true
        }
        if queued && (command == 0x80 || command == 0x90 || command == 0xB0) {
            heldKeys.note(status: status, data1: data1, data2: data2)
        }
    }
}
