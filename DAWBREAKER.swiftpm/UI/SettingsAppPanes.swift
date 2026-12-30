// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVKit
import CoreAudioKit
import SwiftUI
import UIKit

// MARK: - App Settings › General

struct AppGeneralPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    @State private var selfTest: SelfTest.Report? = nil
    @State private var selfTestRunning = false
    @State private var selfTestStage: String? = nil
    @State private var diagnosticJSON: String? = nil
    @State private var showShortcuts = false
    @State private var showWhatsNew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "This Build", footer: BuildInfo.isShipped
                ? "The build number goes up with every TestFlight build. What's New lists the changes that went into this one."
                : "Running from Swift Playgrounds: these are Package.swift's numbers. TestFlight builds carry the real build number and their What's New.") {
                SettingsRow(title: BuildInfo.label, last: BuildInfo.whatsNew.isEmpty) { EmptyView() }
                if !BuildInfo.whatsNew.isEmpty {
                    // A folder: the list drops down under its row and slides back up (UI/Motion.swift).
                    Button { Motion.run(.folder) { showWhatsNew.toggle() } } label: {
                        SettingsRow(title: showWhatsNew ? "Hide What's New" : "What's New (\(BuildInfo.whatsNew.count))", last: !showWhatsNew) {
                            Image(systemName: "chevron.down").foregroundStyle(Hardware.textSecondary)
                                .rotationEffect(.degrees(showWhatsNew ? 180 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .zIndex(1)
                    DropDown(open: showWhatsNew) { WhatsNewList(entries: BuildInfo.whatsNew).padding(14) }
                }
            }
            getStarted
            SettingsSection(footer: "Keeps audio running while DAWBREAKER is in the background, so playback and recording carry on when you switch apps. Off: the audio stops when you leave (a take that is recording finishes first).") {
                SettingsRow(title: "Run in Background", last: true) { SettingsSwitch(isOn: session.appBinding(\.runInBackground)) }
            }
            sampleFiles
            SettingsSection {
                SettingsRow(title: "Select Regions on Track Selection") { SettingsSwitch(isOn: session.appBinding(\.selectRegionsOnTrackSelection)) }
                SettingsRow(title: "Select Track on Region Selection", last: true) { SettingsSwitch(isOn: session.appBinding(\.selectTrackOnRegionSelection)) }
            }
            SettingsSection(header: "Engineering Diagnostics", footer: "Every automatic check (rack rules, save and restore, engine levels, settings, one regression check per bug fixed), plus the list of things to check by hand on the iPad.") {
                SettingsRow(title: selfTestRunning ? (selfTestStage ?? "Running…") : (selfTest?.summary ?? "Not run yet"),
                            last: selfTest == nil && DiagnosticTrail.interruptedRun == nil) {
                    HardwareKey(title: "RUN FULL DIAGNOSTICS", icon: "checkmark.seal", height: 30) {
                        guard !selfTestRunning else { return }
                        selfTestRunning = true
                        diagnosticJSON = nil
                        let interrupted = DiagnosticTrail.interruptedRun.map(DiagnosticTrail.describe)
                        let start = ProcessInfo.processInfo.systemUptime
                        // One stage per main-thread turn: the screen keeps drawing, each stage's
                        // temporary sessions and engines are released before the next, and a
                        // saved breadcrumb names the stage if the app stops part-way.
                        MainActor.assumeIsolated { SelfTest.runStaged(progress: { i, n, name in
                            selfTestStage = "Running \(i + 1) of \(n): \(name)"
                        }, completion: { report in
                            selfTest = report
                            selfTestStage = nil
                            let audio = AVAudioSession.sharedInstance()
                            var payload: [String: Any] = [
                                "schemaVersion": 3,
                                "build": BuildInfo.label,
                                "timestamp": ISO8601DateFormatter().string(from: Date()),
                                "deviceModel": UIDevice.current.model,
                                "osVersion": UIDevice.current.systemVersion,
                                "physicalMemoryBytes": ProcessInfo.processInfo.physicalMemory,
                                "processorCount": ProcessInfo.processInfo.processorCount,
                                "sampleRateHz": audio.sampleRate,
                                "projectSampleRateHz": session.engine.sampleRate,
                                "hardwareInputSampleRateHz": session.engine.health.hardwareInputRate,
                                "hardwareOutputSampleRateHz": session.engine.health.hardwareOutputRate,
                                "ioBufferDurationSeconds": audio.ioBufferDuration,
                                "inputLatencySeconds": audio.inputLatency,
                                "outputLatencySeconds": audio.outputLatency,
                                "midiRecordCompensationFrames": session.engine.midiRecordLatencyFramesApplied,
                                "audioRecordCompensationFrames": session.engine.recordLatencyFramesApplied,
                                "testDurationSeconds": ProcessInfo.processInfo.systemUptime - start,
                                "passed": report.passed,
                                "total": report.total,
                                "failures": report.failures,
                                "failureTraces": report.failureTraces,
                                "stageTimings": report.stageTimings,
                                "manualChecks": SelfTest.manualChecks,
                                "liveMonitoring": "not measured"
                            ]
                            if let revision = BuildInfo.sourceCommit { payload["sourceCommit"] = revision }
                            if let interrupted { payload["previousRunInterrupted"] = interrupted }
                            // Read only when diagnostics is requested; no sampler monitoring timer.
                            if let graph = session.engine.uiSnapshot {
                                var ids = Set<UUID>()
                                var processors = Set<ObjectIdentifier>()
                                var issues: [String] = []
                                let channels: [[String: Any]] = graph.allEntries.map { entry in
                                    let slots: [[String: Any]] = entry.slots.enumerated().compactMap { index, slot in
                                        guard let slot else { return nil }
                                        if !ids.insert(slot.instanceID).inserted { issues.append("Duplicate slot: " + slot.instanceID.uuidString) }
                                        if !processors.insert(ObjectIdentifier(slot.processor)).inserted { issues.append("Shared processor: " + slot.instanceID.uuidString) }
                                        return ["index": index, "instanceID": slot.instanceID.uuidString]
                                    }
                                    return ["channelID": entry.node.id.uuidString, "slots": slots,
                                            "inputMonitor": entry.inputMonitor, "liveShift": entry.liveShift,
                                            "outputCompensated": entry.compOutput != nil, "renderAhead": entry.ahead != nil]
                                }
                                payload["audioGraph"] = [
                                    "generation": graph.generation, "channels": channels,
                                    "trackTargets": graph.trackTargets, "renderOrder": graph.renderOrder,
                                    "sendLists": graph.sendLists, "midiSources": graph.midiSources,
                                    "selectedChannelID": session.selectedChannelID?.uuidString ?? "",
                                    "liveMIDITarget": session.engine.liveMIDITarget?.uuidString ?? "",
                                    "lowLatencyMode": session.engine.lowLatencyMode,
                                    "ownershipIssues": issues
                                ] as [String: Any]
                            }
                            payload["qSamplerRecall"] = session.project.tracks.compactMap { track -> [String: Any]? in
                                guard let instrument = track.instrument,
                                      instrument.source.internalTypeID == QuickSamplerStock.typeID else { return nil }
                                let saved = instrument.auState.flatMap { try? JSONDecoder().decode(QSPatch.self, from: $0) }
                                var item: [String: Any] = ["track": track.name, "instrumentID": instrument.instanceID.uuidString]
                                if let live = session.engine.stockInstance(for: instrument.instanceID) as? QuickSamplerInstance {
                                    item["liveInstanceLoaded"] = true
                                    item.merge(live.recallDiagnostic(saved: saved)) { _, new in new }
                                } else {
                                    item["liveInstanceLoaded"] = false
                                    item["savedSettingsAvailable"] = saved != nil
                                }
                                return item
                            }
                            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                                diagnosticJSON = String(data: data, encoding: .utf8)
                            }
                            selfTestRunning = false
                        }) }
                    }
                }
                if !selfTestRunning, selfTest == nil, let m = DiagnosticTrail.interruptedRun {
                    Text(DiagnosticTrail.describe(m))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.ledRed)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
                if let r = selfTest {
                    VStack(alignment: .leading, spacing: 4) {
                        HardwareKey(title: "COPY REPORT", icon: "doc.on.doc", height: 30) {
                            UIPasteboard.general.string = ([BuildInfo.label, r.summary] + r.failures).joined(separator: "\n")
                        }
                        if let json = diagnosticJSON {
                            ShareLink(item: json) {
                                Label("SHARE DIAGNOSTIC JSON", systemImage: "square.and.arrow.up")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            HardwareKey(title: "COPY DIAGNOSTIC JSON", icon: "doc.on.doc", height: 30) {
                                UIPasteboard.general.string = json
                            }
                        }
                        ForEach(Array(r.failures.enumerated()), id: \.offset) { _, f in
                            Text("✕ " + f).font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.ledRed)
                        }
                        Text("CHECK BY HAND ON THE iPAD:").font(Hardware.label(9)).foregroundStyle(Hardware.textSecondary).padding(.top, 4)
                        ForEach(SelfTest.manualChecks, id: \.self) { m in
                            Text("☐ " + m).font(.system(size: 11)).foregroundStyle(Hardware.textPrimary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            SettingsSection(header: "Keyboard Shortcuts") {
                Button { Motion.run(.folder) { showShortcuts.toggle() } } label: {
                    SettingsRow(title: showShortcuts ? "Hide the List" : "Show the List", last: !showShortcuts) {
                        Image(systemName: "chevron.down").foregroundStyle(Hardware.textSecondary)
                            .rotationEffect(.degrees(showShortcuts ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .zIndex(1)
                DropDown(open: showShortcuts) { ShortcutListView().padding(14) }
            }
        }
    }
}

extension AppGeneralPane {
    /// Sample Files (Model/SampleReference.swift): reference sounds where they live, or copy them in.
    var sampleFiles: some View {
        SettingsSection(header: "Sample Files", footer: SampleImportMode.footer(app.sampleImportMode)) {
            SettingsRow(title: "Sounds from Files, Drives and the Library") {
                SettingsChoice(options: SampleImportMode.allCases, selected: app.sampleImportMode, label: \.rawValue) { m in
                    app.sampleImportMode = m
                    session.appSettingsChanged()
                }
            }
            OfflineSoundsRow()
        }
    }

    /// Get Started: the guided tour (Model/Session+GetStarted.swift). It opened by itself once;
    /// here it starts again from the top, or resumes at the step it was closed on.
    var getStarted: some View {
        let saved = app.getStartedStep
        let resumeAt = saved.isEmpty ? nil : session.getStarted.steps.first { $0.id == saved }
        return SettingsSection(header: "Get Started", footer: "A guided tour of the screen, recording, editing, mixing and every stock instrument and effect. It opens by itself the first time; the project menu has it too.") {
            SettingsRow(title: "Start from the Beginning", last: resumeAt == nil) {
                HardwareKey(title: "START", icon: "play.fill", height: 30) { session.startGetStarted() }
            }
            if let step = resumeAt {
                SettingsRow(title: "Resume", subtitle: "\(step.chapter.rawValue) · \(step.title)", last: true) {
                    HardwareKey(title: "RESUME", icon: "arrow.uturn.forward", height: 30) { session.startGetStarted(resume: true) }
                }
            }
        }
    }
}

/// The changelog entries bundled with this build (Settings › General › This Build).
struct WhatsNewList: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let entries: [BuildInfo.Entry]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(entries, id: \.self) { e in
                VStack(alignment: .leading, spacing: 4) {
                    Text(e.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(e.lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - App Settings › Audio

struct AppAudioPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject private var app = AppSettings.shared
    @State private var tab = "Devices"
    @State private var bufferChoice = AudioEngine.defaultBufferFrames
    @State private var showSpaces = false

    var body: some View {
        let _ = session.settingsVersion
        VStack(alignment: .leading, spacing: 22) {
            SettingsSegments(options: ["Devices", "General"], selected: tab) { tab = $0 }
            if tab == "Devices" { devices } else { general }
        }
        .onAppear { bufferChoice = session.engine.preferredBufferFrames }
        .sheet(isPresented: $showSpaces) { SpacesPanel().environmentObject(session) }
    }

    @ViewBuilder private var devices: some View {
        SettingsSection(footer: "When on, DAWBREAKER picks the input by itself: a USB mic or interface as soon as it is plugged in, the iPad Microphone when it is pulled out (a Bluetooth headset mic only when Bluetooth Headset Mic is on and nothing else is connected). Picking an input here or in a track's Input menu turns it off.") {
            SettingsRow(title: "Autoselect Audio Devices", last: true) { SettingsSwitch(isOn: session.appBinding(\.autoselectAudioDevices, devices: true)) }
        }
        SettingsSection(footer: session.engine.inputEnabled ? nil : "The input is off. Turn it on to list the inputs and the microphone choices (iOS asks for microphone access once).") {
            SettingsRow(title: "Input") {
                if !session.engine.inputEnabled {
                    HardwareKey(title: "TURN ON INPUT", icon: "mic", height: 30) {
                        session.engine.enableInput { _ in session.appSettingsChanged(devices: true) }
                    }
                } else if app.autoselectAudioDevices {
                    Text(AudioDevices.currentInputName).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                } else {
                    let ports = AudioDevices.inputs()
                    let current = ports.first { $0.uid == app.preferredInputUID } ?? ports.first { $0.uid == AudioDevices.currentInputUID }
                    SettingsChoice(options: ports.map(\.uid), selected: current?.uid ?? "", label: { id in ports.first { $0.uid == id }?.name ?? AudioDevices.currentInputName }) { id in
                        session.pickInputDevice(id)
                    }
                }
            }
            SettingsRow(title: "Output", last: true) {
                HStack(spacing: 8) {
                    Text(AudioDevices.currentOutputName).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                    // The system route picker (AirPlay, Bluetooth, wired): iOS owns the output route.
                    RoutePickerButton().frame(width: 44, height: 44)
                }
            }
        }
        SettingsSection(footer: "Off: Bluetooth headphones and speakers always play in full stereo quality, and recording uses the iPad Microphone or a wired input. On: a Bluetooth headset's mic can be the input, but while it is, iOS plays Bluetooth audio in mono call quality.") {
            SettingsRow(title: "Bluetooth Headset Mic", last: true) { SettingsSwitch(isOn: session.appBinding(\.bluetoothHeadsetMic, devices: true)) }
        }
        SettingsSection(header: "iPad Microphone", footer: "Set the desired microphone orientation.") {
            let options = AudioDevices.microphoneOptions()
            SettingsRow(title: "iPad Microphone", last: true) {
                if options.isEmpty {
                    Text(session.engine.inputEnabled ? "Not with this input" : "Input off").font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                } else {
                    let current = app.microphoneOrientation.isEmpty ? (AudioDevices.currentMicrophoneID() ?? options[0].id) : app.microphoneOrientation
                    SettingsChoice(options: options.map(\.id), selected: current, label: { id in options.first { $0.id == id }?.label ?? "Default" }) { id in
                        app.microphoneOrientation = id
                        session.appSettingsChanged(devices: true)
                    }
                }
            }
        }
        SettingsSection(footer: "A smaller buffer lowers the delay you hear while playing; a larger one gives plug-ins more time (fewer clicks). 32 samples (0.7 ms) needs an iPad or interface that offers it; otherwise the smallest it offers is used, and the top bar shows the real size.") {
            SettingsRow(title: "I/O Buffer Size", last: true) {
                SettingsChoice(options: AudioEngine.bufferFrameChoices, selected: bufferChoice, label: { "\($0) Samples" }) { n in
                    bufferChoice = n
                    session.engine.preferredBufferFrames = n
                    session.syncInputMonitoring()        // Low Latency Mode's monitoring buffer and the take offset follow
                }
            }
        }
        SettingsSection(header: "Input Gain", footer: "Raises or lowers the input from −30 to +30 dB before monitoring and recording. Tap the value to return to 0 dB.") {
            HStack(spacing: 12) {
                Image(systemName: "mic").foregroundStyle(Hardware.textSecondary)
                Slider(value: Binding(get: { app.inputGainDB },
                                      set: { app.inputGainDB = ($0 * 10).rounded() / 10; session.applyInputGain() }),
                       in: AppSettings.inputGainRange).tint(Hardware.accent)
                Button { app.inputGainDB = 0; session.applyInputGain() } label: {
                    Text(AppSettings.inputGainText(app.inputGainDB)).font(Hardware.readout(13)).foregroundStyle(Hardware.textPrimary)
                        .monospacedDigit().frame(width: 72, alignment: .trailing)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Input Gain")
                .accessibilityValue(AppSettings.inputGainText(app.inputGainDB))
                .accessibilityHint("Returns to 0 dB")
            }
            .padding(.horizontal, 14).frame(minHeight: 50)
        }
    }

    /// Watches the clock's health box alone, so the numbers stay live while the window is open.
    private var general: some View { HealthReader(clock.engineHealth) { _ in generalRows } }

    @ViewBuilder private var generalRows: some View {
        let h = clock.health
        SettingsSection(footer: "Audio tracks play their input through the track's plug-ins, sends and fader: the I key on a track header or mixer strip (ON always, AUTO while the track is armed). Turn it off when you listen through the interface's own direct monitoring.") {
            SettingsRow(title: "Software Monitoring", last: true) { SettingsSwitch(isOn: session.appBinding(\.softwareMonitoring)) }
        }
        SettingsSection(footer: "On: DAWBREAKER requests exclusive audio focus when opened or brought forward. Off: other apps may play alongside it. Calls and system interruptions still take priority.") {
            SettingsRow(title: "Exclusive Audio Focus", last: true) { SettingsSwitch(isOn: session.appBinding(\.exclusiveAudioFocus)) }
        }
        inputMonitoringRows
        SettingsSection(header: "Spaces", footer: "Use the Spaces Audio FX on Stereo Out for project-owned monitoring. Its Export Bypass is on by default. The separate live monitor is absent from export. Room curves are translation checks; import a measured headphone response for correction.") {
            SettingsRow(title: "Monitor Translation", last: true) {
                Button("OPEN SPACES") {
                    if let instanceID = session.masterSpacesInstanceID { session.openPluginWindow(instanceID) }
                    else { showSpaces = true }
                }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.accent)
            }
        }
        immersiveRows
        delayCompensationRows
        recordingLatencyRows
        SettingsSection(header: "Engine", footer: "The buffer size is the audio I/O block, not the whole microphone-to-headphone delay. Use All CPU Cores renders tracks side by side on every core of this iPad once the mix gets heavy (a light mix stays on one core) and always while exporting; the sound is the same either way. Turn it off to always render on one core.") {
            SettingsRow(title: "Use All CPU Cores") { SettingsSwitch(isOn: session.appBinding(\.useAllCores)) }
            statusRow("Rendering On", h.renderCores == 1 ? "1 core" : (h.renderSpread ? "\(h.renderCores) cores (heavy mix)" : "1 core (light mix) · up to \(h.renderCores)"))
            statusRow("Status", h.statusText)
            statusRow("Sample Rate", String(format: "%.0f Hz", h.sampleRate))
            statusRow("Buffer (Actual)", "\(h.bufferFrames) samples · \(String(format: "%.2f", h.bufferMilliseconds)) ms")
            statusRow("Buffer (Requested)", "\(h.requestedBufferFrames) samples")
            statusRow("Render Overruns", "\(h.renderOverruns)")
            statusRow("DSP Load", String(format: "%.1f %% (peak %.1f %%)", h.dspLoad * 100, h.dspPeak * 100))
            statusRow("DSP Work on One Core", String(format: "%.1f %%", h.dspWork * 100))
            statusRow("Missed Buffers", "\(h.dspOverloads)\(h.dspOverloads > 0 ? " · heard as clicks" : "")")
            statusRow("Display Drops", "\(clock.renderDrops)\(clock.reducedRate ? " · \(Int(DisplayClock.screenHz / 2)) Hz" : "")")
            statusRow("Graph Generation", "\(h.snapshotGeneration)", last: true)
        }
        dspByTrackRows(h)
        SmoothnessSection(watch: clock.frameWatch)
        StressTestSection()
    }

    // MARK: Immersive monitoring (Model/Session+Immersive.swift)

    @ViewBuilder private var immersiveRows: some View {
        SettingsSection(header: "Immersive Monitoring",
                        footer: "How an immersive project (Mix › Immersive Mix) is heard on this iPad. Binaural renders the 7.1.4 mix for headphones; Head Tracking keeps it fixed in the room while you turn your head (AirPods with motion). Speaker layouts play out of an interface's outputs in the order L R C LFE Ls Rs, rear surrounds, tops.") {
            SettingsRow(title: "Monitor") {
                SettingsChoice(options: ImmersiveMonitor.allCases, selected: app.immersiveMonitor, label: { $0.label }) { session.setImmersiveMonitor($0) }
            }
            SettingsRow(title: "Head Tracking", last: true) {
                SettingsSwitch(isOn: Binding(get: { app.immersiveHeadTracking }, set: { session.setHeadTracking($0) }))
            }
        }
    }

    // MARK: Input monitoring (Model/InputMonitoring.swift, Model/Session+Monitoring.swift)

    @ViewBuilder private var inputMonitoringRows: some View {
        let app = AppSettings.shared
        SettingsSection(header: "Input Monitoring",
                        footer: "The iPad's speaker next to its microphone howls, so monitoring waits for headphones or an interface unless Monitor Through Speaker is on. Feedback Protection mutes monitoring the moment a monitored input howls and asks before it comes back.") {
            SettingsRow(title: "Output Now") {
                Text(session.monitorHold == .speaker ? "\(session.monitorRoute.title) · monitoring held" : session.monitorRoute.title)
                    .font(.system(size: 15)).foregroundStyle(session.monitorHold == nil ? Hardware.textSecondary : Hardware.amberInk).lineLimit(1)
            }
            SettingsRow(title: "Monitor Through Speaker") { SettingsSwitch(isOn: session.appBinding(\.monitorThroughSpeaker)) }
            SettingsRow(title: "Feedback Protection", last: session.monitorHold != .feedback) { SettingsSwitch(isOn: session.appBinding(\.feedbackProtection)) }
            if session.monitorHold == .feedback {
                SettingsRow(title: "Muted After Feedback", last: true) {
                    Button("Monitor Again") { session.monitorAgainAfterFeedback() }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.accent)
                }
            }
        }
        SettingsSection(header: "Low Latency Mode",
                        footer: "On: while you play a MIDI instrument or hear a monitored input, the buffer drops to \(LowLatency.monitoringBufferFrames) samples. Off: everything plays at the buffer size above. No plug-in is ever taken out, in either. Heavy outside instruments may crackle at \(LowLatency.monitoringBufferFrames) samples. Use wired audio for responsive playing; Bluetooth and AirPlay add output delay.") {
            SettingsRow(title: "Low Latency Mode", last: true) { SettingsSwitch(isOn: session.appBinding(\.lowLatencyMode)) }
        }
    }

    @ViewBuilder private var delayCompensationRows: some View {
        let frames = session.engine.compensationFrames
        let rate = max(session.engine.sampleRate, 1)
        SettingsSection(header: "Plug-in Delay Compensation",
                        footer: "Plug-ins and instruments that need time to work (PRISM EQ in Linear Phase, TUNE, RESTORE, look-ahead limiters, many AUv3s) make their track late. Compensation delays everything else on every track, aux, send, stack and the master so the whole mix lines up, follows an AUv3 when its latency changes, and lines sidechain keys up with what they shape. No plug-in is ever taken out to save time. The metronome, recordings and bounces follow it. Monitored audio and armed MIDI tracks are never delayed, nor (with Low Latency Mode on) the instrument being played.") {
            SettingsRow(title: "Plug-in Delay Compensation") { SettingsSwitch(isOn: session.appBinding(\.pluginDelayCompensation)) }
            SettingsRow(title: "Mix Delay Now", last: true) {
                Text(String(format: "%d samples  ·  %.1f ms", frames, Double(frames) / rate * 1000))
                    .font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary)
            }
        }
    }

    @ViewBuilder private var recordingLatencyRows: some View {
        let app = AppSettings.shared
        let r = session.engine.latencyReport
        let roundTrip = RecordLatency.roundTripMilliseconds(inputLatency: r.input, outputLatency: r.output, ioBuffer: r.buffer)
        let midiOutput = (max(0, r.output) + max(0, r.buffer)) * 1000
        SettingsSection(header: "Recording Latency",
                        footer: "Compensation moves takes earlier to match what you heard. Audio uses the input and output round trip; MIDI uses output latency and one buffer. Offset adjusts both (+ earlier, − later) if a device reports latency incorrectly.") {
            SettingsRow(title: "Audio Round Trip") {
                Text(String(format: "%.1f ms  ·  in %.1f  ·  out %.1f  ·  buffer %.1f × 2", roundTrip, r.input * 1000, r.output * 1000, r.buffer * 1000))
                    .font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.6)
            }
            SettingsRow(title: "MIDI Output Path") {
                Text(String(format: "%.1f ms  ·  out %.1f  ·  buffer %.1f", midiOutput, r.output * 1000, r.buffer * 1000))
                    .font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.6)
            }
            SettingsRow(title: "Compensate Recording Latency") { SettingsSwitch(isOn: session.appBinding(\.compensateRecordingLatency)) }
            SettingsRow(title: "Offset (ms)", last: true) {
                SettingsNumber(value: Int(app.recordingOffsetMilliseconds.rounded()), range: -200...200, step: 1, width: 60) { v in
                    app.recordingOffsetMilliseconds = Double(v)
                    session.appSettingsChanged()
                }
            }
        }
    }

    /// DSP by Track: the channels taking the most of the buffer's time over the last second
    /// (a track's source, instrument and plug-ins; an aux's or the master's plug-ins and fader).
    @ViewBuilder private func dspByTrackRows(_ h: EngineHealth) -> some View {
        let rows: [EngineHealth.ChannelDSP] = h.heaviestChannels
        SettingsSection(header: "DSP by Track", footer: "The channels taking the most DSP time over the last second, as a share of each buffer's time like DSP Load, and PEAK, the slowest single buffer in that second (a click comes from one late buffer, so the peak matters as much as the average). A track counts its regions or instrument and its plug-ins; an aux or the Stereo Out counts its plug-ins and fader.") {
            if rows.isEmpty {
                statusRow("Nothing Measurable", "under 0.05 %", last: true)
            } else {
                ForEach(rows.indices, id: \.self) { (index: Int) in
                    dspRow(rows[index], last: index == rows.count - 1)
                }
            }
        }
    }

    private func dspRow(_ row: EngineHealth.ChannelDSP, last: Bool) -> some View {
        let value: String = String(format: "%.2f %%  ·  PEAK %.2f %%", row.load * 100, row.peak * 100)
        return statusRow(dspChannelName(row.id), value, last: last)
    }

    private func dspChannelName(_ id: UUID) -> String {
        let project: Project = session.project
        if id == project.master.id { return "Stereo Out" }
        if let t: Track = project.track(id) { return t.name }
        return "Channel"
    }

    private func statusRow(_ title: String, _ value: String, last: Bool = false) -> some View {
        SettingsRow(title: title, last: last) {
            Text(value).font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// Settings › General › Smoothness: frames dropped while each part of the app moves (scrolls,
/// zooms, windows opening and closing), measured on this iPad by the display clock, worst first.
struct SmoothnessSection: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    @ObservedObject var watch: FrameWatchBox

    /// "681 frames, 358 dropped"; for windows also the slowest kind ("slowest: docked windows 61 %").
    private func subtitle(_ a: FrameArea, _ t: FrameTally) -> String {
        var base = "\(t.shown[a.rawValue] + t.dropped[a.rawValue]) frames, \(t.dropped[a.rawValue]) dropped"
        // A frame over 50 ms is a hitch the eye sees: how many, and the longest.
        if t.stalls[a.rawValue] > 0 {
            base += String(format: " · %d over %.0f ms, longest %.0f ms", t.stalls[a.rawValue], FrameTally.stallMs, t.longestMs[a.rawValue])
        }
        guard a == .windows, let w = t.worstKind(), w.share >= 0.01,
              let name = MotionSpec.Kind(rawValue: w.kind)?.smoothnessName else { return base }
        return base + String(format: " · slowest: %@ %.0f %%", name, w.share * 100)
    }

    var body: some View {
        let t = watch.shown
        let areas = t.ranked
        SettingsSection(header: "Smoothness",
                        footer: "Counted while you use the app: every frame the screen should have shown while that part moved, and how many it missed because the app was busy. Under 1 % looks smooth. Scroll, zoom and open windows for a while, then read the worst first.") {
            // A card over the screen that times where each second goes (UI/LagFinder.swift).
            SettingsRow(title: "Lag Finder", subtitle: "A card, top right, that says each second what keeps the screen busy. Play the song and read it; its Meters and Playhead keys take those out to compare") {
                SettingsSwitch(isOn: Binding(get: { app.lagFinder }, set: { on in
                    app.lagFinder = on
                    LagFinder.shared.set(on, session: session)
                }))
            }
            if areas.isEmpty {
                SettingsRow(title: "Nothing measured yet", subtitle: "Scroll the Tracks area, the piano roll, the mixer or the Library", last: false) { EmptyView() }
            }
            ForEach(areas, id: \.self) { a in
                let share = t.dropShare(a) ?? 0
                SettingsRow(title: a.title, subtitle: subtitle(a, t)) {
                    Text(String(format: "%.1f %% dropped", share * 100)).font(Hardware.readout(12))
                        .foregroundStyle(share < 0.01 ? Hardware.textSecondary : Hardware.amberInk)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            // The screen stopped for seconds (UI/FreezeWatch.swift): kept even after the app is
            // closed, so it can be read on the next launch.
            if let f = FreezeWatch.last {
                SettingsRow(title: "Last Freeze", subtitle: FreezeRule.summary(f) + " · " + f.at.formatted(date: .abbreviated, time: .shortened)) {
                    Text("frozen").font(Hardware.readout(12)).foregroundStyle(Hardware.amberInk)
                }
            }
            SettingsRow(title: "Start Again", last: true) {
                Button { watch.reset() } label: {
                    Text("Reset").font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Settings › General › Stress Test (Engine/StressTest.swift): renders a made-up 100-track mix
/// on a background thread and shows how much of one CPU core it needed on this iPad.
struct StressTestSection: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var running: String? = nil
    @State private var results: [EngineStressTest.Result] = []

    var body: some View {
        SettingsSection(header: "Stress Test",
                        footer: "Renders a test mix (its own tracks; your project is not touched) for 10 seconds and times it. The target is 100 tracks under \(Int(EngineStressTest.targetLoad * 100)) % of one core. All Cores shows how much of each block's time the mix needs when every core helps. While a project plays, DSP Load above is the live figure.") {
            row("100 Tracks", tracks: 100, plugins: false)
            row("100 Tracks + Plug-ins", subtitle: "SCULPT and PRESS on every track, SPACE on a return", tracks: 100, plugins: true)
            row("200 Tracks", tracks: 200, plugins: false)
            row("100 Tracks + Plug-ins, All Cores", subtitle: "The same mix rendered on every core", tracks: 100, plugins: true, allCores: true)
            row("Big Session", subtitle: "200 tracks: 150 audio clips, 50 MIDI tracks playing notes, 50 plug-ins", tracks: 200, plugins: false, mixed: true)
            row("Big Session, All Cores", subtitle: "The big session rendered on every core", tracks: 200, plugins: false, allCores: true, mixed: true)
            row("1,000 Tracks + 1,000 Plug-ins", subtitle: "A plug-in on every track; 100 tracks play, the other 900 are silent and their plug-ins sleep",
                tracks: 1000, plugins: false, thousand: true)
            row("1,000 Tracks + 1,000 Plug-ins, All Cores", subtitle: "The same session rendered on every core", tracks: 1000, plugins: false,
                allCores: true, thousand: true)
            row("1,000 Tracks, 100 Frozen", subtitle: "The 1,000-track session with 100 of its silent tracks frozen: they play their renders with no plug-ins",
                tracks: 1000, plugins: false, thousand: true, frozen: true, last: results.isEmpty)
            ForEach(Array(results.enumerated()), id: \.offset) { i, r in
                SettingsRow(title: r.load <= EngineStressTest.targetLoad ? "Under target" : "Over target", last: i == results.count - 1) {
                    Text(r.summary).font(Hardware.readout(12))
                        .foregroundStyle(r.load <= EngineStressTest.targetLoad ? Hardware.textSecondary : Hardware.amberInk)
                        .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.trailing)
                }
            }
        }
    }

    private func row(_ title: String, subtitle: String? = nil, tracks: Int, plugins: Bool, allCores: Bool = false, mixed: Bool = false,
                     thousand: Bool = false, frozen: Bool = false, last: Bool = false) -> some View {
        SettingsRow(title: title, subtitle: subtitle, last: last) {
            Button {
                guard running == nil else { return }
                running = title
                DispatchQueue.global(qos: .userInitiated).async {
                    let r = EngineStressTest.run(tracks: tracks, withPlugins: plugins, allCores: allCores, mixed: mixed, thousand: thousand, frozen: frozen)
                    DispatchQueue.main.async {
                        results.insert(r, at: 0)
                        if results.count > 4 { results.removeLast() }
                        running = nil
                    }
                }
            } label: {
                Text(running == title ? "Running…" : "Run")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(running == nil ? Hardware.accent : Hardware.textSecondary)
            }
            .buttonStyle(.plain)
            .disabled(running != nil)
        }
    }
}

/// AVRoutePickerView: the system's output picker (AirPlay / Bluetooth / wired).
struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {
        v.tintColor = UIColor(Hardware.textPrimary)
        v.activeTintColor = UIColor(Hardware.accent)
    }
}

// MARK: - App Settings › Recording

struct AppRecordingPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Audio Recording", footer: "New audio takes are written in this format. 32-bit Float is not available with AIFF.") {
                SettingsRow(title: "File Type") {
                    SettingsChoice(options: RecordingFileType.allCases, selected: app.recordingFileType, label: \.rawValue) { t in
                        app.recordingFileType = t
                        if !app.recordingBitDepth.available(for: t) { app.recordingBitDepth = .b24 }
                        session.appSettingsChanged()
                    }
                }
                SettingsRow(title: "Bit Depth", last: true) {
                    SettingsChoice(options: RecordingBitDepth.allCases, selected: app.recordingBitDepth, label: \.label,
                                   disabled: RecordingBitDepth.allCases.filter { !$0.available(for: app.recordingFileType) }) { d in
                        app.recordingBitDepth = d
                        session.appSettingsChanged()
                    }
                }
            }
            SettingsSection(header: "Overlapping MIDI Recordings",
                            footer: "Define what happens when you record MIDI over existing MIDI regions, with Cycle on and with Cycle off. Merge: \(MIDIOverlapMode.merge.summary.lowercased()) Replace: \(MIDIOverlapMode.replace.summary.lowercased()) New Region: \(MIDIOverlapMode.newRegion.summary.lowercased()) Create Take Folders (Cycle on): \(MIDIOverlapMode.takeFolder.summary.lowercased())") {
                SettingsRow(title: "Cycle On") {
                    SettingsChoice(options: MIDIOverlapMode.allCases, selected: app.overlapCycleOn, label: \.rawValue) { app.overlapCycleOn = $0; session.appSettingsChanged() }
                }
                SettingsRow(title: "Cycle Off", last: true) {
                    SettingsChoice(options: MIDIOverlapMode.cycleOffCases, selected: app.overlapCycleOff, label: \.rawValue) { app.overlapCycleOff = $0; session.appSettingsChanged() }
                }
            }
            SettingsSection(header: "Input Quantize",
                            footer: "On: each recorded MIDI note starts on the nearest line of the Tracks area's Snap when it is a fixed value (a step, beat or bar setting), its length kept. Line, Cell and (none) keep the timing as played. In the piano roll, Main follows the same snap.") {
                SettingsRow(title: "Quantize Recorded MIDI to Main Snap", last: true) { SettingsSwitch(isOn: session.appBinding(\.inputQuantize)) }
            }
            SettingsSection(header: "Chase",
                            footer: "On: press Play or locate while a note is still held and that note plays, the way it does when you start in the middle of it. Off: only notes that begin within 50 ms of the playhead are picked up.") {
                SettingsRow(title: "Chase Notes", last: true) { SettingsSwitch(isOn: session.appBinding(\.chaseNotes)) }
            }
            SettingsSection(header: "Flashback Capture",
                            footer: "Shift-R or the Capture key turns what you just played into regions. With Cycle on, each pass becomes a take in a take folder. MIDI in Stop Mode on: notes played while stopped keep their timing. Off: they all land on the playhead, one tick long.") {
                SettingsRow(title: "Flashback Capture MIDI in Stop Mode", last: true) { SettingsSwitch(isOn: session.appBinding(\.flashbackStopModeTiming)) }
            }
            SettingsSection(header: "Automation",
                            footer: "On: volume, pan and plug-in moves you make while recording MIDI, or while playing before a Flashback Capture, are written as the track's automation with the notes (the track switches to READ so they play back).") {
                SettingsRow(title: "Record Automation with MIDI Regions", last: true) { SettingsSwitch(isOn: session.appBinding(\.recordAutomationWithMIDIRegions)) }
            }
        }
    }
}

// MARK: - App Settings › MIDI

struct AppMIDIPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    @State private var tab = "In/Out"
    @State private var showBluetooth = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSegments(options: ["In/Out", "Control Surfaces", "Transport Buttons", "Controller Assignments", "Articulation Switches"], selected: tab, width: 680) { tab = $0 }
            if tab == "In/Out" { MIDIInOut(midi: session.engine.midiInput, registry: session.plugins, showBluetooth: $showBluetooth) }
            else if tab == "Control Surfaces" { ControlSurfacesPane(session: session) }
            else if tab == "Transport Buttons" { TransportButtonsPane() }
            else if tab == "Controller Assignments" { MIDIAssignmentsPane() }
            else { articulation }
        }
        .sheet(isPresented: $showBluetooth) {
            BluetoothMIDIView().ignoresSafeArea()
        }
    }

    private var track: Track? { session.selectedChannelID.flatMap { session.project.track($0) } }

    @ViewBuilder private var articulation: some View {
        let _ = session.settingsVersion
        let own = track?.articulation ?? TrackArticulation()
        SettingsSection(footer: footer) {
            TableHeader(columns: [("Name", nil), ("Parameter", 170), ("Set", 120)])
            articulationRow("MIDI Remote", scope: \.articulationRemoteScope) { perTrack in
                SettingsSwitch(isOn: Binding(
                    get: { perTrack ? own.midiRemote : app.articulationRemote },
                    set: { v in perTrack ? setOwn { $0.midiRemote = v } : setGlobal { app.articulationRemote = v } }))
            }
            articulationRow("MIDI Channel", scope: \.articulationChannelScope) { perTrack in
                let value = perTrack ? own.channel : app.articulationChannel
                SettingsChoice(options: Array(0...16), selected: value, label: { $0 == 0 ? "All" : "\($0)" }) { v in
                    perTrack ? setOwn { $0.channel = v } : setGlobal { app.articulationChannel = v }
                }
            }
            articulationRow("Octave Offset", scope: \.articulationOctaveScope, last: true) { perTrack in
                let value = perTrack ? own.octaveOffset : app.articulationOctave
                SettingsNumber(value: value, range: 0...9, width: 40) { v in
                    perTrack ? setOwn { $0.octaveOffset = v } : setGlobal { app.articulationOctave = v }
                }
            }
        }
        if let track {
            SettingsSection(header: "\(track.name) · Articulation") {
                SettingsRow(title: "Current Articulation Key", last: true) {
                    HStack(spacing: 10) {
                        Text(own.currentKey.map { AudioAnalysis.noteName($0) } ?? "None").font(Hardware.readout(13)).foregroundStyle(Hardware.textSecondary)
                        if own.currentKey != nil {
                            HardwareKey(title: "CLEAR", height: 28) { session.updateArticulation(track.id) { $0.currentKey = nil } }
                        }
                    }
                }
            }
        }
    }

    private var footer: String {
        let r = AppSettings.shared.remote(for: track)
        let keys = "\(AudioAnalysis.noteName(r.lowestNote))–\(AudioAnalysis.noteName(r.lowestNote + 11))"
        return "With MIDI Remote on, the 12 keys \(keys) (on the chosen channel) pick the articulation of the track the MIDI goes to instead of playing: the key is sent to its instrument now and again each time playback starts, and never recorded. Global settings apply to every track; Per Track settings are kept with each track (shown here for the selected track\(track.map { ", \($0.name)" } ?? "")."
    }

    private func setGlobal(_ change: () -> Void) { change(); session.appSettingsChanged() }
    private func setOwn(_ change: @escaping (inout TrackArticulation) -> Void) {
        guard let id = track?.id else { session.flash("SELECT A TRACK FOR ITS OWN ARTICULATION SETTINGS"); return }
        session.updateArticulation(id, change)
    }

    private func articulationRow<V: View>(_ name: String, scope: ReferenceWritableKeyPath<AppSettings, ArticulationScope>, last: Bool = false,
                                          @ViewBuilder value: (Bool) -> V) -> some View {
        let perTrack = app[keyPath: scope] == .perTrack
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
                value(perTrack).frame(width: 170)
                SettingsChoice(options: ArticulationScope.allCases, selected: app[keyPath: scope], label: \.rawValue) { s in
                    app[keyPath: scope] = s
                    session.appSettingsChanged()
                }
                .frame(width: 120)
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            if !last { Rectangle().fill(Hardware.hairline.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
        }
    }
}

struct MIDIInOut: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var midi: MIDIInput
    @ObservedObject var registry: PluginRegistry
    @ObservedObject private var app = AppSettings.shared
    @Binding var showBluetooth: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(footer: "Find and connect Bluetooth MIDI keyboards and controllers. Once connected they appear in the list below.") {
                Button { showBluetooth = true } label: {
                    SettingsRow(title: "Bluetooth MIDI Devices", last: true) {
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            SettingsSection(footer: networkFooter) {
                SettingsRow(title: "Network MIDI (Wi-Fi)") {
                    SettingsSwitch(isOn: Binding(get: { app.networkMIDI }, set: { session.setNetworkMIDI($0) }))
                        .frame(width: 70)
                }
                SettingsRow(title: "Connected Computers", last: true) {
                    Text(midi.networkConnections.isEmpty ? "None" : midi.networkConnections.joined(separator: ", "))
                        .font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            SettingsSection(footer: "Every USB, Bluetooth and network MIDI keyboard is found as it connects, and all of them play together. Turn a device off here to ignore it. Keyboards play the armed track's instrument, or the selected track's when none is armed; a track's MIDI Input and MIDI In Channel (Track Inspector) can limit it to one device or channel.") {
                TableHeader(columns: [("MIDI Input Devices and Ports", nil), ("Use", 70)])
                if midi.sourceNames.isEmpty {
                    SettingsRow(title: "No MIDI inputs connected", last: true) { EmptyView() }
                }
                ForEach(Array(midi.sourceNames.enumerated()), id: \.offset) { i, name in
                    SettingsRow(title: name, last: i == midi.sourceNames.count - 1) {
                        SettingsSwitch(isOn: Binding(get: { !app.disabledMIDIInputs.contains(name) }, set: { on in
                            if on { app.disabledMIDIInputs.remove(name) } else { app.disabledMIDIInputs.insert(name) }
                            session.appSettingsChanged()
                        }))
                        .frame(width: 70)
                    }
                }
            }
            SettingsSection(header: "Status") {
                SettingsRow(title: "MIDI Input") { Text(midi.statusText).font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary) }
                SettingsRow(title: "MIDI Clock Out") {
                    Text("Virtual port “\(MIDIClockOutput.virtualName)”").font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.7)
                }
                SettingsRow(title: "AUv3 on this iPad", last: true) {
                    Text("\(registry.totalCount) extensions").font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary)
                }
            }
        }
        .onAppear { midi.refresh(); midi.refreshNetworkStatus() }
    }

    private var networkFooter: String {
        midi.networkEnabled
            ? "This iPad is on the network as “\(midi.networkName)”. On a Mac, open Audio MIDI Setup › Window › Show MIDI Studio › Network, pick it under Directory and press Connect (rtpMIDI on Windows). Its MIDI then plays here like a keyboard."
            : "Turn on to send MIDI from a Mac or PC to this iPad over Wi-Fi."
    }
}

/// iOS's Bluetooth MIDI pairing screen (CoreAudioKit), in a navigation bar with Done.
struct BluetoothMIDIView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context: Context) -> UINavigationController {
        let central = CABTMIDICentralViewController()
        central.navigationItem.title = "Bluetooth MIDI Devices"
        central.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in context.coordinator.done() })
        let nav = UINavigationController(rootViewController: central)
        nav.overrideUserInterfaceStyle = ColorPalette.current.interfaceStyle
        nav.view.tintColor = UIColor(Hardware.accent)
        return nav
    }
    func updateUIViewController(_ vc: UINavigationController, context: Context) { context.coordinator.dismiss = { dismiss() } }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var dismiss: () -> Void = {}
        func done() { dismiss() }
    }
}

// MARK: - App Settings › Automation

struct AppAutomationPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    var body: some View {
        SettingsSection(header: "Move Track Automation with Regions",
                        footer: "When you move regions, the track automation under them can move with them. Always: it moves (points already where they land are replaced). Never: it stays where it is. Ask: you are asked after each move.") {
            SettingsCheckList(options: AutomationFollow.allCases, selected: app.moveAutomationWithRegions, label: \.rawValue) { v in
                app.moveAutomationWithRegions = v
                session.appSettingsChanged()
            }
        }
    }
}

// MARK: - App Settings › View

/// Settings › App › AI Models: the on-device models, their switch, status and licences.
struct AppAIModelsPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @AppStorage(DemucsStems.enabledKey) private var useAI = true
    @State private var demucsStatus = DemucsStems.loader.statusText
    @State private var vocalStatus = VocalStemsAI.loader.statusText
    @State private var showLicense = false
    @State private var showVocalLicense = false
    @AppStorage(VocalSplit.overlapKey) private var vocalOverlap = VocalSplit.defaultOverlap
    @AppStorage(AutoStems.key) private var autoStems = AutoStems.onRequest.rawValue
    @ObservedObject private var analysis = AudioAnalysisCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            // Model/AutoAnalysis.swift: tempo, key and scale of every sound that comes in; stems
            // when asked (or in the background), kept per file so nothing is split twice.
            SettingsSection(header: "Automatic Analysis", footer: "Every sound imported into the Library or the song has its tempo, key and scale found by itself, in the background, one file at a time. Stems are split when you pick Stem Separation, once per sound: asking again is instant. Split in Background also prepares stems for imported and bounced audio, never recordings or captures (heavy: it waits while the song plays, records, or the iPad is hot or in Low Power Mode). Saved stems take up to 4 GB; the oldest used go first.") {
                SettingsRow(title: "Automatic Stems") {
                    SettingsChoice(options: AutoStems.allCases, selected: AutoStems(rawValue: autoStems) ?? .onRequest, label: \.rawValue) { m in
                        autoStems = m.rawValue
                    }
                }
                SettingsRow(title: "Saved Stems", subtitle: ByteCountFormatter.string(fromByteCount: analysis.stemCacheBytes, countStyle: .file), last: true) {
                    Button("Clear") { analysis.clearStems() }
                        .buttonStyle(.plain).foregroundStyle(Hardware.accent)
                        .disabled(analysis.stemCacheBytes == 0)
                }
            }
            SettingsSection(header: "Stem Separation", footer: "HTDemucs (6 stems: vocals, drums, bass, guitar, piano, other), on the Neural Engine, offline. It loads only while stems are split (Stem Separation in the audio region menu, or Split in Background above) and is let go after. Use AI Models on: it does the split; off, or if the model can't load, the signal-processing splitter runs (no piano stem).") {
                SettingsRow(title: "Use AI Models") { SettingsSwitch(isOn: $useAI) }
                SettingsRow(title: "HTDemucs 6-Stem", subtitle: DemucsStems.loader.isBundled ? demucsStatus : "Model not in this build") { EmptyView() }
                SettingsRow(title: "Licence", subtitle: "MIT License · Copyright Meta Platforms, Inc.", last: true) {
                    Button(showLicense ? "Hide" : "Show") { Motion.run(.folder) { showLicense.toggle() } }.buttonStyle(.plain).foregroundStyle(Hardware.accent)
                }
            }
            // Drops down under the section and slides back up (UI/Motion.swift).
            if showLicense { licenseCard(Self.licenseText) }
            SettingsSection(header: "Vocal Separation", footer: "VOCALS and INSTRUMENTAL come from Mel-Band RoFormer with the FV4 vocal weights, the cleaner vocal model; the other stems still come from the 6-stem model. Vocal Overlap is how many times each moment is separated and averaged: 8 (default) is the clean setting, 16 is a little smoother and twice as slow, 2 is quick. Changing it applies to the next split; Clear Saved Stems to split a sound again.") {
                SettingsRow(title: "Mel-Band RoFormer FV4", subtitle: VocalStemsAI.loader.isBundled ? vocalStatus : "Model not in this build") { EmptyView() }
                SettingsRow(title: "Vocal Overlap") {
                    SettingsChoice(options: VocalSplit.overlapChoices, selected: VocalSplit.overlapChoices.contains(vocalOverlap) ? vocalOverlap : VocalSplit.defaultOverlap,
                                   label: { $0 == VocalSplit.defaultOverlap ? "\($0) (default)" : "\($0)" }) { vocalOverlap = $0 }
                }
                SettingsRow(title: "Weights", subtitle: "FV4 vocal weights · where they come from", last: true) {
                    Button(showVocalLicense ? "Hide" : "Show") { Motion.run(.folder) { showVocalLicense.toggle() } }.buttonStyle(.plain).foregroundStyle(Hardware.accent)
                }
            }
            if showVocalLicense { licenseCard(Self.vocalLicenseText) }
        }
        .onAppear { demucsStatus = DemucsStems.loader.statusText; vocalStatus = VocalStemsAI.loader.statusText }
    }

    private func licenseCard(_ text: String) -> some View {
        Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
            .textSelection(.enabled)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Hardware.control))
            .transition(.folderDrop)
    }

    static var licenseText: String {
        guard let url = AIModelLoader.bundledFile("HTDemucs6-LICENSE", "txt"), let s = try? String(contentsOf: url) else {
            return "HTDemucs, Copyright (c) Meta Platforms, Inc. and affiliates. MIT License."
        }
        return s
    }

    static var vocalLicenseText: String {
        guard let url = AIModelLoader.bundledFile("VocalFV4-LICENSE", "txt"), let s = try? String(contentsOf: url) else {
            return "FV4 vocal weights for Mel-Band RoFormer. Published without a licence."
        }
        return s
    }
}

