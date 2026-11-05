// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import AVKit
import CoreAudioKit
import SwiftUI
import UIKit

// MARK: - Settings window (the wrench in the top bar)
//
// One pop-up window over the workspace with two tabs at the top, App Settings and Project
// Settings, and an ✕ to close (or tap outside it, or Esc / ⌘W). A sidebar picks the page; the
// page scrolls on the right.
//
//   App Settings     General · Audio · Recording · MIDI · Automation · View
//                    (kept on this iPad for every project: Model/Settings.swift AppSettings)
//   Project Settings General · Audio · Recording · Flex · Synchronization · Metronome · Tuning
//                    (saved inside the project: Project.settings, changed with
//                    Session.updateSettings, never an undo step)
//
// It is drawn in RootView's own hierarchy (not a sheet) so the window can be wide enough for
// the sidebar and the tables, and the app-drawn menus open over it. The scrim behind it is the
// one intentional cover (it closes the window when tapped); see docs/STATUS.md.

enum SettingsTab: String, CaseIterable, Identifiable {
    case app = "App Settings"
    case project = "Project Settings"
    var id: String { rawValue }
}

enum AppSettingsPage: String, CaseIterable, Identifiable {
    case appearance = "Appearance", general = "General", audio = "Audio", recording = "Recording", midi = "MIDI", automation = "Automation", view = "View", shortcuts = "Shortcuts", ai = "AI Models"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .appearance: return "paintpalette"
        case .shortcuts: return "command"
        case .general: return "gearshape"
        case .audio: return "speaker.wave.2"
        case .recording: return "record.circle"
        case .midi: return "pianokeys"
        case .automation: return "point.topleft.down.curvedto.point.bottomright.up"
        case .view: return "eye"
        case .ai: return "brain"
        }
    }
}

enum ProjectSettingsPage: String, CaseIterable, Identifiable {
    case general = "General", audio = "Audio", recording = "Recording", flex = "Flex", sync = "Synchronization", metronome = "Metronome", tuning = "Tuning"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .audio: return "speaker.wave.2"
        case .recording: return "record.circle"
        case .flex: return "arrow.left.and.right.square"
        case .sync: return "arrow.triangle.2.circlepath"
        case .metronome: return "metronome"
        case .tuning: return "tuningfork"
        }
    }
}

struct SettingsWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @Binding var isPresented: Bool
    @State private var tab: SettingsTab = .project
    @State private var appPage: AppSettingsPage = .general
    @State private var projectPage: ProjectSettingsPage = .general

    var body: some View {
        GeometryReader { g in
            let w = min(1030, max(640, g.size.width * 0.78))
            let h = max(420, g.size.height * 0.9)
            ZStack {
                // The scrim: dims the workspace and closes the window when tapped outside it.
                Color.black.opacity(0.45)
                    .contentShape(Rectangle())
                    .onTapGesture { isPresented = false }
                    .accessibilityLabel("Close Settings")
                VStack(spacing: 0) {
                    header
                    Rectangle().fill(Hardware.seam).frame(height: 1)
                    HStack(spacing: 0) {
                        sidebar.frame(width: min(280, w * 0.3))
                        Rectangle().fill(Hardware.seam).frame(width: 1)
                        detail.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: w, height: h)
                .background(Hardware.popover)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Hardware.seam, lineWidth: 1).allowsHitTesting(false))
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 0) {
            if ShellTheme.isAlternate {
                Text("Settings").font(.system(size: 20, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .padding(.leading, 14).padding(.trailing, 18)
                    .accessibilityAddTraits(.isHeader)
            } else {
                Color.clear.frame(width: 52, height: 52)
                Spacer(minLength: 0)
            }
            SettingsSegments(options: SettingsTab.allCases.map(\.rawValue), selected: tab.rawValue, width: 360) { t in
                tab = SettingsTab(rawValue: t) ?? .app
            }
            Spacer(minLength: 0)
            Button { isPresented = false } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Hardware.control))
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Settings")
        }
        .padding(.horizontal, 6)
        .frame(height: 60)
    }

    private var sidebar: some View {
        ScrollView(.vertical) {
            VStack(spacing: 4) {
                switch tab {
                case .app:
                    ForEach(AppSettingsPage.allCases) { p in
                        SidebarRow(title: p.rawValue, icon: p.icon, selected: appPage == p) { appPage = p }
                    }
                case .project:
                    ForEach(ProjectSettingsPage.allCases) { p in
                        SidebarRow(title: p.rawValue, icon: p.icon, selected: projectPage == p) { projectPage = p }
                    }
                }
            }
            .padding(10)
        }
        .background(Hardware.panel)
        .clipped()
        .contentShape(Rectangle())
    }

    private var detail: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 22) {
                Text(tab == .app ? appPage.rawValue : projectPage.rawValue)
                    .font(.system(size: 26, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .padding(.top, 4)
                switch tab {
                case .app:
                    switch appPage {
                    case .general: AppGeneralPane()
                    case .audio: AppAudioPane()
                    case .recording: AppRecordingPane()
                    case .midi: AppMIDIPane()
                    case .automation: AppAutomationPane()
                    case .appearance: AppAppearancePane()
                    case .view: AppViewPane()
                    case .shortcuts: AppShortcutsPane()
                    case .ai: AppAIModelsPane()
                    }
                case .project:
                    switch projectPage {
                    case .general: ProjectGeneralPane(close: { isPresented = false })
                    case .audio: ProjectAudioPane()
                    case .recording: ProjectRecordingPane()
                    case .flex: ProjectFlexPane()
                    case .sync: ProjectSyncPane()
                    case .metronome: ProjectMetronomePane()
                    case .tuning: ProjectTuningPane()
                    }
                }
            }
            .padding(.horizontal, 26).padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clipped()
        .contentShape(Rectangle())
    }
}

// MARK: - Building blocks (palette roles only)

