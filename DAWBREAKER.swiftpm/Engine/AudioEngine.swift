// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Atomics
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
    /// 32 frames is 0.7 ms at 48 kHz; an iPad or interface that can't go that low runs at its
    /// smallest, and the top bar shows the size it really runs (requested / actual).
    static let bufferFrameChoices = IOBufferPreference.choices
    /// v2: everyone starts again at 128 (user: "app needs to run ultra low latency at 128"),
    /// whatever was saved before; a later choice in Settings is kept.
    private static let bufferFramesKey = "DAWBREAKER.BufferFrames.v2"
    /// 128 frames (2.7 ms at 48 kHz) on every build. Swift Playgrounds debug builds run the DSP
    /// slower than Release; the DSP meter shows when that's too much.
    static let defaultBufferFrames: Int = IOBufferPreference.defaultFrames

    /// Made again only after iOS resets its media services (the old engine is dead then).
    private var avEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var observers: [NSObjectProtocol] = []
    /// The configuration-change observer belongs to one AVAudioEngine (made again with it).
    private var engineConfigObserver: NSObjectProtocol?
    /// Device hot-plug: bursts of notifications become one pass (Engine/DeviceRoute.swift).
    private var deviceGate = DeviceChangeGate()
    private var deviceRetries = 0
    /// iOS reset its media services: the next device pass makes a new engine.
    private var mediaResetPending = false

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
    /// The self-test reads the transport after an offline render (no audio device running).
    var transportPositionForTests: Int64 { positionFrames }
    private var tempo: Double = 120
    private var beatsPerBar = 4
    private var loopEnabled = false
    private var loopStartFrames: Int64 = 0
    private var loopEndFrames: Int64 = 0
    /// The Song End marker (Model/SongEnd.swift): where playback stops, in beats and in frames at
    /// the current tempo (0 = none). Track renders (Freeze, Bounce in Place) play past it.
    private var songEndBeats: Double = 0
    private var songEndFrames: Int64 = 0
    private var songEndStops = true
    private var monitorLevel = SmoothedValue(0.9)
    /// Audio thread. The master's MONO check (live output only; offline renders stay stereo).
    private var monoMonitor = false
    /// Listening-only translation. Never enters the project graph or renderOffline.
    private let spacesMonitor = SpacesMonitor()
    /// Main-thread deduplication: unrelated Settings edits do not restart a scene crossfade.
    private var spacesLastSettings: SpacesSettings?
    private var spacesLastRate = 0.0
    private var spacesLastOutputUID: String?

    // Telemetry publish (guarded by telemetryLock).
    private let telemetryLock = RealtimeLock()
    private(set) var publishedChannels: [UUID: ChannelTelemetry] = [:]   // main-thread copy
    private(set) var publishedModules: [UUID: ModuleTelemetry] = [:]
    private(set) var publishedTransport = TransportTelemetry()
    /// Main-thread identities of the graph the screen should display.
    private(set) var telemetryIdentity = TelemetryIdentity()
    /// Main thread: lanes being written right now (TOUCH, LATCH, WRITE): left out of the plans
    /// so the control's own value sounds, not the lane under it.
    var suspendedAutomation: Set<AutomationPassKey> = []
    /// Main thread, every display frame after the telemetry is read: the session's automation
    /// writing follows the playhead from here.
    var displayTick: ((TransportTelemetry) -> Void)?
    private var stagingChannels: [ChannelTelemetry] = []    // audio thread fills, by snapshot index
    private var stagingModules: [ModuleTelemetry] = []
    private var stagingChannelIDs: [UUID] = []
    private var stagingModuleIDs: [UUID] = []
    private var stagingTransport = TransportTelemetry()
    private var stagingFresh = false
    private var stagingGeneration = 0

    /// Fixed project/DSP clock. Hardware I/O rates are converted at the device boundaries.
    private(set) var sampleRate: Double = 48000 { didSet { MasterScope.shared.sampleRate = sampleRate } }
    private(set) var health = EngineHealth()
    private var overruns = 0
    // DSP load: render time ÷ the buffer's duration, measured on the audio thread every
    // buffer (two clock reads, no locks). Whole-word fields the main thread reads ~1×/s.
    private var dspLoadAverage: Float = 0
    private var dspLoadPeak: Float = 0
    private var dspOverloads = 0
    /// The mix's work as one core would have it: the render time minus the time spent waiting
    /// for the other cores, plus the time those cores spent on tracks (Engine/RenderWorkers.swift).
    /// Equal to the load while one core renders. The multi-core switch decides on this, so the
    /// waiting it adds can never keep it on.
    private var dspWorkAverage: Float = 0
    /// The multi-core switch (Engine/DSPClock.swift): on and off by the mix's work on one core.
    private var spreadSwitch = SpreadSwitch()
    /// The clock (DSPClock) read on the main thread first, so the audio thread never initialises it.
    private let ticksToSeconds: Double = DSPClock.secondsPerTick

    // Plug-ins (main thread owns the dictionary; the audio thread only sees units through
    // the snapshot). `midiInput` feeds the per-block event buffer below.
    let ownsAudioDevice: Bool
    let midiInput: MIDIInput
    var pluginRegistry: PluginRegistry?
    /// Called on the main thread when an AUv3 finishes loading (or fails), so the session
    /// can re-apply the project and the faces can update.
    var pluginStateChanged: (() -> Void)?
    /// Main thread. A control on a plug-in's own face moved (built-in or AUv3): the slot's
    /// instance, the control's name and its value text. The session shows it in the control bar.
    var pluginParameterReadout: ((UUID, String, String) -> Void)?
    /// Main thread: a stock plug-in that keeps its state in the project was edited on its face
    /// (instance, new state, gesture phase, undo label, automatable parameters that moved).
    var stockStateEdited: ((UUID, Data, StockEditPhase, String, [(ParameterID, Double)]) -> Void)?
    /// A built-in instrument's face moved an extra output to another aux (BreaKing's pad Output):
    /// the session applies the project again so the graph follows.
    var stockOutputsRerouted: (() -> Void)?
    /// Main thread: a control on a stock face that keeps its own state moved by hand
    /// (instance, parameter), for Learn MIDI.
    var pluginControlTouched: ((UUID, ParameterID) -> Void)?
    /// The stock plug-ins whose face edits its track's notes (set by the session).
    var notesPageTypeIDs: Set<String> = []
    /// Main thread: an AUv3's parameters moved (instance, addresses; nil = look at all), so the
    /// host's own controls of it follow (Model/Session+PluginControls.swift).
    var pluginParametersMoved: ((UUID, Set<UInt64>?) -> Void)?
    var pluginParameterTreeChanged: ((UUID) -> Void)?
    /// Main thread: one control on an AUv3's own screen was touched or moved on its own
    /// (instance, address, report), for Learn MIDI and modulation picks.
    var pluginControlReported: ((UUID, UInt64, PluginGrab.Report) -> Void)?
    private var units: [UUID: AUv3Unit] = [:]
    /// Built-in stock plug-ins by slot instance (main thread owns the dictionary).
    private var stockInstances: [UUID: StockInstance] = [:]
    /// OPTICAL's SIDECHAIN BUS 1 / 2 for this project: control voltages shared between units, one
    /// render cycle behind (Engine/Kit/OpticalLink.swift). The audio thread starts a cycle before
    /// every rendered block, live or offline.
    private let opticalLink = OpticalLinkDomain()
    /// Each stereo-field slot's ring (STEREO SPREAD, FINISHER), kept while the slot is in the
    /// project, across its instance being made again.
    private var stereoFields: [UUID: StereoFieldRing] = [:]
    /// Plug-ins taken out of the graph while their slot stays in the song (Track Off, a freeze
    /// that unloads them, a deferred track): what they were set to when they went, so the next
    /// load and the next save carry it (`PluginHold`).
    private var held = PluginHold()
    /// The clock built-in instruments read (written on the audio thread before each render).
    let hostClock = HostClockBox()
    /// Imported audio, decoded at the engine's rate (main thread loads; snapshots hold buffers).
    let clips = AudioClipStore()
    /// Follow Tempo's stretched clips (Engine/FlexCache.swift).
    let flex = FlexCache()
    /// Clips played with the note edits made in TUNE's NOTES page (Engine/NoteTuneCache.swift).
    let noteTune = NoteTuneCache()
    /// Project Master Pitch sources use a cancellable immutable render, never a final-bus FX.
    let masterPitch = MasterPitchCache()
    /// Region transpose is absolute, independent of Master Pitch and done off the main/audio
    /// threads. Both renderers share the bounded worker; snapshot buffers are immutable.
    let regionTranspose = MasterPitchCache(style: .regionTranspose)
    var masterPitchPreparing: Bool {
        let active = lastAppliedProject.map { p in
            p.masterPitchSemitones != 0 || p.audioClips.contains { ($0.masterPitchBakedSemitones ?? 0) != 0 }
        } ?? false
        return (active && (flex.isRendering || noteTune.isRendering || regionTranspose.isRendering)) || masterPitch.isRendering
            || stockInstances.values.contains { ($0 as? QuickSamplerInstance)?.masterPitchPreparing == true }
    }

    /// Clip/mix export must never capture the raw preview while a transpose, warp, note
    /// edit or downstream Master Pitch print is still preparing.
    var clipRenderPreparing: Bool {
        regionTranspose.isRendering || flex.isRendering || noteTune.isRendering || masterPitchPreparing
    }
    func whenClipRenderReady(_ body: @escaping () -> Void) {
        guard clipRenderPreparing else { body(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.whenClipRenderReady(body) }
    }
    var masterPitchFailed: Bool {
        masterPitch.hasFailure || stockInstances.values.contains { ($0 as? QuickSamplerInstance)?.masterPitchFailed == true }
    }
    var clipRenderFailed: Bool { regionTranspose.hasFailure || masterPitchFailed }

    /// Keeps the next seconds of every playing clip file in memory (Engine/ClipMemory.swift).
    let prefetcher = ClipPrefetcher()
    /// Main thread: the buffer each audio region played in the last snapshot (stretched when it
    /// follows the tempo), so its waveform is drawn from what is heard.
    private(set) var regionPlayBuffers: [UUID: ClipBuffer] = [:]
    private var nextRegionPlayBuffers: [UUID: ClipBuffer] = [:]
    /// The samples a region plays: its stretch when ready, else its clip.
    func playBuffer(for region: Region) -> ClipBuffer? {
        if let b = regionPlayBuffers[region.id] { return b }
        return region.audioClipID.flatMap { clips.buffer(for: $0) }
    }

    /// Main thread, while a snapshot is built: the buffer an audio region plays. A clip with
    /// note edits (TUNE's NOTES page) plays its edited render; a region that follows the tempo
    /// gets its stretch of that from the cache (rendering it if needed; the clip itself, or its
    /// last render, plays meanwhile).
    private func regionBuffer(_ region: Region, track: Track, project: Project, applyMasterPitch: Bool) -> ClipBuffer? {
        guard let clipID = region.audioClipID, let original = clips.buffer(for: clipID) else { return nil }
        let clip = project.audioClips.first(where: { $0.id == clipID })
        var raw = original
        var tuned: NoteTuneDoc? = nil
        if region.kind == .audio, let doc = clip?.noteTune, doc.audible,
           let b = noteTune.buffer(for: NoteTuneKey(clipID: clipID, sampleRate: sampleRate, doc: doc), source: original) {
            raw = b.buffer
            tuned = b.doc       // the notes this render really has (the last one, while a newer edit renders)
        }
        // Keep the immutable source while a new print prepares; only the correct absolute
        // pitch becomes a Flex input when ready. Reset is a true identity (no worker job).
        // Two regions requesting different pitches cannot share the wrong print.
        var renderedTranspose = 0
        if region.kind == .audio {
            let semitones = min(24, max(-24, region.audioTransposeSemitones))
            if let b = regionTranspose.buffer(source: raw, semitones: semitones, sampleRate: sampleRate) {
                raw = b
                renderedTranspose = semitones
            }
        }

        if region.kind == .audio, region.followTempo, region.sourceTempo > 0, project.settings.flexMode.flexOn,
           let clip {
            let map = FlexTimeMap(sourceTempo: region.sourceTempo, markers: region.warpMarkers)
            let timeline = map.timeline(sourceFrames: raw.frames, sampleRate: sampleRate, projectTempo: project.tempo)
            if !timeline.isIdentity || region.stretchMode == .varispeed {
                // Two regions using the same source with different absolute region pitch
                // must not share a Flex print. Master Pitch itself comes after all warps.
                let key = FlexKey(clipID: clipID, mode: region.stretchMode, sampleRate: sampleRate, projectTempo: project.tempo,
                                  sourceTempo: map.sourceTempo, markers: map.markers, transients: clip.transients, tune: tuned,
                                  regionTranspose: renderedTranspose)
                let marks = (clip.transients ?? []).map { Int($0 * sampleRate) }
                if let stretched = flex.buffer(for: key, source: raw, timeline: timeline, transientFrames: marks) { raw = stretched }
                else { return raw }      // Wait for the final stretched source, then pitch it.
            }
        }
        let shift = applyMasterPitch ? project.masterPitchDelta(track, clip: clip) : 0
        return masterPitch.buffer(source: raw, semitones: shift, sampleRate: sampleRate) ?? raw
    }
    /// Main thread: the file a clip plays (the project's Audio folder, or a referenced file
    /// where it lives); nil = not reachable (offline, still being looked up): it stays silent.
    /// Set by the Session (Model/Session+SampleReference.swift).
    var clipFile: ((AudioClip) -> URL?)?
    /// One MIDI player per MIDI track (keyed by track ID), made on the main thread by `apply`
    /// and carried from snapshot to snapshot.
    private var players: [UUID: MidiTrackPlayer] = [:]
    /// Internal MIDI FX instances by slot instance ID (main thread makes them; snapshots hold them).
    private var midiProcessors: [UUID: MidiProcessor] = [:]
    private var liveMidiProcessors = Set<UUID>()
    private var previews: [UUID: PreviewSynth] = [:]
    // The DAW's metronome (Engine/Metronome.swift): Bar / Group / Beat / Division clicks while
    // playing, on the output pair Settings › Project › Metronome picks, after the master.
    private let metronome = MetronomeClick()
    /// Audio thread's copy of the metronome settings (arrives through the mailbox).
    private var metronomeConfig = MetronomeConfig()
    /// MIDI clock to other devices and apps (Engine/MIDIClock.swift).
    let midiClock: MIDIClockOutput
    /// Sync Mode › External MIDI Clock: incoming clock drives the transport.
    let clockFollower = MIDIClockFollower()
    /// Settings › App › Audio › Input Gain, linear (−30 … +30 dB); a whole word, so the audio
    /// thread reads it without a lock. `appliedInputGain` is the audio thread's own copy, ramped
    /// across one block to each new value so a moving slider never clicks.
    var softwareInputGain: Float = 1
    private var appliedInputGain: Float = 1
    /// Settings › App › Audio › General › Software Monitoring: audio tracks can hear their input.
    var softwareMonitoring = true

    // MARK: Input monitoring (Model/InputMonitoring.swift, Model/Session+Monitoring.swift)
    /// Main thread, from the display clock: the howl detector tripped (monitoring is muted).
    var feedbackDetected: (() -> Void)?
    /// Main thread. Feedback protection is holding monitoring (the speaker, or a howl): the
    /// session sets it; Low Latency Mode bypasses nothing while monitoring is held.
    var monitorHeld = false
    /// Multi-core rendering (Engine/RenderWorkers.swift): made with the audio device's node,
    /// before its first render, and kept for the engine's life. Settings › Audio › General ›
    /// Use All CPU Cores switches it (`useAllCores`); off, every track renders on the audio thread.
    private(set) var renderWorkers: RenderWorkers?
    /// Render-ahead (Engine/RenderAhead.swift): workers that render the tracks nobody is playing
    /// live a little ahead of the playhead, in bigger blocks. Made with `renderWorkers`; on with
    /// Use All CPU Cores. `aheadTracks` keeps each track's ahead buffer across graphs (main thread).
    private(set) var renderAhead: AheadRenderer?
    private var aheadTracks: [UUID: AheadTrack] = [:]
    private let multiCore = ManagedAtomic<Bool>(true)
    /// Audio thread. The other cores join in only when the mix needs them: a light session
    /// renders on the audio thread alone (waking worker threads every buffer for a few tracks
    /// costs more than it saves and adds jitter). `SpreadSwitch` (Engine/DSPClock.swift) turns
    /// them on and off by the mix's work on one core (`dspWorkAverage`).
    private var spreading: Bool { spreadSwitch.on }
    @inline(__always) private var spreadAcrossCores: Bool {
        guard multiCore.load(ordering: .relaxed), renderWorkers != nil else { spreadSwitch.reset(); return false }
        return spreadSwitch.on
    }
    /// Main thread: the mix is using the other cores right now (Settings › Engine shows it).
    var isSpreading: Bool { spreading }
    /// Main thread.
    var useAllCores: Bool {
        get { multiCore.load(ordering: .relaxed) }
        set { multiCore.store(newValue, ordering: .relaxed) }
    }
    /// Main thread. Settings › Audio › Low Latency Mode and its limit (ms).
    var lowLatencyMode = false
    /// Main thread: the keyboard destination used to build the live compensation and bypass path.
    /// The audio thread receives the same ID through `.midiTarget` in the mailbox.
    private(set) var liveMIDITarget: UUID? = nil
    @discardableResult func setLiveMIDITarget(_ id: UUID?) -> Bool {
        guard liveMIDITarget != id else { return false }
        liveMIDITarget = id
        return true
    }
    /// Main thread. Global FX bypass (the Tracks area's FX key, Model/GlobalFXBypass.swift): every
    /// Audio FX slot on every channel is out while it is on. The project's own bypasses are untouched.
    var globalFXBypass = false
    /// Main thread. Each modulated target's own value and range in its units (Session.learnCurrent /
    /// learnRange), set by the session; nil = the target is skipped. Used when plans are built.
    var modulationResolver: ((_ channel: UUID, _ target: AutomationTarget) -> (base: Double, minimum: Double, maximum: Double)?)?
    /// Main thread. The modulation plan each channel plays now (state carries into the next).
    var modulationPlans: [UUID: ModulationPlan] = [:]
    /// Main thread. What each plan drives, in its order (its `destValues` index).
    var modulationTargets: [UUID: [AutomationTarget]] = [:]
    /// Main thread. Some track monitors its input in the last graph (before feedback protection).
    private(set) var monitoringWanted = false
    /// Main thread → audio thread through the mailbox: the session's gate (open unless held),
    /// feedback detection on / off, and how far recorded input is moved earlier.
    private var monitorGateOpen = true            // audio thread
    private var feedbackDetection = true          // audio thread
    private var feedbackMuted = false             // audio thread: the detector tripped
    private var feedbackDetector = FeedbackDetector()
    private var feedbackTrips: UInt32 = 0         // audio thread, published with the transport
    private var monitorGain = SmoothedValue(0)    // audio thread: the gate's click-free fade
    private var monitorL: UnsafeMutablePointer<Float>
    private var monitorR: UnsafeMutablePointer<Float>
    /// Audio thread: the physical output path alone, independent of any recording offset or
    /// compensate switch. Used only by projected display telemetry, not by sound scheduling.
    private var outputPresentationFrames: Int64 = 0
    private var outputPresentationFramesApplied: Int64 = 0
    private var audibleRunStart: Int64 = 0
    private var audibleRunClock: Int64 = 0
    private var audibleRunLap: UInt32 = 0
    /// Audio thread: frames every recorded take is moved earlier (RecordLatency.frames).
    private var recordLatencyFrames: Int64 = 0
    /// Output-only shift for MIDI performed against the audible mix (no microphone path).
    private var midiRecordLatencyFrames: Int64 = 0
    /// Main thread: the value last sent (Settings shows it).
    private(set) var recordLatencyFramesApplied: Int64 = 0
    private(set) var midiRecordLatencyFramesApplied: Int64 = 0
    /// Settings › Project › General › Only load plug-ins needed for project playback: tracks whose
    /// plug-ins are not loaded yet (no regions, not selected, not armed, or frozen). Main thread.
    var deferredPluginTracks: Set<UUID> = []
    /// Output channels the source node renders (2, or the interface's count when the metronome
    /// plays on another pair). Changed only while the device is stopped.
    private var outputChannels = 2
    /// The metronome's output pair (0 = 1-2) and the immersive monitoring's speaker count: the
    /// outputs the device must open (`reconfigureOutputs`).
    private var clickPairWanted = 0
    /// Sync Pulse output channel (0-based, -1 = off); the device opens every output it needs.
    private var pulseChannelWanted = -1
    /// Audio thread: the sync pulse of one callback, written to its output after the mix.
    private let pulseScratch = UnsafeMutablePointer<Float>.allocate(capacity: AudioEngine.maximumFrames * 4)
    // Audio thread: External MIDI Clock (`followExternalClock`).
    private var clockState = ClockFollowState()
    private var followedRun: UInt32 = 0
    private var followedLocate: UInt32 = 0
    private var clockCorrecting = false
    private var immersiveOutputsWanted = 2

    // Immersive mixing (Engine/ImmersiveBus.swift). One master bus for the engine's life; the
    // panners are kept by channel ID like the channel nodes (main thread owns the dictionary).
    let immersiveBus = ImmersiveBus(maximumFrames: AudioEngine.maximumFrames)
    private var immersivePans: [UUID: ImmersivePanNode] = [:]
    /// The sample rate the project asks for (Settings › Project › Audio).
    private(set) var requestedSampleRate: Double = 48000
    /// Record arm (R). Live notes are recorded while this is on and the transport plays.
    private var recording = false
    /// First frame a take may keep (start of the cycle / clip / playhead; never the count-in).
    private var recordFromFrames: Int64 = 0
    /// Count-in clicks before `recordFromFrames` for the take in progress (0 = none). Set with
    /// the take's start in one message (`startTake`), so the clicks and the take line up exactly.
    private var countInBeats = 0
    // Device input: the sink node fills `inputRing`; render pops one block into inputL/R.
    private var sinkNode: AVAudioSinkNode?
    private(set) var inputEnabled = false
    /// A Bluetooth headset's mic may be the input (call quality playback while it is used).
    private(set) var bluetoothHeadsetMic = false
    /// The iPad Microphone is set to a Stereo pattern (keeps iOS's standard session mode).
    private(set) var builtInStereoMic = false
    let inputRing = InputRing(capacity: 1 << 15)
    /// Recorded input while the transport records (the session drains this to a file).
    let recordRing = InputRing(capacity: 1 << 19)
    /// Flashback Capture: the last minute or so of input heard while playing, no take running
    /// (storage made when the input is first switched on; Engine/Flashback.swift).
    let flashbackAudio = FlashbackAudioRing()
    static let flashbackAudioSeconds = 64.0
    /// Audio thread: frames rendered since launch (runs while stopped) and the transport run
    /// (bumped on play / stop / locate). Flashback Capture times live input with them.
    private var clockFrames: Int64 = 0
    private var transportRun: UInt32 = 0
    /// Audio thread: bumped every time the playhead wraps from the cycle end to its start, so
    /// Flashback Capture can tell one cycle pass from the next (each pass becomes its own take).
    private var cycleLap: UInt32 = 0
    /// Live pitch / tempo detection: the input callback copies here while it is on (LiveInputAnalyzer).
    let analysisTap = InputAnalysisTap()
    /// Q-Sampler's Recorder mode: the input callback copies here while it records.
    let samplerTap = InputAnalysisTap()
    /// Every capture/analysis tap carries the fixed project clock, even across route changes.
    var inputSampleRate: Double { sampleRate }
    private var inputL: UnsafeMutablePointer<Float>
    private var inputR: UnsafeMutablePointer<Float>
    private var anyArmedAudio = false
    private var recordingAudio = false
    private var recordStartFrames: Int64 = 0
    /// Label Punch (Model/PunchRecording.swift): takes keep only [punchInFrames, punchOutFrames).
    private var punchEnabled = false
    private var punchInFrames: Int64 = 0
    private var punchOutFrames: Int64 = 0
    /// Each stretch of input written to `recordRing` is a pass (a punch take writes one per cycle
    /// pass); `recordPassStartTotal` is the ring's frame count when the current pass began.
    private var recordPass: UInt32 = 0
    private var recordPassStartTotal: Int64 = 0
    /// The song frame right after the last frame a punch pass wrote (a jump means a new pass).
    private var recordPassNextFrame: Int64 = 0
    private let clickL = SampleBuffer(capacity: AudioEngine.maximumFrames)
    /// Audio thread: the mix's compensation delay (Model/DelayCompensation.swift). Takes and live
    /// MIDI are moved earlier by it (you play along with a mix that late); the clicks go through
    /// `clickDelay` so they stay with the mix.
    private var compensationDelayFrames: Int64 = 0
    private let clickDelay = VariableDelay()
    private let clickR = SampleBuffer(capacity: AudioEngine.maximumFrames)
    private var metronomeOn = false
    private var blockMIDI: UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>
    private let blockMIDICapacity = 256
    private var midiTarget: UUID? = nil

    var preferredBufferFrames: Int {
        get {
            let saved = UserDefaults.standard.integer(forKey: AudioEngine.bufferFramesKey)
            return IOBufferPreference.frames(saved: saved)
        }
        set {
            guard AudioEngine.bufferFrameChoices.contains(newValue) else { return }
            UserDefaults.standard.set(newValue, forKey: AudioEngine.bufferFramesKey)
            configureSession()
        }
    }

    init(ownsAudioDevice: Bool = false) {
        self.ownsAudioDevice = ownsAudioDevice
        midiInput = MIDIInput(connectHardware: ownsAudioDevice)
        midiClock = MIDIClockOutput(connectHardware: ownsAudioDevice)
        inputL = .allocate(capacity: AudioEngine.maximumFrames * 4)
        inputL.initialize(repeating: 0, count: AudioEngine.maximumFrames * 4)
        inputR = .allocate(capacity: AudioEngine.maximumFrames * 4)
        inputR.initialize(repeating: 0, count: AudioEngine.maximumFrames * 4)
        monitorL = .allocate(capacity: AudioEngine.maximumFrames * 4)
        monitorL.initialize(repeating: 0, count: AudioEngine.maximumFrames * 4)
        monitorR = .allocate(capacity: AudioEngine.maximumFrames * 4)
        monitorR.initialize(repeating: 0, count: AudioEngine.maximumFrames * 4)
        blockMIDI = .allocate(capacity: blockMIDICapacity)
        blockMIDI.initialize(repeating: AUv3Unit.MIDIEventBytes(), count: blockMIDICapacity)
        midiInput.clockFollower = clockFollower
        monitorGain.configure(smoothingSeconds: 0.01, sampleRate: sampleRate)
        monitorLevel.configure(smoothingSeconds: 0.02, sampleRate: sampleRate)
        metronome.prepare(sampleRate: sampleRate)
        masterPitch.onReady = { [weak self] in
            guard let self, !self.offlineRenderActive else { return }
            self.pluginStateChanged?()
        }
        regionTranspose.onReady = { [weak self] in
            guard let self, !self.offlineRenderActive else { return }
            self.pluginStateChanged?()
        }
        // OUTPOST sending past outputs 1-2: the source node renders the interface's channels.
        if ownsAudioDevice {
            ModuleClock.host = hostClock
            OutboardIO.shared.changed = { [weak self] in self?.reconfigureOutputs() }
        }
    }

    deinit { pulseScratch.deallocate(); blockMIDI.deallocate(); inputL.deallocate(); inputR.deallocate(); monitorL.deallocate(); monitorR.deallocate() }

    // MARK: MIDI players (main thread)

    /// The player for a MIDI track, made the first time `apply` sees the track.
    private func player(for trackID: UUID) -> MidiTrackPlayer {
        if let p = players[trackID] { return p }
        let p = MidiTrackPlayer(usesSharedChase: true)
        players[trackID] = p
        let synth = PreviewSynth()
        synth.prepare(sampleRate: sampleRate)
        previews[trackID] = synth
        return p
    }

    /// Main thread. An internal MIDI FX instance, made the first time it is seen.
    private func midiProcessor(for instanceID: UUID, descriptor: MidiProcessorDescriptor, parameters: ParameterValues) -> MidiProcessor {
        if let p = midiProcessors[instanceID] { return p }
        let p = descriptor.make()
        p.prepare(sampleRate: sampleRate, maximumFrames: AudioEngine.maximumFrames)
        for spec in descriptor.parameters { p.setParameter(spec.id, value: parameters[spec.id] ?? spec.defaultValue) }
        midiProcessors[instanceID] = p
        return p
    }
    func midiProcessor(for instanceID: UUID) -> MidiProcessor? { midiProcessors[instanceID] }

    /// True when any console control is away from its neutral default (otherwise skip the DSP).
    static func consoleIsActive(_ values: ParameterValues) -> Bool {
        if ChannelConsole.isOff(values) { return false }      // the strip's console ON key is off
        for spec in DeskModule.descriptor.parameters {
            if let v = values[spec.id], abs(v - spec.defaultValue) > 1e-6 { return true }
        }
        return false
    }

    /// Main thread. The recording ring of a MIDI track (the session drains it at display rate).
    func recordRing(for trackID: UUID) -> BeatEventRing? { players[trackID]?.recordRing }
    /// Main thread. A piano roll audition on that MIDI track's own instrument (velocity 0 = off).
    func audition(trackID: UUID, pitch: Int, velocity: Int) { players[trackID]?.audition.push(pitch: pitch, velocity: velocity) }
    func cancelAudition(trackID: UUID) { players[trackID]?.audition.cancel() }
    /// Main thread. Library › MIDI Files › Play: loop `clip` on that MIDI track's instrument (nil stops it).
    func previewMIDI(trackID: UUID, _ clip: MIDIPreviewClip?) { players[trackID]?.preview.set(clip) }

    /// Main thread. Flashback Capture: every MIDI track's live-note history.
    func flashbackRing(for trackID: UUID) -> FlashbackMIDIRing? { players[trackID]?.flashback }

    var flashbackMIDI: [(trackID: UUID, ring: FlashbackMIDIRing)] { players.map { ($0.key, $0.value.flashback) } }

    /// Main thread. Players for tracks that no longer exist are dropped (the retired
    /// snapshot keeps them alive until the audio thread lets go).
    func prunePlayers(keeping ids: Set<UUID>) {
        for id in players.keys where !ids.contains(id) { players[id] = nil; previews[id] = nil }
    }

    func setMetronome(_ on: Bool) { post(.metronome(on)) }
    /// Main thread: build coefficients off the render thread, then send one inline value command.
    func setSpaces(_ settings: SpacesSettings) {
        let outputUID = AudioDevices.currentOutputUID
        guard spacesLastSettings != settings || spacesLastRate != sampleRate || spacesLastOutputUID != outputUID else { return }
        spacesLastSettings = settings
        spacesLastRate = sampleRate
        spacesLastOutputUID = outputUID
        post(.spaces(SpacesPlan.make(settings, sampleRate: sampleRate)))
    }
    func setMetronomeConfig(_ c: MetronomeConfig) {
        post(.metronomeConfig(c))
        configureOutputChannels(forClickPair: c.outputPair)
    }

    // MARK: Settings that reach the device (main thread)

    /// Only an explicit project setting changes the DSP clock. Route changes must never
    /// reinterpret region frames, retune plug-ins or relabel an in-progress recording.
    func setSampleRate(_ hz: Double) {
        guard [44100.0, 48000.0, 88200.0, 96000.0].contains(hz), abs(hz - requestedSampleRate) > 0.5 else { return }
        guard !offlineRenderActive else { return }
        requestedSampleRate = hz
        let wasRunning = sourceNode != nil
        if wasRunning { avEngine.stop(); removeSinkNode() }
        let ratio = hz / sampleRate
        positionFrames = Int64((Double(positionFrames) * ratio).rounded())
        recordFromFrames = Int64((Double(recordFromFrames) * ratio).rounded())
        audibleRunStart = Int64((Double(audibleRunStart) * ratio).rounded())
        loopStartFrames = Int64((Double(loopStartFrames) * ratio).rounded())
        loopEndFrames = Int64((Double(loopEndFrames) * ratio).rounded())
        punchInFrames = Int64((Double(punchInFrames) * ratio).rounded())
        punchOutFrames = Int64((Double(punchOutFrames) * ratio).rounded())
        songEndFrames = Int64((Double(songEndFrames) * ratio).rounded())
        sampleRate = hz
        metronome.prepare(sampleRate: hz)
        monitorGain.configure(smoothingSeconds: 0.01, sampleRate: hz)
        monitorLevel.configure(smoothingSeconds: 0.02, sampleRate: hz)
        for p in previews.values { p.prepare(sampleRate: hz) }
        if inputEnabled { flashbackAudio.resetForRate(frames: Int(AudioEngine.flashbackAudioSeconds * hz)) }
        analysisTap.ring.clear(); samplerTap.ring.clear()
        monitorGain.set(0); monitorGain.snap()
        monitorSplice.reset()
        monitorLastL = 0; monitorLastR = 0
        inputPrimed = false
        rebuildProcessorsOnNextApply = true
        if wasRunning {
            configureSession()
            reconnectSourceNode()
            if inputEnabled { installSinkNode() }
        }
        pluginStateChanged?()   // prepare all project processors before restarting I/O
        if wasRunning {
            _ = startDevice()
            deviceChanged()
        }
        if ownsAudioDevice { refreshHealth() }
    }

    /// The source node's format follows the engine rate and the output channel count.
    private func outputFormat() -> AVAudioFormat {
        if outputChannels > 2, let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | UInt32(outputChannels)) {
            return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: layout)
        }
        return AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    }

    /// Main thread: connect the source node again in the current format. The device is stopped
    /// first (a running graph is never edited), and nothing is disconnected that isn't connected:
    /// AVAudioEngine throws (and the app aborts) on either after a device came or went.
    private var connectedOutputRate: Double = 0
    private var connectedOutputUID: String?

    private func reconnectSourceNode() {
        guard let old = sourceNode, old.engine === avEngine else { return }
        if avEngine.isRunning { avEngine.stop() }
        let hardware = avEngine.outputNode.outputFormat(forBus: 0)
        if outputChannels > 2, Int(hardware.channelCount) < outputChannels { outputChannels = 2 }
        // AVAudioSourceNode(format:) defines the callback's actual rate and channel layout.
        // Never reconnect a differently formatted node and then render as if it changed.
        disconnectOutputIfConnected(old)
        avEngine.detach(old)
        sourceNode = nil
        attachSourceNode()
    }

    private func disconnectOutputIfConnected(_ node: AVAudioNode) {
        guard node.engine === avEngine else { return }
        guard !avEngine.outputConnectionPoints(for: node, outputBus: 0).isEmpty else { return }
        avEngine.disconnectNodeOutput(node, bus: 0)
    }

    /// The metronome on Output 3-4 (or higher) needs the interface's channels: the source node
    /// renders every channel then (the mix on 1-2, the click on its pair). Back to stereo on 1-2.
    private func configureOutputChannels(forClickPair pair: Int) {
        clickPairWanted = pair
        reconfigureOutputs()
    }

    /// Opens every output the click pair or the immersive speakers need (all the interface has),
    /// or goes back to 1-2.
    private var wantedOutputChannels: Int {
        DeviceRoute.outputChannels(hardware: AudioDevices.outputChannels, clickPair: clickPairWanted,
                                   immersiveWanted: max(immersiveOutputsWanted, OutboardIO.shared.outputsWanted, pulseChannelWanted + 1))
    }

    private func reconfigureOutputs() {
        guard ownsAudioDevice else { return }
        let wanted = wantedOutputChannels
        guard wanted != outputChannels, sourceNode != nil, !offlineRenderActive else { return }
        avEngine.stop()
        if wanted > 2 { try? AVAudioSession.sharedInstance().setPreferredOutputNumberOfChannels(wanted) }
        outputChannels = wanted
        reconnectSourceNode()
        do { try avEngine.start(); health.running = true } catch { health.statusText = "Output change failed: \(error.localizedDescription)" }
        refreshHealth()
    }

    /// Main thread. Sync Pulse on output `channel` (0-based, -1 = off): opens the interface's
    /// other outputs when the pulse goes past 1-2.
    func setPulseOutput(_ channel: Int) {
        guard channel != pulseChannelWanted else { return }
        pulseChannelWanted = channel
        reconfigureOutputs()
    }

    // MARK: Immersive monitoring (main thread; Model/Session+Immersive.swift drives these)

    /// What the immersive mix is heard on, and whether the project is immersive at all (speaker
    /// layouts open the interface's outputs).
    func setImmersiveMonitoring(_ choice: ImmersiveMonitor, active: Bool) {
        post(.immersiveMonitor(choice))
        let want = active ? choice.outputCount : 2
        guard want != immersiveOutputsWanted else { return }
        immersiveOutputsWanted = want
        reconfigureOutputs()
    }

    /// Head tracking (radians: yaw + = turned left, pitch + = up, roll + = right ear down).
    func setListenerHead(yaw: Double, pitch: Double, roll: Double) { post(.immersiveHead(yaw: yaw, pitch: pitch, roll: roll)) }

    /// A live 3D move: straight to the channel's panner (it glides there over one block). The next
    /// snapshot build sees the same placement in the project and posts nothing.
    func postImmersivePlacement(_ channelID: UUID, _ placement: ImmersivePlacement) {
        guard let node = immersivePans[channelID] else { return }
        post(.immersivePlacement(node, placement))
        node.applied = placement
    }

    /// The outputs the device has open right now (the immersive panel warns when a layout needs more).
    var openOutputChannels: Int { outputChannels }

    /// Settings › App › General › Run in Background off: the app lets go of the audio device when
    /// it goes to the background (iOS then suspends it) and takes it back on return.
    private(set) var suspendedForBackground = false
    func suspendForBackground() {
        guard ownsAudioDevice else { return }
        guard !suspendedForBackground, !offlineRenderActive else { return }
        suspendedForBackground = true
        post(.stop)
        avEngine.pause()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        health.running = false
        health.statusText = "Paused in the background"
    }
    func resumeFromBackground() {
        guard ownsAudioDevice else { return }
        let wasSuspended = suspendedForBackground
        suspendedForBackground = false
        guard !offlineRenderActive, sourceNode != nil else { return }
        // Even when Run in Background is on, another app may have interrupted us.
        // Reclaim the session on foreground activation, without stopping a running graph.
        reclaimAudioFocus()
        if wasSuspended || !avEngine.isRunning { deviceChanged() }
    }

    /// Main/control thread only. Reapply focus when the device preference changes.
    func syncAudioFocus() {
        guard ownsAudioDevice, sourceNode != nil, !suspendedForBackground, !offlineRenderActive else { return }
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord ||
            session.categoryOptions.contains(.mixWithOthers) == AppSettings.shared.exclusiveAudioFocus {
            reclaimAudioFocus()
        }
    }

    private func reclaimAudioFocus() {
        let session = AVAudioSession.sharedInstance()
        do {
            try applyAudioFocusCategoryIfNeeded(session)
            try session.setActive(true)
        } catch {
            health.statusText = "Audio focus: \(error.localizedDescription)"
            deviceChanged()
        }
    }

    private func applyAudioFocusCategoryIfNeeded(_ session: AVAudioSession) throws {
        let exclusive = AppSettings.shared.exclusiveAudioFocus
        guard session.category != .playAndRecord ||
                session.categoryOptions.contains(.mixWithOthers) == exclusive else { return }
        var options = session.categoryOptions
        options.remove([.mixWithOthers, .duckOthers, .interruptSpokenAudioAndMixWithOthers])
        options.insert(.defaultToSpeaker)
        options.insert(.allowBluetoothA2DP)
        if !exclusive { options.insert(.mixWithOthers) }
        let plan = DeviceRoute.sessionPlan(inputEnabled: inputEnabled, headsetMic: bluetoothHeadsetMic,
                                           builtInStereoMic: builtInStereoMic)
        do {
            try session.setCategory(.playAndRecord, mode: plan.measurementMode ? .measurement : .default, options: options)
        } catch {
            try session.setCategory(.playAndRecord, mode: .default, options: options)
        }
    }
    func setRecording(_ on: Bool) { post(.record(on)) }

    // MARK: Plug-in units (main thread)

    /// The loaded unit behind a slot, for the plug-in window and state saving.
    func unit(for instanceID: UUID) -> AUv3Unit? { units[instanceID] }

    /// True while any AUv3 is still being instantiated (a render now would miss its sound).
    var pluginsLoading: Bool {
        units.values.contains { if case .loading = $0.state { return true } else { return false } }
    }

    /// The built-in plug-in behind a slot, for its face and state saving.
    func stockInstance(for instanceID: UUID) -> StockInstance? { stockInstances[instanceID] }
    /// The slot ID a stock instance plays in (its face's power key and Dry / wet act on the slot).
    func stockInstanceID(of instance: StockInstance) -> UUID? { stockInstances.first { $0.value === instance }?.key }

    /// Main-thread face lookup, never a render callback.
    func series500Owner(ofChild id: UUID) -> Series500InsertInstance? {
        stockInstances.values.lazy.compactMap { $0 as? Series500InsertInstance }.first { $0.index(for: id) != nil }
    }

    func moduleNode(_ id: UUID) -> SlotNode? {
        uiSnapshot?.slot(id) ?? series500Owner(ofChild: id)?.child(id)?.node
    }

    private func stockInstance(for instanceID: UUID, descriptor: StockDescriptor, savedState: Data?) -> StockInstance {
        if let i = stockInstances[instanceID] { return i }
        let i = descriptor.make()
        if let state = held.take(instanceID, slotState: savedState) { i.restore(state) }
        i.parameterReadout = { [weak self] name, value in self?.pluginParameterReadout?(instanceID, name, value) }
        if let p = i as? StockProjectState {
            p.stateEdited = { [weak self] data, phase, label, changes in self?.stockStateEdited?(instanceID, data, phase, label, changes) }
        }
        if let n = i as? StockNotesPage, notesPageTypeIDs.contains(descriptor.typeID) {
            n.notesInstanceID = instanceID
        }
        if let h = i as? StockHostControl {
            h.controlTouched = { [weak self] id in self?.pluginControlTouched?(instanceID, id) }
        }
        if let o = i as? StockLiveOutputs {
            o.outputRoutesChanged = { [weak self] in self?.stockOutputsRerouted?() }
        }
        if let rack = i as? Series500InsertInstance {
            rack.ownerID = instanceID
            rack.post = { [weak self] message in self?.post(message) }
            rack.graphChanged = { [weak self] in self?.pluginStateChanged?() }
        }
        if let kit = i as? KitInstance {
            kit.slotInstanceID = instanceID
            // One stereo-field ring per slot for the slot's whole life: a scope left open across a
            // rebuild keeps watching the ring the new instance writes.
            if let field = kit.processor?.stereoField {
                if let kept = stereoFields[instanceID] { kit.processor?.shareStereoField(kept) } else { stereoFields[instanceID] = field }
            }
            kit.graphChanged = { [weak self] in self?.pluginStateChanged?() }
            // OPTICAL's SIDECHAIN BUS: every unit in this project shares one link (control only).
            if let optical = kit.processor?.dsp as? OpticalDSP { optical.link.join(opticalLink) }
        }
        if let prism = i as? PrismEQInstance {
            prism.instanceID = instanceID
            // LINEAR PHASE changed the latency: rebuild so the slot and the mixer line up again.
            prism.latencyChanged = { [weak self] in self?.pluginStateChanged?() }
        }
        stockInstances[instanceID] = i
        return i
    }

    private func unit(for instanceID: UUID, component: AUv3Component, kind: PluginKind, savedState: Data?) -> AUv3Unit {
        if let u = units[instanceID], u.component == component { return u }
        units[instanceID]?.stopParameterObservation()
        let state = held.take(instanceID, slotState: savedState)
        let u = AUv3Unit(component: component, kind: kind, maximumFrames: AudioEngine.maximumFrames, clock: hostClock)
        // Register the unit BEFORE loading it, and only rebuild on a finished load (ready /
        // missing / failed), on the next run-loop turn. Loading reports `.loading` at once; when
        // that rebuilt the graph before the unit was registered, the rebuild made a new unit,
        // which loaded, which rebuilt… until the main thread ran out of stack (crash on add).
        units[instanceID] = u
        u.stateChanged = { [weak self] state in
            if case .loading = state { return }
            DispatchQueue.main.async { self?.pluginStateChanged?() }
        }
        u.latencyChanged = { [weak self] in self?.pluginStateChanged?() }
        u.parameterChanged = { [weak self, weak u] name, value in
            guard let self, let u, self.units[instanceID] === u else { return }
            self.pluginParameterReadout?(instanceID, name, value)
        }
        u.parametersMoved = { [weak self, weak u] moved in
            guard let self, let u, self.units[instanceID] === u else { return }
            self.pluginParametersMoved?(instanceID, moved)
        }
        u.parameterTreeChanged = { [weak self, weak u] in
            guard let self, let u, self.units[instanceID] === u else { return }
            self.pluginParameterTreeChanged?(instanceID)
        }
        u.controlReported = { [weak self, weak u] address, report in
            guard let self, let u, self.units[instanceID] === u else { return }
            self.pluginControlReported?(instanceID, address, report)
        }
        let installed = pluginRegistry?.isInstalled(component) ?? true
        u.load(sampleRate: sampleRate, maximumFrames: AudioEngine.maximumFrames, savedState: state, installed: installed)
        return u
    }

    /// Main thread, before playback starts: every hosted unit's latency read again; when one
    /// changed without reporting it, the graph is built again so compensation follows.
    func refreshPluginLatencies() {
        var changed = false
        for u in units.values where u.refreshLatency() { changed = true }
        if changed { pluginStateChanged?() }
    }

    /// Main thread. Forget every MISSING / FAILED unit so the next rebuild asks iOS for it again
    /// (called when the plug-in scan changes, e.g. after installing an app, or from RELOAD).
    func retryUnavailablePlugins() {
        var dropped = false
        for (id, u) in units {
            switch u.state {
            case .missing, .failed: u.stopParameterObservation(); units[id] = nil; dropped = true
            default: break
            }
        }
        if dropped { pluginStateChanged?() }
    }

    /// The AUv3s hosted in these rack slots (a frozen track's lanes drive only the ones still live).
    static func auv3Units(in slots: [SlotNode?]) -> Set<ObjectIdentifier> {
        Set(slots.compactMap { ($0?.processor as? AUv3EffectProcessor)?.unit }.map(ObjectIdentifier.init))
    }

    /// Main thread. Another song took the deck: the old song's held plug-in states go.
    func forgetHeldPluginStates() { held = PluginHold() }

    /// Main thread. A plug-in's state as it is now: the running AUv3 or stock instance, else
    /// what it was set to when it was taken out of the graph, else the slot's saved copy.
    func liveState(_ instanceID: UUID, external: Bool, saved: Data?) -> Data? {
        if external, let u = units[instanceID] { return u.currentStateData() ?? saved }
        if !external, let i = stockInstances[instanceID] { return i.stateData() ?? saved }
        return held.peek(instanceID, slotState: saved) ?? saved
    }

    /// Main thread. Writes every plug-in's current state into the project (save, autosave, copy,
    /// presets, patches): AUv3s, stock plug-ins, and the ones out of the graph right now.
    func collectPluginStates(into project: inout Project) {
        func visit(_ t: inout Track) {
            for i in t.rack.slots.indices {
                guard let slot = t.rack.slots[i], slot.source.isExternal || slot.isStock else { continue }
                t.rack.slots[i]?.auState = liveState(slot.instanceID, external: slot.source.isExternal, saved: slot.auState)
            }
            for i in t.midiRack.slots.indices {
                guard let m = t.midiRack.slots[i], m.source.isExternal else { continue }
                t.midiRack.slots[i]?.auState = liveState(m.instanceID, external: true, saved: m.auState)
            }
            if let inst = t.instrument {
                t.instrument?.auState = liveState(inst.instanceID, external: inst.source.isExternal, saved: inst.auState)
            }
        }
        for i in project.tracks.indices { visit(&project.tracks[i]) }
        for i in project.buses.indices { visit(&project.buses[i]) }
        visit(&project.master)
    }

    // MARK: Start / stop

    func start() {
        guard ownsAudioDevice else { return }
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
        guard ownsAudioDevice else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            // One session for every input and output (Engine/DeviceRoute.swift › sessionPlan):
            // play-and-record whether the input is on or not, iOS's least-processing mode, and
            // Bluetooth in stereo at full quality (its call profile only with Bluetooth Headset Mic).
            let plan = DeviceRoute.sessionPlan(inputEnabled: inputEnabled, headsetMic: bluetoothHeadsetMic,
                                               builtInStereoMic: builtInStereoMic)
            var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP]
            if !AppSettings.shared.exclusiveAudioFocus { options.insert(.mixWithOthers) }
            if plan.bluetoothCallProfile {
                #if compiler(>=6.2)
                options.insert(.allowBluetoothHFP)
                #else
                options.insert(.allowBluetooth)
                #endif
            }
            do {
                try session.setCategory(.playAndRecord, mode: plan.measurementMode ? .measurement : .default, options: options)
            } catch {
                // A route that refuses the least-processing mode still gets sound.
                try session.setCategory(.playAndRecord, mode: .default, options: options)
            }
            try session.setPreferredSampleRate(requestedSampleRate)
            try session.setActive(true)
            // The buffer in frames at the rate the hardware actually runs (44.1 kHz on some
            // interfaces), asked for after activation so it isn't overridden.
            try session.setPreferredIOBufferDuration(IOBufferPreference.duration(frames: preferredBufferFrames,
                                                                                 hardwareRate: session.sampleRate))
        } catch {
            health.statusText = "Audio session: \(error.localizedDescription)"
        }
        // setPreferredSampleRate is a request to the device, never a change to the project clock.
        setSpaces(AppSettings.shared.spaces)
        refreshHealth()
    }

    /// Settings › App › Audio: Bluetooth Headset Mic (off by default) and whether the iPad
    /// Microphone is set to a Stereo pattern, the two choices that change the session. Main
    /// thread. With the input on, the session is set up again and the device restarts in the
    /// next pass.
    func setSessionChoices(headsetMic: Bool, builtInStereoMic: Bool) {
        guard headsetMic != bluetoothHeadsetMic || builtInStereoMic != self.builtInStereoMic else { return }
        bluetoothHeadsetMic = headsetMic
        self.builtInStereoMic = builtInStereoMic
        guard ownsAudioDevice, inputEnabled, sourceNode != nil, !offlineRenderActive else { return }
        avEngine.stop()
        configureSession()
        deviceChanged()
    }

    /// Main thread. Turns the microphone / interface input on (asks permission the first time),
    /// then restarts the audio engine with a sink node feeding `inputRing`.
    func enableInput(_ done: @escaping (Bool) -> Void) {
        guard ownsAudioDevice else { done(false); return }
        if inputEnabled { done(true); return }
        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self else { return }
                guard granted else { done(false); return }
                self.avEngine.stop()
                // Flashback history, made while the device is stopped (the audio thread is not running).
                self.flashbackAudio.prepare(frames: Int(AudioEngine.flashbackAudioSeconds * max(self.sampleRate, 44100)))
                self.inputEnabled = true
                self.configureSession()
                // Session activation can change the output hardware rate too. The single pass
                // rebuilds both boundaries before starting, not the project's processors.
                self.restartAfterConfigurationChange(inPass: true)
                if self.sinkNode == nil || !self.avEngine.isRunning { self.deviceChanged() }
                self.refreshHealth()
                done(true)
            }
        }
    }

    // MARK: Input monitoring (main thread; Model/Session+Monitoring.swift drives these)

    /// Feedback protection's gate: false holds every track's monitoring (faded, not cut).
    func setMonitorGate(open: Bool) { post(.monitorGate(open)) }
    /// The howl detector on / off (Settings › Audio › Feedback Protection).
    func setFeedbackDetection(_ on: Bool) { post(.feedbackDetection(on)) }
    /// After a howl: monitoring may come back.
    func resetFeedback() { post(.feedbackReset) }

    /// The round trip iOS reports right now (seconds): input latency, output latency, one buffer.
    var latencyReport: (input: Double, output: Double, buffer: Double) {
        guard ownsAudioDevice else { return (0, 0, 0) }
        let s = AVAudioSession.sharedInstance()
        return (inputEnabled ? s.inputLatency : 0, s.outputLatency, s.ioBufferDuration)
    }

    /// Recording latency compensation: audio takes use the input/output round trip; live MIDI
    /// uses the output path. Called when the route, the buffer or the offset changes.
    func refreshRecordLatency(offsetMilliseconds: Double, compensate: Bool) {
        let r = latencyReport
        // Input SRC delay is the FIR's fixed causal history, not Bluetooth transport latency.
        let converterDelay = DeviceRoute.inputConversionDelay(inputRate: sinkRate, projectRate: sampleRate)
        let frames = compensate
            ? RecordLatency.frames(inputLatency: r.input + converterDelay, outputLatency: r.output, ioBuffer: r.buffer, sampleRate: sampleRate,
                                   offsetMilliseconds: offsetMilliseconds)
            : max(0, Int64((offsetMilliseconds / 1000 * sampleRate).rounded()))
        let midiFrames = compensate
            ? RecordLatency.midiFrames(outputLatency: r.output, ioBuffer: r.buffer, sampleRate: sampleRate,
                                       offsetMilliseconds: offsetMilliseconds)
            : max(0, Int64((offsetMilliseconds / 1000 * sampleRate).rounded()))
        // Same negotiated output+buffer convention as MIDI input timing, without the
        // user's take offset. Disabling record compensation must not retime the display.
        let presentation = RecordLatency.midiFrames(outputLatency: r.output, ioBuffer: r.buffer, sampleRate: sampleRate)
        guard frames != recordLatencyFramesApplied || midiFrames != midiRecordLatencyFramesApplied
            || presentation != outputPresentationFramesApplied else { return }
        recordLatencyFramesApplied = frames
        midiRecordLatencyFramesApplied = midiFrames
        outputPresentationFramesApplied = presentation
        post(.recordLatency(audio: frames, midi: midiFrames, presentation: presentation))
    }

    /// The output ports in use (raw port types, for MonitorRoute.classify).
    var outputPortTypes: [String] {
        guard ownsAudioDevice else { return [] }
        return AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }
    }

    /// After a device change (a mic, interface or dongle plugged in or out): what the input sink
    /// needs for the input the device has now (DeviceRoute.sinkStep). Read before any edit.
    private func plannedSinkStep() -> DeviceRoute.SinkStep {
        guard inputEnabled else { return sinkNode == nil ? .keep : .remove }
        let format = avEngine.inputNode.outputFormat(forBus: 0)
        if let sink = sinkNode, DeviceRoute.usableRate(format.sampleRate) != nil, format.channelCount > 0,
           (sinkInputUID != AudioDevices.currentInputUID || avEngine.inputConnectionPoint(for: sink, inputBus: 0) == nil) { return .reinstall }
        return DeviceRoute.sinkStep(inputEnabled: true, hasSink: sinkNode != nil, sinkChannels: Int(sinkChannels),
                                    sinkRate: sinkRate, inputChannels: Int(format.channelCount), inputRate: format.sampleRate)
    }

    /// Applies a sink step. The device must be stopped.
    private func applySinkStep(_ step: DeviceRoute.SinkStep) {
        if step == .remove || step == .reinstall { removeSinkNode() }
        if step == .install || step == .reinstall { installSinkNode() }
    }

    private func removeSinkNode() {
        guard let old = sinkNode else { return }
        sinkNode = nil
        sinkChannels = 0
        sinkRate = 0
        sinkInputUID = nil
        inputRing.clear()
        inputPrimed = false
        monitorSplice.reset()
        monitorLastL = 0; monitorLastR = 0
        OutboardIO.shared.clearReturns()
        guard old.engine === avEngine else { return }
        if avEngine.inputConnectionPoint(for: old, inputBus: 0) != nil { avEngine.disconnectNodeInput(old, bus: 0) }
        avEngine.detach(old)
    }

    private var sinkChannels: AVAudioChannelCount = 0
    private var sinkRate: Double = 0
    private var sinkInputUID: String?
    private var inputPrimed = false
    private var inputFramesReady = 0
    private var inputFramesDropped = 0
    private var monitorSplice = MonitorSplice()
    private let inputQuantum = ManagedAtomic<Int>(128)
    private var monitorLastL: Float = 0, monitorLastR: Float = 0

    private func installSinkNode() {
        guard sinkNode == nil else { return }
        let input = avEngine.inputNode
        // The device's own input format (a USB mic may be mono, an interface 2-32 channels, at
        // its own rate); nothing is connected while a dongle still reports none.
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, DeviceRoute.usableRate(format.sampleRate) != nil else { return }
        // AVAudioInputNode delivers hardware-clock PCM. Convert all consumers (including
        // Q-Sampler, the pitch analyzer, recording and OUTPOST) to one project-clock domain.
        guard format.commonFormat == .pcmFormatFloat32 else { return }
        let ring = inputRing, tap = analysisTap, samplerTap = self.samplerTap
        let channels = Int(format.channelCount)
        let outboard = OutboardIO.shared
        let pairCount = min(OutboardIO.pairs, (channels + 1) / 2)
        let sameRate = abs(format.sampleRate - sampleRate) < 0.0001
        var converters: [LiveInputRatePair] = []
        for _ in 0..<pairCount {
            guard let converter = LiveInputRatePair(inputRate: format.sampleRate, projectRate: sampleRate) else { return }
            converters.append(converter)
        }
        let rateConverters = converters    // immutable closure capture; never allocate in sink
        let sink = AVAudioSinkNode { _, frameCount, list -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
            let frames = Int(frameCount)
            guard frames > 0, !buffers.isEmpty else { return noErr }
            // Support planar float and interleaved float, checking the actual AudioBuffer size.
            func channel(_ c: Int) -> (UnsafePointer<Float>, Int)? {
                var base = 0
                for buffer in buffers {
                    let stride = Int(buffer.mNumberChannels)
                    if c >= base, c < base + stride, stride > 0,
                       Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride >= frames * stride,
                       let data = buffer.mData?.assumingMemoryBound(to: Float.self) {
                        return (UnsafePointer(data + c - base), stride)
                    }
                    base += stride
                }
                return nil
            }
            for pair in 0..<pairCount {
                guard pair == 0 || outboard.returnMask & (1 << pair) != 0 else { continue }
                guard let (l, ls) = channel(pair * 2) else { continue }
                let (r, rs) = channel(pair * 2 + 1) ?? (l, ls)
                func consume(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ n: Int) {
                    if pair == 0 {
                        ring.push(a, b, count: n)
                        if tap.enabled { tap.ring.push(a, b, count: n) }
                        if samplerTap.enabled { samplerTap.ring.push(a, b, count: n) }
                    }
                    outboard.pushReturn(pair: pair, a, b, frames: n)
                }
                if sameRate, ls == 1, rs == 1 { consume(l, r, frames) }
                else if pair < rateConverters.count {
                    rateConverters[pair].convert(l, r, leftStride: ls, rightStride: rs, frames: frames, consume)
                }
            }
            return noErr
        }
        sinkNode = sink
        sinkChannels = format.channelCount
        sinkRate = format.sampleRate
        sinkInputUID = AudioDevices.currentInputUID
        avEngine.attach(sink)
        avEngine.connect(input, to: sink, format: format)
    }

    private func installSourceNodeIfNeeded() {
        guard sourceNode == nil else { return }
        RealtimeCalls.prepare()       // workgroup + flush-to-zero calls looked up before any render
        if renderWorkers == nil { renderWorkers = RenderWorkers() }
        if renderAhead == nil { renderAhead = AheadRenderer(clock: hostClock) }
        attachSourceNode()

        // Every device notification only schedules a pass (deviceChanged); the graph is never
        // edited inside a notification. Route changes, configuration changes and media resets
        // come in bursts when a USB-C device is plugged in or pulled out.
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            self?.handleInterruption(note)
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleRouteChange()
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            self?.mediaResetPending = true
            self?.deviceChanged()   // the new engine is made in the pass, not in the notification
        })
        observeEngineConfiguration()
    }

    /// The source node into the main mixer, the mixer into the output (stereo; outputs above 2
    /// are opened by reconfigureOutputs).
    private func attachSourceNode() {
        let format = outputFormat()
        let node = AVAudioSourceNode(format: format) { [unowned self] _, timestamp, frameCount, bufferList -> OSStatus in
            self.render(frameCount: Int(frameCount), bufferList: bufferList, hostTime: timestamp.pointee.mHostTime)
            return noErr
        }
        sourceNode = node
        avEngine.attach(node)
        avEngine.connect(node, to: avEngine.mainMixerNode, format: format)
        let hardware = avEngine.outputNode.outputFormat(forBus: 0)
        disconnectOutputIfConnected(avEngine.mainMixerNode)
        let multi = DeviceRoute.multichannelMixAllowed(outputChannels: outputChannels, hardwareChannels: Int(hardware.channelCount))
        // The main mixer is the output SRC: source format is always project Hz, the mixer
        // output is always negotiated hardware Hz (including a discrete multi-output layout).
        let deviceFormat: AVAudioFormat?
        if multi, let layout = format.channelLayout, DeviceRoute.usableRate(hardware.sampleRate) != nil {
            deviceFormat = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channelLayout: layout)
        } else { deviceFormat = nil }
        avEngine.connect(avEngine.mainMixerNode, to: avEngine.outputNode, format: deviceFormat)
        connectedOutputRate = hardware.sampleRate
        connectedOutputUID = AudioDevices.currentOutputUID
        avEngine.mainMixerNode.outputVolume = 1
    }

    private func observeEngineConfiguration() {
        if let old = engineConfigObserver { NotificationCenter.default.removeObserver(old) }
        engineConfigObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                      object: avEngine, queue: .main) { [weak self] _ in
            self?.deviceChanged()
        }
    }

    /// iOS restarted its media services (an uncertified device can crash them): the old
    /// AVAudioEngine and its nodes are dead, so a new one is made with the same render, the
    /// session is set up again and every plug-in is rebuilt on the next apply.
    private func rebuildAfterMediaServicesReset() {
        guard sourceNode != nil, !offlineRenderActive else { return }   // still pending: the next pass
        mediaResetPending = false
        avEngine.stop()
        sourceNode = nil
        sinkNode = nil
        sinkChannels = 0
        sinkRate = 0
        sinkInputUID = nil
        inputPrimed = false
        monitorSplice.reset()
        monitorLastL = 0; monitorLastR = 0
        inputRing.clear(); OutboardIO.shared.clearReturns()
        outputChannels = 2
        avEngine = AVAudioEngine()
        observeEngineConfiguration()
        configureSession()
        attachSourceNode()
        if inputEnabled { installSinkNode() }
        rebuildProcessorsOnNextApply = true
        pluginStateChanged?()
        if !suspendedForBackground { startDevice() }
        let wanted = wantedOutputChannels
        if wanted != outputChannels { reconfigureOutputs() }
        refreshHealth()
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
            deviceChanged()
        @unknown default:
            break
        }
    }

    private func handleRouteChange() {
        // Headphones in or out, a mic, interface or dongle plugged: the rate, the outputs and
        // the input may all change.
        deviceChanged()
    }

    /// Main thread, from any device notification: one pass after the burst settles.
    private func deviceChanged() {
        guard deviceGate.request() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + DeviceRoute.settleSeconds) { [weak self] in
            self?.runDeviceChange()
        }
    }

    private func runDeviceChange() {
        guard deviceGate.begin() else { return }
        if mediaResetPending {
            rebuildAfterMediaServicesReset()
        } else {
            restartAfterConfigurationChange(inPass: true)
        }
        if deviceGate.end() {
            DispatchQueue.main.asyncAfter(deadline: .now() + DeviceRoute.settleSeconds) { [weak self] in
                self?.runDeviceChange()
            }
        }
    }

    /// A pass that could not finish (the device still settling, or start failed) is tried
    /// again a few times; after that Play and the display clock's watchdog keep trying.
    private func retryDeviceChange() {
        guard let wait = DeviceRoute.retryDelay(attempt: deviceRetries) else { return }
        deviceRetries += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.deviceChanged() }
    }

    /// Main thread. True while iOS is running the audio device.
    var isDeviceRunning: Bool { avEngine.isRunning }

    /// Main thread. If the audio device stopped (an interruption that never reported its end,
    /// another app taking the audio, a route change, Freeze / Bounce pausing it), start it
    /// again. Space, Play and the display clock's watchdog call this, so the transport never
    /// sits dead with the playhead and every meter frozen.
    @discardableResult
    func ensureRunning() -> Bool {
        if avEngine.isRunning { return true }
        if offlineRenderActive { return false }      // paused on purpose; the render restarts it
        if suspendedForBackground { return false }   // Run in Background off: back on return
        restartAfterConfigurationChange(inPass: false)
        return avEngine.isRunning
    }

    /// Main thread. Brings the device back after any change: a new rate, fewer or more outputs,
    /// an input that came, went or changed format. The device is stopped before any graph edit
    /// and nothing is edited inside a notification (see deviceChanged).
    ///
    /// `inPass` false (Play, Record, the display clock's watchdog, the foreground): only starts a
    /// device whose graph already fits it. Anything that needs a graph edit, or a device change
    /// still settling, is left to a scheduled pass, so no caller edits the graph mid-switch.
    private func restartAfterConfigurationChange(inPass: Bool) {
        guard !offlineRenderActive else { return }  // the render's finish restarts the device
        guard !suspendedForBackground else { return }
        guard sourceNode != nil else { return }      // start() has not run yet
        if !inPass, !DeviceRoute.mayStartOutsidePass(passScheduled: deviceGate.scheduled, passRunning: deviceGate.running,
                                                      mediaResetPending: mediaResetPending, graphEditNeeded: false) {
            deviceChanged()
            return
        }
        let session = AVAudioSession.sharedInstance()
        guard let newRate = DeviceRoute.usableRate(session.sampleRate) else {
            // The device is still switching (some dongles report 0 Hz for a moment).
            health.running = avEngine.isRunning
            health.statusText = "Waiting for the audio device…"
            retryDeviceChange()
            return
        }
        let outputRate = avEngine.outputNode.outputFormat(forBus: 0).sampleRate
        let rateChanged = abs((DeviceRoute.usableRate(outputRate) ?? newRate) - connectedOutputRate) > 0.5
        let outputChanged = AudioDevices.currentOutputUID != connectedOutputUID
        let channels = wantedOutputChannels
        let channelsChanged = channels != outputChannels
        let disconnected = (sourceNode.map { avEngine.outputConnectionPoints(for: $0, outputBus: 0).isEmpty } ?? true)
            || avEngine.outputConnectionPoints(for: avEngine.mainMixerNode, outputBus: 0).isEmpty
        let sinkStep = plannedSinkStep()
        let graphEdit = rateChanged || outputChanged || channelsChanged || disconnected || sinkStep != .keep
        if !inPass, !DeviceRoute.mayStartOutsidePass(passScheduled: false, passRunning: false,
                                                      mediaResetPending: false, graphEditNeeded: graphEdit) {
            deviceChanged()
            return
        }
        if graphEdit, avEngine.isRunning { avEngine.stop() }
        if graphEdit || (inPass && !avEngine.isRunning) {
            inputRing.clear(); OutboardIO.shared.clearReturns()
            inputPrimed = false
            monitorGain.set(0); monitorGain.snap()
            monitorSplice.reset()
            monitorLastL = 0; monitorLastR = 0
        }
        if channelsChanged {
            if channels > 2 { try? session.setPreferredOutputNumberOfChannels(channels) }
            outputChannels = channels
        }
        if rateChanged || outputChanged || channelsChanged || disconnected { reconnectSourceNode() }
        // Re-read the input format after reconfiguring outputs; a duplex device can change it.
        applySinkStep(plannedSinkStep())
        let started = avEngine.isRunning ? true : startDevice()
        var inputMissing = false
        if inputEnabled {
            let f = avEngine.inputNode.outputFormat(forBus: 0)
            inputMissing = sinkNode == nil || DeviceRoute.inputMissing(inputEnabled: true, inputChannels: Int(f.channelCount), inputRate: f.sampleRate)
        }
        if started && !inputMissing { deviceRetries = 0 } else { retryDeviceChange() }
        setSpaces(AppSettings.shared.spaces)
        refreshHealth()
    }

    /// Main thread. Starts the stopped device; false (with the reason shown) when iOS refuses.
    @discardableResult
    private func startDevice() -> Bool {
        guard ownsAudioDevice else { return false }
        do {
            let session = AVAudioSession.sharedInstance()
            try applyAudioFocusCategoryIfNeeded(session)
            try session.setActive(true)
            try avEngine.start()
            health.running = true
            health.statusText = "Running"
            return true
        } catch {
            health.running = false
            health.statusText = "Could not resume audio: \(error.localizedDescription)"
            return false
        }
    }

    /// Main thread. Re-reads the negotiated configuration so the UI can show the truth, not
    /// the request.
    func refreshHealth() {
        let session = AVAudioSession.sharedInstance()
        health.sampleRate = sampleRate
        health.hardwareInputRate = sinkRate
        health.hardwareOutputRate = ownsAudioDevice ? avEngine.outputNode.outputFormat(forBus: 0).sampleRate : 0
        let frames = Int((session.ioBufferDuration * sampleRate).rounded())
        health.bufferFrames = IOBufferPreference.negotiatedFrames(duration: session.ioBufferDuration,
                                                                  hardwareRate: session.sampleRate, projectRate: sampleRate)
        inputQuantum.store(max(32, min(8192, frames)), ordering: .relaxed)
        health.bufferMilliseconds = session.ioBufferDuration * 1000
        renderWorkers?.setBuffer(seconds: session.ioBufferDuration)
        // The render workers join the device's audio workgroup (Engine/RenderWorkers.swift).
        let group = avEngine.isRunning ? AudioWorkgroup.of(outputUnit: avEngine.outputNode.audioUnit) : nil
        renderWorkers?.setWorkgroup(group)
        renderAhead?.setBuffer(frames: frames, seconds: session.ioBufferDuration)
        health.renderCores = useAllCores ? 1 + (renderWorkers?.workerCount ?? 0) : 1
        health.renderSpread = isSpreading
        health.requestedBufferFrames = preferredBufferFrames
        health.renderOverruns = overruns
        health.dspLoad = Double(dspLoadAverage)
        health.dspPeak = Double(dspLoadPeak)
        health.dspOverloads = dspOverloads
        health.dspWork = Double(dspWorkAverage)
        updateHeaviestChannels()
        health.snapshotGeneration = generation
        health.running = avEngine.isRunning
        if avEngine.isRunning { health.statusText = "Running" }
    }

    /// Main thread: DSP by Track's running sums (channel → ticks) since the list was last worked
    /// out, and the engine clock (frames rendered) at that moment.
    private var dspTicksSinceRefresh: [UUID: UInt64] = [:]
    /// The same channels' slowest single block since then (ticks).
    private var dspPeakSinceRefresh: [UUID: UInt64] = [:]
    private var dspRefreshClockFrames: Int64 = 0

    /// Main thread. Every half second of audio or more: each channel's share of the buffer's time
    /// over that stretch, the heaviest first (the ones over 0.05 %, at most eight).
    private func updateHeaviestChannels() {
        let now = publishedTransport.clockFrames
        let span = now - dspRefreshClockFrames
        guard sampleRate > 0 else { return }
        if span < 0 { dspRefreshClockFrames = now; clearDSPByTrack(); return }
        guard Double(span) >= sampleRate / 2 else { return }
        let seconds = Double(span) / sampleRate
        let buffer = max(1e-4, health.bufferMilliseconds / 1000)
        var loads: [EngineHealth.ChannelDSP] = []
        loads.reserveCapacity(dspTicksSinceRefresh.count)
        for (id, ticks) in dspTicksSinceRefresh {
            let load = Double(ticks) * ticksToSeconds / seconds
            let peak = Double(dspPeakSinceRefresh[id] ?? 0) * ticksToSeconds / buffer
            if load >= 0.0005 { loads.append(EngineHealth.ChannelDSP(id: id, load: load, peak: max(load, peak))) }
        }
        loads.sort { $0.load > $1.load }
        health.heaviestChannels = Array(loads.prefix(8))
        clearDSPByTrack()
        dspRefreshClockFrames = now
    }

    private func clearDSPByTrack() {
        dspTicksSinceRefresh.removeAll(keepingCapacity: true)
        dspPeakSinceRefresh.removeAll(keepingCapacity: true)
    }

    // MARK: Building and applying a graph

    /// Main thread. Turn the project into a snapshot, reusing nodes for UUIDs that already
    /// exist, prepare any new processors, and hand it to the audio thread.
    func apply(_ project: Project) {
        // A render owns the graph: the newest song waits for its end (Engine/RenderHold.swift).
        if offlineRenderActive { renderHold.hold(project: project); return }
        applyNow(project)
    }

    /// Main thread: what is held while an offline render runs (Engine/RenderHold.swift).
    private var renderHold = RenderHold<Project, EngineMessage>()
    /// True while the engine applies a song itself during a render (the render's own project, or
    /// the held one at its end): that apply's messages go straight to the graph.
    private var renderOwnPost = false

    /// `apply` without the render hold: the render's own project, and the held one at its end.
    private func applyNow(_ project: Project) {
        renderOwnPost = true
        defer { renderOwnPost = false }
        let rebuildAll = rebuildProcessorsOnNextApply
        rebuildProcessorsOnNextApply = false
        if rebuildAll {
            // After a sample-rate change every AUv3 is reloaded at the new rate (saving its
            // state first) and every internal module is re-made.
            var saved = project
            collectPluginStates(into: &saved)
            for unit in units.values { unit.stopParameterObservation() }
            units.removeAll()
            stockInstances.removeAll()
            applyInternal(saved, rebuildingAll: true)
            return
        }
        applyInternal(project, rebuildingAll: false)
    }

    private var rebuildProcessorsOnNextApply = false

    /// Extra outputs routed to auxes: output i → the aux whose ID `routes[i]` holds (outputs with
    /// no route, or a route to an aux that is gone, play nowhere).
    static func auxOuts(_ routes: [String], outputs: Int, buses: [Track]) -> [ChannelEntry.AuxOut] {
        routes.prefix(outputs).enumerated().compactMap { i, id in
            guard !id.isEmpty, let k = buses.firstIndex(where: { $0.id.uuidString == id }) else { return nil }
            return ChannelEntry.AuxOut(output: i, bus: k)
        }
    }
    /// Main thread: the sidechain taps of the last snapshot, by source channel (reused by ID).
    private var sidechainTaps: [UUID: SidechainTap] = [:]
    /// The device input as a sidechain key (Input 1-2 / 1 / 2), filled before every block while a slot listens.
    private let inputKeyTap = SidechainTap(maximumFrames: AudioEngine.maximumFrames)
    /// Main thread: the delay-compensation lines of the last snapshot, by connection.
    private var compensationLines: [String: CompensationDelay] = [:]
    /// Sidechain keys' compensation delays, by receiving channel and slot position.
    private var keyLines: [String: SidechainKeyLine] = [:]
    /// Plug-in Delay Compensation (Settings › Audio › General). Off = nothing is delayed.
    var delayCompensation = true
    /// Main thread: how late the master's output is (samples) after compensation; what every
    /// offline render skips and the metronome / takes are moved by.
    private(set) var compensationFrames = 0
    /// Main thread: each MIDI track's last plan and the regions it was built from.
    private var midiPlanCache: [UUID: (regions: [Region], shape: MidiShape, follow: ChordFollowMap?, plan: MidiPlan)] = [:]

    /// The project the last snapshot was built from (Follow Tempo re-applies it when a stretch lands mid-render).
    private(set) var lastAppliedProject: Project?

    private func applyInternal(_ project: Project, rebuildingAll: Bool) {
        if lastAppliedProject?.id != project.id {
            // Same named/copy-imported UUIDs do not grant a new tape the previous tape's audio,
            // analysis, or unfinished pitch jobs. Old snapshots can finish their current block.
            clips.beginProject(project.id)
            flex.removeAll()
            noteTune.removeAll()
            regionTranspose.removeAll()
            masterPitch.removeAll()
        }
        lastAppliedProject = project
        if let clipFile { clips.load(project.audioClips, file: clipFile, sampleRate: sampleRate) }
        flex.beginApply()
        noteTune.beginApply()
        masterPitch.beginApply()
        regionTranspose.beginApply()
        nextRegionPlayBuffers.removeAll(keepingCapacity: true)
        defer {
            flex.endApply()
            noteTune.endApply()
            masterPitch.endApply()
            regionTranspose.endApply()
            regionPlayBuffers = nextRegionPlayBuffers
        }
        let old = rebuildingAll ? nil : uiSnapshot
        let maxFrames = AudioEngine.maximumFrames
        var liveInstances = Set<UUID>()
        liveMidiProcessors.removeAll()
        anyArmedAudio = project.tracks.contains { $0.kind == .audio && $0.recordArmed }
        var instrumentIDs: [UUID: UUID] = [:]   // channel -> instrument instance
        let routing = project.signalRouting()
        // Follow Chords: the Chord Track's chords as the following tracks' plans read them.
        let chordFollowChords = project.chordTrack.compactMap { e in e.shape.map { (beat: e.beat, root: e.root, classes: $0.classes) } }

        // Immersive projects (Engine/ImmersiveBus.swift): a 3D panner for every channel that plays
        // into the master, reused by ID (its glide carries on); changes go through the mailbox.
        var panFor: [UUID: ImmersivePanNode] = [:]
        if project.immersive.enabled {
            let channels = project.tracks + project.buses
            for (i, c) in channels.enumerated() where i < routing.targets.count && routing.targets[i] == -1 {
                if !rebuildingAll, let existing = immersivePans[c.id] {
                    if existing.applied != c.immersive { post(.immersivePlacement(existing, c.immersive)) }
                    existing.applied = c.immersive
                    panFor[c.id] = existing
                } else {
                    panFor[c.id] = ImmersivePanNode(id: c.id, placement: c.immersive)
                }
            }
        }
        immersivePans = panFor

        // Input monitoring (Model/InputMonitoring.swift). With Low Latency Mode on, a live MIDI
        // instrument and heard audio input use the appropriate TUNE/PITCHLINE live paths;
        // neither the chosen I/O buffer nor plug-in bypass states change.
        let monitoredIndices = project.tracks.indices.filter { i in
            let t = project.tracks[i]
            return InputMonitoring.wantsInput(isAudio: t.kind == .audio, mode: t.monitor, armed: t.recordArmed,
                                              frozen: t.frozenClipID != nil, softwareMonitoring: softwareMonitoring)
        }
        monitoringWanted = !monitoredIndices.isEmpty
        let midiSources = InternalMIDI.sources(project.tracks)
        let midiRoots = InternalMIDI.roots(midiSources)
        let liveMIDI = LowLatency.liveMIDIIndices(target: liveMIDITarget, ids: project.tracks.map(\.id),
                                                   isMIDI: project.tracks.map { $0.kind == .midi }, roots: midiRoots)
        var lowLatencyChannels = Set<UUID>()
        let livePaths = LowLatency.livePaths(audioMonitoring: monitoringWanted && !monitorHeld,
                                             liveMIDI: !liveMIDI.isEmpty, lowLatencyMode: lowLatencyMode)
        if livePaths.audio || livePaths.midi {
            let channels = project.tracks + project.buses
            let sendLists = channels.map { c in c.sendLevels.indices.filter { $0 < project.buses.count && c.sendLevels[$0] > 0 } }
            let liveInputs = (livePaths.audio ? monitoredIndices : []) + liveMIDI.sorted()
            let path = LowLatency.monitoredPath(monitored: liveInputs, targets: routing.targets, sends: sendLists,
                                                trackCount: project.tracks.count)
            for c in path.channels where c < channels.count { lowLatencyChannels.insert(channels[c].id) }
            if path.master { lowLatencyChannels.insert(project.master.id) }
        }

        // PITCHLINE's live tracking path follows actual heard audio input (not a selected MIDI
        // instrument). Respect the user's global Low Latency switch, monitoring hold and routing.
        var livePitchChannels = Set<UUID>()
        if livePaths.audio {
            let channels = project.tracks + project.buses
            let sendLists = channels.map { c in c.sendLevels.indices.filter { $0 < project.buses.count && c.sendLevels[$0] > 0 } }
            let path = LowLatency.monitoredPath(monitored: monitoredIndices, targets: routing.targets,
                                                sends: sendLists, trackCount: project.tracks.count)
            for c in path.channels where c < channels.count { livePitchChannels.insert(channels[c].id) }
            if path.master { livePitchChannels.insert(project.master.id) }
        }

        // Sidechain keys (Engine/Sidechain.swift): one tap per channel some slot keys from, reused
        // by ID so a key in flight survives the rebuild. A source that isn't a track or aux is ignored.
        let keyChannels = project.tracks + project.buses
        var keyIndex: [UUID: Int] = [:]
        for (i, c) in keyChannels.enumerated() { keyIndex[c.id] = i }
        var taps: [UUID: SidechainTap] = [:]
        for c in project.allChannels {
            for case let slot? in c.rack.slots {
                guard let src = slot.sidechainSource, src != c.id, keyIndex[src] != nil, taps[src] == nil else { continue }
                taps[src] = (rebuildingAll ? nil : sidechainTaps[src]) ?? SidechainTap(maximumFrames: maxFrames)
            }
            if let src = c.instrument?.sidechainSource, src != c.id, keyIndex[src] != nil, taps[src] == nil {
                taps[src] = (rebuildingAll ? nil : sidechainTaps[src]) ?? SidechainTap(maximumFrames: maxFrames)
            }
            // Modulation's SIDECHAIN sources key the same way (Engine/ModulationPlan.swift).
            for src in c.modulation.keySources where src != c.id && keyIndex[src] != nil && taps[src] == nil {
                taps[src] = (rebuildingAll ? nil : sidechainTaps[src]) ?? SidechainTap(maximumFrames: maxFrames)
            }
        }
        sidechainTaps = taps

        // Track On/Off (Model/TrackPower.swift): tracks switched off, or inside a stack switched off.
        let offTracks = project.offTrackIDs
        // Solo: the soloed channels and everything on their paths.
        let soloed = project.soloedChannels()
        // Auxes have no limit: every channel's send bank holds one send per aux.
        let auxCount = project.buses.count

        func node(for track: Track) -> ChannelEntry {
            // A node the audio thread is already using is only changed through the mailbox
            // (delivered between blocks). A brand-new node is not visible to the audio thread
            // yet, so it can be set directly.
            let existingNode = old?.channel(track.id)
            let n = existingNode ?? ChannelNode(id: track.id, kind: track.kind, maximumFrames: maxFrames,
                                                sends: max(SendBank.minimumCapacity, auxCount))
            let isNew = existingNode == nil
            if isNew { n.configureSmoothing(sampleRate: sampleRate) }
            // Only load plug-ins needed for project playback: a deferred track keeps its plug-ins
            // in the project (state and all) but none are loaded until it is needed.
            // Track On/Off: a track switched off loads nothing at all (its plug-ins stay in the
            // project) and is held silent.
            let off = offTracks.contains(track.id)
            let deferred = deferredPluginTracks.contains(track.id) || off

            // Track stacks: a muted main mutes what is inside it (Model/TrackStacks.swift); a solo
            // keeps its whole path sounding (Project.soloedChannels).
            let muteSolo = (mute: project.stackMuteSolo(track).mute || off, solo: soloed.contains(track.id) && !off)
            let sends = (0..<auxCount).map { track.sendLevels.count > $0 ? track.sendLevels[$0] : 0 }
            let modes = (0..<auxCount).map { track.sendMode($0) }
            let bank = n.sendBank(forAuxes: auxCount, sampleRate: sampleRate)
            // Pattern Mode: audio clips and frozen renders fade out (Model/PlaybackModes.swift).
            let gateOpen = project.regionGateOpen(track)
            // Mixer groups: the group VCA's gain after the fader (Model/MixGroups.swift).
            let vca = project.vcaGain(track.id)
            // Its group's VCA lane (Model/VCAAutomation.swift), unless that lane is being written.
            let vcaLane = project.vcaLane(for: track.id).flatMap { v in
                suspendedAutomation.contains(AutomationPassKey(channel: v.holder, target: v.lane.target)) ? nil : v
            }
            if isNew {
                n.trim.set(Gain.linear(fromDecibels: track.inputTrimDecibels))
                n.fader.set(Gain.linear(fromDecibels: track.faderDecibels))
                n.pan.set(track.pan)
                n.stereoPan = track.panMode == .stereoPan
                n.stereoWidth.set(track.stereoWidth)
                for i in 0..<auxCount { bank.levels[i].set(sends[i]); bank.modes[i] = modes[i] }
                n.mute = muteSolo.mute
                n.solo = muteSolo.solo
                n.regionGate.set(gateOpen ? 1 : 0)
                n.regionGate.snap()
                n.vcaGain = Float(vca)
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
                if a.stereoPan != (track.panMode == .stereoPan) || a.stereoWidth != track.stereoWidth {
                    post(.channelPanMode(n, stereo: track.panMode == .stereoPan, width: track.stereoWidth))
                }
                for i in 0..<auxCount where (i < a.sends.count ? a.sends[i] : 0) != sends[i] { post(.channelSend(bank, index: i, level: sends[i])) }
                for i in 0..<auxCount where (i < a.sendModes.count ? a.sendModes[i] : .postPan) != modes[i] { post(.channelSendMode(bank, index: i, mode: modes[i])) }
                if a.mute != muteSolo.mute { post(.channelMute(n, muteSolo.mute)) }
                if a.solo != muteSolo.solo { post(.channelSolo(n, muteSolo.solo)) }
                if a.regionGateOpen != gateOpen { post(.regionGate(n, open: gateOpen)) }
                if a.vcaGain != vca || (a.vcaAutomated && vcaLane == nil) { post(.channelVCA(n, gain: vca)) }
                if a.testSignal != track.testSignal {
                    let tone = track.testSignal ?? TestSignal()
                    post(.testTone(n, enabled: track.testSignal != nil, frequencyHz: tone.frequencyHz, levelDecibels: tone.levelDecibels))
                }
            }
            // Only legacy DESK controls are processed; old Console E strip settings are inert.
            let consoleActive = AudioEngine.consoleIsActive(track.console)
            let deskValues = track.console.filter { DeskModule.descriptor.spec($0.key) != nil }
            if isNew {
                for (id, v) in deskValues { n.console.setParameter(id, value: v) }
                n.consoleActive = consoleActive
            } else {
                for (id, v) in deskValues where n.appliedConsole[id] != v { post(.console(n, id: id, value: v, active: consoleActive)) }
                for (id, _) in n.appliedConsole where deskValues[id] == nil {
                    if let spec = DeskModule.descriptor.spec(id) { post(.console(n, id: id, value: spec.defaultValue, active: consoleActive)) }
                }
                if n.consoleActive != consoleActive { post(.console(n, id: "desk.level", value: deskValues["desk.level"] ?? DeskModule.descriptor.spec("desk.level")?.defaultValue ?? 0, active: consoleActive)) }
            }
            n.appliedConsole = deskValues
            n.applied = ChannelNode.Applied(trimDecibels: track.inputTrimDecibels, faderDecibels: track.faderDecibels,
                                            pan: track.pan, stereoPan: track.panMode == .stereoPan, stereoWidth: track.stereoWidth, sends: sends, sendModes: modes, mute: muteSolo.mute, solo: muteSolo.solo,
                                            testSignal: track.testSignal, regionGateOpen: gateOpen, vcaGain: vca, vcaAutomated: vcaLane != nil)
            n.chainBypassed = track.rack.chainBypassed
            // Articulation switch (Settings › App › MIDI): the key the instrument should be on.
            let articulationKey = track.articulation?.currentKey ?? -1
            if isNew {
                n.articulationKey = articulationKey
                n.articulationPending = articulationKey >= 0
            } else if n.appliedArticulationKey != articulationKey {
                post(.articulation(n, key: articulationKey))
            }
            n.appliedArticulationKey = articulationKey

            // Fixed path: Audio FX first (any number), then the eight 500-series rack bays.
            let order = track.rack.processingOrder
            var newSlots: [SlotNode?] = Array(repeating: nil, count: order.count)
            var keyFeeds: [SidechainFeed?] = []
            for (i, rackIndex) in order.enumerated() where !deferred {
                guard let slot = track.rack.slots[rackIndex] else { continue }
                liveInstances.insert(slot.instanceID)
                let effectiveBypass = slot.bypassed || track.rack.bypassesSlot(at: rackIndex)
                let wantedType = AudioEngine.processorTypeID(for: slot.source)
                let existing = old?.slot(slot.instanceID)
                let pitchConfig: PitchLineDSP.Configuration?
                if wantedType == "danger.pitchline" {
                    let saved = KitState.decoded(slot.auState)?.values
                    pitchConfig = PitchLineDSP.Configuration(mode: Int((saved?["pitchline.mode"] ?? 0).rounded()),
                                                           classic: (saved?["pitchline.style"] ?? 0) >= 0.5,
                                                           liveMonitoring: livePitchChannels.contains(track.id))
                } else { pitchConfig = nil }
                var preparedRack: Series500InsertProcessor?
                if wantedType == Series500Stock.typeID,
                   let rack = stockInstance(for: slot.instanceID, descriptor: Series500Stock.descriptor, savedState: slot.auState) as? Series500InsertInstance {
                    preparedRack = rack.syncGraph(slot.auState, sampleRate: sampleRate, maximumFrames: maxFrames)
                }
                let sn: SlotNode
                var reused = false
                if let existing, existing.processor.typeID == wantedType,
                   preparedRack == nil || existing.processor === preparedRack,
                   !existing.isStale, existing.pitchLineConfiguration == pitchConfig {
                    sn = existing
                    reused = true
                    // Only what changed goes through the mailbox (undo, preset recall, A/B,
                    // reset all land here).
                    for (id, v) in slot.parameters where sn.appliedParameters[id] != v {
                        post(.parameter(slot: sn, id: id, value: v))
                    }
                    if sn.appliedDryWet != slot.dryWet { post(.dryWet(slot: sn, value: slot.dryWet)) }
                } else if let existing, existing.processor.typeID == wantedType,
                          preparedRack == nil || existing.processor === preparedRack {
                    // Same processor, new latency or tail (an AUv3 just finished loading): a
                    // fresh node around the same DSP, so the dry delay and the sleep wait match
                    // without touching anything the audio thread holds.
                    sn = SlotNode(instanceID: slot.instanceID, processor: existing.processor, correlated: existing.correlated,
                                  maximumFrames: maxFrames, pitchLineConfiguration: pitchConfig)
                    sn.configureSmoothing(sampleRate: sampleRate)
                    sn.dryWet.set(slot.dryWet); sn.dryWet.snap()
                    sn.setBypassed(effectiveBypass); sn.inCircuit.snap()
                } else {
                    let processor: AudioProcessor
                    let correlated: Bool
                    switch slot.source {
                    case .internalModule(let typeID):
                        if let preparedRack {
                            processor = preparedRack
                            correlated = true
                        } else if let d = EffectCatalog.descriptor(for: typeID) {
                            processor = d.make()
                            correlated = d.dryWetIsCorrelated
                        } else if let stock = StockCatalog.descriptor(for: typeID) {
                            let instance = stockInstance(for: slot.instanceID, descriptor: stock, savedState: slot.auState)
                            guard let p = instance.audioProcessor else { continue }
                            processor = p
                            correlated = true   // Red Clip / Console E: wet is in phase with dry
                        } else { continue }
                    case .auv3(let component):
                        let u = unit(for: slot.instanceID, component: component, kind: .audioEffect, savedState: slot.auState)
                        processor = AUv3EffectProcessor(unit: u)
                        correlated = false   // unknown wet/dry relationship: equal-power is the safe law
                    }
                    if preparedRack == nil { processor.prepare(sampleRate: sampleRate, maximumFrames: maxFrames) }
                    sn = SlotNode(instanceID: slot.instanceID, processor: processor, correlated: correlated,
                                  maximumFrames: maxFrames, pitchLineConfiguration: pitchConfig)
                    sn.configureSmoothing(sampleRate: sampleRate)
                    for (id, v) in slot.parameters { processor.setParameter(id, value: v) }   // not visible to audio yet
                    sn.dryWet.set(slot.dryWet)
                    sn.dryWet.snap()
                    sn.setBypassed(effectiveBypass)
                    sn.inCircuit.snap()
                }
                // TUNE has a low-latency path of its own: AUTO takes it while this track is
                // monitored with Low Latency Mode on (set before its latency is read).
                // CONVEROOM plays the slot's own impulse response (IR LOAD), or its rooms.
                if let room = sn.processor as? ConveroomModule { room.useImpulse(file: slot.impulseFile) }
                if let tune = sn.processor as? TuneModule {
                    tune.latencyChoice = Int((slot.parameters["tune.latency"] ?? 0).rounded())
                    tune.lowLatencyWanted = lowLatencyChannels.contains(track.id)
                }
                // Other latency-mode kit effects retain their existing configuration. PITCHLINE's
                // effective mode was captured in the new slot before its dry delay was allocated.
                if pitchConfig == nil, let modes = (sn.processor as? KitEffectProcessor)?.dsp as? KitLatencyModes {
                    let saved = KitState.decoded(slot.auState)?.values
                    modes.setLatencyValues(modes.latencyParameters.map { id in
                        saved?[id] ?? slot.stockDescriptor?.automation?.spec(ParameterID(id))?.defaultValue ?? 0
                    })
                }
                // No plug-in is ever taken out for its delay, live or not: only the project's own
                // bypass and the global FX key take a slot out.
                let finalBypass = effectiveBypass || globalFXBypass
                if reused {
                    if sn.appliedBypass != finalBypass {
                        post(.bypass(slot: sn, bypassed: finalBypass))
                    }
                } else if finalBypass != effectiveBypass {
                    sn.setBypassed(finalBypass)
                    sn.inCircuit.snap()     // not visible to the audio thread yet
                }
                // SONG KEY: TUNE and PITCHLINE follow the project's key (whole-word write).
                if let follower = sn.processor as? SongKeyFollower ?? (sn.processor as? KitEffectProcessor)?.dsp as? SongKeyFollower {
                    let heardShift = track.kind.isTrack ? project.masterPitchOffset(track) : project.masterPitchSemitones
                    follower.songMask = MasterPitchRules.shiftedMask(project.key.mask, by: heardShift)
                }
                sn.appliedParameters = slot.parameters
                sn.appliedDryWet = slot.dryWet
                sn.appliedBypass = finalBypass
                sn.channel = n
                if let rack = sn.processor as? Series500InsertProcessor {
                    for child in rack.children { child.node.channel = n }
                }
                newSlots[i] = sn
                // Sidechain: the slot listens to another channel's key.
                if let receiver = sn.processor as? SidechainReceiver {
                    var feed: SidechainFeed? = nil
                    if let src = slot.sidechainSource, let tap = taps[src] {
                        feed = SidechainFeed(receiver: receiver, tap: tap, sourceIndex: keyIndex[src] ?? -1)
                    } else if let input = slot.sidechainInput {
                        feed = SidechainFeed(receiver: receiver, tap: inputKeyTap, sourceIndex: -1, inputSide: input.rawValue)
                    }
                    if let feed {
                        if keyFeeds.isEmpty { keyFeeds = Array(repeating: nil, count: order.count) }
                        keyFeeds[i] = feed
                    }
                }
            }

            // Green slots: MIDI processors (AUv3 MIDI effects and the built-in ones), in slot order.
            var midiStages: [MidiStage] = []
            // Record MIDI to Track Here: the stages up to and including the marked slot.
            var midiRecordStages = 0
            for m in track.midiRack.slots where !deferred {
                guard let m else { continue }
                if let component = m.source.auv3Component {
                    liveInstances.insert(m.instanceID)
                    let u = unit(for: m.instanceID, component: component, kind: .midiEffect, savedState: m.auState)
                    if !m.bypassed { midiStages.append(.au(u)) }
                } else if let typeID = m.source.internalTypeID, let d = MidiEffectCatalog.descriptor(for: typeID) {
                    liveMidiProcessors.insert(m.instanceID)
                    let proc = midiProcessor(for: m.instanceID, descriptor: d, parameters: m.parameters)
                    if let chord = proc as? ChordModule { chord.scaleMask = project.key.mask }
                    if !m.bypassed { midiStages.append(.internal(proc)) }
                }
                if m.instanceID == track.midiRack.recordAfter { midiRecordStages = midiStages.count }
            }

            var instrument: AUv3Unit? = nil
            var stockInstrument: StockInstrument? = nil
            // A built-in instrument's extra outputs (OUT 2 …) and the auxes they feed.
            var multiOut: StockMultiOutput? = nil
            var multiOutBuses: [ChannelEntry.AuxOut] = []
            if !deferred, let inst = track.instrument {
                if let component = inst.source.auv3Component {
                    liveInstances.insert(inst.instanceID)
                    instrument = unit(for: inst.instanceID, component: component, kind: .instrument, savedState: inst.auState)
                    instrumentIDs[n.id] = inst.instanceID
                } else if let typeID = inst.source.internalTypeID, let stock = StockCatalog.descriptor(for: typeID), stock.kind == .instrument {
                    liveInstances.insert(inst.instanceID)
                    let wasNew = stockInstances[inst.instanceID] == nil
                    let si = stockInstance(for: inst.instanceID, descriptor: stock, savedState: inst.auState)
                    if wasNew { si.instrument?.prepare(sampleRate: sampleRate, maximumFrames: maxFrames, clock: hostClock) }
                    stockInstrument = si.instrument
                    instrumentIDs[n.id] = inst.instanceID
                    if let m = si.instrument as? StockMultiOutput {
                        let live = si as? StockLiveOutputs
                        if let routes = live?.outputRoutes ?? stock.auxOutputs?(inst.auState) {
                            multiOutBuses = AudioEngine.auxOuts(routes, outputs: m.auxOutputCount, buses: project.buses)
                            if !multiOutBuses.isEmpty { multiOut = m }
                        }
                        live?.outputsRouted(Set(multiOutBuses.map(\.output)), auxes: project.buses.map { (id: $0.id.uuidString, name: $0.name) })
                    }
                }
            }

            let framesPerBeat = sampleRate * 60 / max(project.tempo, 1)
            var plays: [RegionPlay] = []
            // A frozen track plays its render from the song start: no instrument, MIDI or
            // plug-ins run (they stay in the project for Unfreeze).
            var frozenPlay: RegionPlay? = nil
            if let frozen = track.frozenClipID, let original = clips.buffer(for: frozen) {
                let clip = project.audioClips.first { $0.id == frozen }
                let shift = off ? 0 : project.masterPitchDelta(track, clip: clip)
                let buffer = masterPitch.buffer(source: original, semitones: shift, sampleRate: sampleRate) ?? original
                let lengthBeats = Double(buffer.frames) / framesPerBeat
                frozenPlay = RegionPlay(startFrames: 0, endFrames: Int64(buffer.frames), offsetFrames: 0, looped: false, gain: 1,
                                        buffer: buffer, contentFrames: Int64(buffer.frames),
                                        startBeats: 0, offsetBeats: 0, lengthBeats: lengthBeats, fadeInFrames: 0, fadeOutFrames: 0)
            }
            // A sequencer lane with its window open plays its pattern on a loop instead of its clips.
            let trackRegions = project.playedRegions(track)
            for region in trackRegions.sorted(by: { $0.startBeats < $1.startBeats }) where !region.muted {
                let buffer = region.kind == .audio ? regionBuffer(region, track: track, project: project, applyMasterPitch: !off && frozenPlay == nil) : nil
                if region.kind == .audio && buffer == nil { continue }
                if let buffer { nextRegionPlayBuffers[region.id] = buffer }
                // Delay only audio playback, never MIDI or the arrangement's visual position.
                // Both bounds move together so the region's audible duration is unchanged.
                let audioDelayFrames = region.kind == .audio
                    ? Int64(Double(region.audioDelayMilliseconds) * sampleRate / 1000.0)
                    : 0
                plays.append(RegionPlay(
                    startFrames: AudioEngine.frame(atBeat: region.startBeats, framesPerBeat: framesPerBeat) + audioDelayFrames,
                    endFrames: AudioEngine.frame(atBeat: region.endBeats, framesPerBeat: framesPerBeat) + audioDelayFrames,
                    offsetFrames: Int64(region.offsetBeats * framesPerBeat),
                    looped: region.looped,
                    gain: Gain.linear(fromDecibels: Float(region.gainDecibels)),
                    buffer: buffer,
                    contentFrames: region.kind == .audio && region.looped
                        ? AudioLoopWindow.periodFrames(beats: region.audioLoopPeriod, framesPerBeat: framesPerBeat)
                        : Int64(buffer?.frames ?? 0),
                    startBeats: region.startBeats, offsetBeats: region.offsetBeats, lengthBeats: region.lengthBeats,
                    fadeInFrames: Int64(region.fadeInBeats * framesPerBeat), fadeOutFrames: Int64(region.fadeOutBeats * framesPerBeat),
                    loopAnchorFrames: Int64(region.audioLoopAnchor * framesPerBeat)))
            }

            // Muted audio regions keep their stretch ready (and drawn) for when they come back.
            for region in trackRegions where region.muted && region.kind == .audio {
                if let buffer = regionBuffer(region, track: track, project: project, applyMasterPitch: !off && frozenPlay == nil) { nextRegionPlayBuffers[region.id] = buffer }
            }

            var player: MidiTrackPlayer? = nil
            var plan: MidiPlan? = nil
            if track.kind == .midi && !off {
                let p = self.player(for: track.id)
                // A sequencer stack's row plays pads, not pitches: Scale Lock leaves it alone.
                p.scaleMask = project.key.scaleLock && !project.isPadTrack(track.id) ? project.key.mask : 0      // whole-word write, read next block
                p.scaleRoot = project.key.root
                p.mapToWhites = project.key.mapToWhites
                p.rejectOut = project.key.rejectOut
                // Track Inspector › MIDI Input / MIDI In Channel (Model/MIDIInputRouting.swift).
                p.inputFilter = MIDIInputRouting.filter(device: track.midiInputDevice, channel: track.midiInputChannel,
                                                        portID: midiInput.portID(named:))
                // Track Inspector › Transpose, Velocity, limits, Delay, No Reset with the Song
                // Transpose (Model/TrackPlayback.swift). A sequencer row plays pads: never transposed by the song.
                let shape = track.playback.shape(songTranspose: project.songTranspose, ignoresSong: project.isPadTrack(track.id),
                                                 tempo: project.tempo)
                p.shape = shape
                // Settings › App › Recording › Chase Notes. Written here, read on the next jump.
                p.chaseNotes = AppSettings.shared.chaseNotes
                // Unchanged regions keep their plan: no rebuild on every edit elsewhere in a big
                // project, and the player keeps its place (a new plan makes it search again).
                // Follow Chords (Model/ChordFollow.swift): a chord change rebuilds the plan.
                let follow = project.isPadTrack(track.id) ? nil : ChordFollowMap(mode: track.playback.chordFollow, chords: chordFollowChords)
                if let cached = midiPlanCache[track.id], cached.regions == trackRegions, cached.shape == shape, cached.follow == follow {
                    plan = cached.plan
                } else {
                    let built = MidiPlan.build(regions: trackRegions, shape: shape, follow: follow)
                    midiPlanCache[track.id] = (trackRegions, shape, follow, built)
                    plan = built
                }
                player = p
            }
            // A song-side target (automation lane, modulation route) → what the audio thread drives.
            func planTarget(_ t: AutomationTarget) -> AutomationPlan.Target? {
                switch t {
                case .volume: return .fader
                case .pan: return .pan
                case .send(let k): return .send(k)
                case .parameter(let instance, let id):
                    if let address = AUv3Parameter.address(of: id), let u = units[instance] { return .unit(u, address) }
                    if let i = newSlots.firstIndex(where: { $0?.instanceID == instance }), let sn = newSlots[i] { return .slot(sn, id) }
                    for sn in newSlots.compactMap({ $0 }) {
                        guard let rack = sn.processor as? Series500InsertProcessor else { continue }
                        if let child = rack.children.first(where: { $0.saved.instanceID == instance || $0.node.instanceID == instance }) {
                            return .slot(child.node, id)
                        }
                    }
                    if let inst = track.instrument, inst.instanceID == instance,
                       let si = stockInstances[instance]?.instrument as? StockAutomatedInstrument { return .instrument(si, id.rawValue) }
                    return nil
                case .dryWet(let instance):
                    if let i = newSlots.firstIndex(where: { $0?.instanceID == instance }), let sn = newSlots[i] { return .dryWet(sn) }
                    for sn in newSlots.compactMap({ $0 }) {
                        guard let rack = sn.processor as? Series500InsertProcessor else { continue }
                        if let child = rack.children.first(where: { $0.saved.instanceID == instance || $0.node.instanceID == instance }) {
                            return .dryWet(child.node)
                        }
                    }
                    return nil
                case .immersive(let axis):
                    return panFor[track.id].map { .immersive($0, axis) }
                case .vca:
                    return nil      // played from the group's lane below, on every member
                }
            }
            // Automation lanes → a plan the audio thread can walk.
            var autoLanes: [AutomationPlan.Lane] = []
            var autoLaneModels: [AutomationTarget] = []
            if track.automationMode != .off {
                // A lane being written right now (Model/Session+AutomationWrite.swift) stands aside:
                // its control's own value sounds until the pass ends.
                // A Step Sequencer automation row stands in for its track's own lane while the
                // steps play (Project.playedAutomation, Model/Session+StepSequencer.swift).
                for lane in project.playedAutomation(track) where lane.enabled && !lane.points.isEmpty
                    && !suspendedAutomation.contains(AutomationPassKey(channel: track.id, target: lane.target)) {
                    let pts = lane.sorted
                    if let target = planTarget(lane.target) {
                        autoLanes.append(AutomationPlan.Lane(target: target, beats: pts.map(\.beat), values: pts.map(\.value), curves: pts.map(\.playCurve)))
                        autoLaneModels.append(lane.target)
                    }
                }
            }
            // The group's VCA lane plays on every member, in the first channel's mode.
            if let v = vcaLane {
                let pts = v.lane.sorted
                autoLanes.append(AutomationPlan.Lane(target: .vca(floor: MixGroups.vcaFloor, muted: v.group.vcaMute),
                                                     beats: pts.map(\.beat), values: pts.map(\.value), curves: pts.map(\.playCurve)))
                autoLaneModels.append(v.lane.target)
            }
            let automation: AutomationPlan? = autoLanes.isEmpty ? nil : AutomationPlan(lanes: autoLanes)
            // Modulation (Engine/ModulationPlan.swift): the routes whose targets are here.
            let modulation = modulationPlan(for: track, automationTargets: autoLaneModels,
                                            keyTap: { $0 == track.id ? nil : taps[$0] }, resolve: planTarget)
            // Stock plug-ins that keep their state in the project: show / play the project's
            // copy (undo, redo, paste) and learn which of their parameters have lanes.
            var automatedIDs: [UUID: Set<ParameterID>] = [:]
            if track.automationMode != .off {
                for lane in project.playedAutomation(track) where lane.enabled && !lane.points.isEmpty {
                    if case .parameter(let instance, let id) = lane.target { automatedIDs[instance, default: []].insert(id) }
                }
            }
            for slot in track.rack.loaded {
                guard let p = stockInstances[slot.instanceID] as? StockProjectState else { continue }
                p.projectStateChanged(slot.auState)
                p.automatedParameters(automatedIDs[slot.instanceID] ?? [])
            }
            // The same for a built-in instrument that keeps its state in the project (Q-Sampler).
            if let inst = track.instrument, let p = stockInstances[inst.instanceID] as? StockProjectState {
                p.projectStateChanged(inst.auState)
                p.automatedParameters(automatedIDs[inst.instanceID] ?? [])
            }
            let sampler = track.instrument.flatMap { stockInstances[$0.instanceID] as? QuickSamplerInstance }
            if let sampler {
                sampler.masterPitchChanged = { [weak self] in
                    guard let self, !self.offlineRenderActive else { return }
                    self.pluginStateChanged?()
                }
                // Q-Sampler's actual source shifts at identical frame indices, including
                // Classic/One Shot/Slice/Hot Cues. Never transpose its MIDI trigger keys.
                sampler.setMasterPitch(off || track.frozenClipID != nil || track.instrument?.bypassed == true ? 0 :
                                       project.masterPitchSamplerDelta(track, patch: sampler.patch))
            }
            let hasInstrument = instrument != nil || stockInstrument != nil
            // The preview synth only when there is nothing else to sound the track.
            let preview = (player != nil && !hasInstrument && !(deferred && track.instrument != nil)) ? previews[track.id] : nil
            if player != nil && !hasInstrument { instrumentIDs[n.id] = AudioEngine.previewInstanceID(for: track.id) }
            if off {
                // Switched off: nothing of the track runs (no source, plug-ins, automation, input or
                // sends); the graph clears its buffers and skips it (GraphSnapshot.renderFront).
                var offEntry = ChannelEntry(node: n, slots: Array(repeating: nil, count: Rack.totalSlots), midiStages: [], instrument: nil, stockInstrument: nil,
                                            inputMonitor: false, automation: nil, player: nil, plan: nil, preview: nil, regions: [])
                offEntry.off = true
                return offEntry
            }
            if let frozenPlay {
                // Frozen (Model/TrackFreeze.swift). Pre Fader: only the render plays (it already
                // has trim, console and every plug-in); volume / pan / send automation still runs,
                // plug-in lanes are left out. Source Only: the render replaces the instrument,
                // MIDI FX and regions; trim, console and the Audio FX run on it as usual.
                if let through = track.freezeCommitPosition {
                    // Commit Through This Effect: the render holds the source, trim, console and the
                    // Audio FX up to the commit point; the ones after it run live on it.
                    var live = newSlots
                    for i in 0...min(through, live.count - 1) { live[i] = nil }
                    let liveNodes = Set(live.compactMap { $0.map(ObjectIdentifier.init) })
                    let liveUnits = AudioEngine.auv3Units(in: live)
                    let liveLanes = autoLanes.filter { lane in
                        switch lane.target {
                        case .instrument: return false
                        case .slot(let sn, _), .dryWet(let sn): return liveNodes.contains(ObjectIdentifier(sn))
                        case .unit(let u, _): return liveUnits.contains(ObjectIdentifier(u))
                        default: return true
                        }
                    }
                    var committed = ChannelEntry(node: n, slots: live, midiStages: [], instrument: nil, stockInstrument: nil,
                                                 inputMonitor: false, automation: liveLanes.isEmpty ? nil : AutomationPlan(lanes: liveLanes),
                                                 player: nil, plan: nil, preview: nil, regions: [frozenPlay])
                    committed.stripInRender = true
                    committed.keyTap = taps[track.id]
                    committed.keyFeeds = keyFeeds
                    return committed
                }
                if track.freezeMode == .sourceOnly {
                    // The instrument and MIDI FX are in the render; the Audio FX (AUv3s too) play live.
                    let liveUnits = AudioEngine.auv3Units(in: newSlots)
                    let liveLanes = autoLanes.filter { lane in
                        switch lane.target {
                        case .instrument: return false
                        case .unit(let u, _): return liveUnits.contains(ObjectIdentifier(u))
                        default: return true
                        }
                    }
                    var sourceFrozen = ChannelEntry(node: n, slots: newSlots, midiStages: [], instrument: nil, stockInstrument: nil,
                                                    inputMonitor: false, automation: liveLanes.isEmpty ? nil : AutomationPlan(lanes: liveLanes), player: nil, plan: nil, preview: nil, regions: [frozenPlay])
                    sourceFrozen.keyTap = taps[track.id]
                    sourceFrozen.keyFeeds = keyFeeds
                    return sourceFrozen
                }
                let mixLanes = autoLanes.filter { lane in
                    switch lane.target { case .slot, .dryWet, .instrument, .unit: return false; default: return true }
                }
                var frozenEntry = ChannelEntry(node: n, slots: Array(repeating: nil, count: Rack.totalSlots), midiStages: [], instrument: nil, stockInstrument: nil,
                                               inputMonitor: false, automation: mixLanes.isEmpty ? nil : AutomationPlan(lanes: mixLanes),
                                               player: nil, plan: nil, preview: nil, regions: [frozenPlay], frozen: true)
                frozenEntry.keyTap = taps[track.id]
                return frozenEntry
            }
            // An instrument turned off stays loaded (state, window) but is left out of the
            // chain; `hasInstrument` above still counts it, so the preview synth stays quiet too.
            let instrumentOn = track.instrument?.bypassed != true
            var entry = ChannelEntry(node: n, slots: newSlots, midiStages: midiStages,
                                     instrument: instrumentOn ? instrument : nil, stockInstrument: instrumentOn ? stockInstrument : nil,
                                     inputMonitor: InputMonitoring.wantsInput(isAudio: track.kind == .audio, mode: track.monitor, armed: track.recordArmed,
                                                                              frozen: false, softwareMonitoring: softwareMonitoring), automation: automation, player: player, plan: plan, preview: preview, regions: plays)
            entry.midiRecordStages = midiRecordStages
            entry.masterPitchSemitones = sampler == nil ? project.masterPitchOffset(track) : 0
            entry.inputSide = track.audioInput.rawValue
            entry.modulation = modulation
            if instrumentOn, let multiOut {
                entry.multiOut = multiOut
                entry.multiOutBuses = multiOutBuses
            }
            entry.keyTap = taps[track.id]
            entry.keyFeeds = keyFeeds
            if instrumentOn, let instrument, instrument.acceptsExternalInstrumentKey, let inst = track.instrument {
                if let src = inst.sidechainSource, let tap = taps[src], src != track.id {
                    entry.instrumentKey = SidechainFeed(receiver: instrument, tap: tap, sourceIndex: keyIndex[src] ?? -1)
                } else if let input = inst.sidechainInput {
                    entry.instrumentKey = SidechainFeed(receiver: instrument, tap: inputKeyTap, sourceIndex: -1, inputSide: input.rawValue)
                }
            }
            entry.modKeySources = track.modulation.keySources.compactMap { $0 == track.id ? nil : keyIndex[$0] }
            entry.musicEffects = newSlots.compactMap { slot -> AUv3Unit? in
                guard let slot, !slot.appliedBypass,
                      let unit = (slot.processor as? AUv3EffectProcessor)?.unit,
                      unit.takesMIDI else { return nil }
                return unit
            }
            entry.noteEffects = newSlots.compactMap { slot -> NoteListeningProcessor? in
                guard let slot, !slot.appliedBypass, let p = slot.processor as? NoteListeningProcessor, p.listensToNotes else { return nil }
                return p
            }
            entry.linksControl = newSlots.contains { slot in (slot?.processor as? KitEffectProcessor)?.dsp is OpticalDSP }
            return entry
        }

        // Route Effects Rack before Audio FX: a channel whose rack order just swapped keeps the old
        // order for the audio thread to fade out (ChannelNode.renderRack(entry:)); a rebuild within
        // 100 ms of the swap carries it on, so a quick second edit can't cut the dip short.
        let uptime = ProcessInfo.processInfo.systemUptime
        func followRackOrder(_ e: ChannelEntry, _ track: Track) -> ChannelEntry {
            var e = e
            let n = e.node, first = track.rack.efxRackFirst
            defer { n.appliedEfxRackFirst = first }
            guard let was = n.appliedEfxRackFirst, !e.off, !e.frozen else { e.orderFlip = n.orderFlip; return e }
            func previous() -> ChannelEntry? { old?.allEntries.first { $0.node === n } }
            if was != first {
                n.orderFlip &+= 1
                n.orderFlipUptime = uptime
                if let p = previous() { e.fadeFromSlots = p.slots; e.fadeFromKeys = p.keyFeeds }
            } else if uptime - n.orderFlipUptime < 0.1, let p = previous(), p.orderFlip == n.orderFlip {
                e.fadeFromSlots = p.fadeFromSlots
                e.fadeFromKeys = p.fadeFromKeys
            }
            e.orderFlip = n.orderFlip
            return e
        }
        func node(followingOrder track: Track) -> ChannelEntry { followRackOrder(node(for: track), track) }

        var tracks = project.tracks.map(node(followingOrder:))
        // Internal MIDI In / MIDI Out Channel (Model/InternalMIDI.swift). Keys aimed at a track
        // that takes another track's MIDI start at the head of its chain.
        for i in tracks.indices {
            tracks[i].midiSource = midiSources[i]
            tracks[i].midiOutChannel = UInt8(project.tracks[i].midiOutChannel ?? 0)
        }
        for i in tracks.indices where midiSources[i] >= 0 { tracks[midiRoots[i]].keyboardAliases.append(project.tracks[i].id) }
        var buses = project.buses.map(node(followingOrder:))
        if midiPlanCache.count > project.tracks.count {
            let ids = Set(project.tracks.map(\.id))
            for id in midiPlanCache.keys where !ids.contains(id) { midiPlanCache[id] = nil }
        }
        var master = node(followingOrder: project.master)

        // Plug-in delay compensation (Model/DelayCompensation.swift): every connection delayed
        // so the mix meets in time. Lines are reused while a connection keeps its length.
        let nt = tracks.count
        let channelEntries = tracks + buses
        // Each channel's own latency: its instrument (AUv3 or built-in) and every plug-in.
        let ownLatency = channelEntries.map(\.latency)
        let sendSlots = project.buses.count
        let allChannels = project.tracks + project.buses
        // The sends that sound (turned up or automated): the only ones the audio thread visits,
        // so a project with many auxes costs nothing for the sends that are off.
        let usedSends = allChannels.map { c -> [Int] in
            (0..<sendSlots).filter { k in
                (k < c.sendLevels.count && c.sendLevels[k] > 0) || c.automation.contains { $0.target == .send(k) && !$0.points.isEmpty }
            }
        }
        for c in channelEntries.indices {
            let bank = channelEntries[c].node.latestBank
            if c < nt { tracks[c].sendBank = bank; tracks[c].sendBuses = usedSends[c] }
            else { buses[c - nt].sendBank = bank; buses[c - nt].sendBuses = usedSends[c] }
        }
        let monitoredSet = Set(monitoredIndices)
        // Audio input monitoring stays undelayed. MIDI live paths need both choices:
        // direct for key audition/recording, compensated for ordinary written playback.
        // Allocate the MIDI route's normal compensation lines here, never in a render.
        let audioLive = allChannels.indices.map { i in i < nt && monitoredSet.contains(i) }
        let midiLive = allChannels.indices.map { i in
            i < nt && ((lowLatencyMode && liveMIDI.contains(i))
                       || (allChannels[i].kind == .midi && allChannels[i].recordArmed))
        }
        let live = allChannels.indices.map { audioLive[$0] || midiLive[$0] }
        // A routed instrument also plays written notes from its MIDI input chain, even if
        // its own roll is empty. Resolve once on the main thread; no walks in render.
        let ownWritten = tracks.map { e in
            e.plan?.events.isEmpty == false || e.regions.contains(where: { $0.buffer != nil })
        }
        let plan = delayCompensation
            ? DelayCompensation.plan(rack: ownLatency, targets: routing.targets, order: routing.order, sends: usedSends,
                                     trackCount: nt, summing: allChannels.indices.map { $0 >= nt || routing.mains[$0] }, live: audioLive,
                                     masterRack: master.latency, sendSlots: sendSlots)
            : DelayCompensation.Plan.none(channels: channelEntries.count, sends: sendSlots)
        var lines: [String: CompensationDelay] = [:]
        func line(_ key: String, _ samples: Int) -> CompensationDelay? {
            guard samples > 0 else { return nil }
            let d = (!rebuildingAll ? compensationLines[key].flatMap { $0.delay == samples ? $0 : nil } : nil) ?? CompensationDelay(delay: samples)
            lines[key] = d
            return d
        }
        if plan.output.count == channelEntries.count {
            for c in channelEntries.indices {
                let id = allChannels[c].id.uuidString
                let out = line(id + ".out", plan.output[c])
                var sends: [CompensationDelay?] = []
                if plan.sends[c].contains(where: { $0 > 0 }) {
                    sends = plan.sends[c].indices.map { k in line(id + ".send\(k)", plan.sends[c][k]) }
                }
                if c < nt {
                    tracks[c].compOutput = out; tracks[c].compSends = sends; tracks[c].liveShift = live[c]
                    tracks[c].midiLiveTiming = midiLive[c]
                    tracks[c].hasWrittenPlayback = MIDILiveTiming.hasWrittenPlayback(at: c, ownWritten: ownWritten, sources: midiSources)
                } else {
                    buses[c - nt].compOutput = out; buses[c - nt].compSends = sends
                }
            }
        }
        compensationLines = lines
        // Sidechain keys wait for the listening slot's path (DelayCompensation.keyDelay), so a
        // key from a track meets the audio it ducks or shapes on the same sample.
        var keyLines: [String: SidechainKeyLine] = [:]
        func timeKeys(_ e: inout ChannelEntry, receiver: Int, id: UUID) {
            guard delayCompensation else { return }
            if let feed = e.instrumentKey, feed.inputSide < 0, feed.sourceIndex >= 0,
               DelayCompensation.keyInSameBlock(source: feed.sourceIndex, receiver: receiver, trackCount: nt,
                                                order: routing.order, mains: routing.mains) {
                let wait = DelayCompensation.keyDelay(plan, source: feed.sourceIndex, receiver: receiver, rack: ownLatency, before: 0)
                if wait > 0 {
                    let key = id.uuidString + ".instrumentKey"
                    let kept = rebuildingAll ? nil : self.keyLines[key].flatMap { $0.delay == wait ? $0 : nil }
                    let line = kept ?? SidechainKeyLine(delay: wait, maximumFrames: maxFrames)
                    keyLines[key] = line
                    e.instrumentKey?.line = line
                }
            }
            for i in e.keyFeeds.indices {
                guard let feed = e.keyFeeds[i], feed.inputSide < 0, feed.sourceIndex >= 0,
                      DelayCompensation.keyInSameBlock(source: feed.sourceIndex, receiver: receiver, trackCount: nt,
                                                       order: routing.order, mains: routing.mains) else { continue }
                let wait = DelayCompensation.keyDelay(plan, source: feed.sourceIndex, receiver: receiver, rack: ownLatency,
                                                      before: e.sourceLatency + e.slotLatency(before: i))
                guard wait > 0 else { continue }
                let key = id.uuidString + ".key\(i)"
                let kept = rebuildingAll ? nil : self.keyLines[key].flatMap { $0.delay == wait ? $0 : nil }
                let l = kept ?? SidechainKeyLine(delay: wait, maximumFrames: maxFrames)
                keyLines[key] = l
                e.keyFeeds[i]?.line = l
            }
        }
        for c in tracks.indices { timeKeys(&tracks[c], receiver: c, id: allChannels[c].id) }
        for b in buses.indices { timeKeys(&buses[b], receiver: nt + b, id: allChannels[nt + b].id) }
        timeKeys(&master, receiver: -1, id: project.master.id)
        self.keyLines = keyLines
        // Render-ahead: every track but a monitored or record-armed one gets its ahead buffer
        // (the same one as in the last graph, so a track rendering ahead carries on).
        var keptAhead: [UUID: AheadTrack] = [:]
        if renderAhead != nil {
            for c in 0..<nt where !live[c] {
                let id = allChannels[c].id
                let a = aheadTracks[id] ?? AheadTrack()
                keptAhead[id] = a
                tracks[c].ahead = a
            }
        }
        aheadTracks = keptAhead
        if plan.total != compensationFrames {
            compensationFrames = plan.total
            post(.compensation(Int64(plan.total)))
        }
        generation += 1
        var immersiveGraph: ImmersiveGraph? = nil
        if project.immersive.enabled {
            let channels = project.tracks + project.buses
            var objectNumber: [UUID: Int] = [:]
            for (k, id) in project.immersiveObjectChannels().enumerated() { objectNumber[id] = k }
            immersiveGraph = ImmersiveGraph(bus: immersiveBus, pans: channels.map { panFor[$0.id] },
                                            objectIndex: channels.map { objectNumber[$0.id] ?? -1 })
        }
        let snap = GraphSnapshot(generation: generation, tracks: tracks, buses: buses, master: master, maximumFrames: maxFrames,
                                 trackTargets: routing.targets, renderOrder: routing.order, stackMains: routing.mains,
                                 immersive: immersiveGraph, renderAhead: renderAhead)

        let (channelIDs, moduleIDs) = Self.telemetryIDs(snap, instrumentIDs: instrumentIDs)

        post(.transportSettings(tempo: project.tempo, beatsPerBar: project.timeSignature.beatsPerBar,
                                transport: project.transport))
        post(.songEnd(beats: project.songEndBeats))
        post(.monitorLevel(project.monitorLevel))

        prefetchClips(of: snap, project: project)

        snapshotLock.withLock {
            // If the audio thread has not adopted the previous pending snapshot yet, this
            // one simply replaces it (the old pending was never used, so freeing it here is
            // fine: we are on the main thread).
            pending = snap
            uiSnapshot = snap
        }
        // Prune stale samples/CPU readings once at graph change, not in the audio callback or
        // every display tick. In particular a deleted track's last loud reading cannot be fed
        // to the screen as a fresh reading from the next project forever.
        telemetryIdentity = TelemetryIdentity(generation: snap.generation, channels: channelIDs, modules: moduleIDs)
        TelemetryIdentity.retain(&publishedChannels, ids: telemetryIdentity.channels)
        TelemetryIdentity.retain(&publishedModules, ids: telemetryIdentity.modules)
        TelemetryIdentity.retain(&dspTicksSinceRefresh, ids: telemetryIdentity.channels)
        TelemetryIdentity.retain(&dspPeakSinceRefresh, ids: telemetryIdentity.channels)
        telemetryLock.withLock {
            stagingChannelIDs = channelIDs
            stagingModuleIDs = moduleIDs
            stagingChannels = Array(repeating: ChannelTelemetry(), count: channelIDs.count)
            stagingModules = Array(repeating: ModuleTelemetry(), count: moduleIDs.count)
            stagingGeneration = snap.generation
            stagingFresh = false
        }
        dropUnits(keeping: liveInstances, project: project)
        drainRetired()
        health.snapshotGeneration = generation
    }

    /// Telemetry staging IDs for a snapshot: every channel, and every instrument, slot and 500
    /// RACK child module in render order. Built off the audio thread; swapped in under the
    /// telemetry lock.
    private static func telemetryIDs(_ snap: GraphSnapshot, instrumentIDs: [UUID: UUID]) -> (channels: [UUID], modules: [UUID]) {
        var channelIDs: [UUID] = []
        var moduleIDs: [UUID] = []
        for e in snap.allEntries {
            channelIDs.append(e.node.id)
            if e.instrument != nil { moduleIDs.append(instrumentIDs[e.node.id] ?? Self.previewInstanceID(for: e.node.id)) }
            for s in e.slots {
                guard let s else { continue }
                moduleIDs.append(s.instanceID)
                if let rack = s.processor as? Series500InsertProcessor {
                    for child in rack.children { moduleIDs.append(child.node.instanceID) }
                }
            }
        }
        return (channelIDs, moduleIDs)
    }

    /// Clip files (Engine/ClipMemory.swift): the regions this snapshot plays and the cycle, so
    /// their next seconds are read into memory ahead of the playhead.
    private func prefetchClips(of snap: GraphSnapshot, project: Project) {
        let cycleTransport = project.transport
        let framesPerBeat = sampleRate * 60 / max(20, min(400, project.tempo))
        let prefetchCycle: (start: Int64, end: Int64)? = cycleTransport.loopEnabled
            ? (Int64((cycleTransport.loopStartBeats * framesPerBeat).rounded()), Int64((cycleTransport.loopEndBeats * framesPerBeat).rounded()))
            : nil
        var prefetchRegions: [RegionPlay] = []
        for t in snap.tracks { prefetchRegions.append(contentsOf: t.regions) }
        prefetcher.setRegions(prefetchRegions, cycle: prefetchCycle, sampleRate: sampleRate)
    }

    /// Units for slots that no longer exist are dropped from the dictionary; the retired
    /// snapshot still holds them until the audio thread has let go. What each one was set to is
    /// held for its next load and the next save.
    private func dropUnits(keeping liveInstances: Set<UUID>, project: Project) {
        for (id, u) in units where !liveInstances.contains(id) {
            held.keep(id, state: u.currentStateData(), slotState: project.pluginSlotState(id))
            u.stopParameterObservation()
            units[id] = nil
        }
        for (id, i) in stockInstances where !liveInstances.contains(id) {
            held.keep(id, state: i.stateData(), slotState: project.pluginSlotState(id))
            stockInstances[id] = nil
        }
        for id in stereoFields.keys where project.pluginSlot(id) == nil { stereoFields[id] = nil }
        for id in midiProcessors.keys where !liveMidiProcessors.contains(id) { midiProcessors[id] = nil }
    }

    /// A stable telemetry key for a track's preview synth (so its lamp can be watched).
    static func previewInstanceID(for trackID: UUID) -> UUID {
        var bytes = trackID.uuid
        bytes.0 ^= 0x5A
        return UUID(uuid: bytes)
    }


    static func processorTypeID(for source: PluginSource) -> String {
        switch source {
        case .internalModule(let t): return t
        case .auv3(let c): return "auv3:" + c.fourCharCodes
        }
    }

    /// Main thread. Free snapshots the audio thread has finished with.
    func drainRetired() {
        var toFree: [GraphSnapshot] = []
        snapshotLock.withLock {
            for i in retired.indices {
                // A render-ahead worker still rendering from it: next time.
                if let r = retired[i], !(renderAhead?.isInUse(r) ?? false) { toFree.append(r); retired[i] = nil }
            }
        }
        toFree.removeAll()   // released here, on the main thread
    }

    // MARK: Mailbox

    enum EngineMessage {
        case parameter(slot: SlotNode, id: ParameterID, value: Double)
        case midiParameter(MidiProcessor, channel: ChannelNode?, id: ParameterID, value: Double)
        case dryWet(slot: SlotNode, value: Double)
        case bypass(slot: SlotNode, bypassed: Bool)
        case channelTrim(ChannelNode, decibels: Double)
        case channelFader(ChannelNode, decibels: Double)
        /// A group's VCA moved (Model/MixGroups.swift): its gain on one member channel.
        case channelVCA(ChannelNode, gain: Double)
        /// Pattern Mode / Song Mode: the track's audio clips fade out or back in.
        case regionGate(ChannelNode, open: Bool)
        case channelPan(ChannelNode, value: Double)
        /// Pan Options: Stereo Pan (true) or Balance, and Stereo Pan's spread.
        case channelPanMode(ChannelNode, stereo: Bool, width: Double)
        /// A send's level / where it taps the channel (Post Pan / Post Fader / Pre Fader), into the
        /// channel's newest send bank (`ChannelNode.latestBank`), so a bank on its way keeps it.
        case channelSend(SendBank, index: Int, level: Double)
        case channelSendMode(SendBank, index: Int, mode: SendMode)
        case console(ChannelNode, id: ParameterID, value: Double, active: Bool)
        case channelMute(ChannelNode, Bool)
        case channelSolo(ChannelNode, Bool)
        case testTone(ChannelNode, enabled: Bool, frequencyHz: Double, levelDecibels: Double)
        case midiTarget(UUID?)
        case metronome(Bool)
        case metronomeConfig(MetronomeConfig)
        case articulation(ChannelNode, key: Int)
        case record(Bool)
        /// Recording only keeps what lands at or after this beat (the count-in bar is never kept).
        case recordFrom(beats: Double)
        /// Starts a take in one step: keep from `beats`, click `countInBeats` beats before it
        /// (a full, even 1-2-3-4 ending exactly on the take's first frame), record, play.
        case startTake(beats: Double, countInBeats: Int)
        case play, stop, returnToStart
        case locate(beats: Double)
        /// Tempo, metre, the cycle and Label Punch's locators (one message, so they always agree).
        case transportSettings(tempo: Double, beatsPerBar: Int, transport: TransportState)
        /// The Song End marker (beats): playback stops there (Model/SongEnd.swift).
        case songEnd(beats: Double)
        /// Whether reaching the song end stops the transport (off while a track renders).
        case songEndStops(Bool)
        case monitorLevel(Double)
        case monitorMono(Bool)
        case spaces(SpacesPlan)
        /// Input monitoring (Model/InputMonitoring.swift): the session's gate (false = held), the
        /// howl detector on / off, letting monitoring back after a howl, the take offset.
        case monitorGate(Bool)
        case feedbackDetection(Bool)
        case feedbackReset
        case recordLatency(audio: Int64, midi: Int64, presentation: Int64)
        /// The mix's total compensation delay (Model/DelayCompensation.swift).
        case compensation(Int64)
        /// Immersive (Engine/ImmersiveBus.swift): a channel's 3D placement, the monitoring choice,
        /// the listener's head (head tracking).
        case immersivePlacement(ImmersivePanNode, ImmersivePlacement)
        case immersiveMonitor(ImmersiveMonitor)
        case immersiveHead(yaw: Double, pitch: Double, roll: Double)

        /// Messages that move the song position or start / stop it.
        var isTransport: Bool {
            switch self {
            case .play, .stop, .returnToStart, .locate, .record, .recordFrom, .startTake: return true
            default: return false
            }
        }
    }

    /// Main thread. Never blocks the audio thread; the audio thread may skip a block if it
    /// finds the lock busy, which only delays the change by one block.
    func post(_ message: EngineMessage) {
        // An offline render owns the transport; a stray Space or locate would move it mid-render.
        if offlineRenderActive, message.isTransport, renderOwnPost { return }
        // Anything else from the screen waits for the render's end (an export goes on while the
        // song is edited): a playhead move is remembered, play / record are dropped.
        if offlineRenderActive, !renderOwnPost {
            switch message {
            case .locate(let beats): renderHold.hold(message, .position(beats: beats))
            case .returnToStart: renderHold.hold(message, .position(beats: 0))
            default: renderHold.hold(message, message.isTransport ? .drop : .hold)
            }
            return
        }
        enqueue(message)
    }

    /// Main thread. `post` without the render gate (the render's own transport moves).
    private func enqueue(_ message: EngineMessage) {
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

    /// Audio thread. A message for a track's front that cannot be queued yet (its queue is full)
    /// stays in the mailbox, with everything after it, for the next block.
    private func drainMailbox() {
        guard mailboxLock.tryLock() else { return }
        while mailboxCount > 0 {
            if let m = mailbox[mailboxHead], !handle(m) { break }
            // Leave the slot populated (no release on this thread); it is overwritten later.
            mailboxHead = (mailboxHead + 1) % mailbox.count
            mailboxCount -= 1
        }
        mailboxLock.unlock()
    }

    /// Audio thread. A change to a track's front goes into that track's `frontChanges`, to be
    /// applied by whichever thread renders the front next (the audio thread itself for a live
    /// track, the same block). false = that queue is full.
    @discardableResult
    private func handle(_ m: EngineMessage) -> Bool {
        switch m {
        case let .parameter(slot, id, value):
            guard let c = slot.channel else { slot.processor.setParameter(id, value: value); return true }
            return c.frontChanges.push(.parameter(slot, id, value))
        case let .midiParameter(proc, channel, id, value):
            guard let c = channel else { proc.setParameter(id, value: value); return true }
            return c.frontChanges.push(.midiParameter(proc, id, value))
        case let .dryWet(slot, value):
            guard let c = slot.channel else { slot.dryWet.set(value); return true }
            return c.frontChanges.push(.dryWet(slot, value))
        case let .bypass(slot, bypassed):
            guard let c = slot.channel else { slot.setBypassed(bypassed); return true }
            return c.frontChanges.push(.bypass(slot, bypassed))
        case let .channelTrim(c, dB):
            return c.frontChanges.push(.trim(Gain.linear(fromDecibels: dB)))
        case let .channelFader(c, dB):
            c.fader.set(Gain.linear(fromDecibels: dB))
        case let .channelVCA(c, gain):
            c.vcaGain = Float(max(0, gain))
        case let .regionGate(c, open):
            return c.frontChanges.push(.regionGate(open))
        case let .channelPan(c, v):
            c.pan.set(v)
        case let .channelPanMode(c, stereo, width):
            c.stereoPan = stereo
            c.stereoWidth.set(width)
        case let .channelSend(b, index, level):
            if index >= 0 && index < b.capacity { b.levels[index].set(level) }
        case let .console(c, id, value, active):
            return c.frontChanges.push(.console(id, value, active))
        case let .channelSendMode(b, index, mode):
            if index >= 0 && index < b.capacity { b.modes[index] = mode }
        case let .channelMute(c, on):
            c.mute = on
        case let .channelSolo(c, on):
            c.solo = on
        case let .testTone(c, enabled, hz, dB):
            return c.frontChanges.push(.testTone(enabled: enabled, increment: 2 * Double.pi * hz / sampleRate,
                                                 level: enabled ? Gain.linear(fromDecibels: dB) : 0))
        case let .midiTarget(id):
            midiTarget = id
        case let .metronome(on):
            metronomeOn = on
        case let .metronomeConfig(c):
            metronomeConfig = c
        case let .articulation(n, key):
            return n.frontChanges.push(.articulation(key))
        case let .record(on):
            recording = on
        case let .recordFrom(beats):
            recordFromFrames = AudioEngine.frame(atBeat: beats, framesPerBeat: sampleRate * 60 / tempo)
        case let .startTake(beats, count):
            let fpb = sampleRate * 60 / tempo
            recordFromFrames = AudioEngine.frame(atBeat: beats, framesPerBeat: fpb)
            countInBeats = max(0, count)
            recording = true
            transportRun &+= 1
            positionFrames = AudioEngine.takeStartFrame(recordFrom: recordFromFrames, countInBeats: countInBeats, framesPerBeat: fpb,
                                                        preRollFrames: Int64(AudioEngine.countInPreRollSeconds * sampleRate))
            resetMetronomeRun()
            playing = true
        case .play:
            if !playing { transportRun &+= 1; resetMetronomeRun() }
            playing = true
        case .stop:
            if playing { transportRun &+= 1 }
            playing = false
        case .returnToStart:
            if clockOwnsPosition { break }
            positionFrames = 0          // always the song start (user: Return = 0:0, cycle or not)
            if playing { transportRun &+= 1; resetMetronomeRun() }
        case let .locate(beats):
            if clockOwnsPosition { break }
            positionFrames = AudioEngine.frame(atBeat: beats, framesPerBeat: sampleRate * 60 / tempo)
            if playing { transportRun &+= 1; resetMetronomeRun() }
        case let .transportSettings(t, bpb, tr):
            // A new tempo keeps the playhead on the same beat (the song position is kept in
            // frames, so it is rescaled with it): a tempo slider moved while playing, or the
            // tempo following an external clock, never makes the song jump.
            let newTempo = max(20, min(400, t))
            if newTempo != tempo {
                let ratio = tempo / newTempo
                positionFrames = Int64((Double(positionFrames) * ratio).rounded())
                recordFromFrames = Int64((Double(recordFromFrames) * ratio).rounded())
                audibleRunStart = Int64((Double(audibleRunStart) * ratio).rounded())
            }
            tempo = newTempo
            beatsPerBar = max(1, bpb)
            loopEnabled = tr.loopEnabled
            loopStartFrames = AudioEngine.frame(atBeat: tr.loopStartBeats, framesPerBeat: sampleRate * 60 / tempo)
            loopEndFrames = AudioEngine.frame(atBeat: tr.loopEndBeats, framesPerBeat: sampleRate * 60 / tempo)
            punchEnabled = tr.punchEnabled
            punchInFrames = AudioEngine.frame(atBeat: tr.punchInBeats, framesPerBeat: sampleRate * 60 / tempo)
            punchOutFrames = AudioEngine.frame(atBeat: tr.punchOutBeats, framesPerBeat: sampleRate * 60 / tempo)
            songEndFrames = AudioEngine.frame(atBeat: songEndBeats, framesPerBeat: sampleRate * 60 / tempo)
        case let .songEnd(beats):
            songEndBeats = max(0, beats)
            songEndFrames = AudioEngine.frame(atBeat: songEndBeats, framesPerBeat: sampleRate * 60 / tempo)
        case let .songEndStops(on):
            songEndStops = on
        case let .monitorLevel(v):
            monitorLevel.set(v)
        case let .monitorMono(on):
            monoMonitor = on
        case let .spaces(plan):
            spacesMonitor.set(plan, sampleRate: sampleRate)
        case let .monitorGate(open):
            monitorGateOpen = open
        case let .feedbackDetection(on):
            feedbackDetection = on
            feedbackDetector.reset()
        case .feedbackReset:
            feedbackMuted = false
            feedbackDetector.reset()
        case let .recordLatency(audio, midi, presentation):
            recordLatencyFrames = max(0, audio)
            midiRecordLatencyFrames = max(0, midi)
            outputPresentationFrames = max(0, presentation)
        case let .compensation(frames):
            compensationDelayFrames = max(0, frames)
            clickDelay.setDelay(Int(min(frames, Int64(VariableDelay.capacity - 1))))
        case let .immersivePlacement(node, placement):
            node.target = placement
        case let .immersiveMonitor(choice):
            immersiveBus.monitorChoice = choice
        case let .immersiveHead(yaw, pitch, roll):
            immersiveBus.binaural.setHead(yaw: yaw, pitch: pitch, roll: roll)
        }
        return true
    }

    // MARK: Render

    /// Audio thread.
    private func render(frameCount: Int, bufferList: UnsafeMutablePointer<AudioBufferList>, hostTime: UInt64) {
        let started = DSPClock.now()
        defer { measureLoad(started: started, frames: frameCount) }
        DenormalGuard.flushToZero()
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        guard buffers.count >= 2,
              let outL = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let outR = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        // More than two channels (the metronome on Output 3-4 …): the mix stays on 1-2 and every
        // other channel starts silent; the click is added to its pair below.
        if buffers.count > 2 {
            for c in 2..<buffers.count {
                buffers[c].mData?.assumingMemoryBound(to: Float.self).update(repeating: 0, count: frameCount)
            }
        }

        adoptPendingSnapshot()
        drainMailbox()

        guard let snap = current else {
            outL.update(repeating: 0, count: frameCount)
            outR.update(repeating: 0, count: frameCount)
            return
        }

        if frameCount > snap.maximumFrames { overruns += 1 }
        if clockFollower.active { followExternalClock(hostTime: hostTime, frames: frameCount) }
        let pulseOn = pulseChannelWanted >= 0 && pulseChannelWanted < buffers.count && frameCount <= AudioEngine.maximumFrames * 4

        let midiCount = midiInput.drain(into: blockMIDI, capacity: blockMIDICapacity)
        let inFrames = min(frameCount, AudioEngine.maximumFrames * 4)
        let takeLive = inputEnabled && recording && playing && anyArmedAudio
        // Monitoring stays one block behind the input at most: a backlog (clock drift, a stall)
        // is dropped, except while a take writes (a dropped stretch would be a hole in it).
        if inputEnabled {
            let quantum = inputQuantum.load(ordering: .relaxed)
            let backlog = snap.anyInputMonitor && !takeLive ? max(inFrames * 2, quantum * 3) : nil
            // Prime a full render block after a discontinuity. A missing buffer fades out
            // and recovers rather than repeating a hard zero edge each mismatched callback.
            let read = inputRing.popWithStatus(into: inputL, inputR, count: inFrames, keeping: backlog,
                                            minimumReady: inputPrimed ? 0 : inFrames + quantum)
            inputFramesReady = read.frames
            inputFramesDropped = read.dropped
            if read.frames < inFrames {
                inputPrimed = false
                monitorGain.set(0); monitorGain.snap()
            } else { inputPrimed = true }
        } else if snap.inputKey != nil {
            inputFramesReady = 0
            inputFramesDropped = 0
            inputL.update(repeating: 0, count: inFrames)
            inputR.update(repeating: 0, count: inFrames)
        }
        // Input Gain (Settings › App › Audio): a change glides across this block.
        let gain = softwareInputGain, from = appliedInputGain
        if inputEnabled && inFrames > 0 && (gain != 1 || from != 1) {
            if from == gain {
                for i in 0..<inFrames { inputL[i] *= gain; inputR[i] *= gain }
            } else {
                let step = (gain - from) / Float(inFrames)
                for i in 0..<inFrames { let g = from + step * Float(i + 1); inputL[i] *= g; inputR[i] *= g }
            }
        }
        appliedInputGain = gain
        let monitored = monitoredInput(snap: snap, frames: inFrames)
        // Record: while the transport records and plays, the input goes to the record ring too.
        // Label Punch records per sub-block instead (below), so punch in and out land on exact frames.
        // Takes are timed by `recordPosition`: the song position minus the round trip, so what was
        // played against what was heard lands where it was heard (Model/InputMonitoring.swift).
        let recordPosition = positionFrames - recordLatencyFrames - compensationDelayFrames
        if !punchEnabled {
            // A pass starts once the take's time reaches the first frame it may keep. With Cycle
            // on, every lap is its own pass (Model/CycleRuler.swift › CycleLaps), cut on the lap's
            // exact frame in the take's own time, so each lap becomes a take in one take folder.
            let shouldRecord = takeLive && (recordingAudio ? positionFrames >= max(0, recordFromFrames)
                                                           : recordPosition >= max(0, recordFromFrames))
            if shouldRecord && !recordingAudio { beginRecordPass(at: recordPosition) }
            if !shouldRecord { recordingAudio = false }
            if recordingAudio { recordCycleLaps(count: inFrames) }
        } else if !takeLive {
            recordingAudio = false
        }
        // Flashback: while playing with the input on (an audio track armed or monitoring it) and no
        // take running, the input goes to the rolling history (no audio is buffered while
        // stopped), per sub-block, so a cycle wrap starts a new stretch (its own lap) on its exact frame.
        let flashbackInput = inputEnabled && playing && !recording && !recordingAudio
        if !flashbackInput { flashbackAudio.markBreak() }
        // Immersive speaker monitoring writes past outputs 1-2: hand it the device's buffers.
        let bus = immersiveBus
        let outboard = OutboardIO.shared
        outboard.beginCallback(frames: frameCount)
        if snap.immersive != nil {
            bus.deviceOutCount = min(buffers.count, 32)
            for c in 0..<bus.deviceOutCount { bus.deviceOut[c] = buffers[c].mData?.assumingMemoryBound(to: Float.self) }
        }
        var offset = 0
        while offset < frameCount {
            bus.deviceOffset = offset
            outboard.deviceOffset = offset
            // Split at the cycle end so the wrap lands on an exact frame (see `framesToCycleEnd`).
            let hasInputFrames = offset < inFrames
            let available = (hasInputFrames ? inFrames : frameCount) - offset
            let n = framesToSongEnd(framesToCycleEnd(min(available, snap.maximumFrames)))
            if punchEnabled && takeLive { recordPunch(frames: n, offset: offset, inFrames: inFrames) }
            // The device input as a sidechain key, for the slots that listen to it (silence past the input).
            if let key = snap.inputKey { key.capture(inputL + min(offset, inFrames), inputR + min(offset, inFrames), frames: max(0, min(n, inFrames - offset))) }
            if flashbackInput && offset < inFrames {
                flashbackAudio.push(inputL + offset, inputR + offset, count: min(n, inFrames - offset),
                                    songFrame: positionFrames - recordLatencyFrames - compensationDelayFrames, playing: playing, clock: clockFrames,
                                    run: transportRun, lap: cycleLap)
            }
            let workers = spreadAcrossCores ? renderWorkers : nil
            // Render-ahead only while the mix needs the other cores (the same switch as spreading,
            // `SpreadSwitch`): a light session renders every track live, sample for sample, with
            // no hand-overs and no workers waking each block. A track rendering ahead when the
            // switch goes off plays out what it has and carries on live from exactly there.
            let aheadOn = renderAhead != nil && spreadAcrossCores && !RenderContext.offline
            if aheadOn { publishAheadTransport() }
            opticalLink.beginCycle()
            snap.render(frames: n, playing: playing, host: hostTiming(), positionFrames: positionFrames, monitorLevel: &monitorLevel,
                        midi: blockMIDI, midiCount: offset == 0 ? midiCount : 0, midiTarget: midiTarget,
                        inputL: UnsafePointer(monitored.left + (hasInputFrames ? offset : 0)), inputR: UnsafePointer(monitored.right + (hasInputFrames ? offset : 0)),
                        outL: outL + offset, outR: outR + offset, monoMonitor: monoMonitor, monitorInput: hasInputFrames && monitored.on,
                        workers: workers, aheadOn: aheadOn)
            if let workers { blockWaitTicks &+= workers.lastWaitTicks }
            renderMetronome(frames: n, buffers: buffers, offset: offset)
            if snap.immersive == nil && !snap.masterHasSpaces {
                spacesMonitor.render(outL + offset, outR + offset, frames: n, sampleRate: sampleRate)
            }
            midiClock.audioBlock(hostTime: hostTime &+ UInt64(Double(offset) / max(sampleRate, 1) * MIDIClockOutput.hostPerSecond),
                                 frames: n, sampleRate: sampleRate, tempo: tempo, positionFrames: positionFrames, playing: playing,
                                 run: transportRun, lap: cycleLap)
            if pulseOn {
                midiClock.renderPulse(into: pulseScratch + offset, frames: n, sampleRate: sampleRate, tempo: tempo,
                                      heardFrame: positionFrames - compensationDelayFrames, playing: playing)
            }
            advanceTransport(frames: n)
            clockFrames += Int64(n)
            offset += n
        }

        // OUTPOST's sends out of their pairs (outputs 3-4 and up, when the interface has them).
        outboard.copySends(into: { c in c < buffers.count ? buffers[c].mData?.assumingMemoryBound(to: Float.self) : nil }, frames: frameCount)
        // Sync Pulse: its output carries only the pulse (on Output 1 or 2 it takes that side of the mix).
        if pulseOn, let out = buffers[pulseChannelWanted].mData?.assumingMemoryBound(to: Float.self) {
            out.update(from: pulseScratch, count: frameCount)
        }

        // The screen reads telemetry at most 120 times a second: with small buffers (64 samples
        // is 750 buffers a second) publishing every one is wasted work, so it goes out about
        // every 4 ms. Nothing is lost in between: the channels and modules keep accumulating
        // their maxima, sums and DSP time until the next publish.
        framesSincePublish += frameCount
        if framesSincePublish >= Int(sampleRate * 0.004) {
            framesSincePublish = 0
            publishTelemetry(snap)
        }
        if snap.immersive != nil { bus.publish() }
    }

    /// Audio thread. How much of the buffer's time this render took. Over 100 % the device
    /// missed its deadline: a click or "static" in the output.
    @inline(__always) private func measureLoad(started: UInt64, frames: Int) {
        guard frames > 0, sampleRate > 0 else { return }
        let wall = DSPClock.now() &- started
        let bufferSeconds = Double(frames) / sampleRate
        let load = Float(Double(wall) * ticksToSeconds / bufferSeconds)
        // Time-based, so the reading means the same at any buffer size (a fixed share per
        // buffer averaged over 85 ms at 64 frames but 1.4 s at 1,024): the average over about
        // half a second, the peak falling back about 28 % a second.
        dspLoadAverage += (load - dspLoadAverage) * Float(DSPLoadMeter.smoothing(period: bufferSeconds))
        dspLoadPeak = max(load, dspLoadPeak * Float(DSPLoadMeter.peakFall(period: bufferSeconds)))
        if load >= 1 { dspOverloads &+= 1 }
        // The same mix on one core: without the waiting, with the other cores' track time.
        var workTicks = wall
        if let w = renderWorkers {
            workTicks = (wall &- min(wall, blockWaitTicks)) &+ w.takeWorkerTicks()
        }
        if let ahead = renderAhead { workTicks &+= ahead.takeWorkTicks() }
        blockWaitTicks = 0
        let work = Float(Double(workTicks) * ticksToSeconds / bufferSeconds)
        dspWorkAverage += (work - dspWorkAverage) * 0.02
        spreadSwitch.update(work: work, average: dspWorkAverage, holdBlocks: Int(2 * sampleRate) / frames)
    }
    /// Audio thread: the transport as the render-ahead workers must predict it.
    @inline(__always) private func publishAheadTransport() {
        // The same sums as `hostTiming()`, so a chunk's timing is bit for bit the live block's.
        renderAhead?.setTransport(AheadTransport(
            sampleRate: sampleRate, tempo: tempo, recording: recording,
            cycling: loopEnabled && loopEndFrames > loopStartFrames, loopStartFrames: loopStartFrames, loopEndFrames: loopEndFrames,
            beatsPerBar: beatsPerBar, recordFromBeat: max(0, Double(recordFromFrames) / max(sampleRate, 1) * tempo / 60),
            punchInBeat: punchEnabled ? Double(punchInFrames) / max(sampleRate, 1) * tempo / 60 : -Double.infinity,
            punchOutBeat: punchEnabled ? Double(punchOutFrames) / max(sampleRate, 1) * tempo / 60 : Double.infinity))
    }

    /// Audio thread: this buffer's waiting for the other cores (summed over its sub-blocks).
    private var blockWaitTicks: UInt64 = 0

    // MARK: Offline renders (Bounce, Freeze, Bounce in Place, Join)

    /// The open WAV of a background render (a class, so the render queue can close it).
    private final class OfflineWriter {
        var file: AVAudioFile?
        init(_ file: AVAudioFile) { self.file = file }
    }

    /// A render's Cancel: the main thread writes it, the render queue (never the audio thread)
    /// reads it once a block, so a lock is fine here.
    private final class OfflineCancelFlag {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
        func set(_ on: Bool) { lock.lock(); value = on; lock.unlock() }
    }

    /// Main thread. True while a bounce / freeze / join renders on `renderQueue`. Meanwhile the
    /// device stays paused (nothing restarts it), and transport messages from the UI are dropped
    /// so the render owns the song position.
    private(set) var offlineRenderActive = false
    private let renderQueue = DispatchQueue(label: "DAWBREAKER.offline-render", qos: .userInitiated)
    /// Set on the main thread by `cancelOfflineRender`, read by the render queue between blocks.
    private let offlineCancel = OfflineCancelFlag()

    /// Main thread: stops the running offline render after the block it is on. Its completion
    /// gets `false`, the half-written file is closed, and the live graph comes back as for any
    /// finished render. Nothing happens when no render runs.
    func cancelOfflineRender() {
        guard offlineRenderActive else { return }
        offlineCancel.set(true)
    }

    /// Main thread. Bounce: pauses the device, renders the song from the start through every
    /// track, rack, bus and the master rack (effects included) into a 32-bit float WAV (so an
    /// export keeps every bit and any level over 0 dBFS until its own bit depth) OFF the main
    /// thread (the screen keeps moving), then puts the transport back and restarts the device.
    /// `progress` and `completion` arrive on the main thread; completion gets false if the file
    /// could not be written or another render is running.
    /// `stream` (Export Mix): every block goes straight to the export's own file as it renders
    /// (Engine/DubEncoder.swift, `ExportStream`) and nothing is written at `url`.
    func bounce(to url: URL, frames totalFrames: Int64, using renderProject: Project? = nil, restore liveProject: Project? = nil,
                stream: ExportStream? = nil,
                progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) {
        runOffline(capture: nil, preRack: false, fromBeat: 0, frames: totalFrames, to: url, floatFile: true,
                   using: renderProject, restore: liveProject, stream: stream, progress: progress, completion: completion)
    }

    /// Main thread. One track's sound, from `fromBeat` for `totalFrames`, into a 24-bit stereo
    /// WAV at `url`: after its plug-ins (Freeze, Bounce in Place) or its source alone (`preRack`,
    /// for joining audio). Fader, pan, mute and sends are not in it. `renderProject` (optional) is
    /// rendered instead of the live one, e.g. with the other regions muted; the live project is
    /// put back afterwards. Renders off the main thread, like the mix bounce.
    /// `through` (Commit Through This Effect): the sound after the Audio FX at that position in
    /// the processing order, the ones after it left out.
    /// `postFader` (Bounce in Place with volume / pan): after the fader and pan instead, mute and
    /// solo as the render project has them. `floatFile`: 32-bit float, so a level over 0 dBFS
    /// survives until Normalize looks at it.
    func renderTrack(_ trackID: UUID, preRack: Bool, through: Int? = nil, postFader: Bool = false, floatFile: Bool = false,
                     fromBeat: Double, frames totalFrames: Int64, to url: URL,
                     using renderProject: Project? = nil, restore liveProject: Project? = nil,
                     progress: @escaping (Double) -> Void = { _ in }, completion: @escaping (Bool) -> Void) {
        runOffline(capture: trackID, preRack: preRack && !postFader, through: postFader ? -1 : (through ?? -1), postFader: postFader,
                   fromBeat: fromBeat, frames: totalFrames, to: url, floatFile: floatFile,
                   using: renderProject, restore: liveProject, progress: progress, completion: completion)
    }

    /// Main thread. The shared body of every offline render. The device is paused first, so
    /// the render queue is the only thread running the graph (it plays the audio thread's part:
    /// snapshot adoption, mailbox, transport). Everything that touches the session or AVAudioEngine
    /// happens back on the main thread.
    /// Main thread. An immersive export (Engine/ImmersiveExport.swift): the song from the start
    /// rendered with the immersive master in the job's mode, every block handed to the job, which
    /// writes its file. Completion gets the file, or the error.
    func renderImmersive(_ job: ImmersiveExportJob, frames totalFrames: Int64, progress: @escaping (Double) -> Void,
                         completion: @escaping (Result<URL, Error>) -> Void) {
        var outcome: Result<URL, Error> = .failure(WaveWriter.WriteError(message: "another render is running"))
        runOffline(capture: nil, preRack: false, fromBeat: 0, frames: totalFrames, to: job.url, floatFile: false,
                   using: nil, restore: nil, immersive: job, finished: { outcome = $0 },
                   progress: progress, completion: { _ in completion(outcome) })
    }

    private func runOffline(capture trackID: UUID?, preRack: Bool, through: Int = -1, postFader: Bool = false, fromBeat: Double, frames totalFrames: Int64, to url: URL,
                            floatFile: Bool, using renderProject: Project?, restore liveProject: Project?,
                            immersive job: ImmersiveExportJob? = nil, stream: ExportStream? = nil, finished: ((Result<URL, Error>) -> Void)? = nil,
                            progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) {
        guard !offlineRenderActive else { completion(false); return }
        offlineCancel.set(false)
        let wasPlaying = playing
        let resumeBeats = Double(positionFrames) / sampleRate * tempo / 60
        offlineRenderActive = true
        avEngine.pause()
        // Offline from here (the device is paused): plug-ins that render better without a
        // deadline (RED CLIP's 4x oversampling) report that path's latency, so the graph is
        // applied again to compensate it. `finish` puts the live path back.
        RenderContext.offline = true
        if let renderProject { applyNow(renderProject) } else if let p = lastAppliedProject { applyNow(p) }
        // Follow Tempo stretches and note-edit renders still running: wait for them, so the render hears the audio
        // on the grid, not the unstretched clip (Engine/FlexCache.swift).
        waitForFlex { [weak self] in
            self?.runOfflineBody(capture: trackID, preRack: preRack, through: through, postFader: postFader, fromBeat: fromBeat, frames: totalFrames, to: url,
                                 immersive: job, stream: stream, finished: finished,
                                 floatFile: floatFile, restore: liveProject, wasPlaying: wasPlaying, resumeBeats: resumeBeats,
                                 progress: progress, completion: completion)
        }
    }

    /// Main thread: runs `body` once no Follow Tempo stretch is rendering, after re-applying the
    /// project so the snapshot holds the finished stretches.
    private func waitForFlex(_ body: @escaping () -> Void) {
        guard !offlineCancel.isSet else { body(); return }
        guard clipRenderPreparing else { body(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            // Rebuild on each settled set of upstream prints. It may enqueue Flex and then
            // Master Pitch for the newly transposed immutable input, so wait through the chain.
            if !self.clipRenderPreparing, let p = self.lastAppliedProject { self.applyNow(p) }
            self.waitForFlex(body)
        }
    }

    private func runOfflineBody(capture trackID: UUID?, preRack: Bool, through: Int, postFader: Bool, fromBeat: Double, frames totalFrames: Int64, to url: URL,
                                immersive job: ImmersiveExportJob?, stream: ExportStream?, finished: ((Result<URL, Error>) -> Void)?,
                                floatFile: Bool, restore liveProject: Project?, wasPlaying: Bool, resumeBeats: Double,
                                progress: @escaping (Double) -> Void, completion: @escaping (Bool) -> Void) {
        // A whole-mix render stops at the Song End marker (its tail rings on); a track's render
        // (Freeze, Bounce in Place) plays its clips wherever they sit.
        enqueue(.songEndStops(trackID == nil))
        enqueue(.stop); enqueue(.locate(beats: fromBeat)); enqueue(.play)

        let finish: (Bool) -> Void = { [weak self] ok in
            guard let self else { completion(ok); return }
            self.enqueue(.stop)
            self.enqueue(.songEndStops(true))
            RenderContext.offline = false
            // The song as it is now: edited while an export ran (held), else as it was before.
            // Messages first, then the song: its apply sends every value that differs from what
            // the graph has, so an older held move never outlives a later edit (an Undo).
            let held = self.renderHold.release()
            for m in held.messages { self.enqueue(m) }
            if let p = held.project ?? liveProject ?? self.lastAppliedProject { self.applyNow(p) }
            self.enqueue(.locate(beats: held.position ?? resumeBeats))
            if wasPlaying { self.enqueue(.play) }
            self.offlineRenderActive = false
            self.ensureRunning()
            completion(ok)
        }

        if clipRenderFailed || offlineCancel.isSet {
            job?.cancel()
            finished?(.failure(WaveWriter.WriteError(message: offlineCancel.isSet ? "Render cancelled" : "Audio pitch render could not prepare every source")))
            finish(false); return
        }
        let block = AudioEngine.maximumFrames
        // An immersive export writes its own file (the job), Export Mix its stream; everything
        // else writes a stereo WAV.
        var opened: AVAudioFile? = nil
        if job == nil && stream == nil {
            opened = try? AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: floatFile ? 32 : 24, AVLinearPCMIsFloatKey: floatFile, AVLinearPCMIsNonInterleaved: false])
        }
        guard totalFrames > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(block)),
              job != nil || stream != nil || opened != nil,
              let data = buffer.floatChannelData else {
            job?.cancel()
            finished?(.failure(WaveWriter.WriteError(message: "the render could not start")))
            finish(false); return
        }
        // Held only through this box, and let go on the render queue, so the WAV is closed
        // (header written) before completion runs.
        let writer = opened.map { OfflineWriter($0) }
        // The immersive master during the render: the export's mode and writer, or (a bounce, the
        // deck's tape, a freeze) the stereo downmix. Put back to monitoring when it is done.
        let bus = immersiveBus
        bus.mode = job?.options.renderMode ?? .stereo
        bus.sink = job
        // Plug-in latency: the mix (or the captured track after its instrument and plug-ins) comes
        // out this much late. That much more is rendered and the start is dropped, so the file
        // lines up with the timeline (Model/DelayCompensation.swift).
        let skip: Int64 = trackID.map { id in Int64(uiSnapshot?.captureLatency(of: id, preRack: preRack, through: through) ?? 0) } ?? Int64(compensationFrames)
        // Every core (Use All CPU Cores): the tracks render side by side, block by block, as in
        // live playback, with the same result to the sample (tools/dspsession); a render has no
        // deadline, so they always spread, light song or not. The device is paused, so the
        // render queue is the pool's only caller.
        let workers = useAllCores ? renderWorkers : nil
        progress(0)
        renderQueue.async { [self] in
            // No realtime deadline here (`RenderContext.offline`, set in runOffline): processors
            // do helper-thread work inline (PRISM EQ's LINEAR PHASE designs every change on time).
            let mixL = UnsafeMutablePointer<Float>.allocate(capacity: block), mixR = UnsafeMutablePointer<Float>.allocate(capacity: block)
            var done: Int64 = 0
            var lastPercent = -1
            var ok = true
            let renderTotal = totalFrames + skip
            while done < renderTotal {
                // Cancel (the progress card's key): stop here; nothing more is written.
                if offlineCancel.isSet {
                    finished?(.failure(WaveWriter.WriteError(message: "the render was cancelled")))
                    ok = false; break
                }
                // The dropped start renders in blocks that end exactly where the file starts.
                let skipping = done < skip
                let n = Int(min(Int64(block), (skipping ? skip : renderTotal) - done))
                bus.sink = skipping ? nil : job
                if let trackID {
                    data[0].update(repeating: 0, count: n); data[1].update(repeating: 0, count: n)
                    renderOffline(frames: n, outL: mixL, outR: mixR,
                                  capture: CaptureTap(channelID: trackID, preRack: preRack, throughSlot: through, postFader: postFader, left: data[0], right: data[1]),
                                  freeRetired: false, workers: workers)
                } else {
                    renderOffline(frames: n, outL: data[0], outR: data[1], freeRetired: false, workers: workers)
                }
                if let writer, !skipping {
                    buffer.frameLength = AVAudioFrameCount(n)
                    do { try writer.file?.write(from: buffer) } catch { ok = false; break }
                }
                if let stream, !skipping { stream.append(left: data[0], right: data[1], count: n) }
                if let error = job?.error { finished?(.failure(error)); ok = false; break }
                if stream?.error != nil { ok = false; break }
                done += Int64(n)
                let fraction = Double(done) / Double(max(renderTotal, 1))
                let percent = Int(fraction * 100)
                if percent != lastPercent {
                    lastPercent = percent
                    DispatchQueue.main.async { progress(fraction) }
                }
            }
            mixL.deallocate(); mixR.deallocate()
            writer?.file = nil
            bus.sink = nil
            bus.mode = .monitor
            if let job {
                if ok {
                    do { finished?(.success(try job.finish())) } catch { finished?(.failure(error)); ok = false }
                } else {
                    job.cancel()
                }
            }
            let result = ok
            DispatchQueue.main.async { finish(result) }
        }
    }

    /// Renders without an audio device, for the self-test and the bounce. Same
    /// steps as the realtime path, in blocks of `maximumFrames`.
    /// `freeRetired` false (the background render) leaves old snapshots for the main thread's
    /// display tick to free, so plug-ins are never released off the main thread.
    /// `workers`: the tracks' fronts on every core (the background render; the sound is the same).
    func renderOffline(frames: Int, outL: UnsafeMutablePointer<Float>, outR: UnsafeMutablePointer<Float>, capture: CaptureTap? = nil,
                       freeRetired: Bool = true, workers: RenderWorkers? = nil) {
        immersiveBus.deviceOutCount = 0          // offline: outputs 1-2 (and the export's writer) only
        DenormalGuard.flushToZero()
        var offset = 0
        while offset < frames {
            adoptPendingSnapshot()
            drainMailbox()
            let n = framesToSongEnd(framesToCycleEnd(min(frames - offset, AudioEngine.maximumFrames)))
            if let snap = current {
                for i in 0..<n { inputL[i] = 0; inputR[i] = 0 }
                opticalLink.beginCycle()
                snap.render(frames: n, playing: playing, host: hostTiming(), positionFrames: positionFrames, monitorLevel: &monitorLevel,
                            midi: blockMIDI, midiCount: 0, midiTarget: nil,
                            inputL: UnsafePointer(inputL), inputR: UnsafePointer(inputR),
                            outL: outL + offset, outR: outR + offset,
                            capture: capture.map { CaptureTap(channelID: $0.channelID, preRack: $0.preRack, throughSlot: $0.throughSlot, postFader: $0.postFader, left: $0.left + offset, right: $0.right + offset) },
                            workers: workers)
                advanceTransport(frames: n)
            } else {
                (outL + offset).update(repeating: 0, count: n)
                (outR + offset).update(repeating: 0, count: n)
            }
            offset += n
        }
        if freeRetired { drainRetired() }
    }

    /// Audio thread.
    private func adoptPendingSnapshot() {
        guard snapshotLock.tryLock() else { return }
        if let p = pending {
            // Park the old snapshot for the main thread to free. If every parking space is
            // taken, keep the current snapshot one more block rather than release here. The
            // render-ahead workers move to the new one before the old one is parked.
            if let old = current {
                if let i = retired.firstIndex(where: { $0 == nil }) {
                    renderAhead?.publish(p)
                    retired[i] = old
                    current = p
                    pending = nil
                }
            } else {
                renderAhead?.publish(p)
                current = p
                pending = nil
            }
        }
        snapshotLock.unlock()
    }

    /// Audio thread. The DAW's clock as the roll engines see it.
    @inline(__always) private func hostTiming() -> HostTiming {
        let beat = Double(positionFrames) / sampleRate * tempo / 60
        hostClock.tempo = tempo
        hostClock.beat = beat
        hostClock.playing = playing
        hostClock.recording = recording
        hostClock.cycling = loopEnabled && loopEndFrames > loopStartFrames
        let beatsPerFrame = tempo / (max(sampleRate, 1) * 60)
        hostClock.cycleStartBeat = Double(loopStartFrames) * beatsPerFrame
        hostClock.cycleEndBeat = Double(loopEndFrames) * beatsPerFrame
        hostClock.beatsPerBar = Double(beatsPerBar)
        hostClock.sampleRate = sampleRate
        hostClock.run = transportRun
        hostClock.lap = cycleLap
        SlotNode.transportPlaying = playing
        KitTransport.playing = playing
        return HostTiming(tempo: tempo, beat: beat, playing: playing, recording: recording, sampleRate: sampleRate, valid: true,
                          recordFromBeat: max(0, Double(recordFromFrames) / max(sampleRate, 1) * tempo / 60),
                          frame: positionFrames, clock: clockFrames, run: transportRun, lap: cycleLap,
                          punchInBeat: punchEnabled ? Double(punchInFrames) / max(sampleRate, 1) * tempo / 60 : -Double.infinity,
                          punchOutBeat: punchEnabled ? Double(punchOutFrames) / max(sampleRate, 1) * tempo / 60 : Double.infinity,
                          liveShiftBeats: Double(compensationDelayFrames) / max(sampleRate, 1) * tempo / 60,
                          midiInputShiftBeats: Double(midiRecordLatencyFrames) / max(sampleRate, 1) * tempo / 60,
                          captureCycleStartBeat: loopEnabled ? Double(loopStartFrames) * beatsPerFrame : 0,
                          captureCycleEndBeat: loopEnabled ? Double(loopEndFrames) * beatsPerFrame : 0,
                          captureCycleRunLap: audibleRunLap)
    }

    /// Audio thread. Start or seek a run without a delayed click from the old position.
    /// A normal cycle wrap is continuous audio, so its compensation line is not cleared.
    @inline(__always) private func resetMetronomeRun() {
        metronome.reset()
        clickDelay.reset()
        audibleRunStart = positionFrames
        audibleRunClock = clockFrames
        audibleRunLap = cycleLap
    }

    /// Audio thread. The metronome's clicks in this block (Bar / Group / Beat / Division, from
    /// Settings › Project › Metronome), added after the master on the chosen output pair; and the
    /// take's count-in (Settings › Project › Recording), which clicks even with the metronome off.
    /// Every click sits on an exact frame worked out from the song start (count-in: from the
    /// take's first frame), so each lands in exactly one block, never early, late or twice.
    @inline(__always) private func renderMetronome(frames: Int, buffers: UnsafeMutableAudioBufferListPointer, offset: Int) {
        let config = metronomeConfig
        let countingIn = recording && countInBeats > 0 && positionFrames < recordFromFrames
        if playing && tempo > 0 {
            let fpb = sampleRate * 60 / tempo
            if countingIn {
                // A full, evenly spaced count: beat 0 is the "1" (Bar sound when Bar is on), and the
                // beat after the last click is the take's first frame. Clicks even with every event off.
                let bpb = max(beatsPerBar, 1)
                AudioEngine.forEachCountInClick(position: positionFrames, frames: frames, recordFrom: recordFromFrames,
                                                beats: countInBeats, framesPerBeat: fpb) { at, beat in
                    let accent = beat % bpb == 0 && config.barOn
                    var sound = config.sound(accent ? .bar : .beat)
                    if !accent && !config.beatOn { sound = (config.beatHz, max(sound.level, 0.8)) }
                    metronome.schedule(frame: at, hz: sound.hz, level: sound.level)
                }
            }
            if metronomeOn && config.clicks(recording: recording) {
                let div = max(config.divisionsPerBeat, 1)
                let firstAllowed = countingIn ? recordFromFrames : Int64.min   // the count-in owns the beats before the take
                AudioEngine.forEachMetronomeStep(position: positionFrames, frames: frames, framesPerStep: fpb / Double(div)) { at, step in
                    guard positionFrames + Int64(at) >= firstAllowed,
                          let kind = config.event(atStep: step, beatsPerBar: beatsPerBar) else { return }
                    let sound = config.sound(kind)
                    metronome.schedule(frame: at, hz: sound.hz, level: sound.level)
                }
            }
        }
        let clicking = metronome.isBusy
        guard clicking || clickDelay.isBusy else { return }
        if clicking {
            metronome.render(frames: frames, tone: config.tone, volume: config.volume, left: clickL.pointer, right: clickR.pointer)
        }
        // Plug-in delay compensation: the clicks come out as late as the mix does.
        if clickDelay.delay > 0 {
            guard clickDelay.process(clickL.pointer, clickR.pointer, silent: !clicking, frames: frames) else { return }
        } else if !clicking {
            return
        }
        // Output 1-2 is buffers 0/1; Output 3-4 is 2/3 … (falls back to 1-2 if the pair is gone).
        var pair = config.outputPair
        if (pair + 1) * 2 > buffers.count { pair = 0 }
        guard let l = buffers[pair * 2].mData?.assumingMemoryBound(to: Float.self),
              let r = buffers[pair * 2 + 1].mData?.assumingMemoryBound(to: Float.self) else { return }
        let ol = l + offset, or = r + offset
        let cl = clickL.pointer, cr = clickR.pointer
        for i in 0..<frames {
            ol[i] += cl[i]
            or[i] += cr[i]
        }
    }

    /// Audio thread. The input the monitoring tracks hear this buffer: the device input through
    /// the gate's fade (feedback protection holds it at zero), and the howl detector. `on` false
    /// = no track hears input this buffer (nothing monitors, or the gate is fully closed).
    @inline(__always) private func monitoredInput(snap: GraphSnapshot, frames: Int) -> (left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, on: Bool) {
        guard inputEnabled && snap.anyInputMonitor else {
            // Nothing monitors: the next time something does, it fades in.
            monitorGain.set(0); monitorGain.snap()
            feedbackDetector.reset()
            monitorSplice.reset()
            monitorLastL = 0; monitorLastR = 0
            return (inputL, inputR, false)
        }
        if feedbackDetection && !feedbackMuted && monitorGateOpen {
            let peak = max(VectorOps.maxMagnitude(inputL, count: frames), VectorOps.maxMagnitude(inputR, count: frames))
            if feedbackDetector.feed(peak: peak, frames: frames, sampleRate: sampleRate) {
                feedbackMuted = true
                feedbackTrips &+= 1
                // A howl is cut at once, not faded.
                monitorGain.set(0); monitorGain.snap()
            }
        }
        let want: Double = (monitorGateOpen && !feedbackMuted) ? 1 : 0
        if want == 0 { monitorSplice.reset() }
        if inputFramesReady < frames {
            monitorSplice.reset()
            // Conceal an input discontinuity only in the heard monitor signal. Never fabricate
            // samples in the raw recording or on sidechain taps. Safety mute still wins.
            let fade = min(32, frames)
            for i in 0..<frames {
                let g = want > 0 && i < fade ? Float(fade-i-1) / Float(fade) : 0
                monitorL[i] = monitorLastL * g; monitorR[i] = monitorLastR * g
            }
            monitorLastL = 0; monitorLastR = 0
            monitorGain.set(0); monitorGain.snap()
            return (monitorL, monitorR, want > 0)
        }
        if inputFramesDropped > 0, want > 0 {
            monitorSplice.begin(left: monitorLastL, right: monitorLastR)
        }
        if Double(monitorGain.current) != want || !monitorGain.isSettled { monitorGain.set(want) }
        if monitorGain.isSettled && !monitorSplice.active {
            if monitorGain.current == 0 { monitorLastL = 0; monitorLastR = 0; return (inputL, inputR, false) }
            if frames > 0 { monitorLastL = inputL[frames-1]; monitorLastR = inputR[frames-1] }
            return (inputL, inputR, true)
        }
        for i in 0..<frames {
            let g = monitorGain.step()
            let (l, r) = monitorSplice.blend(left: inputL[i] * g, right: inputR[i] * g)
            monitorL[i] = l
            monitorR[i] = r
        }
        if frames > 0 { monitorLastL = monitorL[frames-1]; monitorLastR = monitorR[frames-1] }
        return (monitorL, monitorR, true)
    }

    /// Audio thread. A new stretch of recorded input starts at song frame `frame`.
    @inline(__always) private func beginRecordPass(at frame: Int64) {
        recordingAudio = true
        recordStartFrames = frame
        recordPassNextFrame = frame
        recordPass &+= 1
        recordPassStartTotal = recordRing.pushedTotal
    }

    /// Audio thread. A take without Label Punch: the input goes to the record ring. With Cycle on
    /// the take is cut into laps: the take's time runs on (latency included) past the wrap, and the
    /// frame where it reaches the cycle end starts a new pass at the cycle start. Without Cycle it
    /// is one pass. No allocation, at most a few steps per buffer.
    @inline(__always) private func recordCycleLaps(count: Int) {
        let cycling = loopEnabled && loopEndFrames > loopStartFrames
        var done = 0, steps = 0
        while done < count && steps < 8 {
            steps += 1
            let n = cycling ? CycleLaps.framesInLap(next: recordPassNextFrame, count: count - done,
                                                    cycleStart: loopStartFrames, cycleEnd: loopEndFrames)
                            : count - done
            if n > 0 {
                recordRing.push(inputL + done, inputR + done, count: n)
                done += n
                recordPassNextFrame += Int64(n)
            }
            if done < count { beginRecordPass(at: loopStartFrames) }   // the lap ended: the next lap's pass
        }
    }

    /// Audio thread. Label Punch: only the frames of this sub-block inside the punch range go to
    /// the record ring. Reaching punch out ends the pass; the next time the playhead comes back
    /// into the range (a cycle pass) a new pass starts, which the session writes as a new take.
    @inline(__always) private func recordPunch(frames n: Int, offset: Int, inFrames: Int) {
        let position = positionFrames - recordLatencyFrames - compensationDelayFrames      // the take's time (round trip removed)
        guard let kept = PunchRange.keptFrames(position: position, frames: n, punchIn: punchInFrames,
                                               punchOut: punchOutFrames, recordFrom: recordFromFrames) else {
            recordingAudio = false
            return
        }
        // A wrap (or locate) back to before where the open pass got to starts a new pass.
        if recordingAudio && kept.lower != recordPassNextFrame { recordingAudio = false }
        if !recordingAudio { beginRecordPass(at: kept.lower) }
        let first = offset + Int(kept.lower - position)
        let count = min(Int(kept.upper - kept.lower), inFrames - first)
        if count > 0 { recordRing.push(inputL + first, inputR + first, count: count) }
        recordPassNextFrame = kept.upper
        // Punch out inside this sub-block: the pass is complete.
        if kept.upper >= punchOutFrames { recordingAudio = false }
    }

    /// Audio thread. How much of a sub-block of `frames` to render before the cycle end.
    /// The device buffer (256 frames or more) almost never ends exactly on the cycle end. Rendering
    /// the whole buffer and wrapping afterwards played a few ms past the end, then jumped to
    /// cycle start + that overshoot, so whatever sits right on the cycle start (the first notes of
    /// a MIDI region, the click, the start of an audio region) was skipped or clipped on every
    /// pass. Cutting the buffer at the cycle end makes the next sub-block start exactly on the
    /// cycle start, sample-accurately, with the note-offs of the end landing before the new note-ons.
    @inline(__always) private func framesToCycleEnd(_ frames: Int) -> Int {
        AudioEngine.framesToCycleEnd(frames, position: positionFrames, playing: playing, cycleOn: loopEnabled,
                                     cycleStart: loopStartFrames, cycleEnd: loopEndFrames)
    }

    /// Audio thread. How much of a sub-block to render before the Song End marker, so nothing
    /// past it sounds and the transport stops exactly on it (Model/SongEnd.swift).
    @inline(__always) private func framesToSongEnd(_ frames: Int) -> Int {
        SongEnd.framesToEnd(frames, position: positionFrames, playing: playing && !recording && !(loopEnabled && loopEndFrames > loopStartFrames),
                            stops: songEndStops, end: songEndFrames)
    }

    /// Silence before the count-in's first click, so the "1" is never the very first frame the
    /// transport plays (where a device just started may still be fading in) and is heard whole.
    static let countInPreRollSeconds = 0.04

    /// The frame a beat falls on, rounded to the nearest frame (truncating moved negative beats,
    /// the count-in before bar 1, later by up to a frame and lost its first click).
    @inline(__always) static func frame(atBeat beat: Double, framesPerBeat: Double) -> Int64 {
        Int64((beat * framesPerBeat).rounded())
    }

    /// Where a take starts playing: the pre-roll, then `countInBeats` clicks, then `recordFrom`.
    static func takeStartFrame(recordFrom: Int64, countInBeats: Int, framesPerBeat: Double, preRollFrames: Int64) -> Int64 {
        guard countInBeats > 0 else { return recordFrom }
        return recordFrom - frame(atBeat: Double(countInBeats), framesPerBeat: framesPerBeat) - max(0, preRollFrames)
    }

    /// The count-in clicks inside [position, position + frames): beat k (0 = the "1") of `beats`
    /// sits at recordFrom − round((beats − k) × framesPerBeat). `body` gets the frame inside the
    /// block and k. Pure (the self-test checks it).
    @inline(__always) static func forEachCountInClick(position: Int64, frames: Int, recordFrom: Int64, beats: Int, framesPerBeat: Double,
                                                      _ body: (Int, Int) -> Void) {
        guard beats > 0, frames > 0, framesPerBeat > 0 else { return }
        let end = position + Int64(frames)
        // Beats before recordFrom, from the furthest that could fall in the block to the nearest.
        let farthest = min(beats, Int(Double(recordFrom - position) / framesPerBeat) + 1)
        let nearest = max(1, Int(Double(recordFrom - end) / framesPerBeat) - 1)
        guard farthest >= nearest else { return }
        var back = farthest
        while back >= nearest {
            let at = recordFrom - frame(atBeat: Double(back), framesPerBeat: framesPerBeat)
            if at >= position && at < end { body(Int(at - position), beats - back) }
            back -= 1
        }
    }

    /// The metronome steps inside [position, position + frames): step s sits at round(s × framesPerStep)
    /// from the song start. `body` gets the frame inside the block and s. Pure (the self-test checks it).
    @inline(__always) static func forEachMetronomeStep(position: Int64, frames: Int, framesPerStep: Double, _ body: (Int, Int64) -> Void) {
        guard frames > 0, framesPerStep > 0 else { return }
        let end = position + Int64(frames)
        var step = Int64((Double(position) / framesPerStep).rounded(.down)) - 1
        while true {
            let at = Int64((Double(step) * framesPerStep).rounded())
            if at >= end { break }
            if at >= position { body(Int(at - position), step) }
            step += 1
        }
    }

    /// Pure form of the split (the self-test checks it).
    @inline(__always) static func framesToCycleEnd(_ frames: Int, position: Int64, playing: Bool, cycleOn: Bool,
                                                    cycleStart: Int64, cycleEnd: Int64) -> Int {
        guard playing, cycleOn, cycleEnd > cycleStart,
              position < cycleEnd, position + Int64(frames) > cycleEnd else { return frames }
        return Int(cycleEnd - position)
    }

    /// Audio thread. Position advances only while playing; monitoring and tails keep rendering
    /// regardless (the graph renders every block whether or not the transport runs).
    /// Audio thread. External MIDI Clock owns the song position while its run plays: the
    /// screen's locates are dropped (Start, Continue and Song Position place the playhead).
    private var clockOwnsPosition: Bool { clockFollower.active && clockState.running && playing }

    /// Audio thread, once per callback before the render (External MIDI Clock). Moves the
    /// playhead to a Song Position while stopped; starts the song on the first tick of each new
    /// run, already where the clock is when this block is heard (output latency, delay
    /// compensation and the Offset setting made up); then keeps it there (Model/ClockSync.swift,
    /// ClockLock). Stopping is the screen's: a Stop from the clock or the Stop key.
    @inline(__always) private func followExternalClock(hostTime: UInt64, frames: Int) {
        clockFollower.read(into: &clockState)
        let s = clockState
        guard sampleRate > 0, tempo > 0 else { return }
        let framesPerBeat = sampleRate * 60 / tempo
        if s.located != followedLocate {
            followedLocate = s.located
            if !playing { positionFrames = AudioEngine.frame(atBeat: s.locateBeat, framesPerBeat: framesPerBeat) }
        }
        let heard = MIDIClockFollower.seconds(hostTime: hostTime) + clockFollower.leadSeconds
            + Double(compensationDelayFrames) / sampleRate
        guard let clockBeat = s.beat(at: heard) else { return }
        let cycling = loopEnabled && loopEndFrames > loopStartFrames
        let target = ClockLock.folded(beat: clockBeat, loopStart: Double(loopStartFrames) / framesPerBeat,
                                      loopEnd: Double(loopEndFrames) / framesPerBeat, cycling: cycling) * framesPerBeat
        if s.run != followedRun {
            // A new run: play from where the clock is now.
            followedRun = s.run
            clockCorrecting = false
            positionFrames = Int64(target.rounded())
            transportRun &+= 1
            resetMetronomeRun()
            playing = true
            return
        }
        guard playing else { return }
        let error = ClockLock.wrapped(errorFrames: target - Double(positionFrames),
                                      cycleFrames: cycling ? Double(loopEndFrames - loopStartFrames) : 0)
        switch ClockLock.step(errorFrames: error, sampleRate: sampleRate, blockFrames: frames, correcting: &clockCorrecting) {
        case .hold: break
        case .nudge(let k): positionFrames += k
        case .jump:
            positionFrames = Int64(target.rounded())
            transportRun &+= 1
            resetMetronomeRun()
        }
    }

    @inline(__always) private func advanceTransport(frames: Int) {
        guard playing else { return }
        positionFrames += Int64(frames)
        if loopEnabled && loopEndFrames > loopStartFrames && positionFrames >= loopEndFrames {
            let span = loopEndFrames - loopStartFrames
            positionFrames = loopStartFrames + (positionFrames - loopEndFrames) % span
            cycleLap &+= 1
        }
        // The Song End marker: playback stops on it (a take records on; the cycle keeps looping).
        if SongEnd.reached(position: positionFrames, playing: playing, stops: songEndStops, end: songEndFrames,
                           recording: recording, cycling: loopEnabled && loopEndFrames > loopStartFrames) {
            positionFrames = songEndFrames
            playing = false
            transportRun &+= 1
        }
    }

    /// Audio thread: frames rendered since the last telemetry publish (one goes out about every 4 ms).
    private var framesSincePublish = Int.max / 2

    /// Audio thread. Copy accumulated maxima into the staging set and clear the accumulators,
    /// but only if the UI is not reading right now.
    private func publishTelemetry(_ snap: GraphSnapshot) {
        guard telemetryLock.tryLock() else { return }
        // A pending graph's staging indices can be installed just before/after the audio
        // thread adopts it. Never write the previous graph into another graph's ID order.
        guard stagingGeneration == snap.generation else { telemetryLock.unlock(); return }
        var ci = 0, mi = 0
        for e in snap.allEntries {
            let c = e.node
            if ci < stagingChannels.count {
                // Merge maxima with what is already staged (the UI may not have read yet).
                var staged = stagingChannels[ci]
                let fresh = c.telemetry
                staged.peakLeft = max(staged.peakLeft, fresh.peakLeft)
                staged.peakRight = max(staged.peakRight, fresh.peakRight)
                staged.prePeakLeft = max(staged.prePeakLeft, fresh.prePeakLeft)
                staged.consoleGR = max(staged.consoleGR, fresh.consoleGR)
                staged.prePeakRight = max(staged.prePeakRight, fresh.prePeakRight)
                staged.sumSquares += fresh.sumSquares
                staged.sumSquaresLeft += fresh.sumSquaresLeft
                staged.sumSquaresRight += fresh.sumSquaresRight
                staged.sampleCount += fresh.sampleCount
                staged.truePeak = max(staged.truePeak, fresh.truePeak)
                staged.preClipped = staged.preClipped || fresh.preClipped
                staged.clipped = staged.clipped || fresh.clipped
                staged.active = staged.active || fresh.active
                staged.dspTicks &+= fresh.dspTicks
                staged.dspPeakTicks = max(staged.dspPeakTicks, fresh.dspPeakTicks)
                stagingChannels[ci] = staged
            }
            c.telemetry.clearForNextPeriod()
            ci += 1
            if let inst = e.instrument {
                // The instrument publishes like a module, keyed by its own instance ID.
                if mi < stagingModules.count {
                    var t = stagingModules[mi]
                    t.peakLeft = max(t.peakLeft, c.instrumentPeak)
                    t.peakRight = t.peakLeft
                    t.effectiveWet = inst.isReadyForAudio ? 1 : 0
                    stagingModules[mi] = t
                }
                c.instrumentPeak = 0
                mi += 1
            }
            func publishModule(_ s: SlotNode) {
                if mi < stagingModules.count {
                    // Merge like the channels: the UI may not have read since the last publish,
                    // and a small buffer publishes many times per screen frame, so peaks and gain
                    // reduction are the maxima since the UI's last read and the sum of squares
                    // keeps adding up (overwriting kept only the newest block: a kick between two
                    // reads never reached the plug-in's meter). Level comes from the slot's own
                    // output meter; the plug-in adds what only it knows.
                    var t = stagingModules[mi]
                    var own = ModuleTelemetry()
                    s.processor.publishTelemetry(into: &own)
                    let out = s.telemetry
                    t.peakLeft = max(t.peakLeft, out.peakLeft)
                    t.peakRight = max(t.peakRight, out.peakRight)
                    t.sumSquares += out.sumSquares
                    t.sampleCount += out.sampleCount
                    t.gainReductionDecibels = max(t.gainReductionDecibels, own.gainReductionDecibels)
                    t.detectedHz = own.detectedHz
                    t.referenceHz = own.referenceHz
                    t.readout = own.readout
                    t.effectiveWet = out.effectiveWet
                    stagingModules[mi] = t
                }
                s.clearMeter()
                mi += 1
            }
            for s in e.slots {
                guard let s else { continue }
                publishModule(s)
                if let rack = s.processor as? Series500InsertProcessor {
                    for child in rack.children { publishModule(child.node) }
                }
            }
        }
        stagingTransport.playing = playing
        stagingTransport.positionFrames = positionFrames
        stagingTransport.sampleRate = sampleRate
        stagingTransport.tempo = tempo
        stagingTransport.beatsPerBar = beatsPerBar
        stagingTransport.loopEnabled = loopEnabled
        stagingTransport.recording = recording
        stagingTransport.recordingAudio = recordingAudio
        stagingTransport.recordStartFrames = recordStartFrames
        stagingTransport.recordPass = recordPass
        stagingTransport.recordPassStartTotal = recordPassStartTotal
        stagingTransport.recordPushedTotal = recordRing.pushedTotal
        stagingTransport.feedbackTrips = feedbackTrips
        stagingTransport.run = transportRun
        stagingTransport.lap = cycleLap
        stagingTransport.clockFrames = clockFrames
        stagingTransport.audibleDelayFrames = compensationDelayFrames + outputPresentationFrames
        stagingTransport.audibleRunStart = audibleRunStart
        stagingTransport.audibleRunClock = audibleRunClock
        stagingTransport.audibleRunLap = audibleRunLap
        stagingTransport.audibleCycleStart = loopStartFrames
        stagingTransport.audibleCycleEnd = loopEndFrames
        stagingFresh = true
        telemetryLock.unlock()
    }

    /// Main thread, from the display clock. Copies the staged telemetry out and clears it.
    /// Returns false when nothing new arrived since the last call.
    @discardableResult
    func fetchTelemetry() -> Bool {
        telemetryLock.lock()
        guard stagingFresh else { telemetryLock.unlock(); return false }
        for (i, id) in stagingChannelIDs.enumerated() where i < stagingChannels.count {
            publishedChannels[id] = stagingChannels[i]
            let staged = stagingChannels[i]
            if staged.dspTicks > 0 {
                dspTicksSinceRefresh[id, default: 0] &+= staged.dspTicks
                dspPeakSinceRefresh[id] = max(dspPeakSinceRefresh[id] ?? 0, staged.dspPeakTicks)
            }
            stagingChannels[i].clearForNextPeriod()
        }
        for (i, id) in stagingModuleIDs.enumerated() where i < stagingModules.count {
            publishedModules[id] = stagingModules[i]
            stagingModules[i] = ModuleTelemetry()
        }
        publishedTransport = stagingTransport
        stagingFresh = false
        telemetryLock.unlock()
        // The prefetcher's utility-queue lock must never lengthen the audio telemetry lock.
        prefetcher.follow(position: publishedTransport.positionFrames)
        return true
    }
}
