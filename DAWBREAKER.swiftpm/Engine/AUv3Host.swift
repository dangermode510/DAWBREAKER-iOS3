// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AudioToolbox
import Atomics
import AVFoundation
import CoreAudioKit
import CoreMIDI
import Foundation
import UIKit

// MARK: - Hosting Audio Unit v3 extensions
//
// DAWBREAKER renders its own graph (AVAudioSourceNode), so AUv3s are driven directly through
// their render blocks rather than wired into an AVAudioEngine chain. One `AUv3Unit` loads
// one extension (out of process, as iOS requires), prepares it for our format and block size,
// and hands the audio thread a cached render block, MIDI schedule block and latency. Loading
// is asynchronous: until the unit is READY the slot passes dry audio through and its face
// says LOADING; if the extension is not on this iPad the face says MISSING. Neither state is
// ever hidden behind a working-looking module.
//
// Audio thread rules hold here too: the pull-input and MIDI-output closures are created once
// at load, never per block, and every buffer they touch is preallocated.

final class AUv3Unit: SidechainReceiver {
    var acceptsSidechain: Bool { acceptsExternalInstrumentKey || acceptsExternalEffectKey }
    enum State: Equatable {
        case loading, ready, missing, failed(String)
        var label: String {
            switch self {
            case .loading: return "LOADING"
            case .ready: return "READY"
            case .missing: return "MISSING"
            case .failed(let m): return "FAILED: \(m)"
            }
        }
    }

    let component: AUv3Component
    let kind: PluginKind
    private(set) var audioUnit: AUAudioUnit?
    /// Main-thread readable state; the audio thread uses the cached copy below.
    private(set) var state: State = .loading
    /// Main thread: how late the unit's sound comes out, from its reported `latency`, kept up to
    /// date while it runs (a look-ahead or quality switch changes it), for delay compensation.
    private(set) var latencySamples = 0
    /// Main thread: the unit now reports a different latency (the engine builds the graph again).
    var latencyChanged: (() -> Void)?
    private var latencyObservation: NSKeyValueObservation?
    private var latencyRate = 48_000.0
    /// How long the unit may stay silent while it still holds sound (a delay between echoes),
    /// from its reported `tailTime`. Many plug-ins report 0 even with long delays, so at least
    /// `minimumTail`; an unloaded unit or an endless tail counts as `maximumTail`.
    private(set) var tailSeconds = AUv3Unit.maximumTail
    static let minimumTail = 5.0, maximumTail = 30.0
    var stateChanged: ((State) -> Void)?
    /// Main thread. A parameter of the unit changed (its own view, MIDI, presets): its name and
    /// value text, for the control bar's readout.
    var parameterChanged: ((String, String) -> Void)?
    /// Main thread. Parameters moved (by anyone: its view, presets, the host's own controls);
    /// nil = too many to list, look at all of them.
    var parametersMoved: ((Set<AUParameterAddress>?) -> Void)?
    private var parameterToken: AUParameterObserverToken?
    private var observedParameterTree: AUParameterTree?
    private var parameterTreeObservation: NSKeyValueObservation?
    private let treeChanged = ManagedAtomic(false)
    private var parameterChanges: AUv3ParameterChanges?
    private var parameterObservationEnabled = true
    /// The generic host face caches specs only for this tree revision.
    private(set) var parameterTreeRevision: UInt64 = 0
    var parameterTreeChanged: (() -> Void)?
    /// Main thread. One control of the plug-in's own screen was touched or moved on its own
    /// (Learn MIDI and modulation picks follow it; the rule is `PluginGrab` in Model/MIDILearn.swift).
    var controlReported: ((AUParameterAddress, PluginGrab.Report) -> Void)?
    /// Main thread. The plug-in has marked a hand gesture at least once, so its plain value
    /// changes are not taken as grabs.
    private(set) var marksGestures = false
    private var gestureToken: AUParameterObserverToken?

    private let lock = RealtimeLock()
    private var renderBlock: AURenderBlock?
    private var scheduleMIDI: AUScheduleMIDIEventBlock?
    private var scheduleMIDIList: AUMIDIEventListBlock?
    private var unitMIDIProtocol: MIDIProtocolID = ._1_0
    private var scheduleParameter: AUScheduleParameterBlock?
    private var sharedReady = false
    // Written only on a failed render under a try-lock; the UI reads it on the main thread.
    private var lastRenderFailure: OSStatus = noErr
    // Audio thread's cached view.
    private var cachedReady = false
    private var cachedRender: AURenderBlock?
    private var cachedScheduleMIDI: AUScheduleMIDIEventBlock?
    private var cachedScheduleMIDIList: AUMIDIEventListBlock?
    private var cachedMIDIProtocol: MIDIProtocolID = ._1_0
    private var cachedScheduleParameter: AUScheduleParameterBlock?

    // Preallocated I/O for the render call.
    private let inL: SampleBuffer
    private let inR: SampleBuffer
    private let monoInput: SampleBuffer
    private let interleavedInput: SampleBuffer
    private let interleavedOutput: SampleBuffer
    private let sideL: SampleBuffer
    private let sideR: SampleBuffer
    private let hostClock: HostClockBox
    /// A music effect: an audio effect that also takes MIDI (the track's notes reach it).
    var takesMIDI: Bool { component.type == kAudioUnitType_MusicEffect }
    private var monoOutput = false
    private var interleavedOutputFormat = false
    private var outputBusCount = 0
    private var hasAuxiliaryInput = false
    private var inputBusCount = 0
    var acceptsExternalEffectKey: Bool { state == .ready && kind == .audioEffect && inputBusCount == 2 }
    var acceptsExternalInstrumentKey: Bool { state == .ready && kind == .instrument && (inputBusCount == 1 || inputBusCount == 2) }
    private var hasKeyInput: Bool { hasAuxiliaryInput || (kind == .instrument && inputBusCount > 0) }
    private var instrumentPrimaryIsKey: Bool { kind == .instrument && inputBusCount == 1 }
    private var sidechainFrames = 0
    private let outputList: UnsafeMutableAudioBufferListPointer
    private var pullInput: AURenderPullInputBlock?
    private var sampleTime: Double = 0
    private var inputFrames = 0
    /// Host audio thread only; the UI diagnostics mirror is guarded by `lock`.
    private var primaryInputPulled = false
    private var missedPrimaryInputBlocks = 0
    private var mainInputNotPulled = false