private struct SidebarRow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    let icon: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium)).frame(width: 24)
                Text(title).font(.system(size: 16, weight: selected ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? (ShellTheme.isAlternate ? Hardware.textPrimary : Hardware.accentInk) : Hardware.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background {
                if ShellTheme.isAlternate {
                    // Alternate: a soft row with an accent bar down its left edge (inside the row).
                    HStack(spacing: 0) {
                        Rectangle().fill(selected ? Hardware.accent : Color.clear).frame(width: 3)
                        Rectangle().fill(selected ? Hardware.accent.opacity(0.16) : Color.clear)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(selected ? Hardware.accent : Color.clear)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Segmented tabs (App / Project, Devices / General …) drawn in the palette.
struct SettingsSegments: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let options: [String]
    let selected: String
    var width: CGFloat? = nil
    let pick: (String) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                Button { pick(o) } label: {
                    Text(o).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(o == selected ? Hardware.accentInk : Hardware.textPrimary)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(o == selected ? Hardware.accent : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(o == selected ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(width: width)
        .frame(maxWidth: width == nil ? 420 : nil)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Hardware.rail))
    }
}

/// A titled group of rows with an optional footer, like the screenshots.
private struct SettingsSection<Content: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var header: String? = nil
    var footer: String? = nil
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let header {
                Text(header.uppercased()).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    .padding(.leading, 14)
            }
            VStack(spacing: 0) { content() }
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Hardware.control))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            if let footer {
                Text(footer).font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }
        }
    }
}

/// One row: title on the left, the control on the right, 44 pt high, a seam under it.
private struct SettingsRow<Trailing: View>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let title: String
    var subtitle: String? = nil
    var last = false
    @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).lineLimit(1).minimumScaleFactor(0.8)
                    if let subtitle { Text(subtitle).font(.system(size: 11)).foregroundStyle(Hardware.textSecondary).lineLimit(2) }
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            if !last { Rectangle().fill(Hardware.seam.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
        }
    }
}

/// A switch in the palette's accent.
private struct SettingsSwitch: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).labelsHidden().tint(Hardware.accent)
    }
}

/// The value of a choice and a menu of the others (an app-drawn menu).
private struct SettingsChoice<T: Hashable>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let options: [T]
    let selected: T
    let label: (T) -> String
    /// Shown but not pickable (e.g. 32-bit Float with AIFF, an output pair this device lacks).
    var disabled: [T] = []
    let pick: (T) -> Void
    var body: some View {
        Menu {
            ForEach(options, id: \.self) { o in
                Button { pick(o) } label: {
                    if o == selected { MenuCheckedLabel(label(o)) } else { Text(label(o)) }
                }
                .disabled(disabled.contains(o))
            }
        } label: {
            HStack(spacing: 6) {
                Text(label(selected)).font(.system(size: 15)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Hardware.textSecondary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }
}

/// − value + (tap), for the table cells (note, velocity, delay, bar position…).
private struct SettingsNumber: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let value: Int
    let range: ClosedRange<Int>
    var step = 1
    var width: CGFloat = 54
    var format: NumberFormat = .plain
    let set: (Int) -> Void

    enum NumberFormat {
        case plain, padded(Int), note, midiValue
        func text(_ v: Int) -> String {
            switch self {
            case .plain: return "\(v)"
            case .padded(let n): return String(format: "%0\(n)d", v)
            case .note: return AudioAnalysis.noteName(v)
            case .midiValue: return MIDIValueDisplay.current.text(v)
            }
        }
    }
    var body: some View {
        HStack(spacing: 2) {
            button("minus") { set(max(range.lowerBound, value - step)) }.disabled(value <= range.lowerBound)
            Text(format.text(value)).font(Hardware.readout(13)).foregroundStyle(Hardware.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: width, height: 30)
                .background(RoundedRectangle(cornerRadius: 6).fill(Hardware.rail))
            button("plus") { set(min(range.upperBound, value + step)) }.disabled(value >= range.upperBound)
        }
    }
    private func button(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                .frame(width: 30, height: 30).background(RoundedRectangle(cornerRadius: 6).fill(Hardware.panel))
                .frame(width: 34, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A check-marked list (Automation › Never / Always / Ask).
private struct SettingsCheckList<T: Hashable>: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let options: [T]
    let selected: T
    let label: (T) -> String
    let pick: (T) -> Void
    var body: some View {
        ForEach(Array(options.enumerated()), id: \.offset) { i, o in
            Button { pick(o) } label: {
                SettingsRow(title: label(o), last: i == options.count - 1) {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.accent)
                        .opacity(o == selected ? 1 : 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(o == selected ? .isSelected : [])
        }
    }
}

/// A table's column headings.
private struct TableHeader: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    let columns: [(String, CGFloat?)]
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, c in
                    Text(c.0).font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: c.1, alignment: c.1 == nil ? .leading : .center)
                        .frame(maxWidth: c.1 == nil ? .infinity : nil, alignment: .leading)
                }
            }
            .padding(.horizontal, 14).frame(height: 34)
            Rectangle().fill(Hardware.seam.opacity(0.6)).frame(height: 1)
        }
    }
}

/// Bindings into the two stores.
private extension Session {
    func projectBinding<T: Equatable>(_ kp: WritableKeyPath<ProjectSettings, T>) -> Binding<T> {
        Binding(get: { self.project.settings[keyPath: kp] }, set: { v in self.updateSettings { $0[keyPath: kp] = v } })
    }
    func appBinding<T>(_ kp: ReferenceWritableKeyPath<AppSettings, T>, devices: Bool = false) -> Binding<T> {
        Binding(get: { AppSettings.shared[keyPath: kp] }, set: { v in
            AppSettings.shared[keyPath: kp] = v
            self.appSettingsChanged(devices: devices)
        })
    }
}

// MARK: - App Settings › General

