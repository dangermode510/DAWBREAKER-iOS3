// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The I key (input monitoring), on track headers and mixer strips in both themes
//
// Lit amber = I is ON (monitoring whether armed or not). A softer amber = AUTO and armed
// (monitoring because the track is record-enabled). Grey with an outline = it wants to monitor
// but feedback protection is holding it (the iPad speaker, or a howl: a tap then lets it back).
// Unlit = not monitoring. Tap: ON ↔ AUTO. Rules in Model/InputMonitoring.swift.

enum MonitorKeyLook {
    static func lit(_ s: InputMonitoring.KeyState) -> Bool { s != .off }

    static func color(_ s: InputMonitoring.KeyState) -> Color {
        switch s {
        case .on, .off: return Analog.vocalAmber
        case .auto: return Analog.vocalAmber.opacity(0.55)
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

extension Session {
    /// The I key's state from a strip's live values (the strip watches its ChannelLive, not the project).
    func monitorKeyState(channelID: UUID, live: ChannelLive) -> InputMonitoring.KeyState {
        InputMonitoring.keyState(isAudio: live.kind == .audio, mode: live.monitor, armed: live.armed,
                                 frozen: project.track(channelID)?.frozenClipID != nil,
                                 softwareMonitoring: AppSettings.shared.softwareMonitoring, held: monitorHold != nil)
    }
}

/// Classic theme: an illuminated key like M / S / R.
struct MonitorKeyClassic: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @ObservedObject var live: ChannelLive
    var width: CGFloat = 32
    var height: CGFloat = 28
    @EnvironmentObject var session: Session

    var body: some View {
        let state = session.monitorKeyState(channelID: channelID, live: live)
        Button { session.toggleInputMonitoring(channelID) } label: {
            IlluminatedKey(title: "I", lit: MonitorKeyLook.lit(state), litColor: MonitorKeyLook.color(state), width: width, height: height)
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(state == .held ? Analog.vocalAmber : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Input monitoring, \(live.name)")
        .accessibilityValue(MonitorKeyLook.accessibilityValue(state, hold: session.monitorHold))
    }
}

/// Alternate theme: the flat key face.
struct MonitorKeyAlt: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let channelID: UUID
    @ObservedObject var live: ChannelLive
    var width: CGFloat = 26
    var height: CGFloat = 26
    var corner: CGFloat = 5
    var fontSize: CGFloat = 13
    @EnvironmentObject var session: Session

    var body: some View {
        let state = session.monitorKeyState(channelID: channelID, live: live)
        Button { session.toggleInputMonitoring(channelID) } label: {
            AltKeyFace(lit: MonitorKeyLook.lit(state), tint: MonitorKeyLook.color(state), width: width, height: height, corner: corner, whiteInk: true) {
                Text("I").font(.system(size: fontSize, weight: .semibold))
            }
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(state == .held ? Analog.vocalAmber : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Input monitoring, \(live.name)")
        .accessibilityValue(MonitorKeyLook.accessibilityValue(state, hold: session.monitorHold))
    }
}
