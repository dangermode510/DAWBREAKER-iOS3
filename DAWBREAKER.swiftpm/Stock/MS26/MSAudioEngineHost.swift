// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import AudioToolbox
import AVFoundation
import Combine
import Foundation
import QuartzCore
#if canImport(Darwin)
import Darwin
#endif

// MARK: - AudioEngineHost: the synth engine
//
// This class owns the sound. It:
//   1. starts iOS audio and asks for a small buffer (low latency),
//   2. keeps the list of parameters (knob values) and patch cords,
//   3. turns notes on and off (touch keys, MIDI, sequencer),
//   4. renders audio in `render(...)`, which iOS calls on its realtime audio thread.
//
// THREADS — the one rule that matters:
//   The audio thread must never wait, allocate memory, or touch SwiftUI. If it does, you hear
//   clicks. So the main thread writes new values under a lock, and the audio thread only
//   *tries* to take that lock: if the lock is busy, it plays this block with last block's copy.
//
//   parameterLock  guards `parameters`, `routing`, `routingFlags` (written by the UI).
//   playState      keys, pedal, wheels and sequencer CV (written by touch, MIDI, the sequencer).
//   voiceBank      the voices: only the audio thread touches them, so nothing can make it wait.
//
// UI updates live in small separate objects (see MS26LiveState.swift) so the screen redraws
// only the part that changed.

final class AudioEngineHost: ObservableObject {
    /// How MS26 runs: as its own app (iOS audio, its own sequencer clock), or as an AUv3 plug-in
    /// inside a plug-in host, which owns the audio and calls
    /// `renderForHost` from its own audio thread. See "Plug-in (AUv3)" at the end of this class.
    enum Hosting { case standalone, plugin }
    let hosting: Hosting
    var isPlugin: Bool { hosting == .plugin }

    private static let polyphonyStorageKey = "MS26.Polyphonic.v1"
    // v2: the old key held 1024 by default. Low-latency defaults start fresh.
    private static let bufferFramesStorageKey = "MS26.BufferFrames.v2"
    static let bufferFrameChoices = [128, 256, 512, 1024]
    /// Optimised (TestFlight / App Store) builds run the DSP roughly 10x faster than the debug
    /// builds Swift Playgrounds makes, so they get the low-latency buffer by default.
    static let defaultBufferFrames: Int = _isDebugAssertConfiguration() ? 512 : 256
    /// True inside Swift Playgrounds' preview pane. The preview can't receive the keyboard
    /// and keeps audio asleep; press Run (▶) for the real app.
    static let isDesignPreview: Bool = {
        let env = ProcessInfo.processInfo.environment
        if env["XCODE_RUNNING_FOR_PREVIEWS"] == "1" { return true }
        return Bundle.main.bundleURL.path.contains("Previews-") || Bundle.main.bundlePath.contains("Previews-")
    }()

    // MARK: Small UI objects (watch these instead of the whole engine)

    /// One observable value per parameter. Knobs watch their own box.
    let knobs: MS26ParameterBoxes
    /// Text on the red display while a control moves.
    let readout = MS26Readout()
    /// Notes sounding right now.
    let notes = MS26ActiveNotes()
    /// The sequencer's current step.
    let playhead = MS26Playhead()
    /// UNDO / REDO availability and the "edited" dot.
    let history = MS26UndoHistory()
    /// Live OUTPUT / INPUT LEVEL meter feed.
    let meter = MS26OutputMeter()

    // MARK: Published state (changes rarely)

    @Published private(set) var isRunning = false
    @Published private(set) var statusText = "Starting audio…"
    @Published private(set) var panelCables: [PanelCable] = []
    @Published private(set) var isPolyphonic = false
    @Published private(set) var envelopeRetriggerEnabled = true

    @Published private(set) var preferredBufferFrames = AudioEngineHost.defaultBufferFrames
    @Published private(set) var actualBufferFrames = AudioEngineHost.defaultBufferFrames
    @Published private(set) var actualBufferMilliseconds = Double(AudioEngineHost.defaultBufferFrames) / 48.0
    @Published private(set) var cpuPercent = 0.0
    /// False until the first CPU sample (4 s after start), so a readout can show "—" instead of 0%.
    @Published private(set) var cpuSampled = false
    @Published private(set) var memoryMegabytes = 0.0

    @Published private(set) var eg1LoopEnabled = false
    @Published private(set) var eg1TriggerMode = false
    @Published private(set) var eg2SnappyEnabled = false


    @Published private(set) var sequencerRunning = false
    /// The sequencer's current step. To redraw when it changes, watch `playhead`.
    var sequencerStep: Int { playhead.step }
    @Published private(set) var sequencerTempo = 120.0 {
        // LFO SYNC follows it when no DAW gives a tempo.
        didSet {
            let tempo = sequencerTempo
            if tempo != oldValue { playState.change { $0.lfoTempo = tempo } }
        }
    }
    @Published var sequencerBaseNote: UInt8 = 48 {
        didSet { syncSequencerClockPattern() }
    }
    @Published private(set) var sequencerChannelA = Array(repeating: 0.0, count: 12)
    @Published private(set) var sequencerChannelB = Array(repeating: 0.0, count: 12)
    @Published private(set) var sequencerChannelC = Array(repeating: 0.0, count: 12)
    @Published private(set) var sequencerGates = Array(repeating: true, count: 12)

    @Published private(set) var microtuningEnabled = false
    @Published private(set) var tuningName = "12-TET"
    @Published private(set) var tuningCents = Array(repeating: 0.0, count: 12)
    @Published private(set) var mtsESPStatus = "MTS-ESP bridge: not connected"

    /// Fixed monitor level after the synth's OUTPUT knob. (The bottom rail's VOLUME knob, which
    /// set it, was removed: OUTPUT is the one level control, and it is saved with presets.)
    let monitorVolume: Double = 0.9

    let maximumPolyphony = 6

    /// Which preset is loaded. PresetStore sets this; undo puts it back.
    private(set) var patchIdentity: (id: UUID?, name: String) = (nil, "INIT")
    /// PresetStore listens here so the display shows the right name after an undo.
    var onPatchIdentityRestored: ((UUID?, String) -> Void)?

    // MARK: Parameter state (main thread writes, under parameterLock)

    private let parameterLock = MS26UnfairLock()
    private var parameters = Array(repeating: Float(0), count: MS26ParamID.totalParameterCount)
    private var presetInitialValues = Array(repeating: Float(0), count: MS26ParamID.totalParameterCount)
    private var routing = PanelRouting()
    private var routingFlags = PanelRoutingFlags()
    private var parameterRevision: UInt64 = 1
    private var routingRevision: UInt64 = 1
    // Preset loads and cable swaps bump this; the audio thread crossfades through silence
    // (a few milliseconds) instead of jumping the whole voice in one sample.
    private var bulkRevision: UInt64 = 0

    private var parameterGlides: [Int: Timer] = [:]
    private var sequencerPresetSnapshot: MS26SequencerSnapshot?

    // MARK: Audio-thread copies (only the render callback touches these)

    private var renderSnapshot = Array(repeating: Float(0), count: MS26ParamID.totalParameterCount)
    private var renderGraph = PanelRouting()
    private var latestParameterRevision: UInt64 = 0
    private var latestRoutingRevision: UInt64 = 0
    private var latestBulkRevision: UInt64 = 0
    private var latestFlags = PanelRoutingFlags()
    private var voiceFlags = PanelRoutingFlags()
    private var renderedParameterRevision: UInt64 = 0
    private var renderedRoutingRevision: UInt64 = 0
    private var renderedBulkRevision: UInt64 = 0

    // Plain copies of UI switches for the audio thread. Reading an @Published property from the
    // audio thread is a data race, so the audio side only ever reads these.
    private var monitorGainForMeter: Float = 0.9

    // MARK: Voices
    //
    // Keys, pedal, wheels and sequencer CV go into `playState` from any thread; the voices live
    // in `voiceBank`, which only the render callback touches. The audio thread never waits for
    // a lock (see MS26VoiceBank.swift).

    private let playState = MS26PlayState()
    private let voiceBank = MS26VoiceBank(maxFrames: AudioEngineHost.maxRenderFrames)
    /// Audio thread: the output level, gliding to the bank's target so a voice starting or
    /// ending never steps the volume of the others (a step is a click).
    private var outputGain = 0.6
    private var outputGainGlide = 1.0 - exp(-1.0 / (0.015 * 48_000.0))

    // MARK: Sequencer clock (runs on its own high-priority queue, not the main thread,
    // so a busy screen never makes the sequencer drag)

    private struct SequencerClockState {
        var running = false
        var nextStep = 0
        var activeNote: UInt8?
        var tempo = 120.0
        var baseNote: UInt8 = 48
        var channelA = Array(repeating: 0.0, count: 12)
        var channelB = Array(repeating: 0.0, count: 12)
        var channelC = Array(repeating: 0.0, count: 12)
        var gates = Array(repeating: true, count: 12)
    }
    private let sequencerQueue = DispatchQueue(label: "MS26.SequencerClock", qos: .userInteractive)
    private let sequencerLock = MS26UnfairLock()
    private var clock = SequencerClockState()
    private var sequencerTimer: DispatchSourceTimer?
    /// Bumped whenever the pattern above changes (under sequencerLock).
    private var clockPatternRevision: UInt64 = 0

    // MARK: Audio session and scratch memory

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var sampleRate = 48_000.0
    // Audio-thread scratch memory, allocated once. Nothing in the render callback allocates.
    private static let maxRenderFrames = 8_192
    private let mixLeft: UnsafeMutablePointer<Double>
    private let mixRight: UnsafeMutablePointer<Double>
    private var audioObservers: [NSObjectProtocol] = []
    private var audioStartInFlight = false
    private var lastNoteTriggeredStart: TimeInterval = 0
    private var performanceTimer: Timer?
    private var previousProcessCPUTime = 0.0
    private var previousRenderNanos: UInt64 = 0
    private var previousCPUWallTime = 0.0

    // MARK: - Start up

