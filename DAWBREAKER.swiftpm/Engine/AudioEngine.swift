// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Foundation

// MARK: - AudioEngine: iOS audio, the snapshot hand-over, the mailbox and the transport
//
// THREADS — the one rule that matters (same as MS26):
//   The audio thread never waits, allocates, prints or touches SwiftUI. `render` is called by
//   iOS on its realtime thread every block. It:
//     1. tries to adopt a pending graph snapshot (tryLock; if busy, keeps the current one),
//     2. drains the parameter mailbox (tryLock; if busy, those changes wait one block),
//     3. advances the transport,
//     4. renders the snapshot,
//     5. tries to publish telemetry (tryLock; if busy, keeps accumulating maxima).
//
//   Snapshots that the audio thread has stopped using are parked in `retired`, and the main
//   thread frees them later, so no object is ever released on the audio thread.

final class AudioEngine {
    static let maximumFrames = 4096
    static let bufferFrameChoices = [64, 128, 256, 512, 1024]
    private static let bufferFramesKey = "DAWBREAKER.BufferFrames.v1"
    /// Low-latency goal from the brief: 128 frames on supported hardware. Debug builds from
    /// Swift Playgrounds run the DSP much slower than Release, so they start at 256.
    static let defaultBufferFrames: Int = _isDebugAssertConfiguration() ? 256 : 128

    private let avEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var observers: [NSObjectProtocol] = []

    // Snapshot hand-over (guarded by snapshotLock).
    private let snapshotLock = RealtimeLock()
    private var pending: GraphSnapshot?
    private var retired: [GraphSnapshot?] = Array(repeating: nil, count: 8)
    /// Audio thread only.
    private var current: GraphSnapshot?
    /// Main thread's copy of the latest applied snapshot (same object the audio thread uses).
    private(set) var uiSnapshot: GraphSnapshot?
    private var generation = 0

    // Mailbox (guarded by mailboxLock). Fixed capacity; overflow drops the oldest change,
    // which is harmless because the next UI tick re-sends the current value.
    private let mailboxLock = RealtimeLock()
    private var mailbox: [EngineMessage?] = Array(repeating: nil, count: 4096)
    private var mailboxHead = 0   // next to read
    private var mailboxCount = 0

    // Transport (audio thread owns position; commands arrive through the mailbox).
    private var playing = false
    private var positionFrames: Int64 = 0
    private var tempo: Double = 120
    private var beatsPerBar = 4
    private var loopEnabled = false
    private var loopStartFrames: Int64 = 0
    private var loopEndFrames: Int64 = 0
    private var monitorLevel = SmoothedValue(0.9)

    // Telemetry publish (guarded by telemetryLock).
    private let telemetryLock = RealtimeLock()
    private(set) var publishedChannels: [UUID: ChannelTelemetry] = [:]   // main-thread copy
    private(set) var publishedModules: [UUID: ModuleTelemetry] = [:]
    private(set) var publishedTransport = TransportTelemetry()
    private var stagingChannels: [ChannelTelemetry] = []    // audio thread fills, by snapshot index
    private var stagingModules: [ModuleTelemetry] = []
    private var stagingChannelIDs: [UUID] = []
    private var stagingModuleIDs: [UUID] = []
    private var stagingTransport = TransportTelemetry()
    private var stagingFresh = false

    private(set) var sampleRate: Double = 48000
    private(set) var health = EngineHealth()
    private var overruns = 0

    var preferredBufferFrames: Int {
        get {
            let saved = UserDefaults.standard.integer(forKey: AudioEngine.bufferFramesKey)
            return AudioEngine.bufferFrameChoices.contains(saved) ? saved : AudioEngine.defaultBufferFrames
        }
        set {
            UserDefaults.standard.set(newValue, forKey: AudioEngine.bufferFramesKey)
            configureSession()
        }
    }

    init() {}

    // MARK: Start / stop

