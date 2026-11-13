// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Keyboard transport buttons: taking their messages off the MIDI thread
//
// `MIDIInput.receive` hands every channel message (after Learn MIDI's router), every complete
// SysEx and every realtime Start / Continue / Stop byte here. A message on the map is taken
// (its release too, so a button never plays a note or writes a CC into a take) and its press
// goes to the main thread, where the session presses the control-bar key
// (Model/Session+TransportButtons.swift). While a row in Settings › MIDI › Transport Buttons is
// learning, the next press of anything is taken and handed over to be learned. Never touches
// the audio thread.

final class TransportButtonRouter {
    enum Delivery: Equatable {
        case press(TransportButton)
        case learned(TransportTrigger, TransportButton)
    }

    private let lock = NSLock()
    private var map = TransportButtonMap.standard
    private var learning: TransportButton?
    /// Main thread: one press or one learned message.
    var deliver: ((Delivery) -> Void)?

    /// Main thread. The map in force and the key being learned (nil = none).
    func configure(map: TransportButtonMap, learning: TransportButton?) {
        lock.lock(); self.map = map; self.learning = learning; lock.unlock()
    }

    /// MIDI thread. True when the message belongs to the transport (it must not reach an instrument).
    func take(status: UInt8, data1: UInt8, data2: UInt8) -> Bool {
        guard let heard = TransportButtonRules.heard(status: status, data1: data1, data2: data2) else { return false }
        return take(heard)
    }

    /// MIDI thread. A realtime byte (only Start / Continue / Stop can be on the map).
    func take(realtime status: UInt8) {
        guard let heard = TransportButtonRules.heard(realtime: status) else { return }
        _ = take(heard)
    }

    /// MIDI thread. A complete SysEx message.
    func take(sysex bytes: [UInt8]) {
        guard let heard = TransportButtonRules.heard(sysex: bytes) else { return }
        _ = take(heard)
    }

    private func take(_ heard: TransportHeard) -> Bool {
        lock.lock()
        let delivery: Delivery?
        let taken: Bool
        if let button = learning {
            taken = true
            delivery = heard.isPress ? .learned(heard.trigger, button) : nil
            if heard.isPress { learning = nil }
        } else if let button = map.button(for: heard.trigger) {
            taken = true
            delivery = heard.isPress ? .press(button) : nil
        } else {
            taken = false
            delivery = nil
        }
        lock.unlock()
        if let delivery {
            DispatchQueue.main.async { [weak self] in self?.deliver?(delivery) }
        }
        return taken
    }
}
