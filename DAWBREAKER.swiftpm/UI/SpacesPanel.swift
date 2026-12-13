// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

/// A listening-room control surface. Faceplates use static SwiftUI shapes; there is no display
/// link or meter polling when this sheet is closed.
struct SpacesPanel: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: Session
    @ObservedObject private var app = AppSettings.shared
    @State private var importing = false
    @State private var importError: String?

    private var value: SpacesSettings { app.spaces }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    SpacesFaceplate(room: value.room)
                        .frame(height: 250)
                        .accessibilityLabel("Spaces: \(value.room.title) faceplate")
                    VStack(alignment: .leading, spacing: 10) {
                        Text("PLAYBACK SPACE").font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(Hardware.textSecondary)
                        ScrollView(.horizontal) {
                            HStack(spacing: 9) {
                                ForEach(SpacesRoom.allCases, id: \.self) { room in
                                    Button {
                                        session.spacesChanged { $0.room = room }
                                    } label: {
                                        Text(room.title).font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(value.room == room ? Color.white : Hardware.textPrimary)
                                            .padding(.horizontal, 14).padding(.vertical, 10)
                                            .background(value.room == room ? SpacesFaceplate.accent(room) : Color.white.opacity(0.07),
                                                        in: RoundedRectangle(cornerRadius: 10))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(value.room == room ? .isSelected : [])
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        Text(value.room.use).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                    }
                    HStack {
                        Text("MONITOR THROUGH SPACES")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                        Spacer()
                        Toggle("Monitor Through Spaces", isOn: Binding(
                            get: { app.spaces.enabled },
                            set: { on in session.spacesChanged { $0.enabled = on } }
                        )).labelsHidden().tint(SpacesFaceplate.accent(value.room))
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("BRIGHTNESS ABOVE 10 kHz")
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                            Spacer()
                            Text(String(format: "%+.1f dB", value.brightnessDB))
                                .font(.system(size: 12, design: .monospaced))
                        }
                        Slider(value: Binding(get: { app.spaces.brightnessDB },
                                              set: { db in session.spacesChanged { $0.brightnessDB = db } }),
                               in: -6...6, step: 0.1)
                            .tint(SpacesFaceplate.accent(value.room))
                            .accessibilityLabel("Brightness above 10 kilohertz")
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("HEADPHONE CORRECTION")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                        Text("Import a measured frequency response for your exact headphones, ear tips and output route. AirPods adaptive EQ stays under iOS control. No calibration is applied until you choose a measurement.")
                            .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                        Text("CURRENT OUTPUT · \(AudioDevices.currentOutputName)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Hardware.textSecondary)
                        HStack {
                            Text(value.selectedMeasurement?.name ?? (value.selectedMeasurementID == nil ? "No measurement selected" : "Measurement inactive on this output"))
                                .font(.system(size: 14)).lineLimit(1)
                            Spacer()
                            Button("IMPORT CSV") { importing = true }
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Hardware.accent)
                        }
                        ForEach(value.measurements) { measurement in
                            HStack {
                                Button {
                                    session.spacesChanged { $0.selectedMeasurementID = measurement.id }
                                } label: {
                                    HStack {
                                        Image(systemName: value.selectedMeasurementID == measurement.id ? "checkmark.circle.fill" : "circle")
                                        Text(measurement.name).lineLimit(1)
                                    }
                                }.buttonStyle(.plain)
                                Spacer()
                                Button(role: .destructive) {
                                    session.spacesChanged { state in
                                        state.measurements.removeAll { $0.id == measurement.id }
                                        if state.selectedMeasurementID == measurement.id { state.selectedMeasurementID = nil }
                                    }
                                    app.persistSpacesMeasurements()
                                } label: { Image(systemName: "trash") }
                                    .accessibilityLabel("Remove \(measurement.name)")
                            }
                        }
                        if value.selectedMeasurementID != nil {
                            Button("DISABLE CORRECTION") {
                                session.spacesChanged { $0.selectedMeasurementID = nil }
                            }.font(.system(size: 12, weight: .bold)).foregroundStyle(Hardware.textSecondary)
                        }
                    }
                    Text("LIVE MONITOR ONLY · NEVER PRINTED TO BOUNCE OR EXPORT")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Hardware.textSecondary)
                }
                .padding(22)
            }
            .background(Color(red: 0.055, green: 0.075, blue: 0.12))
            .foregroundStyle(Hardware.textPrimary)
            .navigationTitle("SPACES")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
                do {
                    let url = try result.get()
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size > 0 && size <= 128_000 else { throw SpacesMeasurement.ImportError.invalid }
                    let text = try String(contentsOf: url, encoding: .utf8)
                    var measurement = try SpacesMeasurement.parse(text, name: url.deletingPathExtension().lastPathComponent)
                    measurement.outputUID = AudioDevices.currentOutputUID
                    session.spacesChanged { state in
                        if state.measurements.count >= 16 { state.measurements.removeFirst() }
                        state.measurements.append(measurement)
                        state.selectedMeasurementID = measurement.id
                    }
                    app.persistSpacesMeasurements()
                } catch { importError = error.localizedDescription }
            }
            .alert("Measurement could not be imported", isPresented: Binding(
                get: { importError != nil }, set: { if !$0 { importError = nil } }
            )) { Button("OK", role: .cancel) { importError = nil } } message: { Text(importError ?? "") }
        }
    }
}