    init(hosting: Hosting = .standalone) {
        self.hosting = hosting
        let frameCapacity = AudioEngineHost.maxRenderFrames
        let left = UnsafeMutablePointer<Double>.allocate(capacity: frameCapacity)
        left.initialize(repeating: 0, count: frameCapacity)
        let right = UnsafeMutablePointer<Double>.allocate(capacity: frameCapacity)
        right.initialize(repeating: 0, count: frameCapacity)
        mixLeft = left
        mixRight = right

        _ = MS26ModAmount.jackNumbers.count     // built here, never on the audio thread
        knobs = MS26ParameterBoxes(values: AudioEngineHost.initValues())
        parameters = AudioEngineHost.initValues()
        presetInitialValues = parameters
        prewarmMS26Wavetables()
        let savedPolyphony = UserDefaults.standard.bool(forKey: Self.polyphonyStorageKey)
        let savedBuffer = UserDefaults.standard.integer(forKey: Self.bufferFramesStorageKey)
        preferredBufferFrames = Self.bufferFrameChoices.contains(savedBuffer) ? savedBuffer : Self.defaultBufferFrames
        playState.reset(polyphonic: savedPolyphony)
        isPolyphonic = savedPolyphony
        monitorGainForMeter = Float(monitorVolume)

        // Swift Playgrounds can keep an App Preview process alive at the same time as
        // the real Run process. Never start a second realtime synth engine in Preview.
        if Self.isDesignPreview {
            statusText = "Preview mode — audio sleeping"
            isRunning = false
        } else if hosting == .plugin {
            // The host owns the audio: nothing to start here, and no audio session to touch.
            statusText = "PLUG-IN"
            startPerformanceMonitor()
            startPluginSync()
        } else {
            startPerformanceMonitor()
            installAudioObservers()
            // Swift Playgrounds can construct the App object before the scene is fully
            // active. Starting on the next main-runloop turn avoids a silent engine.
            DispatchQueue.main.async { [weak self] in
                self?.activateAudioIfNeeded()
            }
        }
    }

    deinit {
        sequencerTimer?.cancel()
        performanceTimer?.invalidate()
        pluginSyncTimer?.invalidate()
        plugin.deallocate()
        for observer in audioObservers { NotificationCenter.default.removeObserver(observer) }
        engine.stop()
        mixLeft.deallocate()
        mixRight.deallocate()
    }

    /// The INIT patch: every knob at its printed default, ENV 1 as a plain organ gate.
    static func initValues() -> [Float] {
        var values = Array(repeating: Float(0), count: MS26ParamID.totalParameterCount)
        for spec in PanelLayout.shared.knobs where values.indices.contains(spec.parameter) {
            values[spec.parameter] = Float(spec.defaultValue)
        }
        // Parameters that live outside the main faceplate still need explicit INIT values.
        // OUTPUT starts at 10 (full). Without it, masterVolume falls back to 0 and the synth is silent.
        values[MS26ParamID.masterVolume.rawValue] = 1
        values[MS26ParamID.portamento.rawValue] = 0.0
        values[MS26ParamID.initialGain.rawValue] = 0.0
        values[MS26ParamID.vco2PulseWidth.rawValue] = 0.5
        // LFO TRIANGLE: rise and fall take half the cycle each. At 0 it was a falling ramp,
        // the same as SAW.
        values[MS26ParamID.mgShape.rawValue] = 0.5
        values[MS26ParamID.espLow.rawValue] = 50
        MS26ParamDefaults.applyFaceplateDefaults(to: &values)
        values[MS26ParamID.soundEngineRevision.rawValue] = MS26ParamDefaults.currentSoundEngineRevision
        values[MS26ParamID.pwShapesAllWaves.rawValue] = 1      // PW shapes every wave
        values[MS26ParamID.eg1Attack.rawValue] = 0.005
        values[MS26ParamID.eg1Decay.rawValue] = 0.3
        values[MS26ParamID.eg1Sustain.rawValue] = 1
        values[MS26ParamID.eg1Release.rawValue] = 0.2
        values[MS26ParamID.eg1Delay.rawValue] = 0
        return values
    }

    // MARK: - Audio session

    @MainActor
    func activateAudioIfNeeded() {
        guard !isPlugin else { return }     // in a plug-in the host runs the audio
        if engine.isRunning {
            isRunning = true
            statusText = audioStatusLine(prefix: "Audio running")
            return
        }
        startAudio()
    }

