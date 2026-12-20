// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers
import UIKit

/// The control-room monitor and the project-owned Audio FX insert share one control surface.
/// Scene art is static; there is no display link or meter polling while the panel is closed.
struct SpacesPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var session: Session
    @ObservedObject private var app = AppSettings.shared
    @ObservedObject private var pluginModel: KitModel
    private let pluginInstance: KitInstance?
    @State private var importing = false
    @State private var importingKind = "headphone"
    @State private var importError: String?
    @State private var browsingModel = false
    @State private var browsingSimulation = false
    @State private var hudOpen = true
    @State private var correctionOpen = false

    init(instance: KitInstance? = nil) {
        pluginInstance = instance
        _pluginModel = ObservedObject(wrappedValue: instance?.model ?? KitModel(KitEffects.spaces))
    }

    private var value: SpacesSettings {
        guard let pluginInstance else { return app.spaces }
        return (pluginInstance.cache["spaces.settings"] as? SpacesSettings)
            ?? SpacesPluginState.settings(model: pluginModel)
    }

    private func update(_ change: (inout SpacesSettings) -> Void) {
        if pluginInstance != nil {
            var settings = value
            change(&settings)
            SpacesPluginState.update(settings, model: pluginModel)
        } else {
            session.spacesChanged(change)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // The room's scene fills the display; its controls float in one HUD docked at its foot.
                    ZStack(alignment: .bottom) {
                        SpacesFaceplate(room: value.room)
                            .accessibilityLabel("Spaces: \(value.room.title) faceplate")
                            .onTapGesture { withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { hudOpen = true } }
                        if hudOpen {
                            SpacesHUD(room: value.room,
                                      accent: SpacesFaceplate.accent(value.room),
                                      enabled: value.enabled,
                                      setEnabled: { on in
                                          if pluginInstance != nil { pluginModel.set("spaces.enabled", on ? 1 : 0) }
                                          else { update { $0.enabled = on } }
                                      },
                                      brightness: value.brightnessDB,
                                      setBrightness: { db in
                                          if pluginInstance != nil { pluginModel.set("spaces.brightness", db) }
                                          else { update { $0.brightnessDB = db } }
                                      },
                                      gesture: { editing in
                                          guard pluginInstance != nil else { return }
                                          if editing { pluginModel.beginGesture() } else { pluginModel.endGesture() }
                                      },
                                      correctionActive: value.selectedCatalogProfile != nil || value.selectedMeasurement != nil,
                                      correctionOpen: $correctionOpen,
                                      autoBypass: pluginInstance == nil ? nil : pluginModel.value("spaces.autoBypass") >= 0.5,
                                      setAutoBypass: { pluginModel.set("spaces.autoBypass", $0 ? 1 : 0) },
                                      close: { withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { hudOpen = false } })
                                .padding(.bottom, 14)
                                .transition(.opacity.combined(with: .offset(y: 12)))
                        }
                    }
                    .frame(height: 360)
                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView(.horizontal) {
                            HStack(spacing: 9) {
                                ForEach(SpacesRoom.allCases, id: \.self) { room in
                                    Button {
                                        if pluginInstance != nil {
                                            pluginModel.set("spaces.room", Double(SpacesRoom.allCases.firstIndex(of: room) ?? 0))
                                        } else {
                                            update { $0.room = room }
                                        }
                                    } label: {
                                        Text(room.title).font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(value.room == room ? Color.white : Hardware.textPrimary)
                                            .padding(.horizontal, 14).padding(.vertical, 10)
                                            .frame(minHeight: 44)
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
                    if correctionOpen {
                        Divider()
                        correctionControls
                    }
                    Text(pluginInstance == nil ? "LIVE MONITOR ONLY · NEVER PRINTED TO BOUNCE OR EXPORT"
                         : (pluginModel.value("spaces.autoBypass") >= 0.5
                            ? "AUDIO FX INSERT · BYPASSED ON EXPORT"
                            : "AUDIO FX INSERT · PROCESSED SOUND WILL BE EXPORTED"))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(Hardware.textSecondary)
                }
                .padding(22)
            }
            .background(paletteWatch.panel)
            .foregroundStyle(Hardware.textPrimary)
            .navigationTitle("SPACES")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if pluginInstance == nil {
                    ToolbarItem(placement: .navigationBarTrailing) { Button("Done") { dismiss() } }
                }
            }
            .paletteScene()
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
                    measurement.kind = importingKind
                    update { state in
                        if state.measurements.count >= 16 { state.measurements.removeFirst() }
                        state.measurements.append(measurement)
                        state.selectedMeasurementID = measurement.id
                        state.selectedCatalogID = nil
                        state.simulatedCatalogID = nil
                    }
                    if pluginInstance == nil { app.persistSpacesMeasurements() }
                } catch { importError = error.localizedDescription }
            }
            .alert("Measurement could not be imported", isPresented: Binding(
                get: { importError != nil }, set: { if !$0 { importError = nil } }
            )) { Button("OK", role: .cancel) { importError = nil } } message: { Text(importError ?? "") }
            .sheet(isPresented: $browsingModel) {
                SpacesProfileBrowser(kind: nil, rig: nil, measurements: value.measurements,
                                     onPick: { profile in
                    update { state in
                        state.selectedCatalogID = profile.id
                        state.catalogOutputUID = AudioDevices.currentOutputUID
                        state.selectedMeasurementID = nil
                        state.simulatedCatalogID = nil
                    }
                }, onPickMeasurement: { measurement in
                    update { state in
                        state.selectedCatalogID = nil
                        state.selectedMeasurementID = measurement.id
                        state.simulatedCatalogID = nil
                    }
                })
            }
            .sheet(isPresented: $browsingSimulation) {
                if let selected = value.selectedCatalogProfile {
                    SpacesProfileBrowser(kind: selected.kind, rig: selected.rig, measurements: [], onPick: { profile in
                        update { $0.simulatedCatalogID = profile.id }
                    }, onPickMeasurement: { _ in })
                } else {
                    Text("Select a listening model on this output first.")
                        .padding()
                }
            }
        }
    }

    private var correctionControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("LISTENING DEVICE CORRECTION")
                .font(.system(size: 12, weight: .bold, design: .monospaced))
            Text("Choose a measured headphone model or import a measurement of your headphones or monitors on this output route. AirPods adaptive EQ stays under iOS control.")
                .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
            Text("CURRENT OUTPUT · \(AudioDevices.currentOutputName)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Hardware.textSecondary)
            Button { browsingModel = true } label: {
                HStack {
                    Text(selectedModelName).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 14, weight: .semibold))
                .padding(12)
                .frame(minHeight: 44)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Listening headphone or monitor model")
            HStack(spacing: 12) {
                Menu("Import measurement…") {
                    Button("Over-ear headphones") { importingKind = "over-ear"; importing = true }
                    Button("In-ear headphones") { importingKind = "in-ear"; importing = true }
                    Button("Earbuds") { importingKind = "earbud"; importing = true }
                    Button("Studio monitors") { importingKind = "monitor"; importing = true }
                }
                if value.selectedCatalogID != nil || value.selectedMeasurementID != nil {
                    Button("Clear") {
                        update { state in
                            state.selectedCatalogID = nil
                            state.selectedMeasurementID = nil
                            state.simulatedCatalogID = nil
                        }
                    }
                }
            }
            .font(.system(size: 12, weight: .semibold))
            if let selected = value.selectedCatalogProfile {
                Menu {
                    ForEach(SpacesTarget.allCases, id: \.self) { target in
                        Button(target.title) {
                            update { state in
                                state.targetID = target.rawValue
                                state.simulatedCatalogID = nil
                            }
                        }
                    }
                } label: {
                    selectionRow("CORRECTION TARGET",
                                 value.simulatedCatalogProfile == nil ? value.target.title : "Simulation overrides")
                }
                if !selected.rig.isEmpty {
                    Menu {
                        Button("No model simulation") {
                            update { $0.simulatedCatalogID = nil }
                        }
                        Button("Browse measured models…") { browsingSimulation = true }
                    } label: {
                        selectionRow("SIMULATE ANOTHER MODEL",
                                     value.simulatedCatalogProfile?.name ?? "Off")
                    }
                }
            } else if value.selectedMeasurement != nil {
                Text("Imported CSV correction uses a flat 1 kHz reference. Built-in targets and model simulation require a catalog model measured on the same fixture.")
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
            }
            if value.selectedMeasurementID != nil {
                Button(role: .destructive) {
                    update { state in
                        state.measurements.removeAll { $0.id == state.selectedMeasurementID }
                        state.selectedMeasurementID = nil
                    }
                    if pluginInstance == nil { app.persistSpacesMeasurements() }
                } label: { Text("REMOVE SELECTED IMPORT") }
                    .font(.system(size: 11, weight: .bold))
            }
            Text("\(SpacesCatalog.shared.profiles.count) bundled headphone measurements · source: AutoEq / oratory1990. Add a measured monitor CSV for speaker correction. Rig, standards and individual fit are not independently verified.")
                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
        }
    }

    private var selectedModelName: String {
        if let model = value.selectedCatalogProfile { return model.name }
        if let measurement = value.selectedMeasurement { return measurement.name }
        if value.selectedCatalogID != nil || value.selectedMeasurementID != nil {
            return "Correction inactive on this output"
        }
        return "Select headphones or monitors"
    }

    private func selectionRow(_ title: String, _ choice: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11, weight: .bold, design: .monospaced))
            Spacer(minLength: 4)
            Text(choice).font(.system(size: 13)).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10))
        }
        .padding(12)
        .frame(minHeight: 44)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