private struct AppGeneralPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    @State private var selfTest: SelfTest.Report? = nil
    @State private var selfTestRunning = false
    @State private var showShortcuts = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(footer: "Keeps audio running while DAWBREAKER is in the background, so playback and recording carry on when you switch apps. Off: the audio stops when you leave (a take that is recording finishes first).") {
                SettingsRow(title: "Run in Background", last: true) { SettingsSwitch(isOn: session.appBinding(\.runInBackground)) }
            }
            SettingsSection {
                SettingsRow(title: "Select Regions on Track Selection") { SettingsSwitch(isOn: session.appBinding(\.selectRegionsOnTrackSelection)) }
                SettingsRow(title: "Select Track on Region Selection", last: true) { SettingsSwitch(isOn: session.appBinding(\.selectTrackOnRegionSelection)) }
            }
            SettingsSection(header: "Self-Test", footer: "Every automatic check (rack rules, save and restore, engine levels, settings, one regression check per bug fixed), plus the list of things to check by hand on the iPad.") {
                SettingsRow(title: selfTestRunning ? "Running…" : (selfTest?.summary ?? "Not run yet"), last: selfTest == nil) {
                    HardwareKey(title: "RUN SELF-TEST", icon: "checkmark.seal", height: 30) {
                        selfTestRunning = true
                        DispatchQueue.main.async {
                            selfTest = MainActor.assumeIsolated { SelfTest.runReport() }
                            selfTestRunning = false
                        }
                    }
                }
                if let r = selfTest {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(r.failures, id: \.self) { f in
                            Text("✕ " + f).font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.ledRed)
                        }
                        Text("CHECK BY HAND ON THE iPAD:").font(Hardware.label(9)).foregroundStyle(Hardware.textSecondary).padding(.top, 4)
                        ForEach(SelfTest.manualChecks, id: \.self) { m in
                            Text("☐ " + m).font(.system(size: 11)).foregroundStyle(Hardware.textPrimary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            SettingsSection(header: "Keyboard Shortcuts") {
                Button { showShortcuts.toggle() } label: {
                    SettingsRow(title: showShortcuts ? "Hide the List" : "Show the List", last: !showShortcuts) {
                        Image(systemName: showShortcuts ? "chevron.up" : "chevron.down").foregroundStyle(Hardware.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showShortcuts { ShortcutListView().padding(14) }
            }
        }
    }
}

// MARK: - App Settings › Audio

private struct AppAudioPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject private var app = AppSettings.shared
    @State private var tab = "Devices"
    @State private var bufferChoice = AudioEngine.defaultBufferFrames

    var body: some View {
        let _ = session.settingsVersion
        VStack(alignment: .leading, spacing: 22) {
            SettingsSegments(options: ["Devices", "General"], selected: tab) { tab = $0 }
            if tab == "Devices" { devices } else { general }
        }
        .onAppear { bufferChoice = session.engine.preferredBufferFrames }
    }

    @ViewBuilder private var devices: some View {
        SettingsSection(footer: "When on, DAWBREAKER selects the last connected audio devices.") {
            SettingsRow(title: "Autoselect Audio Devices", last: true) { SettingsSwitch(isOn: session.appBinding(\.autoselectAudioDevices, devices: true)) }
        }
        SettingsSection(footer: session.engine.inputEnabled ? nil : "The input is off. Turn it on to list the inputs and the microphone choices (iOS asks for microphone access once).") {
            SettingsRow(title: "Input") {
                if !session.engine.inputEnabled {
                    HardwareKey(title: "TURN ON INPUT", icon: "mic", height: 30) {
                        session.engine.enableInput { _ in session.appSettingsChanged(devices: true) }
                    }
                } else if app.autoselectAudioDevices {
                    Text(AudioDevices.currentInputName).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                } else {
                    let ports = AudioDevices.inputs()
                    let current = ports.first { $0.id == app.preferredInputUID } ?? ports.first { $0.name == AudioDevices.currentInputName }
                    SettingsChoice(options: ports.map(\.id), selected: current?.id ?? "", label: { id in ports.first { $0.id == id }?.name ?? AudioDevices.currentInputName }) { id in
                        app.preferredInputUID = id
                        session.appSettingsChanged(devices: true)
                    }
                }
            }
            SettingsRow(title: "Output", last: true) {
                HStack(spacing: 8) {
                    Text(AudioDevices.currentOutputName).font(.system(size: 15)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                    // The system route picker (AirPlay, Bluetooth, wired): iOS owns the output route.
                    RoutePickerButton().frame(width: 44, height: 44)
                }
            }
        }
        SettingsSection(header: "iPad Microphone", footer: "Set the desired microphone orientation.") {
            let options = AudioDevices.microphoneOptions()
            SettingsRow(title: "iPad Microphone", last: true) {
                if options.isEmpty {
                    Text(session.engine.inputEnabled ? "Not with this input" : "Input off").font(.system(size: 15)).foregroundStyle(Hardware.textSecondary)
                } else {
                    let current = app.microphoneOrientation.isEmpty ? (AudioDevices.currentMicrophoneID() ?? options[0].id) : app.microphoneOrientation
                    SettingsChoice(options: options.map(\.id), selected: current, label: { id in options.first { $0.id == id }?.label ?? "Default" }) { id in
                        app.microphoneOrientation = id
                        session.appSettingsChanged(devices: true)
                    }
                }
            }
        }
        SettingsSection(footer: "A smaller buffer lowers the delay you hear while playing; a larger one gives plug-ins more time (fewer clicks).") {
            SettingsRow(title: "I/O Buffer Size", last: true) {
                SettingsChoice(options: AudioEngine.bufferFrameChoices, selected: bufferChoice, label: { "\($0) Samples" }) { n in
                    bufferChoice = n
                    session.engine.preferredBufferFrames = n
                }
            }
        }
        SettingsSection(header: "Input Gain", footer: AVAudioSession.sharedInstance().isInputGainSettable
                        ? "Sets the input's own gain."
                        : "This input has no gain control of its own: DAWBREAKER scales the input before monitoring and recording.") {
            HStack(spacing: 12) {
                Image(systemName: "mic").foregroundStyle(Hardware.textSecondary)
                Slider(value: Binding(get: { app.inputGain }, set: { app.inputGain = $0; session.applyInputGain() }), in: 0...1).tint(Hardware.accent)
                Text("\(Int((app.inputGain * 100).rounded())) %").font(Hardware.readout(13)).foregroundStyle(Hardware.textPrimary).frame(width: 52, alignment: .trailing)
            }
            .padding(.horizontal, 14).frame(minHeight: 50)
        }
    }

    /// Watches the clock's health box alone, so the numbers stay live while the window is open.
    private var general: some View { HealthReader(clock.engineHealth) { _ in generalRows } }

    @ViewBuilder private var generalRows: some View {
        let h = clock.health
        SettingsSection(footer: "Armed audio tracks play their input through the track's plug-ins. Turn it off when you listen through the interface's own direct monitoring.") {
            SettingsRow(title: "Software Monitoring", last: true) { SettingsSwitch(isOn: session.appBinding(\.softwareMonitoring)) }
        }
        SettingsSection(header: "Engine", footer: "The buffer size is the audio I/O block, not the whole microphone-to-headphone delay.") {
            statusRow("Status", h.statusText)
            statusRow("Sample Rate", String(format: "%.0f Hz", h.sampleRate))
            statusRow("Buffer (Actual)", "\(h.bufferFrames) samples · \(String(format: "%.2f", h.bufferMilliseconds)) ms")
            statusRow("Buffer (Requested)", "\(h.requestedBufferFrames) samples")
            statusRow("Render Overruns", "\(h.renderOverruns)")
            statusRow("DSP Load", String(format: "%.1f %% (peak %.1f %%)", h.dspLoad * 100, h.dspPeak * 100))
            statusRow("Missed Buffers", "\(h.dspOverloads)\(h.dspOverloads > 0 ? " · heard as clicks" : "")")
            statusRow("Display Drops", "\(clock.renderDrops)\(clock.reducedRate ? " · 30 Hz" : "")")
            statusRow("Graph Generation", "\(h.snapshotGeneration)", last: true)
        }
        StressTestSection()
    }

    private func statusRow(_ title: String, _ value: String, last: Bool = false) -> some View {
        SettingsRow(title: title, last: last) {
            Text(value).font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

/// Settings › General › Stress Test (Engine/StressTest.swift): renders a made-up 100-track mix
/// on a background thread and shows how much of one CPU core it needed on this iPad.
private struct StressTestSection: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @State private var running: String? = nil
    @State private var results: [EngineStressTest.Result] = []

    var body: some View {
        SettingsSection(header: "Stress Test",
                        footer: "Renders a test mix (its own tracks; your project is not touched) for 10 seconds and times it. The target is 100 tracks under \(Int(EngineStressTest.targetLoad * 100)) % of one core. While a project plays, DSP Load above is the live figure.") {
            row("100 Tracks", tracks: 100, plugins: false)
            row("100 Tracks + Plug-ins", subtitle: "SCULPT and PRESS on every track, SPACE on a return", tracks: 100, plugins: true)
            row("200 Tracks", tracks: 200, plugins: false, last: results.isEmpty)
            ForEach(Array(results.enumerated()), id: \.offset) { i, r in
                SettingsRow(title: r.load <= EngineStressTest.targetLoad ? "Under target" : "Over target", last: i == results.count - 1) {
                    Text(r.summary).font(Hardware.readout(12))
                        .foregroundStyle(r.load <= EngineStressTest.targetLoad ? Hardware.textSecondary : Hardware.amber)
                        .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.trailing)
                }
            }
        }
    }

    private func row(_ title: String, subtitle: String? = nil, tracks: Int, plugins: Bool, last: Bool = false) -> some View {
        SettingsRow(title: title, subtitle: subtitle, last: last) {
            Button {
                guard running == nil else { return }
                running = title
                DispatchQueue.global(qos: .userInitiated).async {
                    let r = EngineStressTest.run(tracks: tracks, withPlugins: plugins)
                    DispatchQueue.main.async {
                        results.insert(r, at: 0)
                        if results.count > 4 { results.removeLast() }
                        running = nil
                    }
                }
            } label: {
                Text(running == title ? "Running…" : "Run")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(running == nil ? Hardware.accent : Hardware.textSecondary)
            }
            .buttonStyle(.plain)
            .disabled(running != nil)
        }
    }
}

/// AVRoutePickerView: the system's output picker (AirPlay / Bluetooth / wired).
private struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {
        v.tintColor = UIColor(Hardware.textPrimary)
        v.activeTintColor = UIColor(Hardware.accent)
    }
}

// MARK: - App Settings › Recording

private struct AppRecordingPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Audio Recording", footer: "New audio takes are written in this format. 32-bit Float is not available with AIFF.") {
                SettingsRow(title: "File Type") {
                    SettingsChoice(options: RecordingFileType.allCases, selected: app.recordingFileType, label: \.rawValue) { t in
                        app.recordingFileType = t
                        if !app.recordingBitDepth.available(for: t) { app.recordingBitDepth = .b24 }
                        session.appSettingsChanged()
                    }
                }
                SettingsRow(title: "Bit Depth", last: true) {
                    SettingsChoice(options: RecordingBitDepth.allCases, selected: app.recordingBitDepth, label: \.label,
                                   disabled: RecordingBitDepth.allCases.filter { !$0.available(for: app.recordingFileType) }) { d in
                        app.recordingBitDepth = d
                        session.appSettingsChanged()
                    }
                }
            }
            SettingsSection(header: "Overlapping MIDI Recordings",
                            footer: "Define what happens when you record MIDI over existing MIDI regions, with Cycle on and with Cycle off. Merge: \(MIDIOverlapMode.merge.summary.lowercased()) Replace: \(MIDIOverlapMode.replace.summary.lowercased()) New Region: \(MIDIOverlapMode.newRegion.summary.lowercased())") {
                SettingsRow(title: "Cycle On") {
                    SettingsChoice(options: MIDIOverlapMode.allCases, selected: app.overlapCycleOn, label: \.rawValue) { app.overlapCycleOn = $0; session.appSettingsChanged() }
                }
                SettingsRow(title: "Cycle Off", last: true) {
                    SettingsChoice(options: MIDIOverlapMode.allCases, selected: app.overlapCycleOff, label: \.rawValue) { app.overlapCycleOff = $0; session.appSettingsChanged() }
                }
            }
        }
    }
}

