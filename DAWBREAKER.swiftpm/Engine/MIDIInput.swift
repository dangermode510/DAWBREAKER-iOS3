// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Atomics
import Combine
import CoreMIDI
import Foundation

// MARK: - External MIDI keyboards and controllers
//
// CoreMIDI uses Universal MIDI Packets (MIDI 2.0 default with a MIDI 1.0 endpoint path).
// Short SysEx7 is retained for MIDI Machine Control; native voice messages enter a fixed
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
    private var inputPort = MIDIPortRef()       // MIDI 2.0 native/default
    private var legacyPort = MIDIPortRef()      // explicit MIDI 1.0 endpoint compatibility
    private var connectedSources: [MIDIEndpointRef: MIDIPortRef] = [:]
    private struct SysExKey: Hashable { var source: UInt; var group: UInt8 }
    private var shortSysEx: [SysExKey: MIDIUMPShortSysEx] = [:]
    // Native group/channel addresses observed on each hardware source (only used for panic).
    private struct NativeAddress { var port: UInt8; var channels: Set<UInt8> = [] }
    private var nativeAddresses: [UInt: NativeAddress] = [:]
    private let parserLock = NSLock()

    // The ring the audio thread reads (guarded by ringLock; audio only try-locks).
    private let ringLock = RealtimeLock()
    private var ring: [AUv3Unit.MIDIEventBytes]
    private var ringHead = 0
    private var ringCount = 0
    // Preserve 1,024 regular-event slots, with one reserve release per MIDI pitch.
    private let normalRingCapacity = 1024
    private let ringCapacity = 1024 + 128
    // Release credits count *accepted* chord note-ons, including overlapping sources.
    // Invariant under ringLock: ringCount + releaseCreditCount <= ringCapacity.
    private var releaseCredits = Array(repeating: 0, count: 128)
    private var releaseCreditCount = 0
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
    /// pedal pushed here is also handed to it on the main thread. Producers only read the atomic
    /// flag; registration and main-actor delivery share a dedicated lock, never the audio ring.
    private let stepTapOn = ManagedAtomic<Bool>(false)
    private let stepSinkLock = NSLock()
    private var stepSink: ((UInt8, UInt8, UInt8) -> Void)?
    private var stepNativeSink: ((AUv3Unit.MIDIEventBytes) -> Void)?

    /// nil = Step Input off. Session's synchronous edit methods are not actor-isolated.
    func setStepTap(_ sink: ((UInt8, UInt8, UInt8) -> Void)?) {
        stepSinkLock.withLock {
            stepSink = sink; stepNativeSink = nil
            stepTapOn.store(sink != nil, ordering: .relaxed)
        }
    }

    /// Native step input retains the actual UMP velocity/attributes/group, never both taps.
    func setStepTapNative(_ sink: ((AUv3Unit.MIDIEventBytes) -> Void)?) {
        stepSinkLock.withLock {
            stepNativeSink = sink; stepSink = nil
            stepTapOn.store(sink != nil, ordering: .relaxed)
        }
    }

    @MainActor private func deliverStep(_ event: AUv3Unit.MIDIEventBytes) {
        // Snapshot then unlock before invoking user code: the sink can change modes itself.
        let (native, legacy) = stepSinkLock.withLock { (stepNativeSink, stepSink) }
        if let native { native(event) }
        else { legacy?(event.b0, event.b1, event.b2) }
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
        if legacyPort != 0 { MIDIPortDispose(legacyPort) }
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
        MIDIUMPApple.prepare()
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

        var native = MIDIPortRef()
        let nativeStatus = MIDIInputPortCreateWithProtocol(client, "DAWBREAKER MIDI 2 Input" as CFString,
                                                          ._2_0, &native) { [weak self] list, sourceReference in
            self?.receive(list, source: UInt(bitPattern: sourceReference))
        }
        if nativeStatus == noErr { inputPort = native }

        var legacy = MIDIPortRef()
        let legacyStatus = MIDIInputPortCreateWithProtocol(client, "DAWBREAKER MIDI 1 Compatibility" as CFString,
                                                          ._1_0, &legacy) { [weak self] list, sourceReference in
            self?.receive(list, source: UInt(bitPattern: sourceReference))
        }
        if legacyStatus == noErr { legacyPort = legacy }
        guard inputPort != 0 || legacyPort != 0 else {
            statusText = "MIDI input error: \(nativeStatus) / \(legacyStatus)"
            return
        }
        refreshSources()
    }

    private func refreshSources() {
        guard inputPort != 0 || legacyPort != 0 else { return }
        let sourceCount = MIDIGetNumberOfSources()
        var names: [String] = []
        var byRef: [UInt: String] = [:]
        var portsByRef: [UInt: UInt8] = [:]
        var wanted: [MIDIEndpointRef: MIDIPortRef] = [:]
        parserLock.lock()
        for i in 0..<sourceCount {
            let source = MIDIGetSource(i)
            guard source != 0 else { continue }
            let name = displayName(for: source, fallbackIndex: i + 1)
            // Ignore our own clock source, regardless of protocol.
            guard name != MIDIClockOutput.virtualName else { continue }
            let preferred = MIDIUMPApple.endpointProtocol(source) == ._1_0 ? legacyPort : inputPort
            let fallback = preferred == legacyPort ? inputPort : legacyPort
            let chosen = preferred != 0 ? preferred : fallback
            guard chosen != 0 else { continue }
            wanted[source] = chosen
            names.append(name)
            byRef[UInt(source)] = name
            portsByRef[UInt(source)] = portIDs.id(for: name)
        }
        sourceNamesByRef = byRef; sourcePortsByRef = portsByRef
        parserLock.unlock()
        // A protocol can change following endpoint negotiation. Disconnect the old port FIRST;
        // never connect one input endpoint to both paths or notes will sound twice.
        let disappeared = connectedSources.filter { wanted[$0.key] != $0.value }
        for (source, oldPort) in disappeared {
            MIDIPortDisconnectSource(oldPort, source)
            connectedSources.removeValue(forKey: source)
            parserLock.lock()
            shortSysEx = shortSysEx.filter { $0.key.source != UInt(source) }
            let address = nativeAddresses.removeValue(forKey: UInt(source))
            parserLock.unlock()
            if let address { releaseNative(address) }
        }
        for (source, chosen) in wanted where connectedSources[source] == nil {
            let status = MIDIPortConnectSource(chosen, source, UnsafeMutableRawPointer(bitPattern: UInt(source)))
            if status == noErr { connectedSources[source] = chosen }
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

    private struct RoutedVoice {
        var message: MIDIMessage
        var ump: UMPVoice?
        var nativeOnly: Bool {
            guard let ump else { return false }
            if case .none = ump.legacyBytes { return true }
            return false
        }
    }

    private func receive(_ list: UnsafePointer<MIDIEventList>, source: UInt) {
        parserLock.lock()
        // Ignore disconnected/disabled sources and in-flight packets from stale hotplug mappings.
        guard let sourceName = sourceNamesByRef[source], !disabledNames.contains(sourceName) else {
            parserLock.unlock()
            return
        }
        let remote = self.remote
        let port = sourcePortsByRef[source] ?? MIDIPortIDs.onScreen
        var messages: [RoutedVoice] = []
        var system: [(MIDIMessage, UInt64)] = []
        var sysex: [[UInt8]] = []
        MIDIUMPApple.visit(list) { stamp, w0, w1, _ in
            let type = w0 >> 28
            let group = UInt8(truncatingIfNeeded: w0 >> 24) & 0xF
            let b0 = UInt8(truncatingIfNeeded: w0 >> 16)
            let b1 = UInt8(truncatingIfNeeded: w0 >> 8)
            let b2 = UInt8(truncatingIfNeeded: w0)
            switch type {
            case 1:
                system.append((MIDIMessage(status: b0, data1: b1, data2: b2), stamp))
            case 2:
                guard b0 >= 0x80 && b0 < 0xF0, b1 < 0x80, b2 < 0x80 else { return }
                let native = group == 0 ? nil : UMPVoice.fromLegacy(status: b0, data1: b1, data2: b2, group: group)
                messages.append(RoutedVoice(message: MIDIMessage(status: b0, data1: b1, data2: b2), ump: native))
                if native != nil { nativeAddresses[source, default: NativeAddress(port: port)].channels.insert((group << 4) | (b0 & 0xF)) }
            case 3:
                let key = SysExKey(source: source, group: group)
                if let complete = shortSysEx[key, default: MIDIUMPShortSysEx()].receive(w0, w1) { sysex.append(complete) }
            case 4:
                guard let voice = UMPVoice(word0: w0, word1: w1) else { return }
                let (a, b, c) = voice.projection
                messages.append(RoutedVoice(message: MIDIMessage(status: a, data1: b, data2: c), ump: voice))
                nativeAddresses[source, default: NativeAddress(port: port)].channels.insert((group << 4) | (b0 & 0xF))
            default:
                // Utility, SysEx8, Flex Data and stream discovery are not MIDI 1.0 bytes.
                break
            }
        }
        parserLock.unlock()
        if let follower = clockFollower {
            for (m, stamp) in system { follower.handle(status: m.status, data1: m.data1, data2: m.data2, timeStamp: stamp) }
        }
        // Existing MIDI1 control-surface semantics work on the compatibility view ONLY.
        // Retain the original UMP words alongside that view; native-only data is not hijacked.
        if controlRouter.needsBeforeSurface {
            messages = messages.filter { m in
                if m.nativeOnly { return true }
                if let ump = m.ump { return !controlRouter.take(ump: ump, beforeSurfaceOnly: true) }
                return !controlRouter.take(status: m.message.status, data1: m.message.data1,
                                           data2: m.message.data2, beforeSurfaceOnly: true)
            }
        }
        if surfaceRouter.owns(sourceName) {
            let legacyMessages = messages.filter { !$0.nativeOnly }.map(\.message)
            let rest = surfaceRouter.take(port: sourceName, messages: legacyMessages, sysex: sysex)
            // Decoder returns an ordered subsequence, not new messages. Carry UMP with survivors.
            var next = 0
            messages = messages.filter { m in
                if m.nativeOnly { return true }
                guard next < rest.count, m.message == rest[next] else { return false }
                next += 1
                return true
            }
            sysex = []
        }
        for bytes in sysex { transportRouter.take(sysex: bytes) }
        for (m, _) in system where m.status >= 0xFA && m.status <= 0xFC { transportRouter.take(realtime: m.status) }
        for routed in messages {
            if routed.nativeOnly {
                if let ump = routed.ump { push(ump: ump, port: port) }
                continue
            }
            let m = routed.message
            let command = m.status & 0xF0
            if command == 0x90 || command == 0x80, remote.isRemoteKey(Int(m.data1), channel: Int(m.status & 0x0F)) {
                if command == 0x90 && m.data2 > 0 {
                    let note = Int(m.data1)
                    DispatchQueue.main.async { [weak self] in self?.onArticulationKey?(note) }
                }
                continue
            }
            if let ump = routed.ump {
                if controlRouter.take(ump: ump) { continue }
            } else if controlRouter.take(status: m.status, data1: m.data1, data2: m.data2) { continue }
            if transportRouter.take(status: m.status, data1: m.data1, data2: m.data2) { continue }
            if let ump = routed.ump { push(ump: ump, port: port) }
            else { push(status: m.status, data1: m.data1, data2: m.data2, port: port) }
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
        parserLock.lock()
        let native = Array(nativeAddresses.values)
        parserLock.unlock()
        for address in native { releaseNative(address) }
    }

    private func releaseNative(_ address: NativeAddress) {
        // Group-specific panic preserves independent UMP group/channel identities at the AU.
        // An endpoint-level disconnect can never be fulfilled merely by group-zero CC123.
        for code in address.channels {
            let group = code >> 4, ch = code & 0xF
            for (status, b1, b2) in [(UInt8(0xB0 | ch), UInt8(64), UInt8(0)),
                                     (UInt8(0xE0 | ch), UInt8(0), UInt8(64)),
                                     (UInt8(0xB0 | ch), UInt8(123), UInt8(0))] {
                if let voice = UMPVoice.fromLegacy(status: status, data1: b1, data2: b2, group: group) {
                    enqueue(event: AUv3Unit.MIDIEventBytes(ump: voice, port: address.port))
                }
            }
        }
    }

    private func permitsWhileBlocked(_ event: AUv3Unit.MIDIEventBytes) -> Bool {
        let (status, data1, data2) = (event.b0, event.b1, event.b2)
        if MIDIInputRouting.isRelease(status: status, data1: data1, data2: data2) { return true }
        // The explicit panic above must be able to release a pedal and recenter bend too.
        if status & 0xF0 == 0xB0 && data1 == 64 && data2 == 0 { return true }
        if status & 0xF0 == 0xE0 {
            if let native = event.ump { return native.controller32 == 0x80000000 }
            return data1 == 0 && data2 == 64
        }
        return false
    }

    /// Any thread. Drops the event if the ring is full (the audio thread drains it every block).
    /// `port`: the device it came from (0 = the iPad's own keys, which every track takes).
    func push(status: UInt8, data1: UInt8, data2: UInt8, port: UInt8 = MIDIPortIDs.onScreen) {
        var e = AUv3Unit.MIDIEventBytes()
        e.b0 = status; e.b1 = data1; e.b2 = data2
        e.length = (status & 0xF0 == 0xC0 || status & 0xF0 == 0xD0) ? 2 : 3
        e.port = port
        if port == MIDIPortIDs.onScreen || port == MIDIPortIDs.chordSurface { e.ump = UMPVoice.fromLegacy(status: status, data1: data1, data2: data2) }
        push(event: e)
    }

    func push(ump: UMPVoice, port: UInt8 = MIDIPortIDs.onScreen) {
        push(event: AUv3Unit.MIDIEventBytes(ump: ump, port: port))
    }

    private func push(event: AUv3Unit.MIDIEventBytes) {
        let (status, data1, data2) = (event.b0, event.b1, event.b2)
        if ringLock.withLock({ notesBlocked }) && !permitsWhileBlocked(event) { return }
        if stepTapOn.load(ordering: .relaxed), StepInput.listens(status: status, data1: data1) {
            DispatchQueue.main.async { [weak self] in self?.deliverStep(event) }
            if StepInput.isRestPedal(status: status, data1: data1) && data2 >= 64 { return }
        }
        enqueue(event: event)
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
            let credits = on ? 0 : notes.reduce(0) { $0 + (releaseCredits[$1] > 0 ? 1 : 0) }
            let limit = on ? min(normalRingCapacity, ringCapacity - releaseCreditCount - notes.count)
                : ringCapacity - releaseCreditCount + credits
            guard (!notesBlocked || !on), limit - ringCount >= notes.count else { return false }
            for pitch in notes {
                if on {
                    releaseCredits[pitch] += 1
                    releaseCreditCount += 1
                } else if releaseCredits[pitch] > 0 {
                    releaseCredits[pitch] -= 1
                    releaseCreditCount -= 1
                }
                var event = AUv3Unit.MIDIEventBytes()
                event.length = 3
                event.b0 = status; event.b1 = UInt8(pitch); event.b2 = v
                event.port = MIDIPortIDs.chordSurface
                event.ump = UMPVoice.fromLegacy(status: status, data1: UInt8(pitch), data2: v)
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
                    var event = AUv3Unit.MIDIEventBytes()
                    event.length = 3; event.b0 = status; event.b1 = UInt8(pitch); event.b2 = v
                    event.port = MIDIPortIDs.chordSurface
                event.ump = UMPVoice.fromLegacy(status: status, data1: UInt8(pitch), data2: v)
                    self?.deliverStep(event)
                }
            }
        }
        return true
    }

    private func enqueue(status: UInt8, data1: UInt8, data2: UInt8, port: UInt8) {
        var e = AUv3Unit.MIDIEventBytes()
        e.b0 = status; e.b1 = data1; e.b2 = data2
        e.length = (status & 0xF0 == 0xC0 || status & 0xF0 == 0xD0) ? 2 : 3
        e.port = port
        enqueue(event: e)
    }

    private func enqueue(event: AUv3Unit.MIDIEventBytes) {
        let (status, data1, data2) = (event.b0, event.b1, event.b2)
        let command = status & 0xF0
        // Make the note available to the render thread before updating the Play Surface's
        // key lights. That UI update takes its own lock and may schedule a main-queue redraw;
        // neither belongs ahead of a live note. A rejected event must not light a held key.
        let queued = ringLock.withLock { () -> Bool in
            // The Projects page can become visible between push's early check and this write.
            // Check again under the same lock that publishes the blocked state, so a late
            // note-on cannot slip in after the page's All Notes Off messages.
            guard !notesBlocked || permitsWhileBlocked(event) else {
                return false
            }
            let chordPitch = event.port == MIDIPortIDs.chordSurface && data1 < 128
            let chordOn = chordPitch && command == 0x90 && data2 > 0
            let chordOff = chordPitch && (command == 0x80 || (command == 0x90 && data2 == 0))
            let earnsCredit = chordOn ? 1 : 0
            let spendsCredit = chordOff && releaseCredits[Int(data1)] > 0 ? 1 : 0
            let available = ringCapacity - releaseCreditCount - earnsCredit + spendsCredit
            let limit = chordOff ? available : min(normalRingCapacity, available)
            guard ringCount < limit else { return false }
            if earnsCredit > 0 { releaseCredits[Int(data1)] += 1; releaseCreditCount += 1 }
            if spendsCredit > 0 { releaseCredits[Int(data1)] -= 1; releaseCreditCount -= 1 }
            ring[(ringHead + ringCount) % ringCapacity] = event
            ringCount += 1
            return true
        }
        if queued && (command == 0x80 || command == 0x90 || command == 0xB0) {
            heldKeys.note(status: status, data1: data1, data2: data2)
        }
    }
}