private enum SpacesDeviceFilter: String, CaseIterable, Identifiable {
    case all, overEar, inEar, earbuds, monitors
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .overEar: return "Over-ear"
        case .inEar: return "In-ear"
        case .earbuds: return "Earbuds"
        case .monitors: return "Monitors"
        }
    }
    func includes(_ kind: String) -> Bool {
        switch self {
        case .all: return true
        case .overEar: return kind == "over-ear"
        case .inEar: return kind == "in-ear"
        case .earbuds: return kind == "earbud"
        case .monitors: return kind == "monitor"
        }
    }
}

private struct SpacesProfileBrowser: View {
    private struct ProfileGroup: Identifiable {
        let id: String
        let profiles: [SpacesCatalogProfile]
    }
    private struct MeasurementGroup: Identifiable {
        let id: String
        let measurements: [SpacesMeasurement]
    }
    @PaletteWatch() private var paletteWatch: ColorPalette
    let kind: String?
    let rig: String?
    let measurements: [SpacesMeasurement]
    let onPick: (SpacesCatalogProfile) -> Void
    let onPickMeasurement: (SpacesMeasurement) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: SpacesDeviceFilter = .all
    @State private var selectedBrand: String? = nil

    private var candidates: [SpacesCatalogProfile] {
        SpacesCatalog.shared.profiles.filter { profile in
            (kind == nil || profile.kind == kind) &&
            (rig == nil || profile.rig == rig) &&
            (kind != nil || category.includes(profile.kind))
        }
    }
    private var importedCandidates: [SpacesMeasurement] {
        guard kind == nil else { return [] }
        return measurements.filter { measurement in
            guard let importedKind = measurement.kind, importedKind != "headphone" else { return category == .all }
            return category.includes(importedKind)
        }
    }
    private var brands: [String] {
        Array(Set(candidates.map(\.brand) + importedCandidates.map(Self.importedBrand))).sorted()
    }
    private var profileGroups: [ProfileGroup] {
        let matches = candidates.filter { profile in
            (selectedBrand == nil || profile.brand == selectedBrand) &&
            (query.isEmpty || profile.name.localizedCaseInsensitiveContains(query))
        }
        return Dictionary(grouping: matches, by: \.brand).map { ProfileGroup(id: $0.key, profiles: $0.value) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
    private var measurementGroups: [MeasurementGroup] {
        let matches = importedCandidates.filter { measurement in
            (selectedBrand == nil || Self.importedBrand(measurement) == selectedBrand) &&
            (query.isEmpty || measurement.name.localizedCaseInsensitiveContains(query))
        }
        return Dictionary(grouping: matches, by: Self.importedBrand).map { MeasurementGroup(id: $0.key, measurements: $0.value) }
            .sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
    private static func importedBrand(_ measurement: SpacesMeasurement) -> String {
        String(measurement.name.split(separator: " ").first ?? "Imported")
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if kind == nil {
                        Picker("Category", selection: $category) {
                            ForEach(SpacesDeviceFilter.allCases) { option in Text(option.title).tag(option) }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: category) { _ in selectedBrand = nil }
                    }
                    Menu {
                        Button("All brands") { selectedBrand = nil }
                        ForEach(brands, id: \.self) { brand in
                            Button(brand) { selectedBrand = brand }
                        }
                    } label: {
                        HStack {
                            Text(selectedBrand ?? "All brands")
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                        }
                        .frame(minHeight: 44)
                    }
                }
                if profileGroups.isEmpty && measurementGroups.isEmpty {
                    Text(category == .monitors && kind == nil
                         ? "No monitor measurements imported. Use Import measurement in Spaces to add one."
                         : (SpacesCatalog.shared.profiles.isEmpty
                            ? "Bundled model catalog unavailable in this build. Import a measured CSV in Spaces."
                            : "No measured models match these filters."))
                        .foregroundStyle(Hardware.textSecondary)
                }
                ForEach(profileGroups) { group in
                    Section(group.id) {
                        ForEach(group.profiles) { profile in
                            Button {
                                onPick(profile)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(profile.name).lineLimit(2)
                                    Spacer(minLength: 12)
                                    Text(profile.kindTitle)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Hardware.textSecondary)
                                }
                                .foregroundStyle(Hardware.textPrimary)
                            }
                        }
                    }
                }
                ForEach(measurementGroups) { group in
                    Section("\(group.id) · imported") {
                        ForEach(group.measurements) { measurement in
                            Button {
                                onPickMeasurement(measurement)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(measurement.name).lineLimit(2)
                                    Spacer(minLength: 12)
                                    Text(measurement.kind == "monitor" ? "Monitor" : "Headphone")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Hardware.textSecondary)
                                }
                                .foregroundStyle(Hardware.textPrimary)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(paletteWatch.panel)
            .searchable(text: $query, prompt: "Search measured models")
            .navigationTitle(kind == nil ? "Listening Model" : "Simulate Model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button("Cancel") { dismiss() } } }
            .paletteScene()
        }
    }
}

/// One generated photographic atlas. Only the chosen scene is laid out; its crop has no timer,
/// effect shader or background redraw. Only the room's name is written on it.
private struct SpacesFaceplate: View {
    let room: SpacesRoom

    private static let sceneImage: Image = {
        if let url = SpacesBundleResources.url("SpacesScenes", extension: "png"),
           let art = UIImage(contentsOfFile: url.path) {
            return Image(uiImage: art)
        }
        return Image("SpacesScenes")
    }()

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

    private var tile: (column: CGFloat, row: CGFloat) {
        switch room {
        case .studio: return (0, 0)
        case .club: return (1, 0)
        case .car: return (2, 0)
        case .boombox: return (0, 1)
        case .cellphone: return (1, 1)
        case .humanLinear: return (2, 1)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            // Every source tile is 2:1. Cover the face without stretching the room or
            // revealing a neighboring tile at narrow and wide plug-in window sizes.
            // The car's two door speakers must remain in view even in a narrow window.
            let tileWidth = room == .car ? geometry.size.width
                                         : max(geometry.size.width, geometry.size.height * 2)
            let tileHeight = tileWidth / 2
            Self.sceneImage
                .resizable()
                .interpolation(.high)
                .frame(width: tileWidth * 3, height: tileHeight * 2, alignment: .topLeading)
                .offset(x: -tile.column * tileWidth - (tileWidth - geometry.size.width) / 2,
                        y: -tile.row * tileHeight - (tileHeight - geometry.size.height) / 2)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                .clipped()
        }
        .background(Color(red: 0.025, green: 0.045, blue: 0.075))
        .overlay {
            LinearGradient(colors: [.black.opacity(0.56), .clear, .black.opacity(0.55)],
                           startPoint: .top, endPoint: .bottom)
        }
        .overlay(alignment: .topLeading) {
            Text(room.title)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.2), lineWidth: 1))
    }
}