    // MIDI output capture (MIDI processors), filled by the unit during render.
    private let midiOutCapacity = 512
    private var midiOut: [MIDIEventBytes]
    private var midiOutCount = 0
    // Reused synchronously by this render thread, not allocated/zeroed per scheduled note.
    private var midiListScratch = MIDIEventList()

    struct MIDIEventBytes {
        // Keep 24-byte stride with the native two-word payload: the 4096-event
        // track MIDI-out buffer otherwise wastes 32KiB/track on alignment holes.
        var length: Int = 0
        var umpWord0: UInt32 = 0
        var umpWord1: UInt32 = 0
        var sampleOffset: Int32 = 0
        var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0
        var port: UInt8 = 0
        init(sampleOffset: Int32 = 0, length: Int = 0, b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0,
             umpWord0: UInt32 = 0, umpWord1: UInt32 = 0, port: UInt8 = 0) {
            self.sampleOffset = sampleOffset; self.length = length; self.b0 = b0; self.b1 = b1; self.b2 = b2
            self.umpWord0 = umpWord0; self.umpWord1 = umpWord1; self.port = port
        }
    }

    init(component: AUv3Component, kind: PluginKind, maximumFrames: Int, clock: HostClockBox) {
        self.component = component
        self.kind = kind
        hostClock = clock
        inL = SampleBuffer(capacity: maximumFrames)
        inR = SampleBuffer(capacity: maximumFrames)
        monoInput = SampleBuffer(capacity: maximumFrames)
        interleavedInput = SampleBuffer(capacity: maximumFrames * 2)
        interleavedOutput = SampleBuffer(capacity: maximumFrames * 2)
        sideL = SampleBuffer(capacity: maximumFrames)
        sideR = SampleBuffer(capacity: maximumFrames)
        outputList = AudioBufferList.allocate(maximumBuffers: 2)
        midiOut = Array(repeating: MIDIEventBytes(), count: midiOutCapacity)
        for i in 0..<2 {
            outputList[i].mNumberChannels = 1
            outputList[i].mDataByteSize = 0
            outputList[i].mData = nil
        }
    }

    deinit {
        latencyObservation?.invalidate()
        parameterTreeObservation?.invalidate()
        if let token = parameterToken { observedParameterTree?.removeParameterObserver(token) }
        if let token = gestureToken { observedParameterTree?.removeParameterObserver(token) }
        audioUnit?.deallocateRenderResources()
        free(outputList.unsafeMutablePointer)
    }

    // MARK: Loading (main thread)

