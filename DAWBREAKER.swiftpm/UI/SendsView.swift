// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Sends (Plug-ins dock → Sends tab), Logic-style
//
// One row per aux return: its name (tap to rename), the selected channel's send level knob,
// PRE / POST, the return's own fader level and mute, and its AUDIO FX button — the return has
// the same eight-slot rack as any track, so a reverb or delay goes on the aux and every
// channel's send feeds it. "+ New Aux" makes another return (up to eight); "Send to new aux"
// makes one and turns this channel's send up in one step, like Logic's send menu.

struct SendsView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var renaming: UUID? = nil
    @State private var renameText = ""

    var body: some View {
        let _ = session.structureVersion
        let channelID = session.selectedChannelID
        let channel = channelID.flatMap { session.project.track($0) }
        let isSource = channel.map { $0.kind == .audio || $0.kind == .midi } ?? false
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(isSource ? "SENDS FROM \(channel?.name ?? "")" : "AUX RETURNS")
                    .font(Hardware.label(10)).kerning(1).foregroundStyle(Hardware.textPrimary)
                Spacer()
                if isSource, let id = channelID {
                    HardwareKey(title: "SEND TO NEW AUX", icon: "arrow.turn.down.right", height: 28, tint: Hardware.capBlue) { session.sendToNewAux(from: id) }
                }
                HardwareKey(title: "+ NEW AUX", height: 28, tint: Hardware.capBlue) { session.addSendBus() }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            Rectangle().fill(Hardware.hairline).frame(height: 1)
            GeometryReader { g in
                ScrollView(.horizontal, showsIndicators: false) {
                    // Cards shrink to the strip's height so every knob, key and slider shows.
                    FitToHeight(available: g.size.height) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(Array(session.project.buses.enumerated()), id: \.element.id) { index, bus in
                                sendCard(index: index, bus: bus, channel: isSource ? channel : nil)
                            }
                            if session.project.buses.isEmpty {
                                Text("No aux returns yet. Tap + NEW AUX, then put a reverb or delay in its AUDIO FX.")
                                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).padding(20)
                            }
                        }
                        .padding(14)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Hardware.surround)
        .alert("Rename aux", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let id = renaming { session.renameBus(id, renameText) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    @ViewBuilder
    private func sendCard(index: Int, bus: Track, channel: Track?) -> some View {
        let busLive = session.live(bus.id)
        VStack(spacing: 8) {
            // Return name + color
            HStack(spacing: 6) {
                Circle().fill(bus.color.color).frame(width: 8, height: 8)
                Text(bus.name).font(.system(size: 12, weight: .bold, design: .monospaced)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
                Menu {
                    Button("Rename…") { renameText = bus.name; renaming = bus.id }
                    Button("Select this aux") { session.select(bus.id) }
                    Divider()
                    Button("Remove aux", role: .destructive) { session.removeSendBus(bus.id) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.textSecondary).frame(width: 28, height: 24)
                }
            }
            // This channel's send to the aux
            if let channel {
                let pre = channel.sendPre.count > index ? channel.sendPre[index] : false
                VStack(spacing: 4) {
                    EngravedLabel(text: "SEND \(index + 1)", size: 8, color: Hardware.textSecondary)
                    // Watches the channel's live values, so the knob turns and redraws as it is
                    // dragged (it used to read the level once and never move).
                    SendKnob(live: session.live(channel.id), channelID: channel.id, index: index)
                    HStack(spacing: 3) {
                        SquareSwitch(title: "PRE", isOn: pre, onColor: Hardware.accent, width: 40, height: 20) { session.setSendPre(channel.id, index: index, true) }
                        SquareSwitch(title: "POST", isOn: !pre, onColor: Hardware.accent, width: 44, height: 20) { session.setSendPre(channel.id, index: index, false) }
                    }
                }
            } else {
                Text("Select a track to set its send").font(.system(size: 10)).foregroundStyle(Hardware.textSecondary).frame(height: 90)
            }
            Rectangle().fill(Hardware.hairline).frame(height: 1)
            // The aux return itself: its level, mute, and its own eight-slot rack.
            HStack(spacing: 6) {
                EngravedLabel(text: "RETURN", size: 7, color: Hardware.textSecondary)
                Text(String(format: "%.1f dB", busLive.faderDecibels)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.amberInk)
            }
            Slider(value: Binding(get: { LongFader.position(forDecibels: busLive.faderDecibels) },
                                  set: { session.setFader(bus.id, decibels: LongFader.decibels(forPosition: $0)) }),
                   in: 0...1, onEditingChanged: { editing in editing ? session.beginGesture() : session.endGesture(label: "Aux level") })
                .tint(Hardware.accent).frame(width: 130)
            HStack(spacing: 4) {
                SquareSwitch(title: "M", isOn: busLive.mute, onColor: Hardware.capAmber, width: 30, height: 22) { session.setMute(bus.id, !busLive.mute) }
                HardwareKey(title: "AUDIO FX \(bus.rack.loadedCount)/\(Rack.slotCount)", width: 104, height: 26, tint: Hardware.capBlue) {
                    // Open this aux's rack inside the Mixer, like every other channel.
                    session.select(bus.id)
                    session.mixerPaneOpen = true
                    session.openRack(bus.id, section: .audioEffect)
                }
            }
            // What is loaded on the aux, in order.
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(bus.rack.loaded.enumerated()), id: \.offset) { i, slot in
                    Text("\(i + 1). \(slot.displayName)\(slot.bypassed ? " (BYP)" : "")").font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(slot.bypassed ? Hardware.textSecondary : Hardware.textPrimary).lineLimit(1)
                }
                if bus.rack.loadedCount == 0 {
                    Text("empty — add a reverb or delay").font(.system(size: 9)).foregroundStyle(Hardware.textSecondary)
                }
            }
            .frame(width: 150, alignment: .leading)
        }
        .padding(10)
        .frame(width: 172)
        .background(RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Hardware.panelLight, Hardware.panel], startPoint: .top, endPoint: .bottom)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Hardware.shade(0.6)))
    }

    static let sendSpec = ParameterSpec(id: "send.level", label: "SEND", minimum: 0, maximum: 1, defaultValue: 0, unit: .percent)
}


/// One channel's send to one aux, observing the channel's live values.
private struct SendKnob: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var live: ChannelLive
    let channelID: UUID
    let index: Int
    @EnvironmentObject var session: Session

    var body: some View {
        HardwareKnob(value: Binding(get: { live.sends.count > index ? live.sends[index] : 0 },
                                    set: { session.setSend(channelID, index: index, level: $0) }),
                     spec: SendsView.sendSpec, cap: Hardware.capBlue, diameter: 44,
                     onBegin: { session.beginGesture() }, onEnd: { session.endGesture(label: "Send") })
    }
}