    func start() {
        configureSession()
        installSourceNodeIfNeeded()
        do {
            try avEngine.start()
            health.running = true
            health.statusText = "Running"
        } catch {
            health.running = false
            health.statusText = "Audio failed to start: \(error.localizedDescription)"
        }
        refreshHealth()
    }

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setPreferredSampleRate(48000)
            let frames = preferredBufferFrames
            try session.setPreferredIOBufferDuration(Double(frames) / 48000)
            try session.setActive(true)
        } catch {
            health.statusText = "Audio session: \(error.localizedDescription)"
        }
        sampleRate = session.sampleRate > 0 ? session.sampleRate : 48000
        refreshHealth()
    }

    private func installSourceNodeIfNeeded() {
        guard sourceNode == nil else { return }
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        let node = AVAudioSourceNode(format: format) { [unowned self] _, _, frameCount, bufferList -> OSStatus in
            self.render(frameCount: Int(frameCount), bufferList: bufferList)
            return noErr
        }
        sourceNode = node
        avEngine.attach(node)
        avEngine.connect(node, to: avEngine.mainMixerNode, format: format)
        avEngine.connect(avEngine.mainMixerNode, to: avEngine.outputNode, format: nil)
        avEngine.mainMixerNode.outputVolume = 1

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleRouteChange()
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: avEngine, queue: .main) { [weak self] _ in
            self?.restartAfterConfigurationChange()
        })
    }

    private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            health.running = false
            health.statusText = "Interrupted (call or another app)"
        case .ended:
            restartAfterConfigurationChange()
        @unknown default:
            break
        }
    }

    private func handleRouteChange() {
        // Headphones in or out, an interface plugged: the sample rate may change.
        restartAfterConfigurationChange()
    }

    private func restartAfterConfigurationChange() {
        let session = AVAudioSession.sharedInstance()
        let newRate = session.sampleRate > 0 ? session.sampleRate : sampleRate
        let rateChanged = abs(newRate - sampleRate) > 0.5
        if rateChanged {
            let oldRate = sampleRate
            sampleRate = newRate
            // Re-prepare every processor for the new rate. This touches nodes the audio
            // thread may be using; the audio engine is stopped or reconfiguring at this
            // point, which is the safe boundary. (A stricter double-buffered re-prepare is
            // listed in docs/STATUS.md.)
            if let snap = uiSnapshot {
                for e in snap.allEntries {
                    e.node.configureSmoothing(sampleRate: newRate)
                    e.node.testToneIncrement = e.node.testToneIncrement * (oldRate / newRate)
                    for s in e.slots {
                        s?.processor.prepare(sampleRate: newRate, maximumFrames: AudioEngine.maximumFrames)
                        s?.refreshLatency()
                        s?.configureSmoothing(sampleRate: newRate)
                    }
                }
            }
            monitorLevel.configure(smoothingSeconds: 0.02, sampleRate: newRate)
        }
        if !avEngine.isRunning {
            do {
                try session.setActive(true)
                try avEngine.start()
                health.running = true
                health.statusText = "Running"
            } catch {
                health.running = false
                health.statusText = "Could not resume audio: \(error.localizedDescription)"
            }
        }
        refreshHealth()
    }

    /// Main thread. Re-reads the negotiated configuration so the UI can show the truth, not
    /// the request.
    func refreshHealth() {
        let session = AVAudioSession.sharedInstance()
        health.sampleRate = sampleRate
        let frames = Int((session.ioBufferDuration * sampleRate).rounded())
        health.bufferFrames = frames
        health.bufferMilliseconds = session.ioBufferDuration * 1000
        health.requestedBufferFrames = preferredBufferFrames
        health.renderOverruns = overruns
        health.snapshotGeneration = generation
        health.running = avEngine.isRunning
        if avEngine.isRunning { health.statusText = "Running" }
    }

    // MARK: Building and applying a graph

    /// Main thread. Turn the project into a snapshot, reusing nodes for UUIDs that already
    /// exist, prepare any new processors, and hand it to the audio thread.
    func apply(_ project: Project) {
        let old = uiSnapshot
        let maxFrames = AudioEngine.maximumFrames

        func node(for track: Track) -> ChannelEntry {
            // A node the audio thread is already using is only changed through the mailbox
            // (delivered between blocks). A brand-new node is not visible to the audio thread
            // yet, so it can be set directly.
            let existingNode = old?.channel(track.id)
            let n = existingNode ?? ChannelNode(id: track.id, kind: track.kind, maximumFrames: maxFrames)
            let isNew = existingNode == nil
            if isNew { n.configureSmoothing(sampleRate: sampleRate) }

            let sends = (0..<3).map { track.sendLevels.count > $0 ? track.sendLevels[$0] : 0 }
            if isNew {
                n.trim.set(Gain.linear(fromDecibels: track.inputTrimDecibels))
                n.fader.set(Gain.linear(fromDecibels: track.faderDecibels))
                n.pan.set(track.pan)
                n.sendA.set(sends[0]); n.sendB.set(sends[1]); n.sendC.set(sends[2])
                n.mute = track.mute
                n.solo = track.solo
                if let tone = track.testSignal {
                    n.testToneEnabled = true
                    n.testToneIncrement = 2 * Double.pi * tone.frequencyHz / sampleRate
                    n.testToneLevel.set(Gain.linear(fromDecibels: tone.levelDecibels))
                }
            } else {
                let a = n.applied
                if a.trimDecibels != track.inputTrimDecibels { post(.channelTrim(n, decibels: track.inputTrimDecibels)) }
                if a.faderDecibels != track.faderDecibels { post(.channelFader(n, decibels: track.faderDecibels)) }
                if a.pan != track.pan { post(.channelPan(n, value: track.pan)) }
                for i in 0..<3 where a.sends[i] != sends[i] { post(.channelSend(n, index: i, level: sends[i])) }
                if a.mute != track.mute { post(.channelMute(n, track.mute)) }
                if a.solo != track.solo { post(.channelSolo(n, track.solo)) }
                if a.testSignal != track.testSignal {
                    let tone = track.testSignal ?? TestSignal()
                    post(.testTone(n, enabled: track.testSignal != nil, frequencyHz: tone.frequencyHz, levelDecibels: tone.levelDecibels))
                }
            }
            n.applied = ChannelNode.Applied(trimDecibels: track.inputTrimDecibels, faderDecibels: track.faderDecibels,
                                            pan: track.pan, sends: sends, mute: track.mute, solo: track.solo,
                                            testSignal: track.testSignal)
            n.chainBypassed = track.rack.chainBypassed

            var newSlots: [SlotNode?] = Array(repeating: nil, count: Rack.slotCount)
            for (i, slot) in track.rack.slots.prefix(Rack.slotCount).enumerated() {
                guard let slot else { continue }
                let effectiveBypass = slot.bypassed || track.rack.chainBypassed
                let existing = old?.slot(slot.instanceID)
                let sn: SlotNode
                if let existing, existing.processor.typeID == slot.processorType {
                    sn = existing
                    // Only what changed goes through the mailbox (undo, preset recall, A/B,
                    // reset all land here).
                    for (id, v) in slot.parameters where sn.appliedParameters[id] != v {
                        post(.parameter(slot: sn, id: id, value: v))
                    }
                    if sn.appliedDryWet != slot.dryWet { post(.dryWet(slot: sn, value: slot.dryWet)) }
                    if sn.appliedBypass != effectiveBypass { post(.bypass(slot: sn, bypassed: effectiveBypass)) }
                } else {
                    guard let d = EffectCatalog.descriptor(for: slot.processorType) else { continue }
                    let p = d.make()
                    p.prepare(sampleRate: sampleRate, maximumFrames: maxFrames)
                    sn = SlotNode(instanceID: slot.instanceID, processor: p, correlated: d.dryWetIsCorrelated, maximumFrames: maxFrames)
                    sn.refreshLatency()
                    sn.configureSmoothing(sampleRate: sampleRate)
                    for (id, v) in slot.parameters { p.setParameter(id, value: v) }   // not visible to audio yet
                    sn.dryWet.set(slot.dryWet)
                    sn.dryWet.snap()
                    sn.setBypassed(effectiveBypass)
                    sn.inCircuit.snap()
                }
                sn.appliedParameters = slot.parameters
                sn.appliedDryWet = slot.dryWet
                sn.appliedBypass = effectiveBypass
                newSlots[i] = sn
            }
            return ChannelEntry(node: n, slots: newSlots)
        }

        let tracks = project.tracks.map(node(for:))
        let buses = project.buses.map(node(for:))
        let master = node(for: project.master)
        generation += 1
        let snap = GraphSnapshot(generation: generation, tracks: tracks, buses: buses, master: master, maximumFrames: maxFrames)

        // Telemetry staging arrays are sized for this snapshot and built here, off the audio
        // thread. They are swapped in under the telemetry lock.
        var channelIDs: [UUID] = []
        var moduleIDs: [UUID] = []
        for e in snap.allEntries {
            channelIDs.append(e.node.id)
            for s in e.slots { if let s { moduleIDs.append(s.instanceID) } }
        }

        post(.transportSettings(tempo: project.tempo, beatsPerBar: project.timeSignature.beatsPerBar,
                                loopEnabled: project.transport.loopEnabled,
                                loopStartBeats: project.transport.loopStartBeats,
                                loopEndBeats: project.transport.loopEndBeats))
        post(.monitorLevel(project.monitorLevel))

        snapshotLock.withLock {
            // If the audio thread has not adopted the previous pending snapshot yet, this
            // one simply replaces it (the old pending was never used, so freeing it here is
            // fine: we are on the main thread).
            pending = snap
            uiSnapshot = snap
        }
        telemetryLock.withLock {
            stagingChannelIDs = channelIDs
            stagingModuleIDs = moduleIDs
            stagingChannels = Array(repeating: ChannelTelemetry(), count: channelIDs.count)
            stagingModules = Array(repeating: ModuleTelemetry(), count: moduleIDs.count)
            stagingFresh = false
        }
        drainRetired()
        health.snapshotGeneration = generation
    }

    /// Main thread. Free snapshots the audio thread has finished with.
    func drainRetired() {
        var toFree: [GraphSnapshot] = []
        snapshotLock.withLock {
            for i in retired.indices {
                if let r = retired[i] { toFree.append(r); retired[i] = nil }
            }
        }
        toFree.removeAll()   // released here, on the main thread
    }

    // MARK: Mailbox

    enum EngineMessage {
        case parameter(slot: SlotNode, id: ParameterID, value: Double)
        case dryWet(slot: SlotNode, value: Double)
        case bypass(slot: SlotNode, bypassed: Bool)
        case channelTrim(ChannelNode, decibels: Double)
        case channelFader(ChannelNode, decibels: Double)
        case channelPan(ChannelNode, value: Double)
        case channelSend(ChannelNode, index: Int, level: Double)
        case channelMute(ChannelNode, Bool)
        case channelSolo(ChannelNode, Bool)
        case testTone(ChannelNode, enabled: Bool, frequencyHz: Double, levelDecibels: Double)
        case play, stop, returnToStart
        case locate(beats: Double)
        case transportSettings(tempo: Double, beatsPerBar: Int, loopEnabled: Bool, loopStartBeats: Double, loopEndBeats: Double)
        case monitorLevel(Double)
    }

    /// Main thread. Never blocks the audio thread; the audio thread may skip a block if it
    /// finds the lock busy, which only delays the change by one block.
    func post(_ message: EngineMessage) {
        mailboxLock.withLock {
            if mailboxCount == mailbox.count {
                // Full: drop the oldest. The next UI tick re-sends current values.
                mailboxHead = (mailboxHead + 1) % mailbox.count
                mailboxCount -= 1
            }
            let tail = (mailboxHead + mailboxCount) % mailbox.count
            mailbox[tail] = message
            mailboxCount += 1
        }
    }

    /// Audio thread.
    private func drainMailbox() {
        guard mailboxLock.tryLock() else { return }
        while mailboxCount > 0 {
            if let m = mailbox[mailboxHead] { handle(m) }
            // Leave the slot populated (no release on this thread); it is overwritten later.
            mailboxHead = (mailboxHead + 1) % mailbox.count
            mailboxCount -= 1
        }
        mailboxLock.unlock()
    }

    /// Audio thread.
    private func handle(_ m: EngineMessage) {
        switch m {
        case let .parameter(slot, id, value):
            slot.processor.setParameter(id, value: value)
        case let .dryWet(slot, value):
            slot.dryWet.set(value)
        case let .bypass(slot, bypassed):
            slot.setBypassed(bypassed)
        case let .channelTrim(c, dB):
            c.trim.set(Gain.linear(fromDecibels: dB))
        case let .channelFader(c, dB):
            c.fader.set(Gain.linear(fromDecibels: dB))
        case let .channelPan(c, v):
            c.pan.set(v)
        case let .channelSend(c, index, level):
            switch index {
            case 0: c.sendA.set(level)
            case 1: c.sendB.set(level)
            default: c.sendC.set(level)
            }
        case let .channelMute(c, on):
            c.mute = on
        case let .channelSolo(c, on):
            c.solo = on
        case let .testTone(c, enabled, hz, dB):
            c.testToneEnabled = enabled
            c.testToneIncrement = 2 * Double.pi * hz / sampleRate
            c.testToneLevel.set(enabled ? Gain.linear(fromDecibels: dB) : 0)
        case .play:
            playing = true
        case .stop:
            playing = false
        case .returnToStart:
            positionFrames = loopEnabled ? loopStartFrames : 0
        case let .locate(beats):
            positionFrames = Int64(beats * 60 / tempo * sampleRate)
        case let .transportSettings(t, bpb, loop, start, end):
            tempo = max(20, min(400, t))
            beatsPerBar = max(1, bpb)
            loopEnabled = loop
            loopStartFrames = Int64(start * 60 / tempo * sampleRate)
            loopEndFrames = Int64(end * 60 / tempo * sampleRate)
        case let .monitorLevel(v):
            monitorLevel.set(v)
        }
    }

    // MARK: Render

    /// Audio thread.
    private func render(frameCount: Int, bufferList: UnsafeMutablePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        guard buffers.count >= 2,
              let outL = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let outR = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return }

        adoptPendingSnapshot()
        drainMailbox()

        guard let snap = current else {
            outL.update(repeating: 0, count: frameCount)
            outR.update(repeating: 0, count: frameCount)
            return
        }

        if frameCount > snap.maximumFrames { overruns += 1 }

        var offset = 0
        while offset < frameCount {
            let n = min(frameCount - offset, snap.maximumFrames)
            snap.render(frames: n, playing: playing, monitorLevel: &monitorLevel, outL: outL + offset, outR: outR + offset)
            advanceTransport(frames: n)
            offset += n
        }

        publishTelemetry(snap)
    }

    /// Renders without an audio device, for the self-test and (later) offline bounce. Same
    /// steps as the realtime path, in blocks of `maximumFrames`.
    func renderOffline(frames: Int, outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>) {
        var offset = 0
        while offset < frames {
            adoptPendingSnapshot()
            drainMailbox()
            let n = min(frames - offset, AudioEngine.maximumFrames)
            if let snap = current {
                snap.render(frames: n, playing: playing, monitorLevel: &monitorLevel, outL: outL + offset, outR: outR + offset)
                advanceTransport(frames: n)
            } else {
                (outL + offset).update(repeating: 0, count: n)
                (outR + offset).update(repeating: 0, count: n)
            }
            offset += n
        }
        drainRetired()
    }

    /// Audio thread.
    private func adoptPendingSnapshot() {
        guard snapshotLock.tryLock() else { return }
        if let p = pending {
            // Park the old snapshot for the main thread to free. If every parking space is
            // taken, keep the current snapshot one more block rather than release here.
            if let old = current {
                var parked = false
                for i in retired.indices where retired[i] == nil {
                    retired[i] = old
                    parked = true
                    break
                }
                if parked {
                    current = p
                    pending = nil
                }
            } else {
                current = p
                pending = nil
            }
        }
        snapshotLock.unlock()
    }

    /// Audio thread. Position advances only while playing; monitoring and tails keep rendering
    /// regardless (the graph renders every block whether or not the transport runs).
    @inline(__always) private func advanceTransport(frames: Int) {
        guard playing else { return }
        positionFrames += Int64(frames)
        if loopEnabled && loopEndFrames > loopStartFrames && positionFrames >= loopEndFrames {
            positionFrames = loopStartFrames + (positionFrames - loopEndFrames)
        }
    }

    /// Audio thread. Copy accumulated maxima into the staging set and clear the accumulators,
    /// but only if the UI is not reading right now.
    private func publishTelemetry(_ snap: GraphSnapshot) {
        guard telemetryLock.tryLock() else { return }
        var ci = 0, mi = 0
        for e in snap.allEntries {
            let c = e.node
            if ci < stagingChannels.count {
                // Merge maxima with what is already staged (the UI may not have read yet).
                var staged = stagingChannels[ci]
                let fresh = c.telemetry
                staged.peakLeft = max(staged.peakLeft, fresh.peakLeft)
                staged.peakRight = max(staged.peakRight, fresh.peakRight)
                staged.sumSquares += fresh.sumSquares
                staged.sampleCount += fresh.sampleCount
                staged.clipped = staged.clipped || fresh.clipped
                staged.active = staged.active || fresh.active
                stagingChannels[ci] = staged
            }
            c.telemetry.clearForNextPeriod()
            ci += 1
            for s in e.slots {
                guard let s else { continue }
                if mi < stagingModules.count {
                    var t = stagingModules[mi]
                    s.processor.publishTelemetry(into: &t)
                    t.effectiveWet = s.telemetry.effectiveWet
                    stagingModules[mi] = t
                }
                mi += 1
            }
        }
        stagingTransport.playing = playing
        stagingTransport.positionFrames = positionFrames
        stagingTransport.sampleRate = sampleRate
        stagingTransport.tempo = tempo
        stagingTransport.beatsPerBar = beatsPerBar
        stagingTransport.loopEnabled = loopEnabled
        stagingFresh = true
        telemetryLock.unlock()
    }

    /// Main thread, from the display clock. Copies the staged telemetry out and clears it.
    /// Returns false when nothing new arrived since the last call.
    @discardableResult
    func fetchTelemetry() -> Bool {
        telemetryLock.lock()
        defer { telemetryLock.unlock() }
        guard stagingFresh else { return false }
        for (i, id) in stagingChannelIDs.enumerated() where i < stagingChannels.count {
            publishedChannels[id] = stagingChannels[i]
            stagingChannels[i].clearForNextPeriod()
        }
        for (i, id) in stagingModuleIDs.enumerated() where i < stagingModules.count {
            publishedModules[id] = stagingModules[i]
            stagingModules[i] = ModuleTelemetry()
        }
        publishedTransport = stagingTransport
        stagingFresh = false
        return true
    }
}
