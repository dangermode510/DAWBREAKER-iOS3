// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Settings › MIDI › Transport Buttons
//
// A keyboard's transport buttons press the control bar's keys (Model/TransportButtons.swift).
// One row per key: the messages that press it, LEARN (press any button on a keyboard next)
// and CLEAR. RESET puts the standard MIDI Machine Control and transport CC map back.

struct TransportButtonsPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let _ = session.settingsVersion
        let map = session.transportButtons
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(footer: "Rewind, fast-forward, stop, play and record buttons on a MIDI keyboard press the control bar's keys. Keyboards that send MIDI Machine Control, or controllers 115–119 (rewind, forward, stop, play, record), work as soon as they are plugged in. A transport button never plays a note or records into a take.") {
                SettingsRow(title: "Keyboard Transport Buttons") {
                    SettingsSwitch(isOn: Binding(get: { session.transportButtons.enabled }, set: { session.setTransportButtonsEnabled($0) }))
                }
                SettingsRow(title: "Standard Buttons", subtitle: "MIDI Machine Control and controllers 115–119", last: true) {
                    HardwareKey(title: "RESET", height: 28) { session.resetTransportButtons() }
                        .disabled(map == TransportButtonMap.standard)
                }
            }
            SettingsSection(header: "Keys",
                            footer: "LEARN, then press any button, pad or key on your keyboard: it presses that key from now on (a sequencer's play / stop button can run Capture Recording, for example). Buttons that send nothing over MIDI can't be learned. Learn MIDI (⌘L) assignments are handled first.") {
                ForEach(Array(TransportButton.allCases.enumerated()), id: \.element) { i, button in
                    row(button, map: map, last: i == TransportButton.allCases.count - 1)
                }
            }
        }
        .onDisappear { if session.transportLearning != nil { session.learnTransportButton(nil) } }
    }

    private func row(_ button: TransportButton, map: TransportButtonMap, last: Bool) -> some View {
        let learning = session.transportLearning == button
        let triggers = map.triggers(for: button)
        let subtitle: String = learning ? "PRESS A BUTTON ON YOUR KEYBOARD…"
            : (triggers.isEmpty ? "Nothing assigned" : triggers.map(\.label).joined(separator: " · "))
        return SettingsRow(title: button.label, subtitle: subtitle, last: last) {
            HStack(spacing: 8) {
                HardwareKey(title: "LEARN", highlighted: learning, height: 28) { session.learnTransportButton(button) }
                HardwareKey(title: "CLEAR", height: 28) { session.clearTransportButton(button) }
                    .disabled(triggers.isEmpty)
            }
        }
    }
}
