// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: input monitoring on audio tracks
//
// The I key on every audio track header and mixer strip (both themes), the inspector's
// MONITOR row (AUTO / ON / OFF), feedback protection, Low Latency Mode and recording latency
// compensation. The rules are in Model/InputMonitoring.swift; this file turns the project, the
// settings and the audio route into what the engine does:
//
//   * a track that wants its input switches the device input on (asking for the microphone the
//     first time), so an I key works on an unarmed track too;
//   * the output route decides the hold (iPad speaker = held unless Monitor Through Speaker);
//   * the howl detector's trip mutes monitoring at once and puts up Monitor Again / Keep Off;
//   * Low Latency Mode on: a live MIDI instrument and heard audio input ask for the 64-sample
//     buffer; off (the default), the user's buffer stays whatever is played;
//   * the round trip is sent to the engine so takes land on time.

extension Session {
    /// The I key: ON ↔ AUTO (AUTO monitors while the track is armed).
    func toggleInputMonitoring(_ trackID: UUID) {
        guard let t = project.track(trackID), t.kind == .audio else { return }
        // A grey key after a howl: the tap lets monitoring back instead of changing the mode.
        if monitorHold == .feedback && monitorKeyState(t) == .held { monitorAgainAfterFeedback(); return }
        setMonitor(trackID, InputMonitoring.toggled(t.monitor))
    }

    /// What a track's I key shows.
    func monitorKeyState(_ track: Track) -> InputMonitoring.KeyState {
        InputMonitoring.keyState(isAudio: track.kind == .audio, mode: track.monitor, armed: track.recordArmed,
                                 frozen: track.frozenClipID != nil, softwareMonitoring: AppSettings.shared.softwareMonitoring,
                                 held: monitorHold != nil)
    }

    /// Main thread. After every commit, settings change and route change: input on when a track
    /// wants it, the hold, the Low Latency buffer and the take offset.
    func syncInputMonitoring() {
        let app = AppSettings.shared
        var needsApply = false
        if engine.lowLatencyMode != app.lowLatencyMode || engine.lowLatencyLimitMilliseconds != app.lowLatencyLimitMilliseconds {
            engine.lowLatencyMode = app.lowLatencyMode
            engine.lowLatencyLimitMilliseconds = app.lowLatencyLimitMilliseconds
            needsApply = true
        }
        if engine.delayCompensation != app.pluginDelayCompensation {
            engine.delayCompensation = app.pluginDelayCompensation
            needsApply = true
        }
        engine.setFeedbackDetection(app.feedbackProtection)
        if engine.useAllCores != app.useAllCores { engine.useAllCores = app.useAllCores; engine.refreshHealth() }
        let wanted = engine.monitoringWanted

        // A mic or interface plugged in (or out): say what the I keys now hear.
        if engine.inputEnabled {
            let name = AudioDevices.currentInputName
            if let last = monitorInputName, last != name {
                flash(wanted ? "MONITORING \(name.uppercased())" : "INPUT: \(name.uppercased()) — TAP I ON A TRACK TO HEAR IT")
            }
            monitorInputName = name
        }

        // A monitoring track needs the input on (an I key on an unarmed track included), and so
        // does a slot keyed from the input (Side Chain › Input). (Only with the device running:
        // a test engine never asks for the microphone.)
        // OUTPOST returns through the interface's inputs too.
        let keyed = !wanted && project.allChannels.contains { $0.rack.slots.contains { $0?.sidechainInput != nil || $0?.source.internalTypeID == "danger.outpost" } }
        if (wanted || keyed) && !engine.inputEnabled && !monitorInputRequested && engine.isDeviceRunning {
            monitorInputRequested = true
            engine.enableInput { [weak self] ok in
                guard let self else { return }
                if ok {
                    self.monitorInputRequested = false
                    self.engine.apply(self.project)
                    self.syncInputMonitoring()
                    self.flash((keyed ? "SIDECHAIN INPUT ON — " : "INPUT MONITORING ON — ") + AudioDevices.currentInputName.uppercased())
                } else {
                    self.flash("MICROPHONE ACCESS DENIED — ALLOW IT IN SETTINGS TO " + (keyed ? "KEY FROM IT" : "MONITOR"))
                }
            }
        }

        // Feedback protection: the speaker holds monitoring (unless allowed); a howl mutes it.
        let route = MonitorRoute.classify(outputPortTypes: engine.outputPortTypes)
        monitorRoute = route
        let hold = MonitorHold.current(route: route, throughSpeaker: app.monitorThroughSpeaker, feedbackMuted: feedbackMuted)
        if hold != monitorHold {
            let wasHeld = monitorHold != nil
            monitorHold = hold
            engine.monitorHeld = hold != nil
            engine.setMonitorGate(open: hold == nil)
            needsApply = true                     // Low Latency Mode bypasses only while monitoring is heard
            if wanted, let hold { flash(hold.message) } else if wanted && wasHeld { flash("INPUT MONITORING ON — \(route.title.uppercased())") }
        }
        let midiHeard = engine.liveMIDITarget.flatMap { project.track($0)?.kind == .midi ? $0 : nil } != nil
        if ((wanted && hold == nil) || midiHeard), let warning = route.latencyWarning, monitorRouteWarned != route {
            monitorRouteWarned = route
            flash(warning)
        }
        if route.latencyWarning == nil { monitorRouteWarned = nil }
        if needsApply {
            engine.apply(project)
            structureVersion += 1
        }

        // A selected MIDI instrument is live even without record arm or microphone input.
        let audioHeard = wanted && hold == nil && engine.inputEnabled
        let frames = LowLatency.liveBufferFrames(preferred: engine.preferredBufferFrames,
                                                  audioMonitoring: audioHeard, liveMIDI: midiHeard,
                                                  lowLatencyMode: app.lowLatencyMode)
        let bufferBefore = engine.monitoringBufferFrames
        engine.setMonitoringBuffer(frames == engine.preferredBufferFrames ? nil : frames)

        // Takes land where they were heard (again once iOS has settled on a new buffer).
        engine.refreshRecordLatency(offsetMilliseconds: app.recordingOffsetMilliseconds, compensate: app.compensateRecordingLatency)
        if bufferBefore != engine.monitoringBufferFrames {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                let app = AppSettings.shared
                self.engine.refreshRecordLatency(offsetMilliseconds: app.recordingOffsetMilliseconds, compensate: app.compensateRecordingLatency)
                self.settingsVersion += 1
            }
        }
    }

    /// The engine's howl detector tripped (monitoring is already muted on the audio thread).
    func feedbackDetected() {
        guard !feedbackMuted else { return }
        feedbackMuted = true
        feedbackAlert = true
        syncInputMonitoring()
    }

    /// The feedback card's Monitor Again (headphones on, mic turned away).
    func monitorAgainAfterFeedback() {
        feedbackAlert = false
        feedbackMuted = false
        engine.resetFeedback()
        syncInputMonitoring()
    }

    /// The feedback card's Keep Off: monitoring stays muted (the I keys grey) until an I key that
    /// is held is tapped, which lets it back.
    func keepMonitoringOffAfterFeedback() {
        feedbackAlert = false
        flash("INPUT MONITORING MUTED — TAP AN I KEY TO MONITOR AGAIN")
    }
}