struct AppViewPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    @AppStorage(KnobValueTag.alwaysKey) private var knobValuesAlways = true

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Tracks", footer: "Static: each new track gets the colour it always has. Auto Assign 24: every new track takes the next of 24 colours, stepping through a smooth rainbow from red back to red. Auto Assign 96: the same rainbow in 96 close shades. Tracks already in the song keep their colours. Clip Color as Track Color: every MIDI and audio clip shows its track's colour, and colouring a clip colours its track; off, a clip shows its own colour once you give it one.") {
                SettingsRow(title: "Track Color") {
                    SettingsChoice(options: TrackColorMode.allCases, selected: app.trackColorMode, label: \.rawValue) { app.trackColorMode = $0 }
                }
                SettingsRow(title: "Clip Color as Track Color", last: true) {
                    SettingsChoice(options: [true, false], selected: app.regionColor == .asTrackColor, label: { $0 ? "On" : "Off" }) {
                        app.regionColor = $0 ? .asTrackColor : .individual; session.appSettingsChanged()
                    }
                }
            }
            SettingsSection(header: "Automatic Crossfades", footer: "When you move, copy, paste or trim an audio clip so it meets or overlaps another on its track, the two get a crossfade of this length where they meet. Where they overlap, the later clip takes over from its start. Clips that already have a crossfade, or a fade of their own there, keep it. Off: clips meet as they are; you can still drag a crossfade where two clips meet.") {
                SettingsRow(title: "Length", last: true) {
                    SettingsChoice(options: AutoCrossfade.choices, selected: app.autoCrossfadeMs, label: AutoCrossfade.label) { app.autoCrossfadeMs = $0 }
                }
            }
            SettingsSection(header: "Audio Edits", footer: "Snap to Zero Crossings: a cut or trimmed edge of an audio clip moves from the grid line to the nearest point within 10 ms where the sound crosses zero, so it starts and stops without a click. Clips that follow the tempo stay on the grid. Also in the Tracks area's Snap menu, with the Drag modes: Grid lands on the snap, Slip lands exactly where you let go, Spot opens Spot Position… with the dropped place filled in.") {
                SettingsRow(title: "Snap to Zero Crossings", last: true) {
                    SettingsChoice(options: [true, false], selected: app.snapToZeroCrossings, label: { $0 ? "On" : "Off" }) { app.snapToZeroCrossings = $0 }
                }
            }
            SettingsSection(header: "Grid Lines", footer: "Background: the grid is behind the regions. Foreground: it is drawn over them, so it shows through every region.") {
                SettingsRow(title: "Placement", last: true) {
                    SettingsChoice(options: GridPlacement.allCases, selected: app.gridPlacement, label: \.rawValue) { app.gridPlacement = $0; session.appSettingsChanged() }
                }
            }
            SettingsSection(header: "MIDI Data", footer: "MIDI 2.0 devices provide higher resolution. Choose how values such as velocity read: whole MIDI 1.0 steps (0–127), with a decimal (0.0–127.9), or as a percentage.") {
                SettingsRow(title: "Display as", last: true) {
                    SettingsChoice(options: MIDIValueDisplay.allCases, selected: app.midiValueDisplay, label: \.rawValue) { app.midiValueDisplay = $0; session.appSettingsChanged() }
                }
            }
            SettingsSection(header: "Help", footer: "Help Tags: rest the pointer on a key in the control bar, the Tracks area's tools or the window keys and a short note says what it does, with its keyboard shortcut. The ? key on every plug-in window and tool window explains it: point at it, or tap it on the screen (tap anywhere to close).") {
                SettingsRow(title: "Help Tags", last: true) {
                    SettingsChoice(options: [true, false], selected: app.helpTags, label: { $0 ? "On" : "Off" }) { app.helpTags = $0 }
                }
            }
            SettingsSection(header: "Knobs", footer: "Every knob turns the same way: click (or touch) it and slide up to turn it up, down to turn it down. Hold Shift for fine adjustment. Double-tap for the default.") {
                SettingsRow(title: "Show Knob Values", last: true) {
                    SettingsChoice(options: [true, false], selected: knobValuesAlways, label: { $0 ? "Always" : "While Turning" }) { knobValuesAlways = $0 }
                }
            }
            SettingsSection(header: "Cursor", footer: "With a trackpad or mouse, Intelligent changes the pointer over clip edges, fade handles, notes, mixer faders and knobs to show what a press will do. Hold Command for the assigned secondary tool in editors; controls keep their own shapes. Fixed shows the chosen tool over clips and notes. Precision draws smaller shapes. Contextual Tool Switching enables audio fade corners with the Pointer tool. Touch and Apple Pencil are unchanged.") {
                SettingsRow(title: "Cursor Shapes") {
                    SettingsChoice(options: CursorMode.allCases, selected: app.cursorMode, label: \.rawValue) { app.cursorMode = $0; CursorEngine.shared.reload() }
                }
                SettingsRow(title: "Cursor Style") {
                    SettingsChoice(options: CursorStyle.allCases, selected: app.cursorStyle, label: \.rawValue) { app.cursorStyle = $0; CursorEngine.shared.reload() }
                }
                SettingsRow(title: "Cursor Transitions") {
                    SettingsChoice(options: [true, false], selected: app.cursorTransitions, label: { $0 ? "On" : "Off" }) { app.cursorTransitions = $0; CursorEngine.shared.reload() }
                }
                SettingsRow(title: "Contextual Tool Switching") {
                    SettingsChoice(options: [true, false], selected: app.contextualToolSwitching, label: { $0 ? "On" : "Off" }) { app.contextualToolSwitching = $0; CursorEngine.shared.reload() }
                }
                SettingsRow(title: "⌘ Key Readout", subtitle: "Shows where ⌘ goes, top left, for a screenshot", last: true) {
                    SettingsChoice(options: [true, false], selected: app.cmdReadout, label: { $0 ? "On" : "Off" }) { app.cmdReadout = $0 }
                }
            }
            SettingsSection(header: "Mouse", footer: mouseFooter) {
                SettingsRow(title: "Right Mouse Button", last: app.rightClickMode != .tool) {
                    SettingsChoice(options: RightClickMode.allCases, selected: app.rightClickMode, label: \.rawValue) { app.rightClickMode = $0 }
                }
                if app.rightClickMode == .tool {
                    rightToolRow("Tracks Area", .tracks, last: false)
                    rightToolRow("Piano Roll", .pianoRoll, last: false)
                    rightToolRow("Audio Editor", .audioEditor, last: true)
                }
            }
        }
    }

    private var mouseFooter: String {
        "What the mouse's right button (and a trackpad's two-finger click) does in the Tracks area, piano roll and audio editor. "
            + "Opens Context Menu: the menu of the item under the pointer. "
            + "Is Assigned to a Tool: while the right button is down it is the tool chosen for that window; click or drag with it, and the left button keeps its own tool. "
            + "Opens Tool Menu: the tool pie opens at the pointer, and its pick becomes the left button's tool. "
            + "Over track headers, the mixer, toolbars and plug-in windows the right button always opens menus, and Control-click opens them everywhere."
    }

    private func rightToolRow(_ title: String, _ w: ToolWindow, last: Bool) -> some View {
        SettingsRow(title: title, last: last) {
            SettingsChoice(options: w.pieTools, selected: app.rightClickTool(w), label: { $0.rawValue.capitalized }) {
                app.setRightClickTool($0, window: w)
            }
        }
    }
}