    /// Always asks iOS for the extension, even if our own scan has not listed it yet: the scan
    /// can come back empty on first launch, and gating on it left every AUv3 stuck as MISSING.
    /// `installed` only decides how a failure is labelled.
    func load(sampleRate: Double, maximumFrames: Int, savedState: Data?, installed: Bool) {
        setState(.loading)
        lock.withLock { lastRenderFailure = noErr; mainInputNotPulled = false }
        let desc = component.description
        // Apple's system effects are local Audio Units, not third-party extensions.
        // Prepare them synchronously on the control thread; extension completion remains async.
        let finish: (AUAudioUnit?, Error?) -> Void = { [weak self] unit, error in
            guard let self else { return }
            guard let unit else {
                if installed { self.setState(.failed(error?.localizedDescription ?? "could not load")) }
                else { self.setState(.missing) }
                return
            }
            do {
                // Negotiate every bus we may render (including an auxiliary sidechain).
                // Never accept a fallback format the render loop cannot actually supply.
                let stereo = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
                let mono = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
                func configure(_ bus: AUAudioUnitBus, label: String) throws {
                    if (try? bus.setFormat(stereo)) == nil { try? bus.setFormat(mono) }
                    let actual = bus.format
                    guard actual.commonFormat == .pcmFormatFloat32,
                          actual.sampleRate == sampleRate,
                          actual.channelCount == 1 || actual.channelCount == 2 else {
                        throw NSError(domain: "DAWBREAKER.AUv3", code: 1,
                                      userInfo: [NSLocalizedDescriptionKey: "Unsupported " + label + " audio format"])
                    }
                }
                // Hosts must explicitly activate input busses: an installed AUv3
                // may open its editor without ever receiving an audio pull otherwise.
                for i in 0..<unit.inputBusses.count {
                    let bus = unit.inputBusses[i]
                    try configure(bus, label: "input bus " + String(i))
                    bus.isEnabled = true
                }
                for i in 0..<unit.outputBusses.count {
                    let bus = unit.outputBusses[i]
                    try configure(bus, label: "output bus " + String(i))
                    bus.isEnabled = true
                }
                guard unit.outputBusses.count > 0 || self.kind == .midiEffect else {
                    throw NSError(domain: "DAWBREAKER.AUv3", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "No audio output bus"])
                }
                unit.maximumFramesToRender = AUAudioFrameCount(maximumFrames)
                // AUv3s cache host callbacks when preparing their render resources.
                self.installHostCallbacks(unit)
                self.outputBusCount = unit.outputBusses.count
                self.inputBusCount = unit.inputBusses.count
                self.hasAuxiliaryInput = unit.inputBusses.count > 1
                self.monoOutput = unit.outputBusses.count > 0 && unit.outputBusses[0].format.channelCount == 1
                self.interleavedOutputFormat = unit.outputBusses.count > 0
                    && unit.outputBusses[0].format.channelCount == 2
                    && unit.outputBusses[0].format.isInterleaved
                if let savedState, let plist = try? PropertyListSerialization.propertyList(from: savedState, format: nil) as? [String: Any] {
                    unit.fullState = plist
                }
                // Restoring a third-party preset can also restore bus-enable flags.
                // Reassert the host's connections immediately before render allocation.
                for i in 0..<unit.inputBusses.count { unit.inputBusses[i].isEnabled = true }
                for i in 0..<unit.outputBusses.count { unit.outputBusses[i].isEnabled = true }
                try unit.allocateRenderResources()
                self.audioUnit = unit
                self.latencyRate = sampleRate
                self.latencySamples = AUv3Unit.latencyFrames(unit.latency, sampleRate: sampleRate)
                // Many units change their latency while they run (look-ahead, oversampling,
                // linear phase); the change may be reported on any thread.
                self.latencyObservation = unit.observe(\.latency, options: [.new]) { [weak self] _, _ in
                    DispatchQueue.main.async { if self?.refreshLatency() == true { self?.latencyChanged?() } }
                }
                let tail = unit.tailTime
                self.tailSeconds = tail.isFinite ? min(AUv3Unit.maximumTail, max(AUv3Unit.minimumTail, tail)) : AUv3Unit.maximumTail
                self.installBlocks(unit)
                self.observeParameters(unit)
                self.setState(.ready)
            } catch {
                self.setState(.failed(error.localizedDescription))
            }
        }
        if component.manufacturer == kAudioUnitManufacturer_Apple {
            do { finish(try AUAudioUnit(componentDescription: desc, options: []), nil) }
            catch { finish(nil, error) }
        } else {
            AUAudioUnit.instantiate(with: desc, options: [.loadOutOfProcess]) { unit, error in
                DispatchQueue.main.async { finish(unit, error) }
            }
        }
    }

    /// Main thread: READY must not hide a render error from the extension.
    var diagnosticState: State {
        guard state == .ready else { return state }
        let result = lock.withLock { (lastRenderFailure, mainInputNotPulled) }
        if result.0 != noErr { return .failed("RENDER " + String(result.0)) }
        return result.1 ? .failed("AUDIO INPUT NOT PULLED") : .ready
    }

    /// Audio thread: the sidechain tap is copied before this plug-in renders.
    @inline(__always) func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        guard hasKeyInput, let left, let right else { sidechainFrames = 0; return }
        let n = min(max(0, frames), sideL.capacity)
        if n > 0 {
            sideL.pointer.update(from: left, count: n)
            sideR.pointer.update(from: right, count: n)
        }
        sidechainFrames = n
    }

    /// Set before allocateRenderResources: extensions may capture these at initialization.
    /// The shared clock is updated once per audio block by AudioEngine.hostTiming().
    private func installHostCallbacks(_ unit: AUAudioUnit) {
        let clock = hostClock
        unit.musicalContextBlock = { [weak clock] tempo, numerator, denominator, beat, nextBeat, barStart in
            guard let clock else { return false }
            let bpm = max(clock.tempo, 1)
            let beatsPerBar = max(clock.beatsPerBar, 1)
            tempo?.pointee = bpm
            numerator?.pointee = beatsPerBar
            denominator?.pointee = 4
            beat?.pointee = clock.beat
            nextBeat?.pointee = Int((ceil(clock.beat) - clock.beat) * clock.sampleRate * 60 / bpm)
            barStart?.pointee = floor(clock.beat / beatsPerBar) * beatsPerBar
            return true
        }
        // What this unit last heard, so it is told `.changed` exactly when play, stop, a locate,
        // a cycle wrap, record or the cycle switch happened since its last look.
        let seen = TransportSeen()
        unit.transportStateBlock = { [weak clock] flags, samplePosition, cycleStart, cycleEnd in
            guard let clock else { return false }
            var state: AUHostTransportStateFlags = []
            if clock.playing { state.insert(.moving) }
            if clock.recording { state.insert(.recording) }
            if clock.cycling { state.insert(.cycling) }
            if seen.run != clock.run || seen.lap != clock.lap || seen.playing != clock.playing
                || seen.recording != clock.recording || seen.cycling != clock.cycling {
                state.insert(.changed)
                seen.run = clock.run; seen.lap = clock.lap
                seen.playing = clock.playing; seen.recording = clock.recording; seen.cycling = clock.cycling
            }
            flags?.pointee = state
            samplePosition?.pointee = clock.beat * clock.sampleRate * 60 / max(clock.tempo, 1)
            cycleStart?.pointee = clock.cycleStartBeat
            cycleEnd?.pointee = clock.cycleEndBeat
            return true
        }
        // A MIDI FX needs its output connected before the AU allocates render resources.
        // Select the AU's advertised protocol before allocating render resources.
        // A legacy effect keeps its established byte callback; native MIDI 2.0 uses the
        // event-list path exclusively (never register two callbacks and duplicate MIDI).
        MIDIUMPApple.prepare()
        let midi2 = unit.audioUnitMIDIProtocol == ._2_0
        unit.hostMIDIProtocol = midi2 ? ._2_0 : ._1_0
        if kind == .midiEffect {
            if midi2 {
                unit.midiOutputEventListBlock = { [unowned self] sampleTime, _, list in
                    self.captureMIDIOutputList(sampleTime: sampleTime, list: list)
                    return noErr
                }
            } else {
                unit.midiOutputEventBlock = { [unowned self] sampleTime, _, length, bytes in
                    self.captureMIDIOutput(sampleTime: sampleTime, length: Int(length), bytes: bytes)
                    return noErr
                }
            }
        }
    }

    /// See `installHostCallbacks`: one per unit, touched only from its render.
    private final class TransportSeen {
        var run: UInt32 = .max, lap: UInt32 = .max
        var playing = false, recording = false, cycling = false
    }

    /// Audio thread: one AUv3 callback may contain multiple MIDI messages (a whole chord).
    /// Split them into the existing preallocated, three-byte MIDI event slots.
    @inline(__always) private func captureMIDIOutput(sampleTime: AUEventSampleTime, length: Int, bytes: UnsafePointer<UInt8>) {
        guard length > 0 else { return }
        let offset: Int32
        if sampleTime >= 0 {
            offset = Int32(clamping: max(0, sampleTime - AUEventSampleTime(self.sampleTime)))
        } else {
            offset = 0
        }
        var i = 0
        var running: UInt8 = 0
        while i < length && midiOutCount < midiOutCapacity {
            let first = bytes[i]
            let status: UInt8
            if first & 0x80 != 0 {
                status = first
                i += 1
                running = status < 0xF0 ? status : 0
            } else if running != 0 {
                status = running
            } else {
                i += 1
                continue
            }

            if status == 0xF0 {
                // SysEx cannot fit a fixed three-byte event; skip without allocating.
                while i < length && bytes[i] != 0xF7 { i += 1 }
                if i < length { i += 1 }
                continue
            }
            let dataBytes: Int
            if status >= 0xF0 {
                switch status {
                case 0xF1, 0xF3: dataBytes = 1
                case 0xF2: dataBytes = 2
                default: dataBytes = 0
                }
            } else {
                dataBytes = (status & 0xF0 == 0xC0 || status & 0xF0 == 0xD0) ? 1 : 2
            }
            guard i + dataBytes <= length else { break }
            var event = MIDIEventBytes()
            event.sampleOffset = offset
            event.length = 1 + dataBytes
            event.b0 = status
            if dataBytes > 0 { event.b1 = bytes[i] }
            if dataBytes > 1 { event.b2 = bytes[i + 1] }
            i += dataBytes
            midiOut[midiOutCount] = event
            midiOutCount += 1
        }
    }

    /// Audio thread: preserve every native two-word channel voice and its sample offset.
    /// Apple's AU callback timestamp is the render time, packet timestamps are relative samples.
    @inline(__always) private func captureMIDIOutputList(sampleTime: AUEventSampleTime,
                                                        list: UnsafePointer<MIDIEventList>) {
        let base: Int64
        if sampleTime >= 0 {
            let (difference, overflow) = sampleTime.subtractingReportingOverflow(AUEventSampleTime(self.sampleTime))
            base = overflow ? 0 : max(0, difference)
        } else { base = 0 }
        MIDIUMPApple.visit(list) { packetOffset, w0, w1, _ in
            guard midiOutCount < midiOutCapacity else { return }
            let delta = Int64(clamping: packetOffset)
            let (sum, overflow) = base.addingReportingOverflow(delta)
            let offset = Int32(clamping: overflow ? Int64.max : sum)
            if w0 >> 28 == 4, let voice = UMPVoice(word0: w0, word1: w1) {
                midiOut[midiOutCount] = MIDIEventBytes(ump: voice, sampleOffset: offset)
            } else if w0 >> 28 == 2 || w0 >> 28 == 1 {
                let status = UInt8(truncatingIfNeeded: w0 >> 16)
                let b1 = UInt8(truncatingIfNeeded: w0 >> 8)
                let b2 = UInt8(truncatingIfNeeded: w0)
                let group = UInt8(truncatingIfNeeded: w0 >> 24) & 0xF
                var e = MIDIEventBytes()
                if group != 0, let voice = UMPVoice.fromLegacy(status: status, data1: b1, data2: b2, group: group) {
                    e = MIDIEventBytes(ump: voice, sampleOffset: offset)
                } else {
                    e.sampleOffset = offset; e.b0 = status; e.b1 = b1; e.b2 = b2
                    if status >= 0xF0 {
                        e.length = status == 0xF2 ? 3 : (status == 0xF1 || status == 0xF3 ? 2 : 1)
                    } else { e.length = status & 0xF0 == 0xC0 || status & 0xF0 == 0xD0 ? 2 : 3 }
                }
                midiOut[midiOutCount] = e
            } else { return }
            midiOutCount += 1
        }
    }

    private func installBlocks(_ unit: AUAudioUnit) {
        let render = unit.renderBlock
        let schedule = unit.scheduleMIDIEventBlock
        let listSchedule = unit.scheduleMIDIEventListBlock
        let protocolID: MIDIProtocolID = unit.audioUnitMIDIProtocol == ._2_0 && listSchedule != nil ? ._2_0 : ._1_0
        let scheduleParameter = unit.scheduleParameterBlock
        // Pull block for effects: hands the unit the input we copied before the call.
        let inLp = inL.pointer, inRp = inR.pointer
        let sideLp = sideL.pointer, sideRp = sideR.pointer
        let mono = monoInput.pointer, interleaved = interleavedInput.pointer
        let pull: AURenderPullInputBlock = { [unowned self] _, timestamp, frameCount, bus, inputData in
            // A music device may offer only one input: that bus is its external sound.
            // Multi-input devices (as effects) take the key on bus 1, with bus 0 silent.
            let auxiliary = bus == 1 || (bus == 0 && self.instrumentPrimaryIsKey)
            guard bus == 0 || (bus == 1 && self.hasAuxiliaryInput) else { return kAudioUnitErr_InvalidElement }
            // A unit may pull multiple sub-blocks; honor each pull's sample timestamp.
            let offset: Int
            if timestamp.pointee.mFlags.contains(.sampleTimeValid) {
                let delta = timestamp.pointee.mSampleTime - self.sampleTime
                // Third-party units may use a different clock or supply an invalid
                // timestamp. Never convert NaN, infinity or a huge Double to Int.
                offset = delta.isFinite && delta >= 0 && delta < Double(self.inputFrames)
                    ? Int(delta.rounded(.down)) : 0
            } else {
                offset = 0
            }
            let n = Int(frameCount)
            guard n > 0, offset <= self.inputFrames, n <= self.inputFrames - offset else {
                return kAudioUnitErr_TooManyFramesToProcess
            }
            if !auxiliary { self.primaryInputPulled = true }
            let sourceL = (auxiliary ? sideLp : inLp).advanced(by: offset)
            let sourceR = (auxiliary ? sideRp : inRp).advanced(by: offset)
            let list = UnsafeMutableAudioBufferListPointer(inputData)
            if list.count >= 2 {
                // Some AUv3s supply their own buffers; others request pointers to host-owned data.
                if let d = list[0].mData { d.assumingMemoryBound(to: Float.self).update(from: sourceL, count: n) }
                else { list[0].mData = UnsafeMutableRawPointer(sourceL) }
                if let d = list[1].mData { d.assumingMemoryBound(to: Float.self).update(from: sourceR, count: n) }
                else { list[1].mData = UnsafeMutableRawPointer(sourceR) }
                list[0].mDataByteSize = UInt32(n * MemoryLayout<Float>.size)
                list[1].mDataByteSize = UInt32(n * MemoryLayout<Float>.size)
            } else if list.count == 1 {
                let stereoInterleaved = list[0].mNumberChannels == 2
                let fallback = stereoInterleaved ? interleaved : mono
                if list[0].mData == nil { list[0].mData = UnsafeMutableRawPointer(fallback) }
                list[0].mDataByteSize = UInt32(n * (stereoInterleaved ? 2 : 1) * MemoryLayout<Float>.size)
                if let d = list[0].mData {
                    let p = d.assumingMemoryBound(to: Float.self)
                    if stereoInterleaved {
                        for i in 0..<n { p[2 * i] = sourceL[i]; p[2 * i + 1] = sourceR[i] }
                    } else {
                        for i in 0..<n { p[i] = (sourceL[i] + sourceR[i]) * 0.5 }
                    }
                }
            }
            return noErr
        }
        lock.withLock {
            renderBlock = render
            scheduleMIDI = schedule
            scheduleMIDIList = listSchedule
            unitMIDIProtocol = protocolID
            self.scheduleParameter = scheduleParameter
            pullInput = pull
            sharedReady = true
        }
    }

    /// Register once on main. The observer closures capture only atomics and the
    /// immutable mailbox, not the unit/view or engine. KVO can also fire off-main.
    private func observeParameters(_ unit: AUAudioUnit) {
        guard parameterObservationEnabled else { return }
        let signal = treeChanged
        let work = AUv3ObserverPump.shared.work
        parameterTreeObservation = unit.observe(\.parameterTree, options: []) { _, _ in
            signal.store(true, ordering: .releasing)
            work.publish()
        }
        installParameterObservers(unit.parameterTree)
        AUv3ObserverPump.shared.register(self)
    }

    private func removeParameterObservers() {
        if let token = parameterToken { observedParameterTree?.removeParameterObserver(token) }
        if let token = gestureToken { observedParameterTree?.removeParameterObserver(token) }
        parameterToken = nil
        gestureToken = nil
        observedParameterTree = nil
        parameterChanges = nil
    }

    private func installParameterObservers(_ tree: AUParameterTree?) {
        guard let tree else { return }
        var writable = Set<AUParameterAddress>()
        func collect(_ nodes: [AUParameterNode]) {
            for node in nodes {
                if let group = node as? AUParameterGroup { collect(group.children) }
                else if let p = node as? AUParameter, p.flags.contains(.flag_IsWritable) { writable.insert(p.address) }
            }
        }
        collect(tree.children)
        let batch = AUv3ParameterChanges(writable: writable, serial: AUv3ObserverPump.shared.serial,
                                        work: AUv3ObserverPump.shared.work)
        observedParameterTree = tree
        parameterChanges = batch
        parameterToken = tree.token(byAddingParameterObserver: { address, _ in
            batch.recordMove(address)
        })
        gestureToken = tree.token(byAddingParameterAutomationObserver: { count, events in
            for i in 0..<count {
                let event = events[i]
                if event.eventType == .touch { batch.recordTouch(event.address) }
            }
        })
    }

    /// Main thread: ownership ends before the retired audio snapshot releases this unit.
    /// Late callbacks still target the immutable mailbox, never the new instance.
    func stopParameterObservation() {
        parameterObservationEnabled = false
        parameterTreeObservation?.invalidate()
        parameterTreeObservation = nil
        removeParameterObservers()
        AUv3ObserverPump.shared.unregister(self)
    }

    /// Main thread only. Rebuild even when the AU reconfigures the same tree object.
    /// Re-read controls wholesale after a tree change; old addresses are not edits
    /// against the new tree, and any remaining callback writes stay in the old mailbox.
    fileprivate func takeParameterChanges() -> AUv3ParameterChanges.Drain? {
        guard parameterObservationEnabled else { return nil }
        if treeChanged.exchange(false, ordering: .acquiring) {
            removeParameterObservers()
            installParameterObservers(audioUnit?.parameterTree)
            parameterTreeRevision &+= 1
            parameterTreeChanged?()
            deliverMoves(nil)
        }
        return parameterChanges?.drain()
    }

    fileprivate func noteGestureSupport() { marksGestures = true }

    fileprivate func deliverTouch(_ address: AUParameterAddress) {
        guard parameterObservationEnabled,
              let p = observedParameterTree?.parameter(withAddress: address),
              p.flags.contains(.flag_IsWritable) else { return }
        controlReported?(address, .touch)
    }

    fileprivate func deliverMoves(_ moved: Set<AUParameterAddress>?) {
        guard parameterObservationEnabled else { return }
        parametersMoved?(moved)
        // A many-control preset wave still refreshes the host and restores keyboard focus,
        // without presenting a spurious single-knob readout or learning an arbitrary target.
        if (moved?.count ?? 2) > 1, viewShowing { PluginKeyboard.mayHaveTaken() }
        guard let moved, moved.count == 1, let address = moved.first,
              let p = observedParameterTree?.parameter(withAddress: address),
              p.flags.contains(.flag_IsWritable) else { return }
        controlReported?(address, .moved(count: 1))
        var v = p.value
        var text = p.string(fromValue: &v)
        if text.isEmpty { text = String(format: "%.2f", v) }
        if let unit = p.unitName, !unit.isEmpty, !text.hasSuffix(unit) { text += " " + unit }
        parameterChanged?(p.displayName.uppercased(), text)
    }

    /// Main thread. Reads the unit's latency again; true when it changed. The engine also asks
    /// before playback starts, for units that change it without saying so.
    @discardableResult
    func refreshLatency() -> Bool {
        guard let unit = audioUnit else { return false }
        let frames = AUv3Unit.latencyFrames(unit.latency, sampleRate: latencyRate)
        guard frames != latencySamples else { return false }
        latencySamples = frames
        return true
    }

    /// A reported latency in samples: a nonsense value (negative, not a number) counts as none,
    /// and anything past `maximumLatency` seconds is held there.
    static func latencyFrames(_ seconds: Double, sampleRate: Double) -> Int {
        guard seconds.isFinite, seconds > 0, sampleRate > 0 else { return 0 }
        return Int((min(seconds, maximumLatency) * sampleRate).rounded())
    }
    static let maximumLatency = 2.0

    private func setState(_ s: State) {
        state = s
        stateChanged?(s)
    }

    // MARK: Parameters for the host's own controls (Model/PluginControls.swift)

    /// Main thread. Every parameter in the plug-in's tree, in its order, with its groups.
    func parameters() -> [AUv3Parameter] {
        guard let tree = audioUnit?.parameterTree else { return [] }
        var out: [AUv3Parameter] = []
        func walk(_ nodes: [AUParameterNode], _ path: [String]) {
            for node in nodes {
                if let g = node as? AUParameterGroup { walk(g.children, path + [g.displayName]) }
                else if let p = node as? AUParameter { out.append(AUv3Unit.info(p, path)) }
            }
        }
        walk(tree.children, [])
        return out
    }

    private static func info(_ p: AUParameter, _ group: [String]) -> AUv3Parameter {
        let kind: AUv3Parameter.Kind
        if p.unit == .boolean { kind = .toggle }
        else if p.unit == .indexed, let names = p.valueStrings, !names.isEmpty { kind = .choices(names) }
        else { kind = .continuous }
        return AUv3Parameter(address: p.address, name: p.displayName, unitName: p.unitName ?? unitName(p.unit),
                             minimum: Double(p.minValue), maximum: Double(p.maxValue), value: Double(p.value), kind: kind,
                             logarithmic: p.flags.contains(.flag_DisplayLogarithmic), writable: p.flags.contains(.flag_IsWritable),
                             group: group)
    }

    private static func unitName(_ u: AudioUnitParameterUnit) -> String {
        switch u {
        case .decibels, .mixerFaderCurve1: return "dB"
        case .hertz: return "Hz"
        case .percent: return "%"
        case .milliseconds: return "ms"
        case .seconds: return "s"
        case .cents: return "ct"
        default: return ""
        }
    }

    /// Main thread. The parameters the plug-in names for a host's overview (plug-in
    /// cards), most important first; empty when it names none.
    func overviewAddresses(count: Int) -> [UInt64] {
        audioUnit?.parametersForOverview(withCount: count).map(\.uint64Value) ?? []
    }

    /// Main thread. One parameter's value now (nil: no such parameter).
    func parameterValue(_ address: UInt64) -> Double? {
        audioUnit?.parameterTree?.parameter(withAddress: address).map { Double($0.value) }
    }

    /// Main thread. Sets one parameter, as its own view would (its view and the readout follow).
    func setParameterValue(_ address: UInt64, _ value: Double) {
        guard value.isFinite, let p = audioUnit?.parameterTree?.parameter(withAddress: address) else { return }
        p.setValue(AUValue(min(max(value, Double(p.minValue)), Double(p.maxValue))), originator: nil)
    }

    /// Main thread. The plug-in's own text for a value ("440 Hz", "Saw"), empty when it has none.
    func parameterText(_ address: UInt64, _ value: Double) -> String {
        guard let p = audioUnit?.parameterTree?.parameter(withAddress: address) else { return "" }
        var v = AUValue(value)
        let text = p.string(fromValue: &v)
        guard !text.isEmpty else { return "" }
        if let unit = p.unitName, !unit.isEmpty, !text.hasSuffix(unit) { return text + " " + unit }
        return text
    }

    /// Main thread. The unit's state as a property list, for the project file.
    func currentStateData() -> Data? {
        guard let unit = audioUnit, let plist = unit.fullState else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    }

    /// Main thread. The extension's own UI, if it has one.
    /// The plug-in's own view is on screen (UI/PluginWindowView.swift). Main thread.
    var viewShowing = false

    func requestViewController(_ completion: @escaping (UIViewController?) -> Void) {
        guard let unit = audioUnit else { completion(nil); return }
        unit.requestViewController { vc in DispatchQueue.main.async { completion(vc) } }
    }

    // MARK: Audio thread

    /// Refreshes the cached blocks if the main thread finished loading. Never waits.
    @inline(__always) private func refreshCache() {
        if !cachedReady, lock.tryLock() {
            if sharedReady {
                cachedReady = true
                cachedRender = renderBlock
                cachedScheduleMIDI = scheduleMIDI
                cachedScheduleMIDIList = scheduleMIDIList
                cachedMIDIProtocol = unitMIDIProtocol
                cachedScheduleParameter = scheduleParameter
            }
            lock.unlock()
        }
    }

    var isReadyForAudio: Bool {
        refreshCache()
        return cachedReady
    }

    /// Audio thread: clear the previous MIDI FX output BEFORE scheduling this block's input.
    /// Some AUv3 MIDI processors emit output immediately from their schedule callback.
    @inline(__always) func beginMIDIBlock() { midiOutCount = 0 }

    /// Schedule native event lists for MIDI 2.0 instruments/MIDI FX. A legacy AU is sent
    /// the explicitly downconverted MIDI 1.0 view, never native-only per-note messages.
    /// No arrays, buffer allocation or negotiation on the render thread.
    @inline(__always) func scheduleMIDI(event: MIDIEventBytes) {
        guard cachedReady, event.length > 0 || event.umpWord0 != 0 else { return }
        let when = AUEventSampleTime(MIDIEventClock.eventTime(blockStart: sampleTime, offset: Int(event.sampleOffset)))
        if cachedMIDIProtocol == ._2_0, let schedule = cachedScheduleMIDIList {
            if let voice = event.nativeVoice {
                scheduleWords(schedule, when: when, protocolID: ._2_0, word0: voice.word0,
                              word1: voice.word1, count: 2)
            } else if event.b0 >= 0xF0 {
                scheduleWords(schedule, when: when, protocolID: ._2_0,
                              word0: MIDIUMPApple.legacyWord(event.b0, event.b1, event.b2), word1: 0, count: 1)
            }
            return
        }
        if event.ump != nil {
            guard let native = event.nativeVoice else { return }
            if native.legacyParameter({ status, controller, value in
                scheduleLegacy((status, controller, value), length: 3, when: when)
            }) { return }
            guard let projected = native.legacyBytes else { return }
            // MIDI2 Program Change can contain bank select; preserve both legacy CC values
            // immediately before Program Change at the same absolute sample.
            if let (msb, lsb) = native.bank {
                let status = UInt8(0xB0) | (projected.0 & 0xF)
                scheduleLegacy((status, 0, msb), length: 3, when: when)
                scheduleLegacy((status, 32, lsb), length: 3, when: when)
            }
            scheduleLegacy(projected, length: native.legacyLength, when: when)
        } else {
            scheduleLegacy((event.b0, event.b1, event.b2), length: min(3, event.length), when: when)
        }
    }

    @inline(__always) private func scheduleLegacy(_ bytes: (UInt8, UInt8, UInt8), length: Int,
                                                    when: AUEventSampleTime) {
        guard length > 0 else { return }
        if let schedule = cachedScheduleMIDI {
            var rawBytes = bytes
            withUnsafeBytes(of: &rawBytes) { raw in
                _ = schedule(when, 0, length, raw.baseAddress!.assumingMemoryBound(to: UInt8.self))
            }
        } else if let schedule = cachedScheduleMIDIList {
            // Some AU implementations accept only MIDI1 event lists.
            scheduleWords(schedule, when: when, protocolID: ._1_0,
                          word0: MIDIUMPApple.legacyWord(bytes.0, bytes.1, bytes.2), word1: 0, count: 1)
        }
    }

    @inline(__always) private func scheduleWords(_ schedule: AUMIDIEventListBlock, when: AUEventSampleTime,
                                                protocolID: MIDIProtocolID, word0: UInt32, word1: UInt32, count: Int) {
        var words = (word0, word1)
        withUnsafeMutablePointer(to: &midiListScratch) { p in
            let packet = MIDIEventListInit(p, protocolID)
            withUnsafeBytes(of: &words) { raw in
                // One packet, two words maximum, fits the prepared MIDIEventList. Timestamp 0
                // is relative to the absolute eventSampleTime supplied to the AU block.
                _ = MIDIEventListAdd(p, MemoryLayout<MIDIEventList>.size, packet, 0, count,
                                     raw.baseAddress!.assumingMemoryBound(to: UInt32.self))
                _ = schedule(when, 0, p)
            }
        }
    }

    /// Compatibility call sites not carrying native UMP yet.
    @inline(__always) func scheduleMIDI(sampleOffset: Int, _ b0: UInt8, _ b1: UInt8, _ b2: UInt8, length: Int) {
        var event = MIDIEventBytes()
        event.sampleOffset = Int32(clamping: sampleOffset); event.length = length
        event.b0 = b0; event.b1 = b1; event.b2 = b2
        scheduleMIDI(event: event)
    }

    /// An automation lane's value for one parameter, at the start of the next render (the way
    /// any DAW automates an AUv3: its own render applies it, sample-accurate, no main thread).
    @inline(__always) func setAutomatedParameter(_ address: UInt64, _ value: Double) {
        refreshCache()
        guard cachedReady, value.isFinite, let schedule = cachedScheduleParameter else { return }
        schedule(AUEventSampleTimeImmediate, 0, AUParameterAddress(address), AUValue(value))
    }

    /// Effect: process `block` in place. Instrument / MIDI processor: write into `block`.
    /// Returns false when the unit is not ready (the caller leaves the audio untouched).
    @discardableResult
    func render(_ block: StereoBlock, withInput: Bool) -> Bool {
        refreshCache()
        guard cachedReady, let render = cachedRender else { return false }
        let n = block.frames
        guard n > 0, n <= inL.capacity else { return false }
        if hasKeyInput {
            if sidechainFrames < n {
                sideL.pointer.advanced(by: sidechainFrames).update(repeating: 0, count: n - sidechainFrames)
                sideR.pointer.advanced(by: sidechainFrames).update(repeating: 0, count: n - sidechainFrames)
            }
        }
        if withInput {
            inL.pointer.update(from: block.left, count: min(n, inL.capacity))
            inR.pointer.update(from: block.right, count: min(n, inR.capacity))
        } else if kind == .instrument && inputBusCount > 1 {
            inL.pointer.update(repeating: 0, count: n); inR.pointer.update(repeating: 0, count: n)
        }
        inputFrames = n
        primaryInputPulled = false
        // MIDI FX output was reset before scheduling input in beginMIDIBlock().
        if kind != .midiEffect { midiOutCount = 0 }

        let interleavedOutputPointer = interleavedOutput.pointer
        outputList[0].mData = UnsafeMutableRawPointer(interleavedOutputFormat ? interleavedOutputPointer : block.left)
        outputList[0].mDataByteSize = UInt32(n * (interleavedOutputFormat ? 2 : 1) * MemoryLayout<Float>.size)
        outputList[0].mNumberChannels = interleavedOutputFormat ? 2 : 1
        outputList[1].mData = UnsafeMutableRawPointer(block.right)
        outputList[1].mDataByteSize = UInt32(n * MemoryLayout<Float>.size)
        outputList[1].mNumberChannels = 1

        var flags = AudioUnitRenderActionFlags()
        var timestamp = AudioTimeStamp()
        timestamp.mSampleTime = sampleTime
        timestamp.mHostTime = mach_absolute_time()
        timestamp.mFlags = [.sampleTimeValid, .hostTimeValid]
        // MIDI-only processors may have no audio output; stereo interleaved and mono use
        // one buffer, while non-interleaved stereo uses two.
        outputList.unsafeMutablePointer.pointee.mNumberBuffers =
            outputBusCount == 0 ? 0 : ((monoOutput || interleavedOutputFormat) ? 1 : 2)
        let status = render(&flags, &timestamp, AUAudioFrameCount(n), 0, outputList.unsafeMutablePointer, (withInput || (kind == .instrument && inputBusCount > 0)) ? pullInput : nil)
        outputList.unsafeMutablePointer.pointee.mNumberBuffers = 2
        sampleTime += Double(n)
        sidechainFrames = 0
        // READY must not hide an audio effect that has ignored non-silent input for
        // repeated renders. Report this through the existing plug-in status badge.
        if status == noErr && withInput && outputBusCount > 0 {
            if primaryInputPulled {
                missedPrimaryInputBlocks = 0
                if lock.tryLock() { mainInputNotPulled = false; lock.unlock() }
            } else if VectorOps.maxMagnitude(inL.pointer, count: n) > 0.00001
                        || VectorOps.maxMagnitude(inR.pointer, count: n) > 0.00001 {
                missedPrimaryInputBlocks += 1
                if missedPrimaryInputBlocks >= 16, lock.tryLock() {
                    mainInputNotPulled = true
                    lock.unlock()
                }
            }
        }
        if status == noErr && outputBusCount > 0 {
            // Units may replace host-owned pointers. Deinterleave when negotiated.
            if interleavedOutputFormat {
                if let data = outputList[0].mData?.assumingMemoryBound(to: Float.self) {
                    for i in 0..<n { block.left[i] = data[2 * i]; block.right[i] = data[2 * i + 1] }
                }
            } else {
                if let d = outputList[0].mData, d != UnsafeMutableRawPointer(block.left) {
                    block.left.update(from: d.assumingMemoryBound(to: Float.self), count: n)
                }
                if monoOutput {
                    block.right.update(from: block.left, count: n)
                } else if let d = outputList[1].mData, d != UnsafeMutableRawPointer(block.right) {
                    block.right.update(from: d.assumingMemoryBound(to: Float.self), count: n)
                }
            }
        }
        if status != noErr {
            if lock.tryLock() { lastRenderFailure = status; lock.unlock() }
            // Leave the dry audio in place rather than a buffer of garbage.
            if withInput {
                block.left.update(from: inL.pointer, count: n)
                block.right.update(from: inR.pointer, count: n)
            } else {
                block.left.update(repeating: 0, count: n)
                block.right.update(repeating: 0, count: n)
            }
            return false
        }
        return true
    }

    /// Audio thread: a block the resting instrument was not asked to render. Its clock moves
    /// on, so the next render's timestamp follows the song as if it had played.
    @inline(__always) func skip(frames: Int) { sampleTime += Double(frames) }

    /// MIDI events the unit produced during the last `render` (MIDI processors).
    @inline(__always) func drainMIDIOutput(_ body: (MIDIEventBytes) -> Void) {
        for i in 0..<midiOutCount { body(midiOut[i]) }
        midiOutCount = 0
    }
}