// MARK: - App Settings › MIDI

private struct AppMIDIPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    @State private var tab = "In/Out"
    @State private var showBluetooth = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSegments(options: ["In/Out", "Articulation Switches"], selected: tab) { tab = $0 }
            if tab == "In/Out" { MIDIInOut(midi: session.engine.midiInput, registry: session.plugins, showBluetooth: $showBluetooth) } else { articulation }
        }
        .sheet(isPresented: $showBluetooth) {
            BluetoothMIDIView().ignoresSafeArea()
        }
    }

    private var track: Track? { session.selectedChannelID.flatMap { session.project.track($0) } }

    @ViewBuilder private var articulation: some View {
        let _ = session.settingsVersion
        let own = track?.articulation ?? TrackArticulation()
        SettingsSection(footer: footer) {
            TableHeader(columns: [("Name", nil), ("Parameter", 170), ("Set", 120)])
            articulationRow("MIDI Remote", scope: \.articulationRemoteScope) { perTrack in
                SettingsSwitch(isOn: Binding(
                    get: { perTrack ? own.midiRemote : app.articulationRemote },
                    set: { v in perTrack ? setOwn { $0.midiRemote = v } : setGlobal { app.articulationRemote = v } }))
            }
            articulationRow("MIDI Channel", scope: \.articulationChannelScope) { perTrack in
                let value = perTrack ? own.channel : app.articulationChannel
                SettingsChoice(options: Array(0...16), selected: value, label: { $0 == 0 ? "All" : "\($0)" }) { v in
                    perTrack ? setOwn { $0.channel = v } : setGlobal { app.articulationChannel = v }
                }
            }
            articulationRow("Octave Offset", scope: \.articulationOctaveScope, last: true) { perTrack in
                let value = perTrack ? own.octaveOffset : app.articulationOctave
                SettingsNumber(value: value, range: 0...9, width: 40) { v in
                    perTrack ? setOwn { $0.octaveOffset = v } : setGlobal { app.articulationOctave = v }
                }
            }
        }
        if let track {
            SettingsSection(header: "\(track.name) · Articulation") {
                SettingsRow(title: "Current Articulation Key", last: true) {
                    HStack(spacing: 10) {
                        Text(own.currentKey.map { AudioAnalysis.noteName($0) } ?? "None").font(Hardware.readout(13)).foregroundStyle(Hardware.textSecondary)
                        if own.currentKey != nil {
                            HardwareKey(title: "CLEAR", height: 28) { session.updateArticulation(track.id) { $0.currentKey = nil } }
                        }
                    }
                }
            }
        }
    }

    private var footer: String {
        let r = AppSettings.shared.remote(for: track)
        let keys = "\(AudioAnalysis.noteName(r.lowestNote))–\(AudioAnalysis.noteName(r.lowestNote + 11))"
        return "With MIDI Remote on, the 12 keys \(keys) (on the chosen channel) pick the articulation of the track the MIDI goes to instead of playing: the key is sent to its instrument now and again each time playback starts, and never recorded. Global settings apply to every track; Per Track settings are kept with each track (shown here for the selected track\(track.map { ", \($0.name)" } ?? "")."
    }

    private func setGlobal(_ change: () -> Void) { change(); session.appSettingsChanged() }
    private func setOwn(_ change: @escaping (inout TrackArticulation) -> Void) {
        guard let id = track?.id else { session.flash("SELECT A TRACK FOR ITS OWN ARTICULATION SETTINGS"); return }
        session.updateArticulation(id, change)
    }

    private func articulationRow<V: View>(_ name: String, scope: ReferenceWritableKeyPath<AppSettings, ArticulationScope>, last: Bool = false,
                                          @ViewBuilder value: (Bool) -> V) -> some View {
        let perTrack = app[keyPath: scope] == .perTrack
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
                value(perTrack).frame(width: 170)
                SettingsChoice(options: ArticulationScope.allCases, selected: app[keyPath: scope], label: \.rawValue) { s in
                    app[keyPath: scope] = s
                    session.appSettingsChanged()
                }
                .frame(width: 120)
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            if !last { Rectangle().fill(Hardware.seam.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
        }
    }
}

