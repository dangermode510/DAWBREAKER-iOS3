// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Send mode ring and pickers (Model/SendModes.swift)
//
// The ring is how a send shows its mode everywhere:
//   Post Pan    green ring with a dot in the middle
//   Post Fader  blue ring
//   Pre Fader   blue ring with a line through it
// Tap a ring for the mode menu (Post Pan · Post Fader · Pre Fader, a check on the current one).
// The ring is laid out in its own frame beside the send's control, never drawn over it.

enum SendModeColors {
    static let postPan = Color(red: 0.30, green: 0.78, blue: 0.40)
    static let post = Color(red: 0.25, green: 0.56, blue: 0.95)
    static func color(_ m: SendMode) -> Color { m == .postPan ? postPan : post }
}

/// The ring itself: a stroke in the mode's colour; Post Pan adds a dot, Pre Fader a line across it.
struct SendModeRing: View {
    let mode: SendMode
    var size: CGFloat = 14
    /// Dimmed (the send isn't feeding anything yet).
    var dim = false

    var body: some View {
        let c = SendModeColors.color(mode)
        let w = max(1.5, size * 0.16)
        ZStack {
            Circle().strokeBorder(c, lineWidth: w)
            if mode == .preFader {
                // The line: corner to corner inside the ring.
                Path { p in
                    let inset = size * 0.22
                    p.move(to: CGPoint(x: inset, y: size - inset))
                    p.addLine(to: CGPoint(x: size - inset, y: inset))
                }
                .stroke(c, style: StrokeStyle(lineWidth: w, lineCap: .round))
            } else if mode == .postPan {
                // A dot in the middle: Post Pan tells from Post Fader by shape, not colour alone.
                Circle().fill(c).frame(width: size * 0.3, height: size * 0.3)
            }
        }
        .frame(width: size, height: size)
        .opacity(dim ? 0.45 : 1)
        .accessibilityHidden(true)
    }
}

/// The three modes as menu rows (a check on the current one). For any Menu / .dawContextMenu.
struct SendModeMenuItems: View {
    let channelID: UUID
    let bus: Int
    let current: SendMode
    @EnvironmentObject var session: Session

    var body: some View {
        ForEach(SendMode.menuOrder, id: \.self) { m in
            Button { session.setSendMode(channelID, index: bus, m) } label: {
                MenuCheckedRowLabel(checked: m == current) {
                    HStack(spacing: 8) {
                        SendModeRing(mode: m, size: 13)
                        Text(m.title)
                    }
                }
            }
        }
    }
}

/// A ring that opens the mode menu when tapped: the strips' and cards' mode selector.
struct SendModeButton: View {
    let channelID: UUID
    let bus: Int
    /// The send's mode (`Track.sendMode(bus)`), from the view that shows the ring.
    let mode: SendMode
    var size: CGFloat = 14
    /// The tap area around the ring (a fingertip, even for a small ring).
    var hit: CGFloat = 24
    var dim = false

    var body: some View {
        Menu {
            Section("Send \(bus + 1) mode") {
                SendModeMenuItems(channelID: channelID, bus: bus, current: mode)
            }
        } label: {
            SendModeRing(mode: mode, size: size, dim: dim)
                .frame(width: hit, height: hit)
                .contentShape(Rectangle())
        }
        .frame(width: hit, height: hit)
        .accessibilityLabel("Send \(bus + 1) mode")
        .accessibilityValue(mode.title)
    }
}

/// Three keys in a row (Post Pan · Post Fader · Pre Fader), each with its ring: the Sends
/// cards' selector, where there is room to show all three at once.
struct SendModePicker: View {
    let channelID: UUID
    let bus: Int
    var keyWidth: CGFloat = 50
    var height: CGFloat = 22
    @EnvironmentObject var session: Session
    @PaletteWatch() private var palette: ColorPalette

    var body: some View {
        let mode = session.project.track(channelID)?.sendMode(bus) ?? .postPan
        HStack(spacing: 3) {
            ForEach(SendMode.menuOrder, id: \.self) { m in
                let on = m == mode
                Button { session.setSendMode(channelID, index: bus, m) } label: {
                    HStack(spacing: 3) {
                        SendModeRing(mode: m, size: 9)
                        Text(m.short).font(.system(size: ShellType.floor, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(on ? palette.textPrimary : palette.textSecondary)
                    .frame(width: keyWidth, height: height)
                    .background(RoundedRectangle(cornerRadius: 4).fill(on ? SendModeColors.color(m).opacity(0.28) : palette.control))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? SendModeColors.color(m) : Color.clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(m.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// An empty send slot on a mixer strip: tap for every aux this channel can feed (Bus n · name;
/// any number of auxes, the ones that would feed back left out) or a new one. The send menu.
struct SendAssignMenu<Label: View>: View {
    let channelID: UUID
    @ViewBuilder let label: () -> Label
    @SessionRef private var session: Session

    var body: some View {
        Menu {
            let p = session.project
            ForEach(Array(p.buses.enumerated()), id: \.element.id) { k, aux in
                if !p.sendLoops(from: channelID, toBus: k) {
                    Button("Bus \(k + 1) · \(aux.name.capitalized)") { session.assignSend(channelID, slot: nil, toBus: k) }
                }
            }
            Button("New Aux") { session.sendToNewBus(channelID, slot: nil) }
        } label: { label() }
        .accessibilityLabel("Add a send")
    }
}
