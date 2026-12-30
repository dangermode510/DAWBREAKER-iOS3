// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVFoundation
import Combine
import CoreGraphics
import Foundation
import UIKit

// MARK: - Session: applying Settings (Model/Settings.swift; the window is UI/SettingsWindow.swift)

extension Session {
    // MARK: Settings

    /// The project-owned monitoring insert, if the Stereo Out master has one.
    var masterSpacesInstanceID: UUID? {
        project.master.rack.slots.compactMap { $0 }
            .first { $0.source.internalTypeID == SpacesFX.typeID }?.instanceID
    }

    /// Changes Settings › Project. Saved with the project, not an undo step; the engine,
    /// metronome, tuning and MIDI clock follow at once.
    func updateSettings(_ change: (inout ProjectSettings) -> Void) {
        var s = project.settings
        change(&s)
        guard s != project.settings else { return }
        if s.sampleRate != project.settings.sampleRate, takeInProgress || audioTake != nil || engine.samplerTap.enabled || engine.offlineRenderActive {
            flash("STOP RECORDING OR RENDERING BEFORE CHANGING SAMPLE RATE")
            return
        }
        liveLAN?.endForUnsupportedRuntime("Project settings")
        project.settings = s
        settingsVersion += 1
        applySettingsToEngine()
        // Pre Fader frozen tracks keep their plug-ins unloaded either way (nothing of them plays).
        if !s.onlyLoadNeededPlugins, engine.deferredPluginTracks != frozenUnloadedTracks(project) {
            engine.deferredPluginTracks = frozenUnloadedTracks(project)
            engine.apply(project)
            structureVersion += 1
        }
    }

    /// A track's own articulation-switch settings (Settings › App › MIDI › Articulation
    /// Switches, the Per Track rows). Saved with the project, not an undo step.
    func updateArticulation(_ trackID: UUID, _ change: (inout TrackArticulation) -> Void) {
        guard let t = project.track(trackID) else { return }
        var a = t.articulation ?? TrackArticulation()
        change(&a)
        guard a != t.articulation else { return }
        liveLAN?.endForUnsupportedRuntime("Articulation")
        project.update(trackID) { $0.articulation = a }
        engine.apply(project)
        structureVersion += 1
        settingsVersion += 1
        pushMIDITarget()
    }

    /// A remote key was pressed: the track the MIDI goes to switches to that articulation (the
    /// engine sends the key to its instrument now and again whenever playback starts).
    func pickArticulation(_ note: Int) {
        let armed = project.tracks.first { $0.recordArmed && $0.instrument != nil }?.id
        guard let id = armed ?? selectedChannelID, project.track(id) != nil else { return }
        updateArticulation(id) { $0.currentKey = note }
        showReadout(nil, "Articulation", AudioAnalysis.noteName(note))
    }

    /// The project settings the engine was last given (with the bits of the project they use).
    struct AppliedSettings: Equatable {
        var settings: ProjectSettings
        var beatsPerBar: Int
        var root: Int
    }

    /// Main thread. Hands the project settings to the engine when they (or the time signature
    /// or key they depend on) changed.
    func applySettingsToEngine(force: Bool = false) {
        let s = project.settings
        let bpb = project.timeSignature.beatsPerBar
        let stamp = AppliedSettings(settings: s, beatsPerBar: bpb, root: project.key.root)
        guard force || stamp != appliedSettings else { return }
        let old = appliedSettings?.settings
        appliedSettings = stamp
        engine.setSampleRate(s.sampleRate.hz)
        engine.setMetronomeConfig(MetronomeConfig.make(s.metronome, beatsPerBar: bpb))
        if engine.ownsAudioDevice { Tuning.apply(s.tuning, root: project.key.root) }
        let output = engine.latencyReport.output
        engine.midiClock.configure(s, startBeat: s.clockStart.beats(beatsPerBar: bpb), pdcSeconds: output)
        engine.setPulseOutput(s.syncPulse.output - 1)
        engine.clockFollower.leadSeconds = output + s.clockOffsetMilliseconds / 1000
        engine.clockFollower.active = s.syncMode == .midiClock
        if let old, old.syncMode != s.syncMode {
            flash(s.syncMode == .midiClock ? "FOLLOWING EXTERNAL MIDI CLOCK" : "INTERNAL CLOCK")
        }
    }

    /// Main thread. After an App Settings value is written: the engine, MIDI input and the
    /// Tracks area pick it up. `devices` (the Audio › Devices rows) also asks the audio session
    /// for the input, microphone and gain again; other settings leave the route alone.
    func appSettingsChanged(devices: Bool = false) {
        let app = AppSettings.shared
        engine.setSpaces(app.spaces)
        engine.softwareMonitoring = app.softwareMonitoring
        engine.syncAudioFocus()
        if devices && engine.ownsAudioDevice {
            engine.setSessionChoices(headsetMic: app.bluetoothHeadsetMic,
                                     builtInStereoMic: AudioDevices.isStereoPattern(app.microphoneOrientation))
            AudioDevices.applyInput(autoselect: app.autoselectAudioDevices, uid: app.preferredInputUID)
            if !app.microphoneOrientation.isEmpty { AudioDevices.applyMicrophone(app.microphoneOrientation) }
            applyInputGain()
        }
        engine.midiInput.setDisabledSources(app.disabledMIDIInputs)
        engine.midiInput.setNetworkSessionEnabled(app.networkMIDI)
        pushMIDITarget(reapply: false)
        engine.apply(project)
        syncInputMonitoring()
        settingsVersion += 1
        structureVersion += 1
    }

