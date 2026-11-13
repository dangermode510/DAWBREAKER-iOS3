// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Keyboard transport buttons
//
// The transport buttons on a MIDI keyboard (rewind, fast-forward, stop, play, record, and any
// spare button such as a sequencer's play / stop) press the control bar's keys: rewind and
// forward move one bar, Stop and Play are the bar's Stop and Play, Record is its Record key and
// Capture is the Capture key (Flashback Capture, Shift-R).
//
// Keyboards send their transport in one of two ways, and both work out of the box:
//   MIDI Machine Control  SysEx F0 7F <device> 06 <command> F7, any device number (01 stop,
//                         02 play, 03 deferred play, 04 fast-forward, 05 rewind, 06 record,
//                         09 pause).
//   Transport CC map      CC 115 rewind, 116 fast-forward, 117 stop, 118 play, 119 record, on any
//                         channel. A value of 64 or more is a press; the release (0) is
//                         swallowed so it never reaches an instrument.
// Any other button (a note, a CC, a program change, a MIDI Start / Continue / Stop byte) can
// be learned onto any of the six in Settings › MIDI › Transport Buttons. Learned and default
// triggers are kept for the whole app (`TransportButtonStore`).
//
// A control assigned with Learn MIDI (⌘L) keeps its assignment: those are handled first.
//
// This file is the pure part. Engine/TransportButtonRouter.swift takes the messages off the
// MIDI thread; Model/Session+TransportButtons.swift presses the keys. Checks:
// Tests/TransportButtonsSelfTest.swift (R TRANSPORT BUTTONS), tools/transportbuttons/check.sh.

/// The control-bar keys a keyboard button can press.
enum TransportButton: String, Codable, CaseIterable {
    case rewind, forward, stop, play, record, capture

    var label: String {
        switch self {
        case .rewind: return "Rewind (Back 1 Bar)"
        case .forward: return "Forward (On 1 Bar)"
        case .stop: return "Stop"
        case .play: return "Play"
        case .record: return "Record"
        case .capture: return "Capture Recording"
        }
    }
}

/// One message a keyboard button sends.
enum TransportTrigger: Codable, Hashable {
    /// A MIDI Machine Control command byte (any device number).
    case machine(Int)
    /// A controller number on any channel; 64 and up is a press.
    case cc(Int)
    /// A key or pad on one channel (0–15).
    case note(channel: Int, number: Int)
    /// A program change on one channel (0–15).
    case program(channel: Int, number: Int)
    /// A realtime byte: 0xFA Start, 0xFB Continue, 0xFC Stop.
    case realtime(Int)

    var label: String {
        switch self {
        case .machine(let c): return "MMC \(TransportButtonRules.machineName(c))"
        case .cc(let n): return "CC \(n)"
        case .note(let ch, let n): return "CH \(ch + 1) · NOTE \(NoteName.of(n))"
        case .program(let ch, let n): return "CH \(ch + 1) · PROGRAM \(n + 1)"
        case .realtime(let b):
            switch b {
            case 0xFA: return "MIDI START"
            case 0xFB: return "MIDI CONTINUE"
            default: return "MIDI STOP"
            }
        }
    }
}

struct TransportBinding: Codable, Hashable {
    var trigger: TransportTrigger
    var button: TransportButton
}

/// Which message presses which key. One message presses one key; a key can have several.
struct TransportButtonMap: Codable, Equatable {
    var enabled = true
    var bindings: [TransportBinding] = TransportButtonMap.standardBindings

    static let standardBindings: [TransportBinding] = [
        TransportBinding(trigger: .machine(0x05), button: .rewind),
        TransportBinding(trigger: .cc(115), button: .rewind),
        TransportBinding(trigger: .machine(0x04), button: .forward),
        TransportBinding(trigger: .cc(116), button: .forward),
        TransportBinding(trigger: .machine(0x01), button: .stop),
        TransportBinding(trigger: .machine(0x09), button: .stop),
        TransportBinding(trigger: .cc(117), button: .stop),
        TransportBinding(trigger: .machine(0x02), button: .play),
        TransportBinding(trigger: .machine(0x03), button: .play),
        TransportBinding(trigger: .cc(118), button: .play),
        TransportBinding(trigger: .machine(0x06), button: .record),
        TransportBinding(trigger: .cc(119), button: .record),
    ]