// MARK: - App Settings › Appearance (2026-11-04)
//
// The shell theme (Spatial or Precision Dark) and the colour palette. The theme changes how the
// shell is drawn (glass or a charcoal display); the palette changes its colours. The two are
// independent: every palette works with either theme.

struct AppAppearancePane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("THEME").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary).padding(.leading, 14)
                ShellThemePicker()
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Hardware.control))
                Text("Precision Dark is the default charcoal instrument display. Spatial uses layered frosted glass. Crayon Session is an optional premium sketchbook with paper and wax colours on the same studio layout, including stock plug-ins and vintage hardware except MS26.")
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("COLOR PALETTE").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary).padding(.leading, 14)
                ColorPalettePicker()
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Hardware.control))
                if !paletteWatch.crayon { BackdropColorSettings() }
            }
        }
    }
}

// MARK: - App Settings › Shortcuts

struct AppShortcutsPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        SettingsSection(header: "Keyboard Shortcuts", footer: "With a hardware keyboard attached. Hold or tap ⌥ for the tool pie and pick a tool; hold ⌘ to use it, let go to return to the Pointer. Shift-drag copies (regions, notes, automation points, plug-ins and channel strips onto other tracks; keep Shift down until the drag ends), as ⌥-drag does; Shift-click another automation parameter copies the curve onto it. The Shift key in the control bar does the same by touch: hold it, or double-tap to latch it. ⌥-scroll still zooms.") {
            ShortcutListView().padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}


private struct BackdropColorSettings: View {
    @AppStorage("DAWBREAKER.BackdropHue") private var hue = 0.60
    @AppStorage("DAWBREAKER.CustomBackdrop") private var custom = false
    @Environment(\.settingsPeek) private var peek
    var body: some View {
        SettingsSection(header: "Workspace Background", footer: "Changes the shared workspace backdrop without changing track colors or analog plugin faces. Settings fades out while you drag the hue, so the color shows on the whole app.") {
            SettingsRow(title: "Custom Background") { SettingsSwitch(isOn: $custom) }
            HStack(spacing: 12) {
                Circle().fill(Color(hue: hue, saturation: 0.85, brightness: 0.8)).frame(width: 26, height: 26)
                Slider(value: Binding(get: { hue }, set: { hue = $0; custom = true }), in: 0...1,
                       onEditingChanged: { peek.wrappedValue = $0 })
                    .tint(Color(hue: hue, saturation: 0.85, brightness: 0.8))
                    .accessibilityLabel("Background hue")
                Button("Reset") { hue = 0.60; custom = false }.buttonStyle(.plain)
            }.padding(.horizontal, 12).padding(.vertical, 8)
        }
    }
}