private struct MIDIInOut: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var midi: MIDIInput
    @ObservedObject var registry: PluginRegistry
    @ObservedObject private var app = AppSettings.shared
    @Binding var showBluetooth: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(footer: "Find and connect Bluetooth MIDI keyboards and controllers. Once connected they appear in the list below.") {
                Button { showBluetooth = true } label: {
                    SettingsRow(title: "Bluetooth MIDI Devices", last: true) {
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            SettingsSection(footer: "Turn MIDI devices and ports on or off for MIDI recording. Keyboards play the armed track's instrument, or the selected track's when none is armed.") {
                TableHeader(columns: [("MIDI Input Devices and Ports", nil), ("Use", 70)])
                if midi.sourceNames.isEmpty {
                    SettingsRow(title: "No MIDI inputs connected", last: true) { EmptyView() }
                }
                ForEach(Array(midi.sourceNames.enumerated()), id: \.offset) { i, name in
                    SettingsRow(title: name, last: i == midi.sourceNames.count - 1) {
                        SettingsSwitch(isOn: Binding(get: { !app.disabledMIDIInputs.contains(name) }, set: { on in
                            if on { app.disabledMIDIInputs.remove(name) } else { app.disabledMIDIInputs.insert(name) }
                            session.appSettingsChanged()
                        }))
                        .frame(width: 70)
                    }
                }
            }
            SettingsSection(header: "Status") {
                SettingsRow(title: "MIDI Input") { Text(midi.statusText).font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary) }
                SettingsRow(title: "MIDI Clock Out") {
                    Text("Virtual port “\(MIDIClockOutput.virtualName)”").font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).minimumScaleFactor(0.7)
                }
                SettingsRow(title: "AUv3 on this iPad", last: true) {
                    Text("\(registry.totalCount) extensions").font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary)
                }
            }
        }
    }
}

/// iOS's Bluetooth MIDI pairing screen (CoreAudioKit), in a navigation bar with Done.
private struct BluetoothMIDIView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    func makeUIViewController(context: Context) -> UINavigationController {
        let central = CABTMIDICentralViewController()
        central.navigationItem.title = "Bluetooth MIDI Devices"
        central.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { _ in context.coordinator.done() })
        let nav = UINavigationController(rootViewController: central)
        nav.overrideUserInterfaceStyle = .dark
        nav.view.tintColor = UIColor(Hardware.accent)
        return nav
    }
    func updateUIViewController(_ vc: UINavigationController, context: Context) { context.coordinator.dismiss = { dismiss() } }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var dismiss: () -> Void = {}
        func done() { dismiss() }
    }
}

// MARK: - App Settings › Automation

private struct AppAutomationPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    var body: some View {
        SettingsSection(header: "Move Track Automation with Regions",
                        footer: "When you move regions, the track automation under them can move with them. Always: it moves (points already where they land are replaced). Never: it stays where it is. Ask: you are asked after each move.") {
            SettingsCheckList(options: AutomationFollow.allCases, selected: app.moveAutomationWithRegions, label: \.rawValue) { v in
                app.moveAutomationWithRegions = v
                session.appSettingsChanged()
            }
        }
    }
}

// MARK: - App Settings › View

