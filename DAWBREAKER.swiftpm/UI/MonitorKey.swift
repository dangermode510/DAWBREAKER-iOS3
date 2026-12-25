// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The I key (input monitoring), on track headers, mixer strips and the Fader window
//
// Lit yellow = I is ON (monitoring whether armed or not); a softer yellow = AUTO and armed
// (monitoring because the track is record-enabled). Grey with an outline = it wants to monitor
// but feedback protection is holding it (the iPad speaker, or a howl: a tap then lets it back).
// Unlit = not monitoring. Tap: ON ↔ AUTO. Rules in Model/InputMonitoring.swift.

enum MonitorKeyLook {
    static func lit(_ s: InputMonitoring.KeyState) -> Bool { s != .off }

    static func color(_ s: InputMonitoring.KeyState) -> Color {
        switch s {
        case .on, .off: return Hardware.ledYellow
        case .auto: return Hardware.ledYellow.opacity(0.55)
        case .held: return Color(white: 0.45)
        }
    }

    static func accessibilityValue(_ s: InputMonitoring.KeyState, hold: MonitorHold?) -> String {
        switch s {
        case .off: return "Off"
        case .on: return "On"
        case .auto: return "Auto, monitoring while armed"
        case .held: return hold == .feedback ? "Muted after feedback, tap to monitor again" : "Held on the iPad speaker, use headphones"
        }
    }
}

/// The illuminated key, as M / S / R in the Fader window.
struct MonitorKeyLamp: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let name: String
    /// `Session.monitorKeyState(track)` and `Session.monitorHold`, from the view that shows it.
    let state: InputMonitoring.KeyState
    let hold: MonitorHold?
    var width: CGFloat = 32
    var height: CGFloat = 28
    @SessionRef private var session: Session

    var body: some View {
        Button { session.toggleInputMonitoring(channelID) } label: {
            IlluminatedKey(title: "I", lit: MonitorKeyLook.lit(state), litColor: MonitorKeyLook.color(state), width: width, height: height)
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(state == .held ? Analog.vocalAmber : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Input monitoring, \(name)")
        .accessibilityValue(MonitorKeyLook.accessibilityValue(state, hold: hold))
    }
}

/// The flat key face (track headers, mixer strips).
struct MonitorKeyAlt: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    let name: String
    let state: InputMonitoring.KeyState
    let hold: MonitorHold?
    var width: CGFloat = 26
    var height: CGFloat = 26
    var corner: CGFloat = 5
    var fontSize: CGFloat = 13
    /// How tall the touch reaches (nil: the drawn key). Track headers pass the same reach as
    /// their other keys (Model/HeaderHitZones.swift).
    var touchHeight: CGFloat? = nil
    /// Mixer cells also reserve a horizontal envelope that remains inside their own strip.
    var touchWidth: CGFloat? = nil
    /// Whether a tap may act now (track headers: never on a pinch or two-finger scroll).
    var mayAct: () -> Bool = { true }
    @SessionRef private var session: Session

    private var reach: CGFloat { max(0, ((touchHeight ?? height) - height) / 2) }

    var body: some View {
        Button { if mayAct() { session.toggleInputMonitoring(channelID) } } label: {
            AltKeyFace(lit: MonitorKeyLook.lit(state), tint: MonitorKeyLook.color(state), width: width, height: height, corner: corner, whiteInk: true) {
                Text("I").font(.system(size: fontSize, weight: .semibold))
            }
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(state == .held ? Analog.vocalAmber : Color.clear, lineWidth: 1.5))
            .padding(.horizontal, max(0, ((touchWidth ?? width) - width) / 2))
            .padding(.vertical, reach)
            .contentShape(Rectangle())
            .padding(.vertical, -reach)
        }
        .shellKeyPress()
        .accessibilityLabel("Input monitoring, \(name)")
        .accessibilityValue(MonitorKeyLook.accessibilityValue(state, hold: hold))
    }
}