// MARK: - AUv3 effect as a rack processor

final class AUv3EffectProcessor: AudioProcessor, SidechainReceiver {
    var acceptsSidechain: Bool { unit.acceptsExternalEffectKey }
    let typeID: String
    let unit: AUv3Unit
    private var peakL: Float = 0, peakR: Float = 0

    init(unit: AUv3Unit) {
        self.unit = unit
        typeID = "auv3:" + unit.component.fourCharCodes
    }

    var latencySamples: Int { unit.latencySamples }
    /// A plain audio effect sleeps like the built-in ones once its input and output have been
    /// silent for two seconds plus its tail (`AUv3Unit.tailSeconds`); any input wakes it on that
    /// block. Music effects take MIDI and may sound with no audio in (as may anything with its
    /// own sequencer), so they are never skipped.
    var sleepsWhenSilent: Bool { unit.component.type == kAudioUnitType_Effect }
    var silentTailSeconds: Double { unit.tailSeconds }
    /// It follows the song itself (tempo-synced gates, its own display): every block while playing.
    var staysAwakeWhilePlaying: Bool { true }

    func prepare(sampleRate: Double, maximumFrames: Int) {}   // loaded by AudioEngine.loadUnit
    func reset() { unit.audioUnit?.reset() }
    func setSidechain(left: UnsafePointer<Float>?, right: UnsafePointer<Float>?, frames: Int) {
        unit.setSidechain(left: left, right: right, frames: frames)
    }
    /// AUv3 parameters ("au.<address>") are automated through `AutomationPlan.Target.unit`.
    func setParameter(_ id: ParameterID, value: Double) {}