/// SPACES' controls in one floating HUD, docked at the foot of the room's scene: power and the room in the
/// header, BRIGHTNESS above 10 kHz as a flat ring (drag up or across; double tap for 0 dB), and the
/// Correction and Auto bypass switches. Correction opens the listening-device settings under the scene.
private struct SpacesHUD: View {
    @PaletteWatch() private var palette: ColorPalette
    let room: SpacesRoom
    let accent: Color
    let enabled: Bool
    let setEnabled: (Bool) -> Void
    let brightness: Double
    let setBrightness: (Double) -> Void
    let gesture: (Bool) -> Void
    let correctionActive: Bool
    @Binding var correctionOpen: Bool
    let autoBypass: Bool?
    let setAutoBypass: (Bool) -> Void
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { setEnabled(!enabled) } label: {
                    Image(systemName: "power").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(enabled ? accent : Hardware.textSecondary)
                        .frame(width: 28, height: 26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(enabled ? "Monitoring on" : "Monitoring off")
                Text("Monitoring").font(.system(size: 13, weight: .bold))
                Text(room.title).font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textSecondary)
                Spacer(minLength: 8)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Hardware.textSecondary).frame(width: 28, height: 26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close controls")
            }
            .padding(.horizontal, 8).frame(height: 28)
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.horizontal, 10)
            SpacesBrightnessRing(value: brightness, accent: accent, set: setBrightness, gesture: gesture)
                .padding(.vertical, 8)
            HStack(spacing: 6) {
                SpacesHUDPill(title: "Correction", on: correctionActive || correctionOpen, accent: accent) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { correctionOpen.toggle() }
                }
                if let autoBypass {
                    SpacesHUDPill(title: "Auto bypass", on: autoBypass, accent: accent) { setAutoBypass(!autoBypass) }
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 10)
        }
        .frame(width: 300)
        .foregroundStyle(Hardware.textPrimary)
        .background(RoundedRectangle(cornerRadius: 14).fill(palette.panel.opacity(0.96)))
        .background(RoundedRectangle(cornerRadius: 14).fill(accent.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 16, y: 8)
    }
}