    /// A listening preference changes without rebuilding the song graph or creating project undo.
    func spacesChanged(_ change: (inout SpacesSettings) -> Void) {
        var settings = AppSettings.shared.spaces
        change(&settings)
        AppSettings.shared.spaces = settings
        engine.setSpaces(settings)
        settingsVersion += 1
    }

    /// Settings › App › Audio › Input Gain (−30 … +30 dB). The interface's own gain, where iOS
    /// lets apps set it, stays at full scale as the 0 dB reference (iOS gives that gain no dB
    /// scale), and the engine applies the dB amount to the input before monitoring and recording,
    /// so every input reads the same dB.
    func applyInputGain() {
        if engine.ownsAudioDevice { AudioDevices.applyInputGain(1) }
        engine.softwareInputGain = Float(Gain.linear(fromDecibels: AppSettings.shared.inputGainDB))
    }

    /// External MIDI Clock: the project tempo follows the incoming clock (not an undo step, like
    /// a tempo that is played rather than edited).
    private func followExternalTempo(_ bpm: Double) {
        let t = (min(max(bpm, Self.tempoRange.lowerBound), Self.tempoRange.upperBound) * 100).rounded() / 100
        guard abs(t - project.tempo) >= 0.01 else { return }
        project.tempo = t
        engine.apply(project)
        structureVersion += 1
    }

    /// Only load plug-ins needed for project playback: on open, tracks with nothing to play
    /// (no unmuted regions, not armed) and frozen tracks wait to load their plug-ins until
    /// they are selected, armed or given a region.
    func deferPlugins(for p: Project) {
        guard p.settings.onlyLoadNeededPlugins else { engine.deferredPluginTracks = frozenUnloadedTracks(p); return }
        let first = p.tracks.first?.id
        engine.deferredPluginTracks = Set(p.tracks.filter { t in
            guard t.kind == .audio || t.kind == .midi, t.id != first else { return false }
            // Pre Fader freeze: nothing of the plug-ins plays. Source Only keeps its Audio FX live.
            if t.frozenClipID != nil && t.freezeUnloadsPlugins { return true }
            return !t.recordArmed && t.monitor != .on && !p.playedRegions(t).contains { !$0.muted }
        }.map(\.id))
    }

    /// Pre Fader frozen tracks: their render already holds every plug-in, so none is loaded
    /// (Model/TrackFreeze.swift). Selecting one or opening a plug-in window loads them.
    func frozenUnloadedTracks(_ p: Project) -> Set<UUID> {
        Set(p.tracks.filter { $0.frozenClipID != nil && $0.freezeUnloadsPlugins && ($0.kind == .audio || $0.kind == .midi) }.map(\.id))
    }

    /// Loads a deferred track's plug-ins (it was selected, armed or given a region).
    func loadDeferredPlugins(_ trackID: UUID) {
        guard engine.deferredPluginTracks.contains(trackID) else { return }
        if let t = project.track(trackID), t.frozenClipID != nil, t.freezeUnloadsPlugins, !t.recordArmed, selectedChannelID != trackID { return }
        engine.deferredPluginTracks.remove(trackID)
        engine.apply(project)
        structureVersion += 1
    }

    /// Settings › Project › Synchronization: the transport follows external MIDI clock; App
    /// Settings › General › Run in Background.
    func wireSettings() {
        let f = engine.clockFollower
        // The engine starts the song itself on the first tick of a run and keeps it on the clock
        // (AudioEngine.followExternalClock); the screen only follows.
        f.onStart = { [weak self] in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.followExternalStart()
        }
        f.onStop = { [weak self] in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.stop()
        }
        f.onSongPosition = { [weak self] in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.engine.ensureRunning()
        }
        f.onTempo = { [weak self] bpm in
            guard let self, self.project.settings.syncMode == .midiClock else { return }
            self.followExternalTempo(bpm)
        }
        engine.midiInput.onArticulationKey = { [weak self] note in self?.pickArticulation(note) }
        applySettingsToEngine(force: true)
        appSettingsChanged(devices: true)
        guard engine.ownsAudioDevice else { return }
        backgroundWatch = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            // Leaving the screen may be the last thing the app does: the song and every plug-in
            // state go to disk first (Model/Session+Files.swift).
            self.appLeaving()
            guard !AppSettings.shared.runInBackground, !self.takeInProgress else { return }
            self.engine.suspendForBackground()
        }
        foregroundWatch = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            self?.engine.resumeFromBackground()
            // A drive plugged in while away: its offline clips come back (Model/Session+SampleReference.swift).
            self?.recheckOfflineClips(announce: true)
            SampleReferences.shared.recheckOffline()
        }
        routeWatch = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                            object: nil, queue: .main) { [weak self] _ in
            // A device came or went: Autoselect picks the input again (a USB mic plugged in is
            // taken at once, the iPad Microphone when it is pulled out); off, the picked input
            // is asked for again.
            guard let self else { return }
            let app = AppSettings.shared
            AudioDevices.applyInput(autoselect: app.autoselectAudioDevices, uid: app.preferredInputUID)
            // Headphones in or out, a mic or interface plugged: feedback protection, the
            // buffer and the take offset follow the new route (Model/Session+Monitoring.swift).
            // The engine restarts the device for the route first, so this waits a moment.
            // Close the monitor gate immediately on speaker fallback, but do not rebuild
            // the project graph from inside a route notification. The delayed pass restores
            // the correct gate even if headphones returned during the transition.
            if MonitorRoute.classify(outputPortTypes: self.engine.outputPortTypes) == .speaker, !app.monitorThroughSpeaker {
                self.engine.setMonitorGate(open: false)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                self.syncInputMonitoring()
                self.engine.setMonitorGate(open: self.monitorHold == nil)
            }
            self.settingsVersion += 1
        }
    }
}
