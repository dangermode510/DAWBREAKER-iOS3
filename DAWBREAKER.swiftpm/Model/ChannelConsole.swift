// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Legacy DESK on/off state, retained for existing project compatibility.
enum ChannelConsole {
    /// 1 = the legacy DESK console is off.
    static let offID: ParameterID = "console.off"

    /// True while the channel's console is switched off.
    static func isOff(_ values: ParameterValues) -> Bool { (values[offID] ?? 0) > 0.5 }

    /// The console values a new channel starts with: powered off, every knob at its default.
    static let newChannel: ParameterValues = [offID: 1]

    /// The stored value for a key position.
    static func value(on: Bool) -> Double { on ? 0 : 1 }

    /// The readout for the key: "ON" / "OFF".
    static func text(_ value: Double) -> String { value > 0.5 ? "OFF" : "ON" }
}

extension Session {
    /// Legacy DESK power state: one undo step ("Console On" / "Console Off").
    func setConsoleOn(_ channelID: UUID, _ on: Bool) {
        beginGesture()
        setParameter(instance: channelID, ChannelConsole.offID, value: ChannelConsole.value(on: on))
        endGesture(label: on ? "Console On" : "Console Off")
    }
}
