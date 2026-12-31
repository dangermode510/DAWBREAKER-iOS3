// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit

/// Project menu -> LIVE. The existing workspace and transport remain untouched. The panel
/// states the isolated proof boundary before Host/Join; it can be closed while editing.
struct LiveLANWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var controller: LiveLANController
    @Binding var isPresented: Bool
    @State private var room: UUID?
    @State private var code = ""
    @State private var internetMode = false
    @State private var hostAccess = ""
    @State private var invite = ""
    @State private var comparedDigest: Data?

    private var validCode: Bool {
        code.utf8.count == 6 && code.utf8.allSatisfy { (48...57).contains($0) }
    }

    var body: some View {
        PaletteModalCard(preferredWidth: 520) { bounds in
            VStack(alignment: .leading, spacing: bounds.short ? 6 : 14) {
                HStack {
                    Label("DAWBREAKER LIVE", systemImage: "person.2")
                        .font(Hardware.label(15)).foregroundStyle(Hardware.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 8)
                    Text(controller.internet || internetMode ? "INTERNET PROOF" : "LAN PROOF").font(Hardware.label(11))
                        .foregroundStyle(Hardware.textSecondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(controller.bothReady ? "Connected to one iPad" : (controller.internet ? "Private Internet session" : "Private local session"),
                              systemImage: controller.bothReady ? "checkmark.circle.fill" : "network")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(controller.bothReady ? Hardware.accent : Hardware.textPrimary)
                        Text(controller.status).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if controller.role == nil {
                            HStack(spacing: 8) {
                                button("Nearby", emphasized: !internetMode) { internetMode = false; hostAccess = ""; invite = "" }
                                button("Internet", emphasized: internetMode) { internetMode = true }
                            }
                            if internetMode {
                                Text("Both people need this build. Host creates a separate tape and shares a private invitation. Compare fingerprints over your trusted chat before approval. No audio files are sent.")
                                    .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if controller.internetAvailable {
                                    SecureField("Private host access credential", text: $hostAccess)
                                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                                        .padding(10).frame(minHeight: 44)
                                        .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.control))
                                    button("Host Internet proof", emphasized: true, enabled: hostAccess.utf8.count == 43) {
                                        controller.hostInternet(access: hostAccess); hostAccess = ""
                                    }
                                    button("Host selected MIDI copy", enabled: hostAccess.utf8.count == 43) {
                                        controller.hostInternet(access: hostAccess, copySelectedMIDI: true); hostAccess = ""
                                    }
                                    copyScope
                                    button("Host multi-track MIDI copy", enabled: hostAccess.utf8.count == 43) {
                                        controller.hostInternet(access: hostAccess, copyMIDIProject: true); hostAccess = ""
                                    }
                                    multiCopyScope
                                    Divider()
                                    SecureField("Private invitation", text: $invite)
                                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                                        .padding(10).frame(minHeight: 44)
                                        .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.control))
                                    button("Join Internet proof", enabled: !invite.isEmpty && invite.utf8.count <= 512) {
                                        controller.joinInternet(invite: invite); invite = ""
                                    }
                                } else {
                                    Text("Internet relay isn't configured in this build. Nearby sessions are still available.")
                                        .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                                }
                            } else {
                                Text("Both iPads need this build and the same Wi-Fi. Host creates a separate tape; Join opens a local copy. Your existing projects stay intact.")
                                    .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                button("Host new proof", emphasized: true) { controller.host() }
                                button("Host selected MIDI copy") { controller.host(copySelectedMIDI: true) }
                                copyScope
                                button("Host multi-track MIDI copy") { controller.host(copyMIDIProject: true) }
                                multiCopyScope
                                button("Find nearby room") { controller.browse() }
                            }
                        } else if controller.internet {
                            if !controller.invitation.isEmpty {
                                Text("Invitation expires after 10 minutes. Send it only to the intended guest privately.")
                                    .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                                button("Copy private invitation") {
                                    UIPasteboard.general.setItems([["public.utf8-plain-text": controller.invitation]],
                                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)])
                                }
                            }
                            if !controller.comparisonFingerprint.isEmpty {
                                Text("Your guest fingerprint · compare with host")
                                    .font(Hardware.label(12)).foregroundStyle(Hardware.textSecondary)
                                Text(grouped(controller.comparisonFingerprint))
                                    .font(.system(size: 15, design: .monospaced)).foregroundStyle(Hardware.accent)
                                    .textSelection(.enabled)
                                button("Copy full guest fingerprint") { UIPasteboard.general.string = controller.comparisonFingerprint }
                            }
                            if let fingerprint = controller.approvalFingerprint, let digest = controller.approvalDigest {
                                Text("Guest fingerprint · compare independently before allowing edits")
                                    .font(Hardware.label(12)).foregroundStyle(Hardware.textSecondary)
                                Text(grouped(fingerprint)).font(.system(size: 15, design: .monospaced))
                                    .foregroundStyle(Hardware.accent).textSelection(.enabled)
                                button("Copy full candidate fingerprint") { UIPasteboard.general.string = fingerprint }
                                Toggle("I compared this fingerprint with the intended person.", isOn: Binding(
                                    get: { comparedDigest == digest }, set: { comparedDigest = $0 ? digest : nil }))
                                    .font(.system(size: 13))
                                HStack(spacing: 8) {
                                    button("Reject") { controller.rejectInternet(fingerprint: fingerprint, digest: digest); comparedDigest = nil }
                                    button("Approve", emphasized: true, enabled: comparedDigest == digest) {
                                        controller.approveInternet(fingerprint: fingerprint, digest: digest, compared: comparedDigest == digest); comparedDigest = nil
                                    }
                                }
                                .onChange(of: digest) { _ in comparedDigest = nil }
                            }
                            if !controller.connected {
                                button("Reconnect Internet peer", enabled: !controller.connecting) { controller.reconnectInternet() }
                            }
                            if controller.timingDegraded && controller.connected {
                                Text("Shared Play paused until transport clocks are synchronized. Editing remains available after readiness.")
                                    .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                            }
                        } else if controller.role == .host {
                            if let id = controller.roomID {
                                Text("ROOM " + String(id.uuidString.prefix(8)))
                                    .font(Hardware.label(13)).foregroundStyle(Hardware.textSecondary)
                            }
                            Text(controller.code).font(.system(size: 32, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Hardware.accent).accessibilityLabel("Room code " + controller.code)
                            Text("Give this room and code only to the intended second iPad.")
                                .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if !controller.connected {
                            if controller.rooms.isEmpty {
                                Text("No rooms found yet. Open Host new proof on the other iPad and allow Local Network access.")
                                    .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(controller.rooms) { item in
                                        Button {
                                            room = item.id
                                        } label: {
                                            HStack {
                                                Text(item.label).font(.system(size: 14, weight: .medium))
                                                Spacer()
                                                if room == item.id { Image(systemName: "checkmark") }
                                            }
                                            .foregroundStyle(room == item.id ? Hardware.accent : Hardware.textPrimary)
                                            .frame(maxWidth: .infinity, minHeight: 44)
                                            .padding(.horizontal, 12)
                                            .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.control))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(room == item.id ? [.isSelected] : [])
                                    }
                                }
                            }
                            TextField("Six-digit room code", text: $code)
                                .font(.system(size: 16, design: .monospaced)).foregroundStyle(Hardware.textPrimary)
                                .keyboardType(.numberPad).textContentType(.oneTimeCode)
                                .padding(10).frame(minHeight: 44)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.control))
                                .onChange(of: code) { value in
                                    let digits = String(value.filter { $0.isASCII && $0.isNumber }.prefix(6))
                                    if digits != value { code = digits }
                                }
                                .accessibilityLabel("Room code")
                            button(controller.connecting ? "Connecting…" : "Join room", emphasized: true,
                                   enabled: room != nil && validCode && !controller.connecting) {
                                if let room { controller.join(room: room, code: code) }
                            }
                        }
                        if controller.hasProof {
                            Text(controller.sharedTrackCount > 1
                                ? "Shared: Play, Stop, Seek; ordinary MIDI clips on \(controller.sharedTrackCount) tracks; fader, pan, trim, mute and solo sync when an edit finishes; first-track TRIM Output. Undo is local. Other edits end the proof and keep your local tape."
                                : "Shared: Play, Stop, Seek; ordinary MIDI clips; TRIM Output. Undo is local. Other edits end the proof and keep your local tape.")
                                .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            button("Add a test note clip", enabled: controller.ready) { controller.addTestClip() }
                            button("Open TRIM", enabled: controller.ready) { controller.openTrim() }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: min(420, bounds.contentHeight))
                HStack(spacing: 10) {
                    if controller.role != nil {
                        button("Leave LIVE") { controller.leave(); room = nil; code = ""; hostAccess = ""; invite = ""; comparedDigest = nil }
                    }
                    button("Close", emphasized: true) { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                }
                .layoutPriority(1)
            }
        }
        .onChange(of: controller.approvalDigest) { digest in
            if digest != comparedDigest { comparedDigest = nil }
        }
    }

    private func grouped(_ fingerprint: String) -> String {
        let short = Array(fingerprint.prefix(20))
        return stride(from: 0, to: short.count, by: 4).map {
            String(short[$0..<min($0 + 4, short.count)])
        }.joined(separator: " ")
    }

    private var copyScope: some View {
        Text("Copies ordinary editable MIDI clips and tempo from the selected 4/4 track into a separate shared tape. Both devices use the same stock synth. No original instrument, effects, audio, automation or routing is copied; the source project stays intact.")
            .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var multiCopyScope: some View {
        Text("Copies 2–8 ordinary MIDI tracks in project order, their clip edits, tempo and editable fader, pan, trim, mute and solo settings. Mixer gestures sync at release. Direct Stereo Out only; no sends or stacks. All instruments become the same stock synth; original effects and automation are not shared.")
            .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: String, emphasized: Bool = false, enabled: Bool = true,
                        _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(emphasized ? Hardware.accentInk : Hardware.textPrimary)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 8).fill(emphasized ? Hardware.accent : Hardware.control))
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.45).disabled(!enabled)
    }
}