/// Six different faceplates, each composed from simple static shapes. No copied vendor art.
private struct SpacesFaceplate: View {
    let room: SpacesRoom

    static func accent(_ room: SpacesRoom) -> Color {
        switch room {
        case .studio: return Color(red: 0.05, green: 0.48, blue: 0.92)
        case .club: return Color(red: 0.63, green: 0.18, blue: 0.88)
        case .car: return Color(red: 0.04, green: 0.65, blue: 0.76)
        case .boombox: return Color(red: 0.94, green: 0.34, blue: 0.09)
        case .cellphone: return Color(red: 0.23, green: 0.73, blue: 0.22)
        case .humanLinear: return Color(red: 0.14, green: 0.59, blue: 0.97)
        }
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22)
                .fill(LinearGradient(colors: [Color(red: 0.13, green: 0.19, blue: 0.31),
                                              Color(red: 0.045, green: 0.065, blue: 0.12)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
            Circle().fill(Self.accent(room).opacity(0.17)).frame(width: 220, height: 220).blur(radius: 45)
                .offset(x: 100, y: -55)
            scene
            VStack {
                HStack {
                    Text("SPACES / \(room.title.uppercased())")
                        .font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(1)
                    Spacer()
                    Image(systemName: "waveform")
                }
                Spacer()
                HStack {
                    RoundedRectangle(cornerRadius: 1).fill(Self.accent(room)).frame(width: 40, height: 3)
                    Spacer()
                    Text("DANGER AUDIO").font(.system(size: 9, weight: .bold, design: .monospaced))
                }
            }
            .foregroundStyle(.white.opacity(0.85)).padding(20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    @ViewBuilder private var scene: some View {
        switch room {
        case .studio:
            VStack(spacing: 4) {
                HStack(spacing: 22) {
                    speaker(size: 50)
                    RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.55))
                        .frame(width: 84, height: 48).overlay(Image(systemName: "waveform.path").foregroundStyle(Self.accent(room)))
                    speaker(size: 50)
                }
                RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.14)).frame(width: 228, height: 52)
                    .overlay(HStack(spacing: 8) {
                        ForEach(0..<10, id: \.self) { _ in Capsule().fill(Self.accent(room).opacity(0.7)).frame(width: 2, height: 24) }
                    })
            }.offset(y: 18)
        case .club:
            VStack(spacing: 8) {
                HStack(alignment: .bottom, spacing: 26) {
                    speaker(size: 54)
                    Image(systemName: "sparkles").font(.system(size: 64))
                        .foregroundStyle(Self.accent(room).opacity(0.7))
                    speaker(size: 54)
                }
                RoundedRectangle(cornerRadius: 3).fill(Self.accent(room).opacity(0.6)).frame(width: 224, height: 8)
            }.offset(y: 18)
        case .car:
            ZStack {
                RoundedRectangle(cornerRadius: 42).strokeBorder(.white.opacity(0.32), lineWidth: 6)
                    .frame(width: 230, height: 135)
                Image(systemName: "car.fill").font(.system(size: 112)).foregroundStyle(Self.accent(room))
                    .shadow(color: Self.accent(room).opacity(0.4), radius: 15)
            }.offset(y: 12)
        case .boombox:
            RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.15)).frame(width: 230, height: 135)
                .overlay(HStack(spacing: 20) { speaker(size: 70); speaker(size: 70) })
                .overlay(alignment: .top) { Capsule().fill(Self.accent(room)).frame(width: 75, height: 6).offset(y: 9) }
                .offset(y: 15)
        case .cellphone:
            RoundedRectangle(cornerRadius: 23).strokeBorder(.white.opacity(0.7), lineWidth: 5)
                .frame(width: 95, height: 161)
                .overlay(VStack {
                    Capsule().fill(.white.opacity(0.6)).frame(width: 24, height: 3)
                    Spacer()
                    Image(systemName: "waveform").font(.system(size: 30)).foregroundStyle(Self.accent(room))
                    Spacer()
                    Circle().strokeBorder(.white.opacity(0.5), lineWidth: 2).frame(width: 11, height: 11)
                }.padding(11))
                .offset(y: 14)
        case .humanLinear:
            ZStack {
                Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1).frame(width: 150, height: 150)
                Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1).frame(width: 95, height: 95)
                Rectangle().fill(Self.accent(room)).frame(width: 220, height: 2)
                Image(systemName: "waveform.path.ecg").font(.system(size: 95))
                    .foregroundStyle(Self.accent(room))
            }.offset(y: 14)
        }
    }

    private func speaker(size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 8).fill(.black.opacity(0.65)).frame(width: size, height: size * 1.2)
            .overlay(VStack(spacing: 5) {
                Circle().fill(Self.accent(room)).frame(width: size * 0.16)
                Circle().strokeBorder(.white.opacity(0.65), lineWidth: 2).frame(width: size * 0.52)
            })
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.25), lineWidth: 1))
    }
}