/// Settings › App › AI Models: the on-device models, their switch, status and licences.
private struct AppAIModelsPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @AppStorage(NeuralNotes.enabledKey) private var useAI = true
    @State private var status = NeuralNotes.statusText
    @State private var demucsStatus = DemucsStems.loader.statusText
    @State private var showLicense = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Stem Separation", footer: "HTDemucs by Meta (6 stems: vocals, drums, bass, guitar, piano, other), on the Neural Engine. Stem Separation uses it when it is in this build and Use AI Models is on; otherwise the signal-processing splitter runs (no piano stem). MIT licence, Copyright Meta Platforms, Inc.") {
                SettingsRow(title: "HTDemucs 6-Stem", subtitle: DemucsStems.loader.isBundled ? demucsStatus : "Model not in this build yet", last: true) {
                    Button("Load Now") {
                        DispatchQueue.global(qos: .userInitiated).async {
                            _ = DemucsStems.loader.model()
                            DispatchQueue.main.async { demucsStatus = DemucsStems.loader.statusText }
                        }
                    }
                    .buttonStyle(.plain).foregroundStyle(Hardware.accent)
                    .disabled(!DemucsStems.loader.isBundled)
                }
            }
            SettingsSection(header: "Note Detection", footer: "Basic Pitch by Spotify, a neural network that runs on this iPad's Neural Engine, offline. It powers MIDI Extraction › Extract Notes (melody and chords) and Pitch Detection on audio regions. Off, or if the model can't load, DAWBREAKER's signal-processing detectors are used instead.") {
                SettingsRow(title: "Use AI Models") { SettingsSwitch(isOn: $useAI) }
                SettingsRow(title: "Basic Pitch", subtitle: NeuralNotes.isBundled ? status : "Model files missing from this build") {
                    Button("Load Now") {
                        DispatchQueue.global(qos: .userInitiated).async {
                            _ = NeuralNotes.model()
                            DispatchQueue.main.async { status = NeuralNotes.statusText }
                        }
                    }
                    .buttonStyle(.plain).foregroundStyle(Hardware.accent)
                }
                SettingsRow(title: "Licence", subtitle: "Apache License 2.0 · Copyright 2022 Spotify AB", last: true) {
                    Button(showLicense ? "Hide" : "Show") { showLicense.toggle() }.buttonStyle(.plain).foregroundStyle(Hardware.accent)
                }
            }
            if showLicense {
                Text(Self.licenseText).font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Hardware.control))
            }
        }
        .onAppear { status = NeuralNotes.statusText; demucsStatus = DemucsStems.loader.statusText }
    }

    static var licenseText: String {
        guard let url = NeuralNotes.bundledFile("BasicPitch-LICENSE", "txt"), let s = try? String(contentsOf: url) else {
            return "Basic Pitch, Copyright 2022 Spotify AB. Licensed under the Apache License, Version 2.0: https://www.apache.org/licenses/LICENSE-2.0"
        }
        return s
    }
}

private struct AppViewPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject private var app = AppSettings.shared
    @AppStorage(KnobValueTag.alwaysKey) private var knobValuesAlways = true
    @AppStorage(KnobTurn.modeKey) private var knobDrag = KnobTurn.Mode.vertical.rawValue

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Track Appearance", footer: "Individual: each region shows its own colour (or its track's until you give it one). As Track Color: every region shows its track's colour, and colouring a region colours its track.") {
                SettingsRow(title: "Region Color", last: true) {
                    SettingsChoice(options: RegionColorMode.allCases, selected: app.regionColor, label: \.rawValue) { app.regionColor = $0; session.appSettingsChanged() }
                }
            }
            SettingsSection(header: "Grid Lines", footer: "Background: the grid is behind the regions. Foreground: it is drawn over them, so it shows through every region.") {
                SettingsRow(title: "Placement", last: true) {
                    SettingsChoice(options: GridPlacement.allCases, selected: app.gridPlacement, label: \.rawValue) { app.gridPlacement = $0; session.appSettingsChanged() }
                }
            }
            SettingsSection(header: "MIDI Data", footer: "MIDI 2.0 devices provide higher resolution. Choose how values such as velocity read: whole MIDI 1.0 steps (0–127), with a decimal (0.0–127.9), or as a percentage.") {
                SettingsRow(title: "Display as", last: true) {
                    SettingsChoice(options: MIDIValueDisplay.allCases, selected: app.midiValueDisplay, label: \.rawValue) { app.midiValueDisplay = $0; session.appSettingsChanged() }
                }
            }
            SettingsSection(header: "Knobs", footer: "Every knob is a virtual knob: its values sit on an arc round it. Vertical: drag up or right to turn it up. Circular: the knob follows your finger round it; move further out for finer control. Either way, drag slowly for fine adjustment and double-tap for the default.") {
                SettingsRow(title: "Knob Drag") {
                    SettingsChoice(options: KnobTurn.Mode.allCases, selected: KnobTurn.Mode(rawValue: knobDrag) ?? .vertical, label: \.title) { knobDrag = $0.rawValue }
                }
                SettingsRow(title: "Show Knob Values", last: true) {
                    SettingsChoice(options: [true, false], selected: knobValuesAlways, label: { $0 ? "Always" : "While Turning" }) { knobValuesAlways = $0 }
                }
            }
        }
    }
}

// MARK: - App Settings › Appearance (Tyrone, 2026-11-04: "add an 'alternate theme' setting")
//
// The shell theme (Classic or Alternate) and the colour palette. The theme changes the shape of
// the shell (top bar, view bar, mixer, tracks toolbar, piano roll header, browser); the palette
// changes its colours. The two are independent: every palette works with either theme.

private struct AppAppearancePane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("THEME").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary).padding(.leading, 14)
                ShellThemePicker()
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Hardware.control))
                Text("Classic is the original DAWBREAKER shell. Alternate is the flat studio layout: a single top bar with the transport in the middle, big tiles for Editors, Plug-ins and Mixer, and wide mixer strips with segment meters. Plug-in faces and the 500-series modules look the same in both.")
                    .font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("COLOR PALETTE").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textSecondary).padding(.leading, 14)
                ColorPalettePicker()
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Hardware.control))
            }
        }
    }
}

// MARK: - App Settings › Shortcuts

private struct AppShortcutsPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    var body: some View {
        SettingsSection(header: "Keyboard Shortcuts", footer: "With a hardware keyboard attached. Hold ⌘ to use the tool picked on the ⌘ pie; let go to return to the Pointer.") {
            ShortcutListView().padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Project Settings › General

private struct ProjectGeneralPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    let close: () -> Void
    var body: some View {
        let _ = session.settingsVersion
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "When Opening Project",
                            footer: "Tracks with nothing to play (no regions, not armed) and frozen tracks load their plug-ins only when you select them, arm them or give them a region, so big projects open faster and use less memory.") {
                SettingsRow(title: "Only load plug-ins needed for project playback", last: true) {
                    SettingsSwitch(isOn: session.projectBinding(\.onlyLoadNeededPlugins))
                }
            }
            SettingsSection(header: "Project", footer: "Projects are saved in Files › On My iPad › DAWBREAKER.") {
                SettingsRow(title: session.project.name, last: true) {
                    HStack(spacing: 8) {
                        HardwareKey(title: "NEW", icon: "doc", height: 30) { session.newProject(); close() }
                        Menu {
                            let urls = session.store.listProjects()
                            if urls.isEmpty { Text("No saved projects") }
                            ForEach(urls, id: \.self) { url in
                                Button(url.deletingPathExtension().lastPathComponent) { session.open(url); close() }
                            }
                        } label: { HardwareKeyLabel(title: "OPEN…", icon: "folder", height: 30) }
                    }
                }
            }
        }
    }
}

