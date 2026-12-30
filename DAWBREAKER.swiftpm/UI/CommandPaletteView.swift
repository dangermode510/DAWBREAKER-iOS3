// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - Command palette (⌘K)
//
// A modal card with a search box: every working shortcut (with its keys) and the project menu's
// commands, found by typing the start of any word (Model/ShortcutBindings.swift, CommandSearch).
// Return runs the highlighted one, ↑ / ↓ move the highlight, Esc closes. A shortcut runs through
// the same path as its keys (CommandPaletteRunner, set by UI/Shortcuts.swift's ShortcutLayer).

/// Runs a shortcut by name the way its keys do. Main thread.
final class CommandPaletteRunner {
    static let shared = CommandPaletteRunner()
    var run: ((String) -> Void)?
}

struct CommandPaletteView: View {
    @EnvironmentObject var session: Session
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var isPresented: Bool
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var typing: Bool

    private struct Entry: Identifiable {
        let title: String
        let keys: String
        let group: String
        let run: () -> Void
        var id: String { title }
    }

    /// The shortcuts that work (not the palette itself), then the project menu's commands.
    private var entries: [Entry] {
        let shortcuts = ShortcutTable.all
            .filter { $0.notBuiltUntil == nil && $0.name != "Command Palette" }
            .map { row in Entry(title: row.name, keys: row.keyLabel, group: row.group.rawValue) { CommandPaletteRunner.shared.run?(row.name) } }
        let s = session
        let project: [(String, () -> Void)] = [
            ("Save", { if s.save(offerCopyOnRefusal: true) { s.flash("SAVED") } }),
            ("Save As…", { s.savingProjectAs = true }),
            ("Save as Template…", { s.templateWindowOpen = true }),
            ("Rename…", { s.renamingProject = true }),
            ("Save Version…", { s.savingVersion = true }),
            ("Versions…", { s.save(); s.versionsWindowOpen = true }),
            ("New Project", { s.newProject() }),
            ("Export Mix…", { s.bounceMix() }),
            ("Collect and Save", { s.collectAndSave() }),
            ("Export Project Package…", { s.exportProjectPackage() }),
            ("Get Started…", { s.startGetStarted(resume: true) }),
        ]
        let names = Set(shortcuts.map(\.title))
        return shortcuts + project.filter { !names.contains($0.0) }.map { Entry(title: $0.0, keys: "", group: "PROJECT MENU", run: $0.1) }
    }

    var body: some View {
        let all = entries
        let results = CommandSearch.rank(query, titles: all.map(\.title), extras: all.map { "\($0.keys) \($0.group)" }).map { all[$0] }
        let pick = min(highlighted, max(results.count - 1, 0))
        PaletteModalCard(preferredWidth: 528) { bounds in
            VStack(alignment: .leading, spacing: bounds.short ? 4 : 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Hardware.textSecondary)
                    TextField("Type a command", text: $query)
                        .textFieldStyle(.plain).font(.system(size: 16)).foregroundStyle(Hardware.textPrimary)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($typing)
                        .onSubmit { if results.indices.contains(pick) { run(results[pick]) } }
                        .accessibilityLabel("Search commands")
                    Button { isPresented = false } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Hardware.textPrimary)
                            .frame(width: 44, height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close command palette")
                }
                .layoutPriority(1)
                .padding(.horizontal, 10).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Hardware.control))
                if results.isEmpty {
                    Text("No command matches").font(.system(size: 13)).foregroundStyle(Hardware.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(results.enumerated()), id: \.element.id) { i, e in row(e, lit: i == pick).id(e.id) }
                            }
                        }
                        .frame(maxHeight: 380)
                        .onChange(of: pick) { p in
                            if results.indices.contains(p) { proxy.scrollTo(results[p].id) }
                        }
                    }
                }
                // ↑ / ↓ move the highlight, Esc closes (keys only: nothing drawn).
                ZStack {
                    Button("") { highlighted = max(pick - 1, 0) }.keyboardShortcut(.upArrow, modifiers: [])
                    Button("") { highlighted = min(pick + 1, max(results.count - 1, 0)) }.keyboardShortcut(.downArrow, modifiers: [])
                    Button("") { isPresented = false }.keyboardShortcut(.cancelAction)
                }
                .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }
        }
        .onChange(of: query) { _ in highlighted = 0 }
        .onAppear { query = ""; highlighted = 0; typing = true }
    }

    private func row(_ e: Entry, lit: Bool) -> some View {
        Button { run(e) } label: {
            HStack(spacing: 10) {
                Text(e.title).font(.system(size: 15)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer(minLength: 8)
                if !e.keys.isEmpty {
                    Text(e.keys).font(Hardware.readout(12)).foregroundStyle(Hardware.textSecondary).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, 10).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(lit ? Hardware.accent.opacity(0.18) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(e.keys.isEmpty ? e.title : "\(e.title), \(e.keys)")
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    /// The palette closes first, then the command runs (so a window it opens isn't under the card).
    private func run(_ e: Entry) {
        typing = false
        isPresented = false
        DispatchQueue.main.async { e.run() }
    }
}