/// A flat ring for −6…+6 dB, lit from 0 dB to the value.
private struct SpacesBrightnessRing: View {
    let value: Double
    let accent: Color
    let set: (Double) -> Void
    let gesture: (Bool) -> Void
    @State private var start: Double?

    private var unit: Double { (value + 6) / 12 }

    var body: some View {
        VStack(spacing: 4) {
            Text("Brightness").font(.system(size: 12, weight: .medium)).foregroundStyle(Hardware.textSecondary)
            ZStack {
                Circle().trim(from: 0, to: 0.75).rotation(.degrees(135))
                    .stroke(Color.white.opacity(0.13), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                Circle().trim(from: min(0.375, unit * 0.75), to: max(0.375, unit * 0.75)).rotation(.degrees(135))
                    .stroke(accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                Circle().fill(Color.white).frame(width: 8.4, height: 8.4)
                    .offset(x: 25 * cos(Angle.degrees(135 + 270 * unit).radians),
                            y: 25 * sin(Angle.degrees(135 + 270 * unit).radians))
                VStack(spacing: 0) {
                    Text(String(format: "%+.1f", value)).font(.system(size: 15, weight: .bold)).monospacedDigit()
                    Text("dB").font(.system(size: 10, weight: .medium)).foregroundStyle(Hardware.textSecondary)
                }
            }
            .frame(width: 50, height: 50)
            .padding(4)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    if start == nil { start = value; gesture(true) }
                    let moved = (-drag.translation.height + drag.translation.width * 0.4) / 230 * 12
                    set(((min(6, max(-6, (start ?? value) + moved))) * 10).rounded() / 10)
                }
                .onEnded { _ in start = nil; gesture(false) })
            .onTapGesture(count: 2) { gesture(true); set(0); gesture(false) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Brightness above 10 kilohertz")
        .accessibilityValue(String(format: "%+.1f decibels", value))
        .accessibilityAdjustableAction { direction in
            set(min(6, max(-6, value + (direction == .increment ? 0.5 : -0.5))))
        }
    }
}

private struct SpacesHUDPill: View {
    let title: String
    let on: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Capsule().fill(on ? accent : Color.white.opacity(0.22)).frame(width: 26, height: 15)
                    .overlay(alignment: on ? .trailing : .leading) {
                        Circle().fill(Color.white).frame(width: 11, height: 11).padding(2)
                    }
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 9).fill(on ? accent.opacity(0.24) : Color.white.opacity(0.07)))
            .animation(.easeOut(duration: 0.16), value: on)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