// MARK: - Project Settings › Audio

private struct ProjectAudioPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    // Watches the display clock's small box only (UI/DisplayClock.swift), so only this view redraws.
    var body: some View { HealthReader(clock.engineHealth) { _ in clockedBody } }

    @ViewBuilder private var clockedBody: some View {
        let _ = session.settingsVersion
        let wanted = session.project.settings.sampleRate
        let actual = clock.health.sampleRate
        SettingsSection(footer: abs(actual - wanted.hz) > 1 && actual > 0
                        ? "This audio device runs at \(SampleRateChoice.label(hz: actual)), so DAWBREAKER plays at that rate; the project asks for \(wanted.label) again whenever a device can run it."
                        : "The rate the project records and plays at. Changing it rebuilds the audio engine (every plug-in is prepared again).") {
            SettingsRow(title: "Sample Rate", last: true) {
                SettingsChoice(options: SampleRateChoice.allCases, selected: wanted, label: \.label) { r in session.updateSettings { $0.sampleRate = r } }
            }
        }
    }
}

// MARK: - Project Settings › Recording

private struct ProjectRecordingPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        let _ = session.settingsVersion
        SettingsSection(footer: "Clicks before recording starts (the COUNT IN key in the top bar turns it off and on). Bars follow the time signature; 1/4 … 16/4 count that many beats.") {
            SettingsRow(title: "Count-in", last: true) {
                SettingsChoice(options: [CountIn.none] + CountIn.barChoices + CountIn.beatChoices, selected: session.countIn, label: \.label) { session.setCountIn($0) }
            }
        }
    }
}

// MARK: - Project Settings › Flex

private struct ProjectFlexPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        let _ = session.settingsVersion
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(footer: flexFooter(session.project.settings.flexMode)) {
                SettingsRow(title: "Flex & Smart Tempo", last: true) {
                    SettingsChoice(options: FlexMode.allCases, selected: session.project.settings.flexMode, label: \.rawValue) { m in
                        session.updateSettings { $0.flexMode = m }
                    }
                }
            }
            SettingsSection(footer: "Set the start of new regions to the first downbeat.") {
                SettingsRow(title: "Trim Start of New Regions", last: true) { SettingsSwitch(isOn: session.projectBinding(\.trimStartOfNewRegions)) }
            }
        }
    }

    private func flexFooter(_ m: FlexMode) -> String {
        switch m {
        case .flexOff: return "No time-stretching: audio always plays at its own speed and Match Track Tempo is unavailable."
        case .flexOnSmartTempoOff: return "Audio stays as it comes in; use Match Track Tempo on a region to fit it to the project."
        case .flexOnSmartTempoOn: return "Imported audio is analysed and stretched to the project tempo."
        case .alignBars: return "Imported audio is stretched to the project tempo, then its start is put on the nearest bar."
        case .alignBarsAndBeats: return "Imported audio is trimmed to its first downbeat, stretched to the project tempo, then put on the nearest bar."
        }
    }
}

// MARK: - Project Settings › Synchronization

private struct ProjectSyncPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @State private var tab = "General"
    var body: some View {
        let _ = session.settingsVersion
        VStack(alignment: .leading, spacing: 22) {
            SettingsSegments(options: ["General", "MIDI", "MIDI Clock"], selected: tab) { tab = $0 }
            switch tab {
            case "General": general
            case "MIDI": ClockDestinationsTable(clock: session.engine.midiClock)
            default: midiClock
            }
        }
    }

    private var general: some View {
        SettingsSection(footer: "Internal: DAWBREAKER runs its own clock. External MIDI Clock: Start, Stop, Continue, Song Position and the tempo come from a drum machine, sequencer or another app on the MIDI ports turned on in App Settings › MIDI. (Ableton Link needs Ableton's LinkKit library, which is not part of DAWBREAKER.)") {
            SettingsRow(title: "Sync Mode", last: true) {
                SettingsChoice(options: SyncMode.allCases, selected: session.project.settings.syncMode, label: \.rawValue) { m in
                    session.updateSettings { $0.syncMode = m }
                }
            }
        }
    }

    @ViewBuilder private var midiClock: some View {
        let s = session.project.settings
        let bpb = session.project.timeSignature.beatsPerBar
        SettingsSection(header: "Clock", footer: s.clockMode.footer) {
            SettingsRow(title: "Mode", last: true) {
                SettingsChoice(options: ClockMode.allCases, selected: s.clockMode, label: \.rawValue) { m in session.updateSettings { $0.clockMode = m } }
            }
        }
        SettingsSection(header: "Clock Start", footer: "Where MIDI clock starts (bar, beat, division, tick). Receivers count their first beat from here; Start is sent when the playhead reaches it.") {
            let p = s.clockStart
            SettingsRow(title: "Bar Position", subtitle: String(format: "%04d %02d %d %03d", p.bar, p.beat, p.division, p.tick), last: true) {
                HStack(spacing: 4) {
                    SettingsNumber(value: p.bar, range: 1...9999, width: 46, format: .padded(4)) { v in setStart { $0.bar = v } }
                    SettingsNumber(value: p.beat, range: 1...max(1, bpb), width: 26, format: .padded(2)) { v in setStart { $0.beat = v } }
                    SettingsNumber(value: p.division, range: 1...BarPosition.divisionsPerBeat, width: 20) { v in setStart { $0.division = v } }
                    SettingsNumber(value: p.tick, range: 1...BarPosition.ticksPerDivision, width: 34, format: .padded(3)) { v in setStart { $0.tick = v } }
                }
            }
        }
    }

    private func setStart(_ change: @escaping (inout BarPosition) -> Void) {
        let bpb = session.project.timeSignature.beatsPerBar
        session.updateSettings { s in
            var p = s.clockStart
            change(&p)
            s.clockStart = p.clamped(beatsPerBar: bpb)
        }
    }
}