    func startAudio() {
        guard !isPlugin else { return }
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.startAudio() }
            return
        }
        guard !audioStartInFlight else { return }
        audioStartInFlight = true
        defer { audioStartInFlight = false }

        if engine.isRunning {
            isRunning = true
            statusText = audioStatusLine(prefix: "Audio running")
            return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            // Output only: MS26 never records, so there is no microphone permission to ask for.
            // .playback keeps the output path simple and ignores the silent switch.
            try session.setCategory(.playback, mode: .default, options: [])

            let requestedSampleRate = 48_000.0
            try session.setPreferredSampleRate(requestedSampleRate)
            // The buffer size IS the latency: 256 frames at 48 kHz is 5.3 ms.
            try session.setPreferredIOBufferDuration(Double(preferredBufferFrames) / requestedSampleRate)
            try session.setActive(true)

            sampleRate = session.sampleRate > 0 ? session.sampleRate : requestedSampleRate
            actualBufferMilliseconds = session.ioBufferDuration * 1000.0
            actualBufferFrames = max(1, Int((session.ioBufferDuration * sampleRate).rounded()))

            // The audio thread hands the new rate to every voice at the start of its next block.
            let rate = sampleRate
            playState.change { $0.sampleRate = rate }
            outputGainGlide = 1.0 - exp(-1.0 / (0.015 * rate))

            guard let format = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: 2,
                interleaved: false
            ) else {
                isRunning = false
                statusText = "Audio format unavailable"
                return
            }

            engine.stop()
            if let old = sourceNode {
                engine.disconnectNodeOutput(old)
                engine.detach(old)
            }
            sourceNode = nil
            engine.reset()

            // Touching the hardware output node before connecting the source helps
            // Swift Playgrounds establish the real output graph instead of a dormant one.
            _ = engine.outputNode

            let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, outputData in
                guard let self else { Self.clear(outputData, frameCount); return noErr }
                return self.render(frameCount, outputData)
            }
            sourceNode = node
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = Float(monitorVolume)

            engine.prepare()
            try engine.start()

            guard engine.isRunning else {
                isRunning = false
                statusText = "Audio engine failed to start"
                return
            }

            isRunning = true
            statusText = audioStatusLine(prefix: "Audio running")
            meter.start()
        } catch {
            isRunning = false
            statusText = "Audio error: \(error.localizedDescription)"
        }
    }

    private func audioStatusLine(prefix: String) -> String {
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "NO OUTPUT"
        return "\(prefix) · \(Int(sampleRate / 1000))k · \(actualBufferFrames)f · \(route)"
    }

    private func installAudioObservers() {
        let center = NotificationCenter.default
        audioObservers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if !self.engine.isRunning { self.restartAudio() }
            else { self.statusText = self.audioStatusLine(prefix: "Audio running") }
        })

        audioObservers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.restartAudio()
        })

        audioObservers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began { self.panic() }
            if type == .ended { self.restartAudio() }
        })

        // iOS stops the engine itself when the audio hardware changes under it (a USB interface
        // plugged in at another sample rate, AirPlay, Bluetooth). Start it again with new settings.
        audioObservers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            // Only restart if iOS really stopped the engine (our own start-up can post this too).
            guard let self, !self.engine.isRunning else { return }
            self.restartAudio()
        })
    }

    func auditionTestNote() {
        if !engine.isRunning { startAudio() }
        guard engine.isRunning else { return }
        noteOn(48, velocity: 116)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
            self?.noteOff(48)
        }
    }

    func restartAudio() {
        guard !isPlugin else { return }
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.restartAudio() }
            return
        }
        engine.stop()
        renderedParameterRevision = 0
        renderedRoutingRevision = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        isRunning = false
        startAudio()
    }

    func setPreferredBufferFrames(_ frames: Int) {
        let safe = Self.bufferFrameChoices.contains(frames) ? frames : Self.defaultBufferFrames
        guard safe != preferredBufferFrames else { return }
        preferredBufferFrames = safe
        UserDefaults.standard.set(safe, forKey: Self.bufferFramesStorageKey)
        restartAudio()
    }

    // MARK: - CPU / memory readout (every 4 seconds)

    private func startPerformanceMonitor() {
        previousProcessCPUTime = Self.processCPUTime()
        previousRenderNanos = plugin.renderNanos.pointee
        previousCPUWallTime = ProcessInfo.processInfo.systemUptime
        memoryMegabytes = Self.processMemoryMegabytes()
        performanceTimer?.invalidate()
        let timer = Timer(timeInterval: 4.0, repeats: true) { [weak self] _ in
            self?.sampleSystemPerformance()
        }
        timer.tolerance = 1.0   // lets iOS batch this with other wake-ups (saves battery)
        RunLoop.main.add(timer, forMode: .common)
        performanceTimer = timer
    }

    private func sampleSystemPerformance() {
        let now = ProcessInfo.processInfo.systemUptime
        let wallDelta = max(0.001, now - previousCPUWallTime)
        // Built into a host the process is the whole host, so the plug-in shows only its own
        // audio work (time in renderForHost, % of one core). The standalone app shows its process.
        let newCPU: Double
        if isPlugin {
            let nanos = plugin.renderNanos.pointee
            newCPU = Double(nanos &- previousRenderNanos) / 1e9 / wallDelta * 100
            previousRenderNanos = nanos
        } else {
            let cpu = Self.processCPUTime()
            newCPU = min(999.0, max(0.0, cpu - previousProcessCPUTime) / wallDelta * 100.0)
            previousProcessCPUTime = cpu
        }
        // Only publish when the shown figure changes, so nothing redraws for nothing.
        if Self.cpuText(newCPU) != Self.cpuText(cpuPercent) { cpuPercent = newCPU }
        if !cpuSampled { cpuSampled = true }
        let newMemory = Self.processMemoryMegabytes()
        if Int(newMemory.rounded()) != Int(memoryMegabytes.rounded()) { memoryMegabytes = newMemory }
        previousCPUWallTime = now
    }

    /// The CPU readout's text: two decimals under 1 % (a plug-in's own share is that small).
    static func cpuText(_ percent: Double) -> String {
        percent < 1 ? String(format: "%.2f%%", percent) : "\(Int(percent.rounded()))%"
    }

    private static func processCPUTime() -> Double {
        #if canImport(Darwin)
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
        let system = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0
        return user + system
        #else
        return 0
        #endif
    }

    private static func processMemoryMegabytes() -> Double {
        #if canImport(Darwin)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / 1_048_576.0
        #else
        return 0
        #endif
    }

    // MARK: - Parameters (knobs and switches)

    func parameterValue(_ id: MS26ParamID) -> Float {
        parameterLock.lock(); defer { parameterLock.unlock() }
        return parameters[id.rawValue]
    }

    /// Set one parameter, snapped to the knob's detents. Main thread.
    func setParameterValue(_ id: MS26ParamID, _ value: Float) {
        guard value.isFinite else { return }
        let safe = PanelLayout.shared.knob(for: id)?.snapped(Double(value)) ?? value
        writeParameter(id.rawValue, safe, recordUndo: true)
    }

    /// The one place a single parameter changes. Updates the audio copy, the knob's UI box and
    /// (optionally) the undo history.
    private func writeParameter(_ index: Int, _ value: Float, recordUndo: Bool) {
        guard value.isFinite, parameters.indices.contains(index) else { return }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.writeParameter(index, value, recordUndo: recordUndo) }
            return
        }
        if recordUndo && parameters[index] != value {
            history.pushIfNewEdit { capturePatchState() }
        }
        parameterLock.lock()
        let changed = parameters[index] != value
        if changed {
            parameters[index] = value
            parameterRevision &+= 1
        }
        parameterLock.unlock()
        guard changed else { return }
        knobs.update(index: index, to: value)
        // A MOD AMOUNT knob: the first cord in its jack carries the same depth (for saving and the UI).
        if let jack = MS26ModAmount.destination(ofParameter: index),
           let cord = panelCables.firstIndex(where: { $0.input == jack }), panelCables[cord].amount != value {
            panelCables[cord].amount = value
        }
        // In a plug-in the host shows (and can record) every knob you turn.
        if isPlugin && !applyingHostValue { onParameterChangedForHost?(index, value) }
        soundMayHaveChanged()
    }

    /// After PANIC the output stays muted until something new happens. Any edit counts, so a
    /// drone never stays silent with no explanation.
    private func soundMayHaveChanged() {
        if playState.controls.muted { playState.change { $0.muted = false } }
        meter.wake()
    }

    func capturePresetValues() -> [Float] {
        parameterLock.lock(); defer { parameterLock.unlock() }
        return parameters
    }

    /// Load a full set of values and cords (a preset). Clears nothing from undo: call
    /// `recordUndoPoint()` first if this load should be undoable (PresetStore does).
    func applyPresetValues(_ values: [Float], cables: [PanelCable] = []) {
        guard PresetStore.acceptedValueCounts.contains(values.count) else { return }
        // Older formats are filled in, then every value is snapped / limited to a safe range.
        let safeCables = PanelCable.sanitized(cables)
        let migrated = PanelPresetMigration.clampedToSafeRanges(PanelPresetMigration.values(values, cables: safeCables))
        installPatch(values: migrated, initialValues: migrated, cables: safeCables)
    }

    /// Swap in a whole patch at once (preset load, undo, redo). Main thread.
    private func installPatch(values: [Float], initialValues: [Float], cables: [PanelCable]) {
        cancelParameterGlides()
        var values = values
        MS26ModAmount.copyCableAmounts(cables, into: &values)
        let newRouting = PanelRouting(cables)
        let newFlags = PanelRoutingFlags(newRouting)
        parameterLock.lock()
        parameters = values
        presetInitialValues = initialValues
        routing = newRouting
        routingFlags = newFlags
        parameterRevision &+= 1
        routingRevision &+= 1
        bulkRevision &+= 1
        parameterLock.unlock()
        if panelCables != cables { panelCables = cables }
        knobs.updateAll(from: values)
        soundMayHaveChanged()
        if isPlugin { onPatchReplacedForHost?() }
    }

    func markCurrentAsPresetInitial() {
        parameterLock.lock()
        presetInitialValues = parameters
        parameterLock.unlock()
    }

    /// Double-tap on a knob: the knob physically turns back to where the loaded preset had it.
    /// The value travels over ~0.3 s with an ease-out curve, so you hear it sweep back too.
    func glideParameterToPresetInitial(_ id: MS26ParamID, duration: Double = 0.30) {
        parameterLock.lock()
        let start = parameters[id.rawValue]
        let target = presetInitialValues[id.rawValue]
        parameterLock.unlock()
        parameterGlides[id.rawValue]?.invalidate()
        guard start != target, start.isFinite, target.isFinite else { return }
        recordUndoPoint()

        let spec = PanelLayout.shared.knob(for: id)
        let startN = spec.map { $0.normalized(Double(start)) } ?? 0
        let targetN = spec.map { $0.normalized(Double(target)) } ?? 1
        let began = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            let t = min(1, (CACurrentMediaTime() - began) / duration)
            let eased = 1 - pow(1 - t, 3)
            let value: Float
            if t >= 1 {
                value = target
            } else if let spec {
                // Stepped selectors click back through each detent; pots sweep smoothly.
                value = spec.actual(startN + (targetN - startN) * eased)
            } else {
                value = start + (target - start) * Float(eased)
            }
            self.writeParameter(id.rawValue, value, recordUndo: false)
            if t >= 1 {
                timer.invalidate()
                self.parameterGlides[id.rawValue] = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        parameterGlides[id.rawValue] = timer
    }

    private func cancelParameterGlides() {
        for timer in parameterGlides.values { timer.invalidate() }
        parameterGlides.removeAll()
    }

    func cancelGlide(_ id: MS26ParamID) {
        parameterGlides[id.rawValue]?.invalidate()
        parameterGlides[id.rawValue] = nil
    }

    func resetParameterToPresetInitial(_ id: MS26ParamID) {
        parameterLock.lock()
        let restored = presetInitialValues[id.rawValue]
        parameterLock.unlock()
        writeParameter(id.rawValue, restored, recordUndo: true)
    }

    /// Show text on the red display for a moment ("CUTOFF  1.24 kHz").
    func showReadout(_ text: String) {
        readout.show(text)
    }

    // MARK: - Patch cords

    /// Replace every cord. `recordUndo: false` is only for undo/redo themselves.
    func replaceCables(_ cables: [PanelCable], recordUndo: Bool = true) {
        let safe = PanelCable.sanitized(cables)
        guard safe != panelCables else { return }
        if recordUndo { recordUndoPoint() }
        let newRouting = PanelRouting(safe)
        let newFlags = PanelRoutingFlags(newRouting)
        // The first cord in each jack puts its depth on that jack's MOD AMOUNT knob.
        var turned: [(Int, Float)] = []
        parameterLock.lock()
        routing = newRouting
        routingFlags = newFlags
        routingRevision &+= 1
        bulkRevision &+= 1
        for cable in MS26ModAmount.knobCords(safe) {
            guard let index = MS26ModAmount.parameter(for: cable.input), parameters[index] != cable.amount else { continue }
            parameters[index] = cable.amount
            turned.append((index, cable.amount))
        }
        if !turned.isEmpty { parameterRevision &+= 1 }
        parameterLock.unlock()
        panelCables = safe
        for (index, value) in turned {
            knobs.update(index: index, to: value)
            if isPlugin && !applyingHostValue { onParameterChangedForHost?(index, value) }
        }
        soundMayHaveChanged()
    }

    /// Plug a cord in. An input can take several cords (up to `PanelRouting.cordsPerInput`), and
    /// they add together; one output can feed as many inputs as you like. `moving` is a cord
    /// lifted out of its jack and dropped here.
    func connectCable(output: MS26Jack, input: MS26Jack, color: Int = 0, moving: UUID? = nil) {
        guard MS26PatchRules.canConnect(output: output, input: input) else { return }
        var next = panelCables
        let lifted = moving.flatMap { id in next.firstIndex { $0.id == id } }
        let joined = next.firstIndex { $0.output == output && $0.input == input }
        let previous = (lifted ?? joined).map { next[$0] }
        // A moved cord (or the same two jacks joined again) keeps its color and depth. A fresh
        // cord plays at its jack's MOD AMOUNT knob; stacked on other cords, it then gets its own
        // knob under that one on the Patch Router page.
        let cord = PanelCable(output: output, input: input, colorIndex: previous?.colorIndex ?? color,
                              amount: previous?.amount ?? modAmount(input))
        let replaced = [lifted, joined].compactMap { $0 }
        let stale = Set(replaced.map { next[$0].id })
        // Already in this jack: the new cord takes the old one's place, so the first cord in a
        // jack (the one its knob turns) stays first.
        if let spot = replaced.first(where: { next[$0].input == input }) {
            next[spot] = cord
        } else {
            next.append(cord)
        }
        next.removeAll { stale.contains($0.id) }
        replaceCables(next)
    }

    /// Depth of one cord, -1 ... +1. The first cord in a jack is its MOD AMOUNT knob (a real
    /// parameter, so the host and MIDI LEARN see it); cords stacked after it keep their depth on
    /// the cord itself (saved with the preset and the router setup). Call `recordUndoPoint()`
    /// when the drag starts.
    func setCableAmount(_ id: UUID, _ amount: Float) {
        guard amount.isFinite, let index = panelCables.firstIndex(where: { $0.id == id }) else { return }
        let cable = panelCables[index]
        if MS26ModAmount.ownsKnob(cable, in: panelCables) {
            setModAmount(cable.input, amount)
            return
        }
        var next = panelCables
        // The same 101 steps as the knob above it.
        next[index].amount = (min(max(amount, -1), 1) * 50).rounded() / 50
        replaceCables(next, recordUndo: false)
    }

    /// MOD AMOUNT: how much of the cord in `input` reaches it, -1 ... +1 (see `MS26ModAmount`).
    func modAmount(_ input: MS26Jack) -> Float {
        guard let index = MS26ModAmount.parameter(for: input) else { return MS26ModAmount.defaultAmount }
        parameterLock.lock(); defer { parameterLock.unlock() }
        return parameters[index]
    }

    /// Turn a MOD AMOUNT knob (the cord in that jack follows). Call `recordUndoPoint()` when
    /// the drag starts.
    func setModAmount(_ input: MS26Jack, _ amount: Float) {
        guard let index = MS26ModAmount.parameter(for: input), let id = MS26ParamID(rawValue: index) else { return }
        setParameterValue(id, amount)
    }

    func removeCable(_ id: UUID) { replaceCables(panelCables.filter { $0.id != id }) }

    func setCableColor(_ id: UUID, color: Int) {
        var next = panelCables
        if let index = next.firstIndex(where: { $0.id == id }) { next[index].colorIndex = color }
        replaceCables(next)
    }

    func applyLearnedRoute(_ route: PatchRoute, connected: Bool) {
        guard let output = MS26Jack(rawValue: route.source), let input = MS26Jack(rawValue: route.destination),
              !output.isInput && input.isInput else { return }
        if connected { connectCable(output: output, input: input) }
        else { replaceCables(panelCables.filter { !($0.output == output && $0.input == input) }) }
    }

    // MARK: Legacy 4×4 modulation matrix (presets from before the patch bay)

    func patchValue(source: Int, dest: Int) -> Float {
        guard (0..<4).contains(source), (0..<4).contains(dest) else { return 0 }
        parameterLock.lock(); defer { parameterLock.unlock() }
        return parameters[MS26ParamID.patchIndex(source: source, dest: dest)]
    }

    func setPatchValue(source: Int, dest: Int, value: Float) {
        guard (0..<4).contains(source), (0..<4).contains(dest), value.isFinite else { return }
        writeParameter(MS26ParamID.patchIndex(source: source, dest: dest), min(max(value, -1), 1), recordUndo: true)
    }

    var hasLegacyModulation: Bool { PanelPresetMigration.hasLegacyModulation(capturePresetValues()) }

    var legacyRouteDescriptions: [String] {
        var result: [String] = []
        for source in 0..<4 {
            for dest in 0..<4 {
                let value = patchValue(source: source, dest: dest)
                if abs(value) > 0.0001 {
                    result.append("\(ms26PatchSourceNames[source]) → \(ms26PatchDestNames[dest]): \(String(format: "%.2f", value))")
                }
            }
        }
        return result
    }

    func clearLegacyModulation() {
        recordUndoPoint()
        for index in 28..<44 { writeParameter(index, 0, recordUndo: false) }
    }

    // MARK: - Undo / redo

    /// Everything undo needs to put the patch back exactly as it is now.
    func capturePatchState() -> MS26PatchState {
        parameterLock.lock()
        let values = parameters
        let initial = presetInitialValues
        parameterLock.unlock()
        return MS26PatchState(
            values: values,
            initialValues: initial,
            cables: panelCables,
            sequencer: captureSequencerSnapshot(),
            presetID: patchIdentity.id,
            presetName: patchIdentity.name
        )
    }

    /// Save the current patch as an undo step. Call this right BEFORE a change:
    /// when a knob drag starts, before a preset loads, before a cord is plugged in.
    func recordUndoPoint() {
        history.push(capturePatchState())
    }

    func undo() {
        guard let state = history.popUndo(current: capturePatchState()) else { return }
        restorePatchState(state)
        showReadout("UNDO")
    }

    func redo() {
        guard let state = history.popRedo(current: capturePatchState()) else { return }
        restorePatchState(state)
        showReadout("REDO")
    }

    private func restorePatchState(_ state: MS26PatchState) {
        installPatch(values: state.values, initialValues: state.initialValues, cables: state.cables)
        restoreSequencerValues(state.sequencer)
        if patchIdentity.id != state.presetID || patchIdentity.name != state.presetName {
            patchIdentity = (state.presetID, state.presetName)
            onPatchIdentityRestored?(state.presetID, state.presetName)
        }
    }

    /// PresetStore calls this after a load or save.
    func setPatchIdentity(id: UUID?, name: String) {
        patchIdentity = (id, name)
    }

    // MARK: - Voice mode

    func setPolyphonic(_ enabled: Bool) {
        playState.reset(polyphonic: enabled)

        isPolyphonic = enabled
        UserDefaults.standard.set(enabled, forKey: Self.polyphonyStorageKey)
        publishActiveNotes([])
    }

    func togglePolyphonic() { setPolyphonic(!isPolyphonic) }

    func cycleVoiceMode() { setPolyphonic(!isPolyphonic) }

    func toggleEnvelopeRetrigger() {
        envelopeRetriggerEnabled.toggle()
        let retrigger = envelopeRetriggerEnabled
        playState.change { $0.retrigger = retrigger }
    }

    var voiceModeLabel: String {
        isPolyphonic ? "POLY" : "MONO"
    }

    // MARK: - Notes
    //
    // noteOn / noteOff are safe to call from any thread. MIDI notes call them straight from the
    // MIDI thread (no hop through the main thread), which is the lowest-latency path.

    func noteOn(_ note: UInt8, velocity: UInt8 = 127) {
        if velocity == 0 { noteOff(note); return }

        // A user touch or incoming MIDI note is authoritative: if Swift Playgrounds
        // suspended or never established the hardware route, bring audio up.
        if !isPlugin && !engine.isRunning { startAudioAfterNote() }

        publishActiveNotes(playState.press(note, velocity: velocity))
    }

    /// Start audio because a note arrived, at most once a second. If audio can't start (another
    /// app owns the hardware), a fast MIDI passage must not retry the whole start-up on every note.
    private func startAudioAfterNote() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.startAudioAfterNote() }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastNoteTriggeredStart > 1.0 else { return }
        lastNoteTriggeredStart = now
        startAudio()
    }

    func noteOff(_ note: UInt8) {
        publishActiveNotes(playState.release(note))
    }

    /// Tell the onscreen keyboard which keys to show pressed. Any thread.
    private func publishActiveNotes(_ notes: Set<UInt8>) {
        let update = { [weak self] in
            guard let self else { return }
            self.notes.set(notes)
            if !notes.isEmpty { self.meter.wake() }
        }
        if Thread.isMainThread { update() }
        else { DispatchQueue.main.async(execute: update) }
    }

    func setSustainPedal(_ isDown: Bool) {
        publishActiveNotes(playState.setPedal(isDown))
    }

    // MARK: - Performance controls (wheels, aftertouch). Safe from any thread.

    func setPitchBend(normalized: Double, rangeSemitones: Double = 2) {
        let semitones = min(max(normalized, -1), 1) * rangeSemitones
        playState.change { $0.pitchBendSemis = semitones }
    }

    func setModWheel(_ normalized: Double) {
        let value = min(max(normalized, 0), 1)
        playState.change {
            $0.modWheel = value
            $0.controlWheel = value
        }
    }

    func setControlWheel(_ normalized: Double) {
        let value = min(max(normalized, -1), 1)
        playState.change { $0.controlWheel = value }
    }

    /// The SWITCH key has no faceplate jack; pressing it only unmutes, as before.
    func setMomentarySwitch(_ on: Bool) {
        guard on else { return }
        playState.change { $0.muted = false }
    }

    func setAftertouch(_ normalized: Double) {
        let value = min(max(normalized, 0), 1)
        playState.change { $0.aftertouch = value }
    }

    // MARK: - Expanded envelopes

    func setEG1Mode(loop: Bool, trigger: Bool) {
        eg1LoopEnabled = loop
        eg1TriggerMode = trigger && !loop
        let loopOn = eg1LoopEnabled
        let triggerOn = eg1TriggerMode
        playState.change {
            $0.eg1Loop = loopOn
            $0.eg1Trigger = triggerOn
        }
        soundMayHaveChanged()
    }

    func setEG2Snappy(_ enabled: Bool) {
        eg2SnappyEnabled = enabled
        playState.change { $0.eg2Snappy = enabled }
    }

    // MARK: - 3-channel / 12-step sequencer

    func setSequencerRunning(_ running: Bool) {
        if running == sequencerRunning { return }
        sequencerRunning = running
        // Plug-in with HOST SYNC lit: RUN arms the sequencer; it plays while the DAW plays,
        // locked to its tempo and beat, from renderForHost.
        if isPlugin && hostSync {
            setPluginSequencerArmed(running)
            return
        }
        if running {
            if !engine.isRunning { startAudio() }
            sequencerLock.lock()
            clock.running = true
            clock.nextStep = sequencerStep
            sequencerLock.unlock()
            startSequencerClock()
            meter.wake()
        } else {
            sequencerTimer?.cancel()
            sequencerTimer = nil
            sequencerLock.lock()
            clock.running = false
            let note = clock.activeNote
            clock.activeNote = nil
            sequencerLock.unlock()
            publishActiveNotes(playState.sequencerStep(pitch: 0, filter: 0, motion: 0, release: note, press: nil, velocity: 0))
        }
    }

    func resetSequencerPlayhead() {
        // HOST SYNC: the next 16th the DAW plays becomes step 1.
        if isPlugin { plugin.sequencerResetRequested = true }
        sequencerLock.lock()
        let note = clock.activeNote
        clock.activeNote = nil
        clock.nextStep = 0
        sequencerLock.unlock()
        publishActiveNotes(playState.sequencerStep(pitch: 0, filter: 0, motion: 0, release: note, press: nil, velocity: 0))
        playhead.set(0)
    }

    /// The sequencer's RESET key: every step knob back to the middle, every gate on, TEMPO 120,
    /// BASE NOTE C3 (the INIT pattern), and back to step 1. A running sequencer keeps running and
    /// plays step 1 straight away. Only the sequencer changes; undo brings the old pattern back.
    /// (Up to 0.8.5 RESET only moved the playhead, which a running sequencer overwrote on its next
    /// step, so it looked like it did nothing.)
    func resetSequencer() {
        recordUndoPoint()
        // Stop the step timer first, so no step from the old pattern sneaks in between.
        sequencerTimer?.cancel()
        sequencerTimer = nil
        let blank = MS26SequencerSnapshot.initPattern
        sequencerTempo = blank.tempo
        sequencerBaseNote = blank.baseNote
        sequencerChannelA = blank.channelA
        sequencerChannelB = blank.channelB
        sequencerChannelC = blank.channelC
        sequencerGates = blank.gates
        syncSequencerClockPattern()
        resetSequencerPlayhead()
        if sequencerRunning { startSequencerClock() }
    }

    func resetSequencerValue(channel: Int, step: Int) {
        guard (0..<12).contains(step) else { return }
        let snapshot = sequencerPresetSnapshot
        let lanes = [snapshot?.channelA, snapshot?.channelB, snapshot?.channelC]
        let value = channel >= 0 && channel < 3 ? (lanes[channel].flatMap { $0.indices.contains(step) ? $0[step] : nil } ?? 0) : 0
        setSequencerValue(channel: channel, step: step, value: value)
    }

    func resetSequencerTempo() { setSequencerTempo(sequencerPresetSnapshot?.tempo ?? 120) }

    func resetSequencerBaseNote() {
        history.pushIfNewEdit { capturePatchState() }
        sequencerBaseNote = sequencerPresetSnapshot?.baseNote ?? 48
    }

    func setSequencerTempo(_ bpm: Double) {
        let safe = min(max(bpm.isFinite ? bpm : 120, 30), 300)
        guard safe != sequencerTempo else { return }
        history.pushIfNewEdit { capturePatchState() }
        sequencerTempo = safe
        syncSequencerClockPattern()
        if sequencerRunning { startSequencerClock() }
    }

    func setSequencerValue(channel: Int, step: Int, value: Double) {
        guard (0..<12).contains(step) else { return }
        let safe = min(max(value.isFinite ? value : 0, -1), 1)
        history.pushIfNewEdit { capturePatchState() }
        switch channel {
        case 0: sequencerChannelA[step] = safe
        case 1: sequencerChannelB[step] = safe
        case 2: sequencerChannelC[step] = safe
        default: return
        }
        syncSequencerClockPattern()
    }

    func toggleSequencerGate(step: Int) {
        guard (0..<12).contains(step) else { return }
        recordUndoPoint()
        sequencerGates[step].toggle()
        syncSequencerClockPattern()
    }

    func randomizeSequencer() {
        recordUndoPoint()
        for step in 0..<12 {
            sequencerChannelA[step] = Double.random(in: -0.75...0.75)
            sequencerChannelB[step] = Double.random(in: -0.8...0.8)
            sequencerChannelC[step] = Double.random(in: -1...1)
            sequencerGates[step] = Bool.random() || step % 4 == 0
        }
        syncSequencerClockPattern()
    }

    func captureSequencerSnapshot() -> MS26SequencerSnapshot {
        MS26SequencerSnapshot(
            tempo: sequencerTempo,
            baseNote: sequencerBaseNote,
            channelA: sequencerChannelA,
            channelB: sequencerChannelB,
            channelC: sequencerChannelC,
            gates: sequencerGates
        )
    }

    /// Load a preset's sequencer: values, tempo and a playhead reset.
    func applySequencerSnapshot(_ snapshot: MS26SequencerSnapshot) {
        sequencerPresetSnapshot = snapshot
        restoreSequencerValues(snapshot)
        resetSequencerPlayhead()
        if sequencerRunning { startSequencerClock() }
    }

    /// Put sequencer values back without moving the playhead (used by undo).
    private func restoreSequencerValues(_ snapshot: MS26SequencerSnapshot) {
        let sanitize: ([Double]) -> [Double] = { values in
            var result = Array(values.prefix(12))
            if result.count < 12 { result += Array(repeating: 0, count: 12 - result.count) }
            return result.map { min(max($0.isFinite ? $0 : 0, -1), 1) }
        }
        let tempo = min(max(snapshot.tempo.isFinite ? snapshot.tempo : 120, 30), 300)
        let tempoChanged = tempo != sequencerTempo
        sequencerTempo = tempo
        sequencerBaseNote = UInt8(min(max(Int(snapshot.baseNote), 24), 84))
        sequencerChannelA = sanitize(snapshot.channelA)
        sequencerChannelB = sanitize(snapshot.channelB)
        sequencerChannelC = sanitize(snapshot.channelC)
        sequencerGates = Array(snapshot.gates.prefix(12)) + Array(repeating: true, count: max(0, 12 - snapshot.gates.count))
        syncSequencerClockPattern()
        if tempoChanged && sequencerRunning { startSequencerClock() }
    }

    /// Copy the pattern the UI shows into the clock's own copy. Main thread.
    private func syncSequencerClockPattern() {
        sequencerLock.lock()
        clock.tempo = sequencerTempo
        clock.baseNote = sequencerBaseNote
        clock.channelA = sequencerChannelA
        clock.channelB = sequencerChannelB
        clock.channelC = sequencerChannelC
        clock.gates = sequencerGates
        clockPatternRevision &+= 1      // the plug-in's host-synced clock copies it from here
        sequencerLock.unlock()
    }

    private func startSequencerClock() {
        sequencerTimer?.cancel()
        syncSequencerClockPattern()
        // HOST SYNC (plug-in): the DAW is the clock; renderForHost steps the pattern.
        if isPlugin && hostSync { sequencerTimer = nil; return }
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: sequencerQueue)
        let stepDuration = 60.0 / min(max(sequencerTempo, 30), 300) / 4.0
        timer.schedule(deadline: .now(), repeating: stepDuration, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.advanceSequencerStep(stepDuration: stepDuration) }
        sequencerTimer = timer
        timer.resume()
    }

    /// Runs on the sequencer queue, once per step.
    private func advanceSequencerStep(stepDuration: Double) {
        sequencerLock.lock()
        guard clock.running else { sequencerLock.unlock(); return }
        let step = clock.nextStep
        clock.nextStep = (step + 1) % 12
        let pitch = (clock.channelA[step] * 12.0).rounded()   // one octave down/up, in semitones
        let filter = clock.channelB[step]
        let motion = clock.channelC[step]
        let gateOn = clock.gates[step]
        let note = clock.baseNote
        let previous = clock.activeNote
        clock.activeNote = gateOn ? note : nil
        sequencerLock.unlock()

        // One change for the audio thread: the step's CV, the last step's note let go (real step
        // sequencers retrigger the gate) and this step's note struck, all in the same block.
        if gateOn && !engine.isRunning { startAudioAfterNote() }
        publishActiveNotes(playState.sequencerStep(pitch: pitch, filter: filter, motion: motion,
                                                   release: previous, press: gateOn ? note : nil, velocity: 108))
        if gateOn {
            sequencerQueue.asyncAfter(deadline: .now() + stepDuration * 0.58) { [weak self] in
                guard let self else { return }
                self.sequencerLock.lock()
                let stillMine = self.clock.running && self.clock.activeNote == note
                if stillMine { self.clock.activeNote = nil }
                self.sequencerLock.unlock()
                if stillMine { self.noteOff(note) }
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self, self.sequencerRunning else { return }
            self.playhead.set(step)
        }
    }

    // MARK: - Microtuning

    func setTuningCent(noteClass: Int, cents: Double) {
        guard tuningCents.indices.contains(noteClass) else { return }
        tuningCents[noteClass] = min(max(cents, -100), 100)
        microtuningEnabled = tuningCents.contains { abs($0) > 0.0001 }
        tuningName = microtuningEnabled ? "LOCAL 12-NOTE TABLE" : "12-TET"
        syncTuningToVoices()
    }

    func resetTuning() {
        tuningCents = Array(repeating: 0, count: 12)
        microtuningEnabled = false
        tuningName = "12-TET"
        syncTuningToVoices()
    }

    func loadJustIntonation() {
        // C-based 5-limit major reference, expressed as deviations from 12-TET.
        tuningCents = [0, 11.73, 3.91, 15.64, -13.69, -1.96, -9.78, 1.96, 13.69, -15.64, 17.60, -11.73]
        microtuningEnabled = true
        tuningName = "JUST / C"
        syncTuningToVoices()
    }

    private func syncTuningToVoices() {
        playState.setTuning(tuningCents, enabled: microtuningEnabled)
    }

    /// PANIC button, app going to the background, phone call: stop the sequencer, then silence everything.
    func panic() {
        if sequencerRunning { setSequencerRunning(false) }
        allNotesOff()
    }

    /// Let go of every held and sustained note (they release normally, nothing is muted).
    /// Used when a MIDI keyboard is unplugged, so none of its notes can hang.
    func releaseHeldNotes() {
        playState.releaseAll(mute: false)
        publishActiveNotes([])
    }

    func allNotesOff() {
        playState.releaseAll(mute: true)
        publishActiveNotes([])
    }

    // MARK: - Render (realtime audio thread)
    //
    // Called by iOS every few milliseconds. Rules: no waiting on locks, no allocation,
    // no Swift objects created, no @Published reads, no printing.

    private func render(_ frameCount: AVAudioFrameCount, _ outputData: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(outputData)
        let frames = Int(frameCount)
        guard frames > 0, frames <= Self.maxRenderFrames, let firstData = buffers.first?.mData else {
            Self.clear(outputData, frameCount)
            return noErr
        }
        let primary = firstData.assumingMemoryBound(to: Float.self)
        let secondary: UnsafeMutablePointer<Float>? = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
        renderFrames(frames, primary: primary, secondary: secondary)

        let byteCount = frames * MemoryLayout<Float>.size
        if buffers.count > 2 {
            for channel in 2..<buffers.count {
                guard let data = buffers[channel].mData else { continue }
                memcpy(data, firstData, byteCount)
            }
        }
        if secondary == nil && buffers.count > 1, let data = buffers[1].mData {
            memcpy(data, firstData, byteCount)
        }
        return noErr
    }

    /// One block of sound into `primary` (left) and `secondary` (right). Audio thread. The
    /// standalone app's render callback calls it once per block; a plug-in host calls it through
    /// `renderForHost`, once per stretch between two of the host's MIDI events, so every note
    /// lands on its exact sample.
    private func renderFrames(_ frames: Int, primary: UnsafeMutablePointer<Float>, secondary: UnsafeMutablePointer<Float>?) {
        // 1. Pick up new parameters / cables without ever waiting on the UI thread.
        if parameterLock.tryLock() {
            if parameterRevision != latestParameterRevision {
                let count = min(parameters.count, renderSnapshot.count)
                for index in 0..<count { renderSnapshot[index] = parameters[index] }
                latestParameterRevision = parameterRevision
            }
            if routingRevision != latestRoutingRevision {
                renderGraph.copyValues(from: routing)
                latestFlags = routingFlags
                latestRoutingRevision = routingRevision
            }
            latestBulkRevision = bulkRevision
            parameterLock.unlock()
        }
        // Plug-in: automation from the host overrides those knobs until the screen has caught up.
        if hosting == .plugin { applyHostAutomationToSnapshot() }
        // MOD AMOUNT knobs set each cord's depth (host automation included).
        let modAmountsChanged = renderGraph.applyModAmounts(renderSnapshot)

        let monitor = monitorGainForMeter
        let followGateOn = renderSnapshot[MS26ParamID.followGateOn.rawValue] > 0.5
        let extInOn = renderSnapshot[MS26ParamID.extLevel.rawValue] > 0.0001
        let initialGainOn = renderSnapshot[MS26ParamID.initialGain.rawValue] > 0.0001
        let parametersChanged = latestParameterRevision != renderedParameterRevision || snapshotEditedByHost
        let routingChanged = latestRoutingRevision != renderedRoutingRevision || modAmountsChanged
        let bulkChanged = latestBulkRevision != renderedBulkRevision
        let newFlags = latestFlags
        // FOLLOW runs when something uses it: a cord from EXT IN or FOLLOW, the GATE switch, or
        // the EXT IN knob. It listens to the synth itself (see MS26Voice).
        let espNeeded = followGateOn || newFlags.espPatched || extInOn

        // 2. Keys, pedal, wheels: the player's latest state (only ever *tried*, never waited for).
        voiceBank.follow(playState, parameters: renderSnapshot, routing: renderGraph, flags: newFlags, espNeeded: espNeeded)

        // 3. A silent voice with no key down is skipped completely, unless a cord or setting
        //    could make it sound by itself (drone, trigger cords).
        if !voiceBank.needsRendering(initialGainOn: initialGainOn, flags: newFlags) {
            // Still pass new settings on, so the next note starts with them.
            if parametersChanged || routingChanged {
                voiceBank.prepareIdle(parameters: parametersChanged ? renderSnapshot : nil,
                                      routing: routingChanged ? renderGraph : nil,
                                      flags: newFlags, espNeeded: espNeeded)
                voiceFlags = newFlags
                renderedParameterRevision = latestParameterRevision
                renderedRoutingRevision = latestRoutingRevision
                snapshotEditedByHost = false
            }
            renderedBulkRevision = latestBulkRevision
            outputGain = voiceBank.outputGainTarget
            memset(primary, 0, frames * MemoryLayout<Float>.size)
            if let secondary { memset(secondary, 0, frames * MemoryLayout<Float>.size) }
            meter.write(left: 0, right: 0)
            return
        }

        memset(mixLeft, 0, frames * MemoryLayout<Double>.size)
        memset(mixRight, 0, frames * MemoryLayout<Double>.size)

        // 4. A preset or cable swap while sound is playing: finish a short fade on the old
        //    sound, swap, then fade the new sound in. No step in the waveform, no click.
        let fade = (bulkChanged && frames >= 32) ? min(96, frames / 2) : 0
        if fade > 0 {
            voiceBank.render(start: 0, end: fade, panPatched: voiceFlags.panPatched,
                             left: mixLeft, right: mixRight)
        }
        voiceBank.prepareVoices(parameters: parametersChanged ? renderSnapshot : nil,
                                routing: routingChanged ? renderGraph : nil,
                                flags: newFlags, espNeeded: espNeeded)
        voiceFlags = newFlags
        renderedParameterRevision = latestParameterRevision
        renderedRoutingRevision = latestRoutingRevision
        renderedBulkRevision = latestBulkRevision
        snapshotEditedByHost = false
        voiceBank.render(start: fade, end: frames, panPatched: voiceFlags.panPatched,
                         left: mixLeft, right: mixRight)
        if espNeeded {
            let heard = voiceBank.takeFollowInputPeak()
            meter.writeInput(Float(heard < 1 ? heard : 1))
            meter.writeFollow(Float(voiceBank.followLevel))
        }

        // 5. Mix down to the hardware buffers. The level glides to its target (more voices, a
        //    little quieter each), so a note starting or ending never steps the others' volume.
        let muted = voiceBank.muted
        let target = voiceBank.outputGainTarget
        let glide = outputGainGlide
        var gain = outputGain
        // Plug-in: the monitor level is applied here (the standalone app sets it on iOS's mixer instead).
        let hostVolume = hosting == .plugin ? Double(monitor) : 1.0
        var peakL: Float = 0
        var peakR: Float = 0
        let fadeD = Double(max(1, fade))
        var frame = 0
        while frame < frames {
            gain += (target - gain) * glide
            var g = muted ? 0.0 : gain * hostVolume
            if fade > 0 {
                if frame < fade { g *= Double(fade - frame) / fadeD }
                else if frame < fade * 2 { g *= Double(frame - fade) / fadeD }
            }
            let fl = Float(Self.softKnee(mixLeft[frame] * g))
            let fr = Float(Self.softKnee(mixRight[frame] * g))
            primary[frame] = fl
            secondary?[frame] = fr
            if fl > peakL { peakL = fl } else if -fl > peakL { peakL = -fl }
            if fr > peakR { peakR = fr } else if -fr > peakR { peakR = -fr }
            frame += 1
        }
        outputGain = gain

        // OUTPUT meter shows what actually leaves the instrument (after the monitor level).
        let meterScale: Float = hosting == .plugin ? 1 : monitor
        meter.write(left: peakL * meterScale, right: peakR * meterScale)
    }

    /// The output's ceiling: unchanged up to 0.9, then rounded off toward 1 (never past it), so
    /// a hard-played patch at OUTPUT 10 never clips with a hard edge.
    @inline(__always)
    static func softKnee(_ x: Double) -> Double {
        let size = x < 0 ? -x : x
        guard size > 0.9 else { return x }
        let over = (size - 0.9) * 10
        let e = exp(-2 * over)
        let rounded = 0.9 + 0.1 * (1 - e) / (1 + e)
        return x < 0 ? -rounded : rounded
    }

    private static func clear(_ outputData: UnsafeMutablePointer<AudioBufferList>, _ frameCount: AVAudioFrameCount) {
        let bytes = Int(frameCount) * MemoryLayout<Float>.size
        for buffer in UnsafeMutableAudioBufferListPointer(outputData) {
            guard let data = buffer.mData else { continue }
            memset(data, 0, bytes)
        }
    }

    // MARK: - Plug-in (AUv3)
    //
    // Inside a plug-in host the host owns the audio. MS26AudioUnit (in the
    // AUv3 folder, built on GitHub; Swift Playgrounds can't build plug-ins) calls `renderForHost`
    // on the host's audio thread with that buffer's MIDI and automation. The rules are the same
    // as the app's render callback: never wait, never allocate. What the screen has to show
    // (knobs moved by automation, the sequencer step, knob CCs for MIDI LEARN) is left in
    // preallocated memory and picked up 30 times a second on the main thread (pluginSyncTick).
    //
    // HOST SYNC (the rail key in the plug-in): lit, RUN arms the sequencer and it plays while the
    // DAW plays, locked to the DAW's tempo and beat (sample-accurate, 16th-note steps). Unlit, it
    // runs on its own TEMPO with RUN / STOP, exactly like the app.

    /// The sequencer follows the DAW (plug-in only). Saved with the project.
    @Published private(set) var hostSync = true

    /// Plug-in: a knob or switch you moved, for the host (it shows it and can record it).
    var onParameterChangedForHost: ((Int, Float) -> Void)?
    /// Plug-in: a whole new patch is on the panel (preset, undo): every value may have changed.
    var onPatchReplacedForHost: (() -> Void)?
    /// Plug-in: a MIDI message from the host's track that isn't a note (knob CCs, MIDI LEARN).
    var hostMessageHandler: ((UInt8, UInt8, UInt8) -> Void)?

    /// True while a value from the host is being written, so it isn't sent back to the host.
    private var applyingHostValue = false
    /// The audio thread put automation into `renderSnapshot` this block.
    private var snapshotEditedByHost = false
    private let plugin = MS26PluginScratch(parameterCount: MS26ParamID.totalParameterCount)
    private var pluginSyncTimer: Timer?

    // What a host may automate: every knob and switch on the faceplate, and OUTPUT. Selectors
    // (WAVE, OCTAVE, the switches) are numbered positions for the host: 0, 1, 2...
    static let hostParameterSpecs: [PanelKnobSpec] = MS26MIDILearn.controls.values.sorted { $0.parameter < $1.parameter }
    private static let hostAutomatableIndices: [Int] = hostParameterSpecs.map(\.parameter)
    private static let hostChoices: [[Float]] = {
        var table = Array(repeating: [Float](), count: MS26ParamID.totalParameterCount)
        for spec in hostParameterSpecs { if let values = spec.values { table[spec.parameter] = values.map { Float($0) } } }
        return table
    }()
    private static let hostLimits: [ClosedRange<Float>?] = {
        var table = Array(repeating: ClosedRange<Float>?.none, count: MS26ParamID.totalParameterCount)
        for spec in hostParameterSpecs { table[spec.parameter] = Float(spec.minimum)...Float(spec.maximum) }
        return table
    }()

    /// The engine value for a host value (any thread, no allocation).
    static func engineValue(_ index: Int, fromHost value: AUValue) -> Float? {
        guard index >= 0, index < MS26ParamID.totalParameterCount, let limits = hostLimits[index], value.isFinite else { return nil }
        let choices = hostChoices[index]
        if !choices.isEmpty {
            let position = Int(value.rounded())
            return choices[position < 0 ? 0 : (position >= choices.count ? choices.count - 1 : position)]
        }
        return value < limits.lowerBound ? limits.lowerBound : (value > limits.upperBound ? limits.upperBound : value)
    }

    /// The host value for an engine value.
    static func hostValue(_ index: Int, fromEngine value: Float) -> AUValue {
        guard index >= 0, index < MS26ParamID.totalParameterCount else { return value }
        let choices = hostChoices[index]
        guard !choices.isEmpty else { return value }
        var best = 0
        for position in choices.indices where abs(choices[position] - value) < abs(choices[best] - value) { best = position }
        return AUValue(best)
    }

    // MARK: Plug-in, main thread

    /// The host is about to render (AUAudioUnit.allocateRenderResources).
    func prepareForHost(sampleRate rate: Double, musicalContext: AUHostMusicalContextBlock?,
                        transportState: AUHostTransportStateBlock?) {
        // Build the lookup tables now, so the audio thread never has to.
        _ = Self.hostChoices.count
        _ = Self.hostLimits.count
        _ = Self.hostAutomatableIndices.count
        let safeRate = rate > 1000 ? rate : 48_000
        sampleRate = safeRate
        plugin.sampleRate = safeRate
        plugin.musicalContext = musicalContext
        plugin.transportState = transportState
        plugin.hostSync = hostSync
        plugin.armed = sequencerRunning && hostSync
        outputGainGlide = 1.0 - exp(-1.0 / (0.015 * safeRate))
        playState.change { $0.sampleRate = safeRate }
        syncSequencerClockPattern()
        let apply = { [weak self] in
            guard let self else { return }
            self.isRunning = true
            self.statusText = "PLUG-IN · \(Int(safeRate)) Hz"
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    /// The host stopped rendering (AUAudioUnit.deallocateRenderResources).
    func hostStoppedRendering() {
        plugin.musicalContext = nil
        plugin.transportState = nil
        let apply = { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.statusText = "PLUG-IN"
            self.releaseHeldNotes()
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    /// A value the host set (its own controls, or a project being opened). Any thread.
    func setParameterFromHost(_ index: Int, hostValue: AUValue) {
        guard let value = Self.engineValue(index, fromHost: hostValue) else { return }
        let apply = { [weak self] in
            guard let self, let id = MS26ParamID(rawValue: index) else { return }
            self.parameterLock.lock()
            let current = self.parameters[index]
            self.parameterLock.unlock()
            guard current != value else { return }
            self.cancelGlide(id)
            self.applyingHostValue = true
            self.writeParameter(index, value, recordUndo: false)
            self.applyingHostValue = false
        }
        if Thread.isMainThread { apply() } else { DispatchQueue.main.async(execute: apply) }
    }

    /// The value the host shows for a parameter. Any thread except the audio thread.
    func parameterValueForHost(_ index: Int) -> AUValue {
        guard index >= 0, index < MS26ParamID.totalParameterCount else { return 0 }
        parameterLock.lock()
        let value = parameters[index]
        parameterLock.unlock()
        return Self.hostValue(index, fromEngine: value)
    }

    /// The HOST SYNC key. Switching keeps the sequencer running (or stopped) as it was.
    func setHostSync(_ on: Bool) {
        guard isPlugin, on != hostSync else { return }
        let wasRunning = sequencerRunning
        if wasRunning { setSequencerRunning(false) }
        hostSync = on
        plugin.hostSync = on
        if wasRunning { setSequencerRunning(true) }
    }

    /// HOST SYNC steps played so far (sound check only).
    var hostSequencerStepsPlayed: Int { plugin.stepsFired }

    private func setPluginSequencerArmed(_ armed: Bool) {
        sequencerTimer?.cancel()
        sequencerTimer = nil
        plugin.armed = armed
        meter.wake()
    }

    /// Everything a project needs to bring this instance back exactly (AUAudioUnit.fullState).
    struct PluginState: Codable {
        var values: [Float]
        var initialValues: [Float]
        var cables: [PanelCable]
        var sequencer: MS26SequencerSnapshot
        var presetID: UUID?
        var presetName: String
        var polyphonic: Bool
        var hostSync: Bool
        var sequencerRunning: Bool
    }

    /// Main thread.
    func pluginStateData() -> Data? {
        let patch = capturePatchState()
        let state = PluginState(values: patch.values, initialValues: patch.initialValues, cables: patch.cables,
                                sequencer: patch.sequencer, presetID: patchIdentity.id, presetName: patchIdentity.name,
                                polyphonic: isPolyphonic, hostSync: hostSync, sequencerRunning: sequencerRunning)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(state)
    }

    /// Main thread. Returns false if the data isn't an MS26 state.
    @discardableResult
    func restorePluginState(_ data: Data) -> Bool {
        guard let state = try? JSONDecoder().decode(PluginState.self, from: data),
              PresetStore.acceptedValueCounts.contains(state.values.count) else { return false }
        if sequencerRunning { setSequencerRunning(false) }
        applyPresetValues(state.values, cables: state.cables)
        if state.initialValues.count == MS26ParamID.totalParameterCount {
            parameterLock.lock()
            presetInitialValues = state.initialValues
            parameterLock.unlock()
        }
        applySequencerSnapshot(state.sequencer)
        if state.polyphonic != isPolyphonic { setPolyphonic(state.polyphonic) }
        if state.hostSync != hostSync { setHostSync(state.hostSync) }
        if state.sequencerRunning { setSequencerRunning(true) }
        setPatchIdentity(id: state.presetID, name: state.presetName)
        onPatchIdentityRestored?(state.presetID, state.presetName)
        history.markClean()
        return true
    }

    private func startPluginSync() {
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in self?.pluginSyncTick() }
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        pluginSyncTimer = timer
    }

    /// 30 times a second on the main thread: show what the audio thread did.
    private func pluginSyncTick() {
        let scratch = plugin
        // 1. Knobs the host automated move on screen (and stay put in the engine's own list).
        applyingHostValue = true
        for index in Self.hostAutomatableIndices {
            let sequence = scratch.automationSequence[index]
            guard sequence != scratch.syncedSequence[index] else { continue }
            writeParameter(index, scratch.automationValue[index], recordUndo: false)
            scratch.syncedSequence[index] = sequence
        }
        applyingHostValue = false
        // 2. Knob CCs from the host's MIDI track: MIDI LEARN and the built-in CC layout.
        if scratch.mailboxCount > 0 {
            scratch.mailboxLock.lock()
            let count = scratch.mailboxCount
            var messages: [UInt32] = []
            messages.reserveCapacity(count)
            for index in 0..<count { messages.append(scratch.mailbox[index]) }
            scratch.mailboxCount = 0
            scratch.mailboxLock.unlock()
            for message in messages {
                hostMessageHandler?(UInt8(truncatingIfNeeded: message), UInt8(truncatingIfNeeded: message >> 8),
                                    UInt8(truncatingIfNeeded: message >> 16))
            }
        }
        // 3. The sequencer's step lamp.
        if scratch.playheadDirty {
            scratch.playheadDirty = false
            playhead.set(scratch.playheadStep)
        }
        // 4. Something sounded: wake the meters.
        if scratch.activity {
            scratch.activity = false
            meter.wake()
        }
    }

    // MARK: Plug-in, the host's audio thread

    /// The host's render call. `events` are this buffer's MIDI and automation, each with its
    /// sample time; the buffer is rendered in stretches between them so each lands on its sample.
    func renderForHost(frameCount: Int, output: UnsafeMutablePointer<AudioBufferList>,
                       sampleTime: Double, events: UnsafePointer<AURenderEvent>?) -> AUAudioUnitStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        guard frameCount > 0, let firstData = buffers.first?.mData else { return noErr }
        let started = DispatchTime.now().uptimeNanoseconds
        defer { plugin.renderNanos.pointee &+= DispatchTime.now().uptimeNanoseconds &- started }
        let left = firstData.assumingMemoryBound(to: Float.self)
        let right: UnsafeMutablePointer<Float>? = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
        let scratch = plugin

        // Messages a busy lock held back last time go first, so nothing overtakes them.
        if scratch.pendingCount > 0, playState.tryApplyHostMIDI(scratch.pending, count: scratch.pendingCount) {
            scratch.pendingCount = 0
        }
        if scratch.overflowCount > 0 { flushHostOverflow() }
        pullHostSequencerPattern()

        // The DAW's clock for this buffer (HOST SYNC, and LFO SYNC).
        let clock = readHostClock()
        let beatsPerSample = clock.tempo / 60 / scratch.sampleRate
        let sequencing = scratch.hostSync && scratch.armed && clock.playing && clock.samplesPerSixteenth > 1
        if !sequencing && (scratch.activeNote >= 0 || scratch.wasPlaying) { stopHostSequencer() }
        var nextSixteenth: Int64 = 0
        var nextStepOffset = Int.max
        if sequencing {
            let start = clock.sixteenthAtStart
            let first = Int64((start - 1e-9).rounded(.up))
            // Started, looped or jumped: pick up from the next 16th the DAW plays.
            if !scratch.wasPlaying || first <= scratch.lastFired - 1 || first > scratch.lastFired + 64 {
                scratch.lastFired = first - 1
            }
            nextSixteenth = scratch.lastFired + 1
            if scratch.sequencerResetRequested {
                scratch.sequencerResetRequested = false
                scratch.resetOffset = nextSixteenth
            }
            nextStepOffset = max(0, Int(((Double(nextSixteenth) - start) * clock.samplesPerSixteenth).rounded(.down)))
        }

        var event = events
        var cursor = 0
        while cursor < frameCount {
            while let current = event {
                if hostEventOffset(current, sampleTime: sampleTime, frameCount: frameCount) > cursor { break }
                handleHostEvent(current)
                event = current.pointee.head.next.map { UnsafePointer($0) }
            }
            while sequencing && nextStepOffset <= cursor {
                fireHostSequencerStep(nextSixteenth, samplesPerSixteenth: clock.samplesPerSixteenth)
                nextSixteenth += 1
                nextStepOffset = Int(((Double(nextSixteenth) - clock.sixteenthAtStart) * clock.samplesPerSixteenth).rounded(.down))
            }
            if scratch.activeNote >= 0 && scratch.noteOffIn <= 0 {
                if playState.tryRelease(UInt8(scratch.activeNote)) { scratch.activeNote = -1 }
            }

            var end = frameCount
            if let current = event { end = min(end, hostEventOffset(current, sampleTime: sampleTime, frameCount: frameCount)) }
            if sequencing { end = min(end, nextStepOffset) }
            if scratch.activeNote >= 0 && scratch.noteOffIn > 0 { end = min(end, cursor + scratch.noteOffIn) }
            end = min(end, cursor + Self.maxRenderFrames)
            if end <= cursor { end = cursor + 1 }
            let frames = end - cursor
            voiceBank.hostLFOTempo = clock.tempo
            voiceBank.hostLFOBeat = clock.playing ? clock.sixteenthAtStart / 4 + Double(cursor) * beatsPerSample : .nan
            renderFrames(frames, primary: left + cursor, secondary: right.map { $0 + cursor })
            if scratch.activeNote >= 0 { scratch.noteOffIn -= frames }
            cursor = end
        }
        while let current = event {      // anything stamped after this buffer
            handleHostEvent(current)
            event = current.pointee.head.next.map { UnsafePointer($0) }
        }
        scratch.wasPlaying = sequencing

        let byteCount = frameCount * MemoryLayout<Float>.size
        if buffers.count > 2 {
            for channel in 2..<buffers.count {
                guard let data = buffers[channel].mData else { continue }
                memcpy(data, firstData, byteCount)
            }
        }
        if right == nil && buffers.count > 1, let data = buffers[1].mData { memcpy(data, firstData, byteCount) }
        return noErr
    }

    @inline(__always)
    private func hostEventOffset(_ event: UnsafePointer<AURenderEvent>, sampleTime: Double, frameCount: Int) -> Int {
        let offset = event.pointee.head.eventSampleTime - AUEventSampleTime(sampleTime)
        return offset < 0 ? 0 : (offset >= AUEventSampleTime(frameCount) ? frameCount - 1 : Int(offset))
    }

    private func handleHostEvent(_ event: UnsafePointer<AURenderEvent>) {
        switch event.pointee.head.eventType {
        case .MIDI:
            let midi = event.pointee.MIDI
            guard midi.length > 0 else { return }
            hostMIDI(midi.data.0, midi.length > 1 ? midi.data.1 : 0, midi.length > 2 ? midi.data.2 : 0)
        case .parameter, .parameterRamp:
            let change = event.pointee.parameter
            applyHostAutomation(Int(change.parameterAddress), hostValue: change.value)
        default:
            break
        }
    }

    private func hostMIDI(_ status: UInt8, _ data1: UInt8, _ data2: UInt8) {
        guard status >= 0x80 && status < 0xF0 else { return }
        let message = UInt32(status) | (UInt32(data1 & 0x7F) << 8) | (UInt32(data2 & 0x7F) << 16)
        let kind = status & 0xF0
        let scratch = plugin
        // Notes, pitch bend and the sustain pedal are played right here, on their sample.
        if kind == 0x80 || kind == 0x90 || kind == 0xE0 || (kind == 0xB0 && data1 == 64) {
            scratch.activity = true
            if scratch.pendingCount == 0 {
                var single = message
                if playState.tryApplyHostMIDI(&single, count: 1) { return }
            }
            if scratch.pendingCount < MS26PluginScratch.messageCapacity {
                scratch.pending[scratch.pendingCount] = message
                scratch.pendingCount += 1
            }
            return
        }
        // Everything else goes to the main thread, the same way a MIDI keyboard's knobs do.
        if scratch.overflowCount == 0 && scratch.mailboxLock.tryLock() {
            if scratch.mailboxCount < MS26PluginScratch.messageCapacity {
                scratch.mailbox[scratch.mailboxCount] = message
                scratch.mailboxCount += 1
            }
            scratch.mailboxLock.unlock()
        } else if scratch.overflowCount < MS26PluginScratch.overflowCapacity {
            scratch.overflow[scratch.overflowCount] = message
            scratch.overflowCount += 1
        }
    }

    private func flushHostOverflow() {
        let scratch = plugin
        guard scratch.mailboxLock.tryLock() else { return }
        var index = 0
        while index < scratch.overflowCount && scratch.mailboxCount < MS26PluginScratch.messageCapacity {
            scratch.mailbox[scratch.mailboxCount] = scratch.overflow[index]
            scratch.mailboxCount += 1
            index += 1
        }
        scratch.overflowCount = 0
        scratch.mailboxLock.unlock()
    }

    private func applyHostAutomation(_ index: Int, hostValue: AUValue) {
        guard let value = Self.engineValue(index, fromHost: hostValue) else { return }
        let scratch = plugin
        scratch.automationValue[index] = value
        scratch.automationSequence[index] &+= 1
        if renderSnapshot[index] != value {
            renderSnapshot[index] = value
            snapshotEditedByHost = true
        }
    }

    /// Automation the screen hasn't caught up with yet wins over the engine's own copy.
    private func applyHostAutomationToSnapshot() {
        let scratch = plugin
        let indices = Self.hostAutomatableIndices
        var position = 0
        while position < indices.count {
            let index = indices[position]
            if scratch.automationSequence[index] != scratch.syncedSequence[index] && renderSnapshot[index] != scratch.automationValue[index] {
                renderSnapshot[index] = scratch.automationValue[index]
                snapshotEditedByHost = true
            }
            position += 1
        }
    }

    private struct HostClock {
        var playing = false
        /// The DAW's tempo (0 when it gives none).
        var tempo = 0.0
        /// Where the buffer starts, in 16th notes from the start of the song.
        var sixteenthAtStart = 0.0
        var samplesPerSixteenth = 0.0
    }

    private func readHostClock() -> HostClock {
        let scratch = plugin
        guard let context = scratch.musicalContext else { return HostClock() }
        var tempo = 120.0
        var beatsPerBar = 4.0
        var beatUnit = 4
        var beat = 0.0
        var samplesToNextBeat = 0
        var barStart = 0.0
        guard context(&tempo, &beatsPerBar, &beatUnit, &beat, &samplesToNextBeat, &barStart), tempo > 1 else { return HostClock() }
        var moving = false
        if let transport = scratch.transportState {
            var flags = AUHostTransportStateFlags()
            var position = 0.0
            var cycleStart = 0.0
            var cycleEnd = 0.0
            if transport(&flags, &position, &cycleStart, &cycleEnd) { moving = flags.contains(.moving) }
        }
        return HostClock(playing: moving, tempo: tempo, sixteenthAtStart: beat * 4, samplesPerSixteenth: scratch.sampleRate * 60 / tempo / 4)
    }

    private func pullHostSequencerPattern() {
        let scratch = plugin
        guard sequencerLock.tryLock() else { return }
        if clockPatternRevision != scratch.patternRevision {
            var step = 0
            while step < 12 {
                scratch.stepA[step] = clock.channelA[step]
                scratch.stepB[step] = clock.channelB[step]
                scratch.stepC[step] = clock.channelC[step]
                scratch.gates[step] = clock.gates[step]
                step += 1
            }
            scratch.baseNote = clock.baseNote
            scratch.patternRevision = clockPatternRevision
        }
        sequencerLock.unlock()
    }

    private func fireHostSequencerStep(_ sixteenth: Int64, samplesPerSixteenth: Double) {
        let scratch = plugin
        let step = Int(((sixteenth - scratch.resetOffset) % 12 + 12) % 12)
        let gateOn = scratch.gates[step]
        let note = scratch.baseNote
        let previous: UInt8? = scratch.activeNote >= 0 ? UInt8(scratch.activeNote) : nil
        let pitch = (scratch.stepA[step] * 12.0).rounded()
        if playState.trySequencerStep(pitch: pitch, filter: scratch.stepB[step], motion: scratch.stepC[step],
                                      release: previous, press: gateOn ? note : nil, velocity: 108) {
            scratch.activeNote = gateOn ? Int(note) : -1
            scratch.noteOffIn = max(1, Int(samplesPerSixteenth * 0.58))
        }
        scratch.lastFired = sixteenth
        scratch.stepsFired &+= 1
        scratch.playheadStep = step
        scratch.playheadDirty = true
        scratch.activity = true
    }

    private func stopHostSequencer() {
        let scratch = plugin
        let previous: UInt8? = scratch.activeNote >= 0 ? UInt8(scratch.activeNote) : nil
        guard playState.trySequencerStep(pitch: 0, filter: 0, motion: 0, release: previous, press: nil, velocity: 0) else { return }
        scratch.activeNote = -1
        scratch.wasPlaying = false
    }
}

/// Memory the plug-in's audio thread works in, allocated once (see "Plug-in (AUv3)").
final class MS26PluginScratch {
    static let messageCapacity = 1024
    static let overflowCapacity = 256

    // Host notes a busy lock held back, in order (audio thread only).
    let pending = UnsafeMutablePointer<UInt32>.allocate(capacity: messageCapacity)
    var pendingCount = 0
    // Other MIDI for the main thread, under mailboxLock; overflow when that lock was busy.
    let mailboxLock = MS26UnfairLock()
    let mailbox = UnsafeMutablePointer<UInt32>.allocate(capacity: messageCapacity)
    var mailboxCount = 0
    let overflow = UnsafeMutablePointer<UInt32>.allocate(capacity: overflowCapacity)
    var overflowCount = 0
    // Automation: the audio thread writes a value and bumps its sequence; the main thread shows
    // it and copies the sequence into syncedSequence.
    let automationValue: UnsafeMutablePointer<Float>
    let automationSequence: UnsafeMutablePointer<UInt32>
    let syncedSequence: UnsafeMutablePointer<UInt32>
    // The sequencer pattern, copied from the engine (audio thread only).
    let stepA = UnsafeMutablePointer<Double>.allocate(capacity: 12)
    let stepB = UnsafeMutablePointer<Double>.allocate(capacity: 12)
    let stepC = UnsafeMutablePointer<Double>.allocate(capacity: 12)
    let gates = UnsafeMutablePointer<Bool>.allocate(capacity: 12)
    var baseNote: UInt8 = 48
    var patternRevision: UInt64 = .max
    // HOST SYNC state.
    var hostSync = true
    var armed = false
    var sequencerResetRequested = false
    var resetOffset: Int64 = 0
    var lastFired: Int64 = 0
    var activeNote = -1
    var noteOffIn = 0
    var wasPlaying = false
    var playheadStep = 0
    var playheadDirty = false
    var activity = false
    /// Steps played by HOST SYNC so far (the sound check counts them).
    var stepsFired = 0
    // The host.
    var sampleRate = 48_000.0
    var musicalContext: AUHostMusicalContextBlock?
    var transportState: AUHostTransportStateBlock?
    /// Nanoseconds the audio thread spent in `renderForHost` (written there, read by the CPU readout).
    let renderNanos = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)

    init(parameterCount: Int) {
        pending.initialize(repeating: 0, count: Self.messageCapacity)
        mailbox.initialize(repeating: 0, count: Self.messageCapacity)
        overflow.initialize(repeating: 0, count: Self.overflowCapacity)
        automationValue = .allocate(capacity: parameterCount)
        automationValue.initialize(repeating: 0, count: parameterCount)
        automationSequence = .allocate(capacity: parameterCount)
        automationSequence.initialize(repeating: 0, count: parameterCount)
        syncedSequence = .allocate(capacity: parameterCount)
        syncedSequence.initialize(repeating: 0, count: parameterCount)
        stepA.initialize(repeating: 0, count: 12)
        stepB.initialize(repeating: 0, count: 12)
        stepC.initialize(repeating: 0, count: 12)
        gates.initialize(repeating: true, count: 12)
        renderNanos.initialize(to: 0)
    }

    func deallocate() {
        pending.deallocate()
        mailbox.deallocate()
        overflow.deallocate()
        automationValue.deallocate()
        automationSequence.deallocate()
        syncedSequence.deallocate()
        stepA.deallocate()
        stepB.deallocate()
        stepC.deallocate()
        gates.deallocate()
        renderNanos.deallocate()
    }
}