    func process(_ block: StereoBlock) {
        unit.render(block, withInput: true)
        let l = block.left, r = block.right
        var pl = peakL, pr = peakR
        for i in 0..<block.frames {
            let a = abs(l[i]), b = abs(r[i])
            if a > pl { pl = a }
            if b > pr { pr = b }
        }
        peakL = pl; peakR = pr
    }

    func publishTelemetry(into slot: inout ModuleTelemetry) {
        slot.peakLeft = peakL
        slot.peakRight = peakR
        peakL = 0; peakR = 0
    }
}

/// One common-mode main-thread poll for all hosted units. The timer never retains
/// an AU, and stops while the registry is empty. A controller's Learn path can
/// explicitly drain it before assigning a MIDI control.
final class AUv3ObserverPump {
    static let shared = AUv3ObserverPump()
    let serial = ManagedAtomic<UInt64>(0)
    let work = AUv3ObserverWork()
    private final class WeakUnit {
        weak var unit: AUv3Unit?
        init(_ unit: AUv3Unit) { self.unit = unit }
    }
    private var units: [ObjectIdentifier: WeakUnit] = [:]
    private var timer: Timer?
    private var draining = false
    private var lastTouchOrder: UInt64 = 0
    private var cleanupTicks = 0

    fileprivate func register(_ unit: AUv3Unit) {
        units[ObjectIdentifier(unit)] = WeakUnit(unit)
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.drain() }
        timer.tolerance = 0.002
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    fileprivate func unregister(_ unit: AUv3Unit) {
        units[ObjectIdentifier(unit)] = nil
        stopIfEmpty()
    }