private struct ClockDestinationsTable: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @ObservedObject var clock: MIDIClockOutput
    var body: some View {
        let _ = session.settingsVersion
        let rows = clock.destinationNames
        SettingsSection(header: "Destination", footer: "Clock: this destination gets MIDI clock (and Song Position / Start / Stop). Delay moves its clock earlier (−) or later (+) in milliseconds. PDC also delays it by the output latency, so it lines up with what you hear.") {
            TableHeader(columns: [("Port Name", nil), ("Clock", 64), ("Delay [ms]", 140), ("PDC", 64)])
            ForEach(Array(rows.enumerated()), id: \.offset) { i, name in
                let d = session.project.settings.clockDestinations[name] ?? ClockDestination()
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        SettingsSwitch(isOn: Binding(get: { d.clock }, set: { v in set(name) { $0.clock = v } })).frame(width: 64)
                        SettingsNumber(value: Int(d.delayMilliseconds.rounded()), range: -500...500, width: 46) { v in set(name) { $0.delayMilliseconds = Double(v) } }
                            .frame(width: 140)
                        SettingsSwitch(isOn: Binding(get: { d.pdc }, set: { v in set(name) { $0.pdc = v } })).frame(width: 64)
                    }
                    .padding(.horizontal, 14).frame(minHeight: 46)
                    if i < rows.count - 1 { Rectangle().fill(Hardware.seam.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
                }
            }
        }
    }
    private func set(_ name: String, _ change: @escaping (inout ClockDestination) -> Void) {
        session.updateSettings { s in
            var d = s.clockDestinations[name] ?? ClockDestination()
            change(&d)
            s.clockDestinations[name] = d
        }
    }
}

// MARK: - Project Settings › Metronome

private struct ProjectMetronomePane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        let _ = session.settingsVersion
        let m = session.project.settings.metronome
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Source", footer: "Define the subdivisions of the metronome. Bar clicks the first beat of each bar, Group the first beat of each beat group (beat 3 in 4/4, beat 4 in 6/8), Beat every beat and Division every 16th. Note sets each click's pitch, Velocity its level.") {
                TableHeader(columns: [("Use", 64), ("Note Event", nil), ("Note", 140), ("Velocity", 140)])
                eventRow("Bar", m.bar, \.bar)
                eventRow("Group", m.group, \.group)
                eventRow("Beat", m.beat, \.beat)
                eventRow("Division", m.division, \.division, last: true)
            }
            SettingsSection {
                sliderRow("Tone", value: m.tone) { v in session.updateSettings { $0.metronome.tone = v } }
                sliderRow("Volume", value: m.volume) { v in session.updateSettings { $0.metronome.volume = v } }
                SettingsRow(title: "Output", last: true) {
                    let pairs = max(1, AudioDevices.outputChannels / 2)
                    SettingsChoice(options: Array(0..<max(pairs, m.outputPair + 1)), selected: m.outputPair,
                                   label: { "Output \($0 * 2 + 1)-\($0 * 2 + 2)" }, disabled: Array(pairs..<max(pairs, m.outputPair + 1))) { p in
                        session.updateSettings { $0.metronome.outputPair = p }
                    }
                }
            }
        }
    }

    private func eventRow(_ name: String, _ e: MetronomeEvent, _ kp: WritableKeyPath<MetronomeSettings, MetronomeEvent>, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                SettingsSwitch(isOn: Binding(get: { e.on }, set: { v in session.updateSettings { $0.metronome[keyPath: kp].on = v } })).frame(width: 64)
                Text(name).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(maxWidth: .infinity, alignment: .leading)
                SettingsNumber(value: e.note, range: 0...127, width: 44, format: .note) { v in
                    session.updateSettings { $0.metronome[keyPath: kp].note = v }
                }
                .frame(width: 140)
                SettingsNumber(value: e.velocity, range: 1...127, width: 44, format: .midiValue) { v in
                    session.updateSettings { $0.metronome[keyPath: kp].velocity = v }
                }
                .frame(width: 140)
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            .opacity(e.on ? 1 : 0.6)
            if !last { Rectangle().fill(Hardware.seam.opacity(0.6)).frame(height: 1).padding(.leading, 14) }
        }
    }

    private func sliderRow(_ title: String, value: Int, set: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(width: 80, alignment: .leading)
                Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }), in: 0...100, step: 1).tint(Hardware.accent)
                Text("\(value)").font(Hardware.readout(13)).foregroundStyle(Hardware.textPrimary).frame(width: 40, alignment: .trailing)
            }
            .padding(.horizontal, 14).frame(minHeight: 50)
            Rectangle().fill(Hardware.seam.opacity(0.6)).frame(height: 1).padding(.leading, 14)
        }
    }
}

// MARK: - Project Settings › Tuning

private struct ProjectTuningPane: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    var body: some View {
        let _ = session.settingsVersion
        let t = session.project.settings.tuning
        VStack(alignment: .leading, spacing: 22) {
            SettingsSection(header: "Software Instrument Pitch", footer: "Tunes every software instrument from −50 to +50 cents around A = 440 Hz (double-tap the value for 0).") {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Text("Tune").font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).frame(width: 60, alignment: .leading)
                        Slider(value: Binding(get: { t.cents }, set: { v in session.updateSettings { $0.tuning.cents = (v * 10).rounded() / 10 } }),
                               in: -50...50).tint(Hardware.accent)
                        Text(String(format: "%.1f ct (%.1f Hz)", t.cents, t.referenceHz)).font(Hardware.readout(13)).foregroundStyle(Hardware.textPrimary)
                            .frame(width: 150, alignment: .trailing)
                            .onTapGesture(count: 2) { session.updateSettings { $0.tuning.cents = 0 } }
                    }
                    .padding(.horizontal, 14).frame(minHeight: 50)
                }
            }
            SettingsSection(footer: "Equal Tempered, or a historical temperament built on the project key (\(MusicalKey.noteNames[max(0, min(11, session.project.key.root))])). The built-in preview voice plays the scale exactly; iOS gives a host no per-note tuning for other apps' instruments, so AUv3 and stock instruments follow Tune but keep their own scale.") {
                SettingsRow(title: "Software Instrument Scale", last: true) {
                    SettingsChoice(options: InstrumentScale.allCases, selected: t.scale, label: \.rawValue) { s in session.updateSettings { $0.tuning.scale = s } }
                }
            }
        }
    }
}
