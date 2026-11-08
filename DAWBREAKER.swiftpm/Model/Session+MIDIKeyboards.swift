// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: a track's MIDI Input and MIDI In Channel (Model/MIDIInputRouting.swift)

extension Session {
    /// Track Inspector › MIDI Input. nil = All (every keyboard and controller, merged).
    func setMidiInputDevice(_ trackID: UUID, device: String?) {
        guard let t = project.track(trackID), t.kind == .midi else { return }
        let name = device.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        edit("MIDI Input") { $0.update(trackID) { $0.midiInputDevice = name } }
        flash("\(t.name): MIDI INPUT \(MIDIInputRouting.deviceLabel(name).uppercased())")
    }

    /// Track Inspector › MIDI In Channel. nil = All.
    func setMidiInputChannel(_ trackID: UUID, channel: Int?) {
        guard let t = project.track(trackID), t.kind == .midi else { return }
        let ch = channel.map { max(1, min(16, $0)) }
        edit("MIDI In Channel") { $0.update(trackID) { $0.midiInputChannel = ch } }
        flash("\(t.name): MIDI IN CHANNEL \(MIDIInputRouting.channelLabel(ch).uppercased())")
    }

    /// Region menu › Controller Data: delete one controller's recorded moves (nil = all of them).
    func deleteControllerData(_ regionID: UUID, trackID: UUID, controller: Int?) {
        guard let r = project.track(trackID)?.region(regionID), !r.controls.isEmpty else { return }
        let label = controller.map { "Delete \(MidiControl.name($0))" } ?? "Delete Controller Data"
        edit(label) { $0.update(trackID) { $0.update(region: regionID) { r in r.controls.removeAll { controller == nil || $0.controller == controller } } } }
        flash(label.uppercased())
    }

    /// Settings › MIDI › Network MIDI.
    func setNetworkMIDI(_ on: Bool) {
        AppSettings.shared.networkMIDI = on
        appSettingsChanged()
        flash(on ? "NETWORK MIDI ON — \(engine.midiInput.networkName.uppercased())" : "NETWORK MIDI OFF")
    }
}
