// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The I key (input monitoring), on track headers and mixer strips in both themes
//
// Lit yellow = I is ON (monitoring whether armed or not), like Logic's; a softer yellow = AUTO and armed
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

/// Classic theme: an illuminated key like M / S / R.
struct MonitorKeyClassic: View {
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

/// Alternate theme: the flat key face.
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
    @SessionRef private var session: Session

    var body: some View {
        Button { session.toggleInputMonitoring(channelID) } label: {
            AltKeyFace(lit: MonitorKeyLook.lit(state), tint: MonitorKeyLook.color(state), width: width, height: height, corner: corner, whiteInk: true) {
                Text("I").font(.system(size: fontSize, weight: .semibold))
            }
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(state == .held ? Analog.vocalAmber : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Input monitoring, \(name)")
        .accessibilityValue(MonitorKeyLook.accessibilityValue(state, hold: hold))
    }
}