    static let standard = TransportButtonMap()

    func button(for trigger: TransportTrigger) -> TransportButton? {
        guard enabled else { return nil }
        return bindings.first { $0.trigger == trigger }?.button
    }

    func triggers(for button: TransportButton) -> [TransportTrigger] {
        bindings.filter { $0.button == button }.map(\.trigger)
    }

    /// The heard message now presses `button` (and nothing else).
    mutating func learn(_ trigger: TransportTrigger, for button: TransportButton) {
        bindings.removeAll { $0.trigger == trigger }
        bindings.append(TransportBinding(trigger: trigger, button: button))
    }

    mutating func clear(_ button: TransportButton) { bindings.removeAll { $0.button == button } }

    mutating func remove(_ trigger: TransportTrigger) { bindings.removeAll { $0.trigger == trigger } }

    mutating func reset() { bindings = Self.standardBindings }
}

/// What one incoming message is to the transport map.
struct TransportHeard: Equatable {
    var trigger: TransportTrigger
    /// A press (key down, CC 64 and up, any MMC / realtime / program message). A release only
    /// needs swallowing.
    var isPress: Bool
}

enum TransportButtonRules {
    /// A channel message (status 0x80–0xEF) as a trigger, or nil for messages buttons never
    /// send (pitch bend, pressure).
    static func heard(status: UInt8, data1: UInt8, data2: UInt8) -> TransportHeard? {
        let channel = Int(status & 0x0F)
        switch status & 0xF0 {
        case 0xB0: return TransportHeard(trigger: .cc(Int(data1 & 0x7F)), isPress: data2 >= 64)
        case 0x90: return TransportHeard(trigger: .note(channel: channel, number: Int(data1 & 0x7F)), isPress: data2 > 0)
        case 0x80: return TransportHeard(trigger: .note(channel: channel, number: Int(data1 & 0x7F)), isPress: false)
        case 0xC0: return TransportHeard(trigger: .program(channel: channel, number: Int(data1 & 0x7F)), isPress: true)
        default: return nil
        }
    }

    /// A realtime Start / Continue / Stop byte as a trigger (never the clock itself).
    static func heard(realtime status: UInt8) -> TransportHeard? {
        guard status == 0xFA || status == 0xFB || status == 0xFC else { return nil }
        return TransportHeard(trigger: .realtime(Int(status)), isPress: true)
    }

    /// A complete SysEx message (F0 … F7) as a MIDI Machine Control command, or nil.
    /// F0 7F <device 00–7F> 06 <command> F7; some keyboards send extra bytes after the command.
    static func heard(sysex bytes: [UInt8]) -> TransportHeard? {
        guard bytes.count >= 6, bytes[0] == 0xF0, bytes[1] == 0x7F, bytes[2] <= 0x7F, bytes[3] == 0x06,
              bytes[4] > 0, bytes[4] < 0x7F, bytes.last == 0xF7 else { return nil }
        return TransportHeard(trigger: .machine(Int(bytes[4])), isPress: true)
    }

    static func machineName(_ command: Int) -> String {
        switch command {
        case 0x01: return "STOP"
        case 0x02: return "PLAY"
        case 0x03: return "DEFERRED PLAY"
        case 0x04: return "FAST FORWARD"
        case 0x05: return "REWIND"
        case 0x06: return "RECORD"
        case 0x07: return "RECORD EXIT"
        case 0x08: return "RECORD PAUSE"
        case 0x09: return "PAUSE"
        default: return "COMMAND " + String(command, radix: 16, uppercase: true)
        }
    }
}

/// The map, kept for the whole app (every project): it belongs to the keyboard, not the song.
enum TransportButtonStore {
    static let key = "DAWBREAKER.App.TransportButtons"

    static func load(_ defaults: UserDefaults = .standard) -> TransportButtonMap {
        guard let data = defaults.data(forKey: key),
              let map = try? JSONDecoder().decode(TransportButtonMap.self, from: data) else { return .standard }
        return map
    }

    static func save(_ map: TransportButtonMap, _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(map) { defaults.set(data, forKey: key) }
    }
}
