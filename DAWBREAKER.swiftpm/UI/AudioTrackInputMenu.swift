// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - An audio track's Input (rules in Model/AudioTrackInput.swift)
//
// One panel, opened from Quick Track's Input card, the mixer strip's Input slot and Track
// Inspector › Input:
//   INPUT        Input 1-2 · Input 1 · Input 2       (Input 1 alone on a mono mic)
//   DEVICE       Autoselect (auto-detect) on / off
//                iPad Microphone · USB mic / interface · headset · Bluetooth mic   (✓ in use)
//                TURN ON INPUT while the input is off
//   MONITORING   Input Monitoring: Auto (While Armed) · On · Off
// The device list is read when the panel opens and again on every route change (a device
// plugged in or pulled out bumps settingsVersion), so it always shows what is connected.

struct AudioTrackInputPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let trackID: UUID
    @EnvironmentObject var session: Session

    var body: some View {
        // Read so a device plugged in or pulled out redraws the list.
        let _ = session.settingsVersion
        let _ = session.structureVersion
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let track = session.project.track(trackID), track.kind == .audio {
                    header("INPUT")
                    let channels = AudioDevices.inputChannels
                    let shown = track.audioInput.shown(deviceChannels: channels)
                    ForEach(InputChannels.offered(deviceChannels: channels), id: \.self) { side in
                        row(side.title, icon: side == .stereo ? "circle.circle" : "circle", checked: shown == side) {
                            session.setAudioInput(trackID, side)
                        }
                    }
                    devices
                    header("MONITORING")
                    ForEach(MonitorMode.allCases, id: \.self) { mode in
                        row(mode.title, icon: "ear", checked: track.monitor == mode) { session.setMonitor(trackID, mode) }
                    }
                } else {
                    Text("Select an audio track.").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).padding(14)
                }
            }
            .padding(.bottom, 8)
        }
        .frame(width: 300, height: 440)
        .background { if !paletteWatch.spatial { Hardware.popover.ignoresSafeArea() } }
        .smokedPopover(paletteWatch)
    }

    @ViewBuilder private var devices: some View {
        let app = AppSettings.shared
        header("DEVICE")
        row("Autoselect (auto-detect)", icon: "wand.and.stars", checked: app.autoselectAudioDevices) {
            session.setAutoselectInput(!app.autoselectAudioDevices)
        }
        if session.engine.inputEnabled {
            let current = AudioDevices.currentInputUID
            ForEach(AudioDevices.inputs(), id: \.uid) { port in
                row(port.name, icon: AudioTrackInputPanel.icon(port.kind), checked: port.uid == current) {
                    session.pickInputDevice(port.uid)
                }
            }
        } else {
            row("Turn On Input", icon: "mic", checked: false) {
                session.engine.enableInput { _ in session.appSettingsChanged(devices: true) }
            }
        }
    }

    static func icon(_ kind: InputPortKind) -> String {
        switch kind {
        case .builtIn: return "ipad.landscape"
        case .wired: return "cable.connector"
        case .bluetooth: return "headphones"
        }
    }

    private func header(_ title: String) -> some View {
        Text(title).font(Hardware.label(10)).kerning(1).foregroundStyle(Hardware.textSecondary)
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 4)
    }

    private func row(_ title: String, icon: String, checked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).frame(width: 20)
                Text(title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer(minLength: 4)
                if checked { Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.accent) }
            }
            .padding(.horizontal, 14).frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().fill(Hardware.hairline).frame(height: 1).padding(.leading, 44) }
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

extension View {
    /// Opens the Input panel for `trackID` while `open` is set.
    func audioTrackInputPopover(_ open: Binding<Bool>, trackID: UUID, session: Session) -> some View {
        popover(isPresented: open, arrowEdge: .bottom) {
            AudioTrackInputPanel(trackID: trackID)
                .sessionScene(session)
                .shellPopoverScene()
        }
    }
}
