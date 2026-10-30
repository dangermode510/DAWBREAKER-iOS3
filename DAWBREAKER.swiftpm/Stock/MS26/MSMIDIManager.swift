// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import Combine
import CoreMIDI
import Foundation

struct PatchRoute: Codable, Hashable, Identifiable {
    let source: Int
    let destination: Int

    var id: String { "\(source)-\(destination)" }
}

enum PatchLearnAction: String, Codable {
    case connect
    case disconnect
}

struct LearnedMIDIMessage: Codable, Hashable {
    let status: UInt8
    let data1: UInt8
    let data2: UInt8

    var description: String {
        String(format: "%02X %02X %02X", status, data1, data2)
    }
}

struct PatchMIDIMapping: Codable, Identifiable {
    let id: UUID
    let route: PatchRoute
    let action: PatchLearnAction
    let messages: [LearnedMIDIMessage]

    init(id: UUID = UUID(), route: PatchRoute, action: PatchLearnAction, messages: [LearnedMIDIMessage]) {
        self.id = id
        self.route = route
        self.action = action
        self.messages = messages
    }
}

final class MIDIManager: ObservableObject {
    @Published private(set) var sourceNames: [String] = []
    @Published private(set) var statusText = "Looking for MIDI…"
    @Published private(set) var lastEventText = ""
    @Published private(set) var legacyPatchControllerDetected = false

    @Published private(set) var learningRoute: PatchRoute?
    @Published private(set) var learningAction: PatchLearnAction?
    @Published private(set) var learningCaptured: [LearnedMIDIMessage] = []
    @Published private(set) var learnedPatchMappings: [PatchMIDIMapping] = []

    /// MIDI LEARN on the bottom rail: any faceplate knob or switch, turned by any MIDI control.
    let learn: MS26MIDILearn

    private weak var engine: AudioEngineHost?
    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var connectedSources = Set<MIDIEndpointRef>()
    private var parsers: [UInt: MSMIDIByteParser] = [:]
    private let parserLock = NSLock()
    private var recentLearnMessages: [LearnedMIDIMessage] = []
    private var lastLearningSource: UInt = 0
    private var lastLearningTime = Date.distantPast
    private let mappingStorageKey = "MS26.PatchMIDIMappings.v1"

    /// `listensToHardware: false` in the plug-in: the host (Logic, Cubasis...) sends MIDI with
    /// its track, so MS26 must not also read the keyboards itself (every note would play twice).
    init(engine: AudioEngineHost, listensToHardware: Bool = true) {
        self.engine = engine
        self.learn = MS26MIDILearn(engine: engine)
        loadPatchMappings()
        if listensToHardware {
            createMIDIClient()
        } else {
            statusText = "MIDI comes from the host's track"
        }
    }

    deinit {
        if inputPort != 0 { MIDIPortDispose(inputPort) }
        if client != 0 { MIDIClientDispose(client) }
    }

    func refresh() {
        refreshSources()
    }

    // MARK: - Patch cable MIDI learn

    func beginPatchLearn(route: PatchRoute, action: PatchLearnAction) {
        DispatchQueue.main.async { [weak self] in
            self?.learningRoute = route
            self?.learningAction = action
            self?.learningCaptured = []
            self?.lastEventText = action == .connect ? "LEARN: plug physical cable now" : "LEARN: unplug physical cable now"
        }
    }

    func cancelPatchLearn() {
        DispatchQueue.main.async { [weak self] in
            self?.learningRoute = nil
            self?.learningAction = nil
            self?.learningCaptured = []
        }
    }

    func clearPatchLearnMappings(for route: PatchRoute) {
        learnedPatchMappings.removeAll { $0.route == route }
        persistPatchMappings()
    }

    func mappingSummary(for route: PatchRoute) -> String {
        let connect = learnedPatchMappings.contains { $0.route == route && $0.action == .connect }
        let disconnect = learnedPatchMappings.contains { $0.route == route && $0.action == .disconnect }
        if connect && disconnect { return "ON + OFF learned" }
        if connect { return "ON learned" }
        if disconnect { return "OFF learned" }
        return "No physical mapping"
    }

    // MARK: - CoreMIDI setup

    private func createMIDIClient() {
        var newClient = MIDIClientRef()
        let clientStatus = MIDIClientCreateWithBlock(
            "MS26" as CFString,
            &newClient
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshSources() }
        }

        guard clientStatus == noErr else {
            DispatchQueue.main.async { [weak self] in
                self?.statusText = "MIDI client error: \(clientStatus)"
            }
            return
        }

