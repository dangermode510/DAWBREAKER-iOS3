// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Session: a keyboard's transport buttons
//
// The pure map is in Model/TransportButtons.swift; Engine/TransportButtonRouter.swift takes
// the messages off the MIDI thread. Here: pressing the control bar's keys (the same calls the
// keys make, so the screen, Learn MIDI and undo behave as if they were tapped), and editing
// the map from Settings › MIDI › Transport Buttons.

extension Session {
    func transportButtonDelivered(_ d: TransportButtonRouter.Delivery) {
        switch d {
        case .press(let button):
            pressTransportKey(button)
        case .learned(let trigger, let button):
            transportButtons.learn(trigger, for: button)
            transportLearning = nil
            transportButtonsChanged()
            flash("\(trigger.label) → \(button.label.uppercased())")
        }
    }

    /// The control bar's key for `button`, pressed.
    func pressTransportKey(_ button: TransportButton) {
        switch button {
        case .rewind: nudge(bars: -1)
        case .forward: nudge(bars: 1)
        case .stop: stop()
        case .play: togglePlay()
        case .record: recordButton()
        case .capture: captureRecording()
        }
    }

    // MARK: Settings › MIDI › Transport Buttons

    /// Learn on one key (the next button pressed on any keyboard presses it from now on), or off.
    func learnTransportButton(_ button: TransportButton?) {
        transportLearning = transportLearning == button ? nil : button
        refreshTransportRouter()
    }

    func setTransportButtonsEnabled(_ on: Bool) {
        transportButtons.enabled = on
        transportButtonsChanged()
    }

    func clearTransportButton(_ button: TransportButton) {
        transportButtons.clear(button)
        transportButtonsChanged()
    }

    func resetTransportButtons() {
        transportButtons.reset()
        transportLearning = nil
        transportButtonsChanged()
    }

    private func transportButtonsChanged() {
        TransportButtonStore.save(transportButtons)
        settingsVersion += 1
        refreshTransportRouter()
    }

    func refreshTransportRouter() {
        engine.midiInput.transportRouter.configure(map: transportButtons, learning: transportLearning)
    }
}
