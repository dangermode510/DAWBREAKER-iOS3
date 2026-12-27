// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

/// Project menu -> LIVE. The existing workspace and transport remain untouched. The panel
/// states the isolated proof boundary before Host/Join; it can be closed while editing.
struct LiveLANWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var controller: LiveLANController
    @Binding var isPresented: Bool
    @State private var room: UUID?
    @State private var code = ""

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
                    Text("LAN PROOF").font(Hardware.label(11))
                        .foregroundStyle(Hardware.textSecondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Label(controller.bothReady ? "Connected to one iPad" : "Private local session",
                              systemImage: controller.bothReady ? "checkmark.circle.fill" : "network")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(controller.bothReady ? Hardware.accent : Hardware.textPrimary)
                        Text(controller.status).font(.system(size: 14)).foregroundStyle(Hardware.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        if controller.role == nil {
                            Text("Both iPads need this build and the same Wi-Fi. Host creates a new, separate tape; Join opens a local copy after connecting. Your existing projects stay intact.")
                                .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                            button("Host new proof", emphasized: true) { controller.host() }
                            button("Find nearby room") { controller.browse() }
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
                            Text("Shared in this proof: Play, Stop and Seek; ordinary MIDI clips on LIVE MIDI; TRIM Output. Undo is local. Other edits end the proof and keep your local tape.")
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
                        button("Leave LIVE") { controller.leave(); room = nil; code = "" }
                    }
                    button("Close", emphasized: true) { isPresented = false }
                        .keyboardShortcut(.cancelAction)
                }
                .layoutPriority(1)
            }
        }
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