        client = newClient

        var newPort = MIDIPortRef()
        let portStatus = MIDIInputPortCreateWithBlock(
            client,
            "MS26 MIDI Input" as CFString,
            &newPort
        ) { [weak self] packetList, sourceReference in
            self?.receive(packetList, source: UInt(bitPattern: sourceReference))
        }

        guard portStatus == noErr else {
            DispatchQueue.main.async { [weak self] in
                self?.statusText = "MIDI input error: \(portStatus)"
            }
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
        // A keyboard unplugged while keys were down never sends their note-offs.
        if !disappeared.isEmpty { engine?.releaseHeldNotes() }

        let detected = names.contains { name in
            let lower = name.lowercased()
            return lower.contains("ms-20") || lower.contains("ms20") || lower.contains("korg ms")
        }

        DispatchQueue.main.async { [weak self] in
            self?.sourceNames = names
            self?.legacyPatchControllerDetected = detected
            if names.isEmpty {
                self?.statusText = "No external MIDI detected"
            } else if detected {
                self?.statusText = "Legacy patch controller detected · MIDI learn available"
            } else if names.count == 1 {
                self?.statusText = "MIDI: \(names[0])"
            } else {
                self?.statusText = "MIDI: \(names.count) inputs connected"
            }
        }
    }

    private func displayName(for endpoint: MIDIEndpointRef, fallbackIndex: Int) -> String {
        var unmanagedName: Unmanaged<CFString>?
        let status = MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &unmanagedName)
        if status == noErr, let unmanagedName {
            return unmanagedName.takeRetainedValue() as String
        }
        return "MIDI Input \(fallbackIndex)"
    }

    // MARK: - Packet parsing

    private func receive(_ packetList: UnsafePointer<MIDIPacketList>, source: UInt) {
        parserLock.lock()
        var parser = parsers[source] ?? MSMIDIByteParser()
        var messages: [LearnedMIDIMessage] = []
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

        // LOW LATENCY: notes, pitch bend and the sustain pedal go straight to the
        // engine from this MIDI thread. They never wait behind screen drawing on the main thread.
        // Everything else (knob CCs, patch learn) changes UI state, so it hops to the main thread.
        var forMainThread: [LearnedMIDIMessage] = []
        for message in messages {
            let command = message.status & 0xF0
            switch command {
            case 0x80:
                engine?.noteOff(message.data1)
            case 0x90:
                if message.data2 == 0 { engine?.noteOff(message.data1) }
                else { engine?.noteOn(message.data1, velocity: message.data2) }
            case 0xE0:
                let raw = Int(message.data1) | (Int(message.data2) << 7)
                engine?.setPitchBend(normalized: Double(raw - 8192) / 8192.0)
            case 0xB0 where message.data1 == 64:
                engine?.setSustainPedal(message.data2 >= 64)
            default:
                forMainThread.append(message)
            }
        }
        guard !forMainThread.isEmpty else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for message in forMainThread {
                let command = message.status & 0xF0
                // MIDI LEARN: a learned knob, fader or button turns its control (and while
                // learning, the next one moved is learned). Not while a cord's physical-patch
                // learn is listening; anything MIDI LEARN doesn't use carries on as before.
                if command == 0xB0 && self.learningRoute == nil
                    && self.learn.receive(channel: message.status & 0x0F, controller: message.data1, value: message.data2) {
                    continue
                }
                let learnable = command == 0xB0 || command == 0xA0 || command == 0xC0 || command == 0xD0
                let wasLearning = self.learningRoute != nil
                let wasPatchMessage = learnable ? self.handlePatchLearning(message, source: source) : false
                // Learning a cable must not also move three unrelated synth knobs.
                if !(wasLearning && learnable) && !wasPatchMessage {
                    self.handleChannelMessage(command: command, data1: message.data1, data2: message.data2)
                }
            }
        }
    }

    /// Plug-in: a message from the host's MIDI track that isn't a note (main thread). Same as a
    /// MIDI keyboard's knob: MIDI LEARN first, then the built-in CC layout.
    func receiveFromHost(status: UInt8, data1: UInt8, data2: UInt8) {
        let command = status & 0xF0
        if command == 0xB0 && learningRoute == nil
            && learn.receive(channel: status & 0x0F, controller: data1, value: data2) {
            return
        }
        // Physical patch learn (PATCH ROUTER menu > CABLES > START LEARN) hears the host's track
        // too, with the same three-message capture as a controller plugged into the iPad.
        let learnable = command == 0xB0 || command == 0xA0 || command == 0xC0 || command == 0xD0
        if learnable {
            let wasLearning = learningRoute != nil
            let wasPatchMessage = handlePatchLearning(LearnedMIDIMessage(status: status, data1: data1, data2: data2), source: 0)
            if wasLearning || wasPatchMessage { return }
        }
        handleChannelMessage(command: command, data1: data1, data2: data2)
    }

    /// Main thread. Notes and pitch bend are handled on the MIDI thread in `receive`.
    private func handleChannelMessage(command: UInt8, data1: UInt8, data2: UInt8) {
        switch command {
        case 0xA0: // poly pressure - use as global pressure for now
            engine?.setAftertouch(Double(data2) / 127.0)

        case 0xB0:
            handleControlChange(number: data1, value: data2)

        case 0xD0:
            // Some legacy patch controllers send the momentary switch as Channel Pressure.
            engine?.setMomentarySwitch(data1 > 0)

        default:
            break
        }
    }

    // MARK: - Legacy patch-controller compatibility profile

    private func handleControlChange(number: UInt8, value: UInt8) {
        guard let engine else { return }
        let n = Float(value) / 127.0

        switch number {
        case 1:
            // This compatibility profile treats the controller wheel as a bipolar patch source.
            engine.setControlWheel(Double(value) / 63.5 - 1.0)
        case 5:
            engine.setParameterValue(.portamento, n * 10.0)
        case 7:
            engine.setParameterValue(.masterVolume, n)
        case 12:
            engine.setParameterValue(.fmMG, n)
        case 14:
            engine.setParameterValue(.vco1PulseWidth, 0.05 + n * 0.90)
        case 15:
            engine.setParameterValue(.vco1Octave, octaveValue(from: value))
        case 18:
            engine.setParameterValue(.masterTune, -1.0 + n * 2.0)
        case 19:
            engine.setParameterValue(.vco2Detune, -12.0 + n * 24.0)
        case 20:
            engine.setParameterValue(.vco1Level, n)
        case 21:
            engine.setParameterValue(.vco2Level, n)
        case 22:
            engine.setParameterValue(.vco2Octave, octaveValue(from: value) + 1)
        case 23: // EG1 attack
            engine.setParameterValue(.eg1Attack, timeValue(n, max: 10.0))
        case 24:
            engine.setParameterValue(.eg1SustainTime, max(0.05, n * n * n * 30.0))
        case 25:
            engine.setParameterValue(.eg2SustainTime, max(0.05, n * n * n * 30.0))
        case 26:
            engine.setParameterValue(.eg1Release, timeValue(n, max: 10.0))
        case 27:
            engine.setParameterValue(.lfoRate, logValue(n, min: 0.1, max: 20.0))
        case 28:
            engine.setParameterValue(.hpfCutoff, logValue(n, min: 50, max: 15_000))
        case 29:
            engine.setParameterValue(.hpfPeak, n)
        case 30:
            engine.setParameterValue(.keyTrack, n)
        case 31:
            engine.setParameterValue(.filterDrive, n)
        case 70:
            engine.setParameterValue(.eg2Sustain, n)
        case 71:
            engine.setParameterValue(.lpfPeak, n)
        case 72:
            engine.setParameterValue(.eg2Release, timeValue(n, max: 10.0))
        case 73:
            engine.setParameterValue(.eg2Attack, timeValue(n, max: 10.0))
        case 74:
            engine.setParameterValue(.lpfCutoff, logValue(n, min: 50, max: 15_000))
        case 75:
            engine.setParameterValue(.eg2Decay, timeValue(n, max: 10.0))
        case 76:
            engine.setParameterValue(.lfoWave, Float(min(3, Int(value) * 4 / 128)))
        case 77:
            let waves: [Float] = [6, 0, 1, 2, 7]
            engine.setParameterValue(.vco1Wave, waves[min(4, Int(value) * 5 / 128)])
        case 79:
            engine.setParameterValue(.lpfEG, n)
        case 82:
            let waves: [Float] = [6, 0, 1, 2, 7]
            engine.setParameterValue(.vco2Wave, waves[min(4, Int(value) * 5 / 128)])
        case 85:
            engine.setParameterValue(.lpfMG, n)
        case 88:
            engine.setParameterValue(.espLow, logValue(n, min: 50, max: 2_500))
        case 89:
            engine.setParameterValue(.espHigh, logValue(n, min: 100, max: 5_000))
        case 90:
            engine.setParameterValue(.espAdjust, -12.0 + n * 24.0)
        case 91:
            engine.setParameterValue(.espThreshold, n)
        case 120, 123:
            engine.allNotesOff()
        case 93:
            engine.setParameterValue(.fmEG, n)
        case 11:
            engine.setParameterValue(.espGain, n * 10.0)
        default:
            break
        }

        // The event line is only shown in the cable MIDI-learn sheet, so only update it then.
        // Updating it for every message redrew every view watching the MIDI manager.
        if learningRoute != nil { publishEvent("CC\(number)  \(value)") }
    }

    private func octaveValue(from value: UInt8) -> Float {
        let index = min(3, Int((Double(value) / 127.0 * 4.0).rounded(.down)))
        return Float(index - 2)
    }

    private func timeValue(_ normalized: Float, max: Float) -> Float {
        logValue(normalized, min: 0.001, max: max)
    }

    private func logValue(_ normalized: Float, min: Float, max: Float) -> Float {
        let x = Double(min) * pow(Double(max / min), Double(normalized))
        return Float(x)
    }

    // MARK: - Three-message physical patch learn

    private func handlePatchLearning(_ message: LearnedMIDIMessage, source: UInt) -> Bool {
        let now = Date()
        if source != lastLearningSource || now.timeIntervalSince(lastLearningTime) > 1.0 {
            recentLearnMessages.removeAll()
            if learningRoute != nil { learningCaptured.removeAll() }
        }
        lastLearningSource = source
        lastLearningTime = now
        if let route = learningRoute, let action = learningAction {
            learningCaptured.append(message)
            if learningCaptured.count == 3 {
                learnedPatchMappings.removeAll { $0.route == route && $0.action == action }
                learnedPatchMappings.append(PatchMIDIMapping(route: route, action: action, messages: learningCaptured))
                persistPatchMappings()
                lastEventText = "Learned " + action.rawValue.uppercased()
                learningRoute = nil
                learningAction = nil
                recentLearnMessages.removeAll()
            }
            return true
        }
        recentLearnMessages.append(message)
        if recentLearnMessages.count > 3 { recentLearnMessages.removeFirst() }
        if recentLearnMessages.count == 3,
           let mapping = learnedPatchMappings.first(where: { $0.messages == recentLearnMessages }) {
            engine?.applyLearnedRoute(mapping.route, connected: mapping.action == .connect)
            lastEventText = "PATCH " + mapping.action.rawValue.uppercased()
            recentLearnMessages.removeAll()
            return true
        }
        return learnedPatchMappings.contains { mapping in
            (1...min(2, recentLearnMessages.count)).contains { count in
                Array(recentLearnMessages.suffix(count)) == Array(mapping.messages.prefix(count))
            }
        }
    }

    private func loadPatchMappings() {
        if let data = UserDefaults.standard.data(forKey: mappingStorageKey),
           let decoded = try? JSONDecoder().decode([PatchMIDIMapping].self, from: data) {
            learnedPatchMappings = decoded
            return
        }
        if let data = UserDefaults.standard.data(forKey: "MS20Pro.PatchMIDIMappings.v2"),
           let decoded = try? JSONDecoder().decode([PatchMIDIMapping].self, from: data) {
            learnedPatchMappings = decoded
            persistPatchMappings()
            return
        }
        if let data = UserDefaults.standard.data(forKey: "MS20Pro.PatchMIDIMappings.v1"),
           let decoded = try? JSONDecoder().decode([PatchMIDIMapping].self, from: data) {
            let outputs: [MS26Jack] = [.eg1Out, .mgTriangle, .whiteNoise, .eg2Reverse]
            let inputs: [MS26Jack] = [.frequency, .vco2CV, .hpf, .lpf]
            learnedPatchMappings = decoded.compactMap { old in
                guard (0..<4).contains(old.route.source), (0..<4).contains(old.route.destination) else { return nil }
                let route = PatchRoute(source: outputs[old.route.source].rawValue, destination: inputs[old.route.destination].rawValue)
                return PatchMIDIMapping(id: old.id, route: route, action: old.action, messages: old.messages)
            }
            persistPatchMappings()
        }
    }

    private func persistPatchMappings() {
        guard let data = try? JSONEncoder().encode(learnedPatchMappings) else { return }
        UserDefaults.standard.set(data, forKey: mappingStorageKey)
    }

    private func publishEvent(_ text: String) {
        DispatchQueue.main.async { [weak self] in
            self?.lastEventText = text
        }
    }
}
