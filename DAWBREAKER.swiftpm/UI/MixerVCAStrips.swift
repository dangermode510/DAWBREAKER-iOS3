// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - VCA strips in the mixer (Model/MixGroups.swift, Model/VCAAutomation.swift)
//
// Every mixer group with its VCA on gets a strip of its own between the track strips and the
// master: the group's name in its colour, how many channels it holds, the automation mode of
// the channel holding its lane, its mute, its fader and the level. The fader is the channel
// fader (same travel, double-tap or ⌥-click for 0 dB, a drag is one undo step) and writes the
// VCA lane in that channel's recording modes. The GROUPS panel keeps its own VCA controls.

struct MixerVCAStrips: View {
    /// The groups with a VCA, in the GROUPS panel's order.
    let groups: [MixGroup]
    let height: CGFloat
    /// Up to three strips side by side; more scroll sideways inside that room.
    static let shownAtOnce = 3

    static func width(count: Int) -> CGFloat { CGFloat(min(count, shownAtOnce)) * MixerVCAStrip.width }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: groups.count > MixerVCAStrips.shownAtOnce) {
            HStack(spacing: 0) {
                ForEach(groups) { g in
                    MixerVCAStrip(group: g).frame(height: height)
                }
            }
        }
        .scrollDisabled(groups.count <= MixerVCAStrips.shownAtOnce)
        .frame(width: MixerVCAStrips.width(count: groups.count))
    }
}

struct MixerVCAStrip: View {
    static let width: CGFloat = 128
    let group: MixGroup
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session

    var body: some View {
        let holder = session.project.vcaLaneHolder(group.id).flatMap { session.project.track($0) }
        VStack(spacing: 10) {
            namePlate
            Text(group.members.count == 1 ? "1 CHANNEL" : "\(group.members.count) CHANNELS")
                .font(.system(size: 11, weight: .semibold)).kerning(0.6)
                .foregroundStyle(paletteWatch.textSecondary)
                .frame(height: 16)
            Spacer(minLength: 0)
            if let holder { automationMenu(holder) }
            muteKey
            AltFader(decibels: Binding(get: { group.vcaDecibels }, set: { session.setVCALevel(group.id, decibels: $0) }),
                     onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "VCA") }, name: "\(group.name) VCA")
                .frame(maxHeight: .infinity)
            Text(level + " dB")
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(paletteWatch.textPrimary)
                .frame(height: 22)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .frame(width: MixerVCAStrip.width)
        .overlay(alignment: .trailing) { Rectangle().fill(paletteWatch.divider).frame(width: 1) }
    }

    private var level: String {
        group.vcaDecibels <= MixGroups.vcaFloor ? "-∞" : String(format: "%+.1f", group.vcaDecibels)
    }

    /// The group's name on a plate with its colour down the leading edge, VCA under it.
    private var namePlate: some View {
        HStack(spacing: 8) {
            Rectangle().fill(group.color.color).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(group.name).font(.system(size: 16, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
                Text("VCA").font(.system(size: 10, weight: .semibold)).kerning(0.8)
                    .foregroundStyle(group.color.color)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(paletteWatch.textPrimary)
        .frame(height: 56)
        .neuKey(on: false, fill: paletteWatch.panelRaised, onFill: paletteWatch.control, corner: 8, depth: 2)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.name) VCA")
    }

    /// The lane's mode: the automation mode of the channel that holds it.
    private func automationMenu(_ holder: Track) -> some View {
        let mode = holder.automationMode
        return Menu {
            Section("VCA lane on \(holder.name)") {
                ForEach(AutomationMode.allCases, id: \.self) { m in
                    Button { session.setAutomationMode(holder.id, m) } label: {
                        if mode == m { MenuCheckedLabel(m.rawValue) } else { Text(m.rawValue) }
                    }
                }
            }
        } label: {
            AltKeyFace(lit: mode != .off, tint: mode.records ? Analog.recordRed : AltShell.playGreen.darker(0.2), width: 104, height: 30, corner: 6, whiteInk: true) {
                HStack(spacing: 6) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 11, weight: .semibold))
                    Text(mode.rawValue).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }
            }
        }
        .accessibilityLabel("\(group.name) VCA automation, \(mode.rawValue)")
    }

    private var muteKey: some View {
        Button { session.setVCAMute(group.id, !group.vcaMute) } label: {
            AltKeyFace(lit: group.vcaMute, tint: Analog.audioBlue, width: 104, height: 36, whiteInk: true) {
                Text("M").font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(group.vcaMute ? SwitchInk.on(Analog.audioBlue) : paletteWatch.textPrimary)
            }
        }
        .shellKeyPress()
        .accessibilityLabel("Mute \(group.name) VCA")
        .accessibilityValue(group.vcaMute ? "On" : "Off")
    }
}
