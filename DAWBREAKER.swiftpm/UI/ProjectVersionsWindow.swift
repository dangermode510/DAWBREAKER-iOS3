// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Versions… and Save Version… (the project name's menu; Model/ProjectVersions.swift)
//
// A modal card listing the open song's named versions and its backups (the last ten saves),
// newest first: name, when, and Open / Delete. Open makes that one the song (the song as it is
// is saved as a backup first). Save Version… asks for a name, prefilled "Version n".

struct ProjectVersionsWindow: View {
    @EnvironmentObject var session: Session
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var isPresented: Bool
    @State private var versions: [ProjectVersion] = []
    @State private var opening: ProjectVersion? = nil

    var body: some View {
        PaletteModalCard(preferredWidth: 568) { bounds in
            VStack(alignment: .leading, spacing: bounds.short ? 6 : 14) {
                HStack {
                    Text("VERSIONS").font(Hardware.label(13)).kerning(2).foregroundStyle(Hardware.textPrimary)
                    Spacer()
                    Text(session.project.name).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                }
                .layoutPriority(1)
                let named = versions.filter { !$0.isBackup }, backups = versions.filter(\.isBackup)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        SettingsSection(header: "Saved Versions",
                                        footer: named.isEmpty ? "None yet. Save Version… in this menu keeps the song as it is now under a name." : nil) {
                            ForEach(Array(named.enumerated()), id: \.element.id) { i, v in row(v, last: i == named.count - 1) }
                        }
                        SettingsSection(header: "Backups",
                                        footer: "Each Save keeps the file it replaces. The last \(ProjectVersions.keepBackups) are kept.") {
                            ForEach(Array(backups.enumerated()), id: \.element.id) { i, v in row(v, last: i == backups.count - 1) }
                        }
                    }
                }
                .frame(maxHeight: 420)
                .environment(\.compactSettingsRows, bounds.contentWidth < 520)
                HStack {
                    Button("Save Version…") { isPresented = false; session.savingVersion = true }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(height: 40).padding(.horizontal, 16)
                        .neuRaised(Hardware.control, corner: 8, depth: 2)
                        .buttonStyle(.plain)
                    Spacer()
                    Button("Done") { isPresented = false }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.accentInk)
                        .frame(width: 110, height: 40)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.accent))
                        .buttonStyle(.plain)
                        .keyboardShortcut(.defaultAction)
                }
                .layoutPriority(1)
            }
        }
        .onAppear { versions = session.projectVersions() }
        .alert("Open this version?", isPresented: Binding(get: { opening != nil }, set: { if !$0 { opening = nil } })) {
            Button("Open") {
                if let v = opening { isPresented = false; session.openVersion(v) }
                opening = nil
            }
            Button("Cancel", role: .cancel) { opening = nil }
        } message: {
            Text("The song becomes \(opening?.name ?? "") from \(opening.map { ProjectVersions.dateText($0.date) } ?? ""). The song as it is now is saved as a backup first.")
        }
    }

    private func row(_ v: ProjectVersion, last: Bool) -> some View {
        SettingsRow(title: v.name, subtitle: ProjectVersions.dateText(v.date), last: last) {
            HStack(spacing: 8) {
                Button("Open") { opening = v }
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 72, height: 32)
                    .neuRaised(Hardware.control, corner: 7, depth: 2)
                    .buttonStyle(.plain)
                Button(role: .destructive) {
                    session.deleteVersion(v)
                    versions = session.projectVersions()
                } label: {
                    Image(systemName: "trash").font(.system(size: 14)).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Hardware.textSecondary)
                .accessibilityLabel("Delete \(v.name)")
            }
        }
    }
}

/// Save Version…: the version's name, prefilled with the next free "Version n".
struct SaveVersionAlert: ViewModifier {
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        content.modifier(ProjectNamePrompt(title: "Save Version",
                                           isPresented: $session.savingVersion,
                                           current: nextName,
                                           action: "Save",
                                           note: "Keeps the song as it is now under this name. Open it again any time from Versions…") { typed in
            session.saveVersion(named: typed)
            return nil
        })
    }

    private var nextName: String {
        let taken = Set(session.projectVersions().filter { !$0.isBackup }.map { $0.name.lowercased() })
        var n = 1
        while taken.contains("version \(n)") { n += 1 }
        return "Version \(n)"
    }
}
