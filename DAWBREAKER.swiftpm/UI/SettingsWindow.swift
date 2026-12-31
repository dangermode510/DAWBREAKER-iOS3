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
//   App Settings     General · Audio · Recording · MIDI · Chord Assist · Automation · View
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
    case appearance = "Appearance", general = "General", audio = "Audio", recording = "Recording", midi = "MIDI", chordAssist = "Chord Assist", automation = "Automation", view = "View", shortcuts = "Shortcuts", ai = "AI Models"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .appearance: return "paintpalette"
        case .shortcuts: return "command"
        case .general: return "gearshape"
        case .audio: return "speaker.wave.2"
        case .recording: return "record.circle"
        case .midi: return "pianokeys"
        case .chordAssist: return "sparkles"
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
    /// True while a colour slider is dragged: the window and its scrim step aside so the
    /// colour shows live on the whole app, and come back on release (`SettingsPeek`).
    @State private var peek = false

    var body: some View {
        GeometryReader { g in
            let safe = g.modalSafeRect
            // Keep the large iPad layout, but let a narrow window use all its safe room.
            let bounds = ModalCardBounds(available: safe,
                                         preferredWidth: min(1030, max(640, safe.width * 0.78)),
                                         preferredHeight: safe.height * 0.9)
            let w = bounds.cardWidth
            let h = bounds.cardHeight
            let compact = w < 760
            ZStack {
                // The scrim: dims the workspace and closes the window when tapped outside it.
                Color.black.opacity(paletteWatch.spatial && !paletteWatch.solidGlass
                    ? 0.18 : paletteWatch.isLight ? 0.25 : 0.45)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { isPresented = false }
                    .accessibilityLabel("Close Settings")
                    .modalScrimFade()
                VStack(spacing: 0) {
                    header(compact: compact, narrow: w < 550)
                        .layoutPriority(1)
                    Rectangle().fill(Hardware.hairline).frame(height: 1)
                    HStack(spacing: 0) {
                        if !compact {
                            sidebar.frame(width: min(280, w * 0.3))
                            Rectangle().fill(Hardware.hairline).frame(width: 1)
                        }
                        detail(width: compact ? w : w - min(280, w * 0.3) - 1,
                               compact: compact)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: w, height: h)
                .background(MenuGlass())
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Hardware.hairline, lineWidth: 1).allowsHitTesting(false))
                // Opens sliding up over its fading scrim, closes sliding down (UI/Motion.swift).
                .modalCardLift()
                .position(bounds.center)
            }
            .frame(width: g.size.width, height: g.size.height)
            // Its scrim and window keep every scroll: nothing behind moves (UI/GestureShield.swift).
            .shieldsGestures()
            .environment(\.settingsPeek, $peek)
            // Not 0: a fully transparent view stops taking touches, and the slider being
            // dragged must keep its drag until the finger lifts.
            .opacity(peek ? SettingsPeek.hiddenOpacity : 1)
            .motion(.window, open: !peek)
        }
        // Opened at a page (the metronome menu's Metronome Settings…).
        .onAppear {
            if let page = session.settingsRequestedPage, page.hasPrefix("project."),
               let p = ProjectSettingsPage.allCases.first(where: { "project." + $0.rawValue.lowercased() == page }) {
                tab = .project
                projectPage = p
            }
            session.settingsRequestedPage = nil
        }
    }

    private func header(compact: Bool, narrow: Bool) -> some View {
        HStack(spacing: 0) {
            if !compact {
                Text("Settings").font(.system(size: 20, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .padding(.leading, 14).padding(.trailing, 18)
                    .accessibilityAddTraits(.isHeader)
            }
            SettingsSegments(options: SettingsTab.allCases.map(\.rawValue), selected: tab.rawValue, width: compact ? nil : 360) { t in
                Motion.run(.page) { tab = SettingsTab(rawValue: t) ?? .app }
            }
            if compact {
                compactPageMenu(narrow: narrow)
                    .padding(.leading, 6)
            }
            Spacer(minLength: 0)
            Button { isPresented = false } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Hardware.control))
                    .frame(width: 52, height: compact ? 44 : 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Settings")
        }
        .padding(.horizontal, 6)
        .frame(height: compact ? 48 : 60)
    }

    /// The same pages as the full sidebar, in a menu when the sidebar would steal
    /// width from the editable settings. Selection and page state are unchanged.
    private func compactPageMenu(narrow: Bool) -> some View {
        Menu {
            switch tab {
            case .app:
                ForEach(AppSettingsPage.allCases) { p in
                    Button { Motion.run(.page) { appPage = p } } label: {
                        MenuCheckedRowLabel(checked: appPage == p) { Text(p.rawValue) }
                    }
                }
            case .project:
                ForEach(ProjectSettingsPage.allCases) { p in
                    Button { Motion.run(.page) { projectPage = p } } label: {
                        MenuCheckedRowLabel(checked: projectPage == p) { Text(p.rawValue) }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab == .app ? appPage.icon : projectPage.icon)
                if !narrow {
                    Text(tab == .app ? appPage.rawValue : projectPage.rawValue)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 14, weight: .medium)).foregroundStyle(Hardware.textPrimary)
            .padding(.horizontal, 10).frame(height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Settings page, \(tab == .app ? appPage.rawValue : projectPage.rawValue)")
    }

    private var sidebar: some View {
        ScrollView(.vertical) {
            ZStack(alignment: .top) {
            VStack(spacing: 4) {
                switch tab {
                case .app:
                    ForEach(AppSettingsPage.allCases) { p in
                        SidebarRow(title: p.rawValue, icon: p.icon, selected: appPage == p) { Motion.run(.page) { appPage = p } }
                    }
                case .project:
                    ForEach(ProjectSettingsPage.allCases) { p in
                        SidebarRow(title: p.rawValue, icon: p.icon, selected: projectPage == p) { Motion.run(.page) { projectPage = p } }
                    }
                }
            }
            .padding(10)
            // App ↔ Project: the other list slides in as this one fades (UI/Motion.swift).
            .id(tab)
            .transition(.paneSwap)
            }
        }
        .background(Hardware.sidePanel)
        .clipped()
        .contentShape(Rectangle())
    }

    /// The page on show, so a new pick swaps the detail pane.
    private var paneKey: String { tab == .app ? "app." + appPage.rawValue : "project." + projectPage.rawValue }

    private func detail(width: CGFloat, compact: Bool) -> some View {
        // Wide MIDI and synchronization tables do not become illegible miniatures.
        // On a narrower window only these tabular pages can pan horizontally as well.
        let tableWidth: CGFloat = tab == .app && appPage == .midi ? 680 :
                                  tab == .project && (projectPage == .sync || projectPage == .metronome) ? 500 : 0
        let inset: CGFloat = compact ? 14 : 26
        let pageWidth = max(width, tableWidth + inset * 2)
        return ScrollView(pageWidth > width ? [.horizontal, .vertical] : .vertical) {
            ZStack(alignment: .topLeading) {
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
                    case .chordAssist: AppChordAssistPane()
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
            .padding(.horizontal, inset).padding(.vertical, compact ? 10 : 18)
            .frame(width: pageWidth, alignment: .leading)
            .environment(\.compactSettingsRows, pageWidth < 620 && tableWidth == 0)
            // Each page slides in as the last one fades (UI/Motion.swift).
            .id(paneKey)
            .transition(.paneSwap)
            }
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
            .foregroundStyle(Hardware.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background {
                // A soft row with an accent bar down its left edge (inside the row).
                HStack(spacing: 0) {
                    Rectangle().fill(selected ? Hardware.accent : Color.clear).frame(width: 3)
                    Rectangle().fill(selected ? Hardware.accent.opacity(0.16) : Color.clear)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Peek while picking a colour

/// A colour slider in Settings sets `settingsPeek` while it is dragged (`onEditingChanged`):
/// the Settings window fades out so the change shows on the workspace, and fades back when
/// the finger lifts.
enum SettingsPeek {
    /// Invisible, but still hit-testable so the dragged slider keeps tracking.
    static let hiddenOpacity = 0.001
}

private struct SettingsPeekKey: EnvironmentKey { static let defaultValue: Binding<Bool> = .constant(false) }

extension EnvironmentValues {
    var settingsPeek: Binding<Bool> {
        get { self[SettingsPeekKey.self] }
        set { self[SettingsPeekKey.self] = newValue }
    }
}
