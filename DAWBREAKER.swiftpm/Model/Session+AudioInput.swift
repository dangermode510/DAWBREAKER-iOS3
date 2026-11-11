// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: an audio track's Input (Model/AudioTrackInput.swift)
//
// The Input menu (UI/AudioTrackInputMenu.swift) on Quick Track's Input card, the mixer strip's
// Input slot and Track Inspector › Input: the device (shared by the whole app, like Settings ›
// Audio › Devices › Input), Autoselect, and the track's own Input 1-2 / Input 1 / Input 2.

extension Session {
    /// This device is the input: Settings › Input or a track's Input menu. Autoselect turns off so
    /// the pick is kept (and asked for again whenever devices come and go).
    func pickInputDevice(_ uid: String) {
        let app = AppSettings.shared
        let wasAuto = app.autoselectAudioDevices
        app.preferredInputUID = uid
        app.autoselectAudioDevices = false
        let name = AudioDevices.inputs().first { $0.uid == uid }?.name ?? "the input"
        withInput { [weak self] in
            self?.flash((wasAuto ? "AUTOSELECT OFF — INPUT: " : "INPUT: ") + name.uppercased())
        }
    }

    /// Autoselect Audio Devices (auto-detect) from a track's Input menu.
    func setAutoselectInput(_ on: Bool) {
        AppSettings.shared.autoselectAudioDevices = on
        withInput { [weak self] in
            self?.flash(on ? "AUTOSELECT ON — INPUT: " + AudioDevices.currentInputName.uppercased() : "AUTOSELECT OFF")
        }
    }

    /// Input 1-2, Input 1 or Input 2 on an audio track: what it hears and records. One undo step.
    func setAudioInput(_ trackID: UUID, _ side: InputChannels) {
        guard let t = project.track(trackID), t.kind == .audio, t.audioInput != side else { return }
        edit("Input \(side.title)") { p in p.update(trackID) { $0.audioInput = side } }
        flash("\(t.name) INPUT: \(side.title.uppercased())")
    }

    /// The Input card / slot's words: "iPad Microphone · Input 1".
    func inputSummary(_ track: Track) -> (device: String, channels: String) {
        (inputDeviceName, track.audioInput.shown(deviceChannels: AudioDevices.inputChannels).title)
    }

    /// The device input in use, or "Input off" until it is turned on.
    var inputDeviceName: String { engine.inputEnabled ? AudioDevices.currentInputName : "Input off" }

    /// The + menu's line under Audio Track (Logic's Create New Track card): the input a new audio
    /// track will hear, and the patch it starts with when one is set as the default.
    var newAudioTrackSubtitle: String {
        defaultPatch(for: .audio).map { "\(inputDeviceName) · \($0.name)" } ?? inputDeviceName
    }

    /// Runs `done` once the device input is on (it asks for microphone access the first time),
    /// after the input choice has been sent to the audio session.
    private func withInput(_ done: @escaping () -> Void) {
        if engine.inputEnabled {
            appSettingsChanged(devices: true)
            done()
        } else {
            engine.enableInput { [weak self] _ in
                self?.appSettingsChanged(devices: true)
                done()
            }
        }
    }
}
