// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Save as Template… (the project name's menu, both themes)
//
// The template's name (typing at once), what it keeps (Model/ProjectTemplates.swift: Mixer,
// Plug-ins, Tempo & Key on; Clips, Automation, Media off to start), and whether new projects
// start from it. A name another template has replaces that template (the key says Replace).
// Shown on the same scrim as every modal card (UI/RootView.swift).

struct SaveTemplateWindow: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    @Binding var isPresented: Bool
    @State private var name = ""
    @State private var options = TemplateOptions()
    @State private var makeDefault = false
    @State private var problem: String? = nil
    @FocusState private var nameFocused: Bool

    /// The saved template this name would replace, if any.
    private var replacing: String? {
        ProjectTemplateRule.replaces(ProjectRename.cleaned(name), stems: session.templates.names())
    }

    var body: some View {
        PaletteModalCard(preferredWidth: 608) { bounds in
            VStack(alignment: .leading, spacing: bounds.short ? 6 : 16) {
                if !bounds.short {
                    HStack {
                        Text("SAVE AS TEMPLATE").font(Hardware.label(13)).kerning(2).foregroundStyle(Hardware.textPrimary)
                        Spacer()
                        Text(session.project.name).font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).lineLimit(1)
                    }
                    .layoutPriority(1)
                }
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 16) {
                        if bounds.short {
                            Text("SAVE AS TEMPLATE").font(Hardware.label(13)).kerning(2).foregroundStyle(Hardware.textPrimary)
                        }

                        SettingsSection(header: "Template", footer: problem ?? replacing.map { "Replaces the template “\($0)”." }) {
                            SettingsRow(title: "Name") {
                                TextField("Template name", text: $name)
                                    .font(.system(size: 15)).foregroundStyle(Hardware.textPrimary)
                                    .multilineTextAlignment(.trailing)
                                    .textInputAutocapitalization(.words)
                                    .autocorrectionDisabled()
                                    .submitLabel(.done)
                                    .focused($nameFocused)
                                    .onSubmit(save)
                                    .frame(maxWidth: 300)
                                    .onChange(of: name) { _ in problem = nil }
                            }
                            .environment(\.compactSettingsRows, false)
                            SettingsRow(title: "Default for New Projects", subtitle: "New Project and New Tape start from it", last: true) {
                                SettingsSwitch(isOn: $makeDefault)
                            }
                        }

                        SettingsSection(header: "Include", footer: "Tracks, their names, colours, stacks and step sequencers are always kept.") {
                            toggle("Mixer", "Faders, pan, mutes and solos, sends, outputs, console", \.includeMixer)
                            toggle("Plug-ins", "Instruments, MIDI FX and Audio FX with their settings", \.includePlugins)
                            toggle("Tempo & Key", "Tempo, time signature, key and scale", \.includeTempo)
                            toggle("Clips", "MIDI clips and sequencer steps", \.includeClips)
                            toggle("Automation", "Every automation lane", \.includeAutomation)
                            SettingsRow(title: "Media", subtitle: options.includeClips ? "Audio clips and their recordings" : "Needs Clips", last: true) {
                                SettingsSwitch(isOn: binding(\.includeMedia)).disabled(!options.includeClips)
                            }
                        }
                    }
                    .environment(\.compactSettingsRows, bounds.contentWidth < 560)
                }
                .frame(maxHeight: min(460, bounds.contentHeight))

                HStack(spacing: 10) {
                    Spacer()
                    Button("Cancel") { isPresented = false }
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                        .frame(width: 96, height: 40)
                        .neuRaised(Hardware.control, corner: 8, depth: 2)
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                    Button(action: save) {
                        Text(replacing == nil ? "SAVE" : "REPLACE").font(Hardware.label(13)).kerning(1.5).foregroundStyle(Hardware.accentInk)
                            .frame(width: 120, height: 40)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Hardware.accent))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                }
                .layoutPriority(1)
            }
        }
        .onAppear {
            name = ""
            options = TemplateOptions()
            makeDefault = false
            problem = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { nameFocused = true }
        }
    }

    private func toggle(_ title: String, _ subtitle: String, _ key: WritableKeyPath<TemplateOptions, Bool>) -> some View {
        SettingsRow(title: title, subtitle: subtitle) {
            SettingsSwitch(isOn: binding(key))
        }
    }

    private func binding(_ key: WritableKeyPath<TemplateOptions, Bool>) -> Binding<Bool> {
        Binding(get: { options[keyPath: key] }, set: { options[keyPath: key] = $0 })
    }

    private func save() {
        if let p = session.saveTemplate(named: name, options: options, makeDefault: makeDefault) {
            problem = p
            nameFocused = true
            return
        }
        isPresented = false
    }
}

/// Templates › Delete Template: asks first (a template can't be brought back).
struct DeleteTemplateAlert: ViewModifier {
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        content.alert("Delete the template “\(session.templatePendingDelete ?? "")”?",
                      isPresented: Binding(get: { session.templatePendingDelete != nil },
                                           set: { if !$0 { session.templatePendingDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let name = session.templatePendingDelete { session.deleteTemplate(name) }
                session.templatePendingDelete = nil
            }
            Button("Cancel", role: .cancel) { session.templatePendingDelete = nil }
        } message: {
            Text("Projects made from it keep everything. This can't be undone.")
        }
    }
}