    private func stopIfEmpty() {
        if units.isEmpty { timer?.invalidate(); timer = nil }
    }

    func drain() {
        guard !draining else { return }
        // Ordinary ownership explicitly unregisters. Also prune weak owners once
        // per second to cover teardown without retaining a unit or polling idle
        // plug-in parameter trees every display frame.
        cleanupTicks += 1
        if cleanupTicks >= 60 {
            cleanupTicks = 0
            units = units.filter { $0.value.unit != nil }
            stopIfEmpty()
        }
        guard work.take() else { return }
        draining = true
        defer { draining = false }
        // Snapshot weak owners before invoking Session callbacks (which may change ownership).
        let live = units.values.compactMap { $0.unit }
        var touches: [(unit: AUv3Unit, touch: AUv3ParameterChanges.Touch)] = []
        var moves: [(unit: AUv3Unit, moved: Set<AUParameterAddress>?)] = []
        for unit in live {
            if let batch = unit.takeParameterChanges() {
                if !batch.touches.isEmpty { unit.noteGestureSupport() }
                touches.append(contentsOf: batch.touches.map { (unit, $0) })
                if batch.hasMoves { moves.append((unit, batch.moved)) }
            }
        }
        // Gesture support must be known before movement reports; touches across all
        // units follow global order, not dictionary iteration.
        for entry in moves { entry.unit.deliverMoves(entry.moved) }
        for entry in touches.sorted(by: { $0.touch.order < $1.touch.order }) {
            guard entry.touch.order > lastTouchOrder else { continue }
            lastTouchOrder = entry.touch.order
            entry.unit.deliverTouch(entry.touch.address)
        }
    }
}
