// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Built-in stock plug-in: ported from MS26. Renamed types: see Stock/MS26/PORT_NOTES.md.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - PATCH MEMORY panel
//
// Opens when you tap the red preset display. It covers the knobs but leaves the top bar and the
// keyboard visible, so you can play every preset while you browse.
//
//   left    BANKS: favorites, the two factory banks, then your own banks (USER + any you made
//           or imported). INIT starts a blank patch. IMPORT reads .ms26preset / .ms26bank files.
//   middle  search, category filter, and the presets. Tap one to load it. Long-press for more.
//   right   the selected preset: info, ★, SAVE, SAVE AS, EDIT INFO, COPY, EXPORT, DELETE.
//
// The panel is laid out in the faceplate's 1536-point design space (1536 × 630) and scaled with
// the rest of the synth, so sizes here are design points, not screen points.

struct PatchMemoryPanel: View {
    @ObservedObject var store: PresetStore
    @ObservedObject var history: MS26UndoHistory
    /// Bank to show first (for example the bank an imported file went into).
    var initialBank: String?
    let onClose: () -> Void

    static let favoritesKey = "★ FAVORITES"

    @State private var bank = MS26Banks.analog
    @State private var category: String?
    @State private var search = ""
    @State private var selectedID: UUID?
    @State private var editor: PresetEditorRequest?
    @State private var importing = false
    @State private var shareFile: ShareableFile?
    @State private var deleteCandidate: MS26Preset?
    @AppStorage("MS26.AuthorName.v1") private var authorName = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            line
            ZStack {
                HStack(spacing: 0) {
                    bankColumn
                        .frame(width: MemoryPanelMetrics.sideWidth)
                    Rectangle().fill(MS26Palette.line).frame(width: 1)
                    presetColumn
                    Rectangle().fill(MS26Palette.line).frame(width: 1)
                    detailColumn
                        .frame(width: MemoryPanelMetrics.detailWidth)
                }
                // SAVE AS NEW / EDIT INFO opens right here, inside the panel (no pop-up window).
                if let request = editor {
                    PresetSaveForm(request: request, banks: store.userBanks, defaultAuthor: authorName,
                                   suggestedName: store.suggestedName(),
                                   suggestedCategory: store.currentPreset?.category ?? "OTHER",
                                   onCancel: { editor = nil },
                                   onSave: { info in finishEditing(request, info) })
                        .transition(.opacity)
                }
            }
        }
        .background(MemoryPanelMetrics.background)
        .overlay(Rectangle().stroke(MS26Palette.memoryRed.opacity(0.55), lineWidth: 1.5))
        .preferredColorScheme(.dark)
        .onAppear(perform: showCurrentPreset)
        .sheet(item: $shareFile) { file in
            MS26ShareSheet(url: file.url)
        }
        .fileImporter(
            isPresented: $importing,
            allowedContentTypes: [MS26PresetFile.presetType, MS26PresetFile.bankType, .json],
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result else { return }
            var lastBank: String?
            for url in urls {
                if let imported = store.importFile(at: url) { lastBank = imported }
            }
            if let lastBank {
                bank = lastBank
                category = nil
            }
        }
    }

    // MARK: Header

    private var header: some View {
        MemoryPanelHeader(
            title: "PATCH MEMORY",
            status: store.lastAction,
            warning: history.isEdited ? "● EDITED — SAVE TO KEEP" : nil,
            onClose: onClose
        )
    }

    private var line: some View {
        Rectangle().fill(MS26Palette.line).frame(height: 1)
    }

    // MARK: Left: banks

    private var bankColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    MemorySectionLabel("FACTORY")
                    bankRow(Self.favoritesKey, count: store.favoritePresets.count, icon: "star.fill")
                    ForEach(MS26Banks.factory, id: \.self) { name in
                        bankRow(name, count: store.presets(inBank: name).count, icon: "lock.fill")
                    }
                    MemorySectionLabel("YOUR BANKS")
                    ForEach(store.userBanks, id: \.self) { name in
                        bankRow(name, count: store.presets(inBank: name).count, icon: "folder.fill")
                    }
                }
                .padding(12)
            }
            Spacer(minLength: 0)
            VStack(spacing: 8) {
                MSMemoryButton(title: "INIT PATCH", systemImage: "circle.dashed") {
                    store.loadInit()
                    selectedID = nil
                }
                MSMemoryButton(title: "IMPORT", systemImage: "square.and.arrow.down") { importing = true }
            }
            .padding(12)
        }
        .background(Color.black.opacity(0.28))
    }

    private func bankRow(_ name: String, count: Int, icon: String) -> some View {
        MemorySideRow(title: name, count: count, icon: icon, active: bank == name && search.isEmpty) {
            bank = name
            category = nil
            search = ""
        }
    }

    // MARK: Middle: search, categories, presets

    private var presetColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(MS26Palette.dim)
                TextField("SEARCH ALL PRESETS", text: $search)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .foregroundStyle(MS26Palette.text)
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(MS26Palette.dim)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Color.black.opacity(0.45))
            .overlay(Rectangle().stroke(MS26Palette.line, lineWidth: 1))
            .padding(.horizontal, 12)
            .padding(.top, 10)

            if search.isEmpty && categoriesInBank.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        categoryChip(nil, title: "ALL")
                        ForEach(categoriesInBank, id: \.self) { item in
                            categoryChip(item, title: item)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(height: 50)
            } else {
                Spacer().frame(height: 10)
            }

            ScrollViewReader { scroller in
                ScrollView {
                    if visiblePresets.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: MemoryPanelMetrics.gridColumns, spacing: 8) {
                            ForEach(Array(visiblePresets.enumerated()), id: \.element.id) { index, preset in
                                MemorySlotCell(
                                    slot: index + 1,
                                    title: preset.name,
                                    tag: (!search.isEmpty || bank == Self.favoritesKey) ? preset.bankName : preset.category,
                                    detail: preset.cordCount > 0 ? "\(preset.cordCount) CORDS" : nil,
                                    secondary: preset.isFactory ? nil : preset.author,
                                    isCurrent: store.currentPresetID == preset.id,
                                    isSelected: selectedID == preset.id,
                                    isFavorite: store.isFavorite(preset),
                                    onLoad: {
                                        selectedID = preset.id
                                        store.load(preset)
                                    },
                                    onFavorite: { store.toggleFavorite(preset) }
                                )
                                .id(preset.id)
                                .dawContextMenu { contextActions(for: preset) }
                            }
                        }
                        .padding(12)
                    }
                }
                .onAppear {
                    if let id = store.currentPresetID { scroller.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private func categoryChip(_ value: String?, title: String) -> some View {
        let active = category == value
        return Button { category = value } label: {
            Text(title)
                .font(.system(size: 14, weight: .black, design: .monospaced))
                .lineLimit(1)
                .foregroundStyle(active ? Color.black : MS26Palette.dim)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(active ? MS26Palette.cream : Color.black.opacity(0.3))
                .overlay(Rectangle().stroke(MS26Palette.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            MatrixDisplayText(text: "EMPTY", pixelSize: 4, spacing: 1.2, color: MS26Palette.memoryRed)
                .frame(width: 160)
            Text(emptyMessage)
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(MS26Palette.dim)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 70)
    }

    private var emptyMessage: String {
        if !search.isEmpty { return "NOTHING MATCHES \"\(search.uppercased())\"" }
        if bank == Self.favoritesKey { return "TAP ★ ON ANY PRESET TO ADD IT HERE" }
        return "DIAL IN A SOUND, THEN PRESS SAVE AS NEW"
    }

    @ViewBuilder
    private func contextActions(for preset: MS26Preset) -> some View {
        Button { store.toggleFavorite(preset) } label: {
            Label(store.isFavorite(preset) ? "Remove favorite" : "Favorite", systemImage: "star")
        }
        Button { selectedID = store.duplicate(preset).id } label: {
            Label("Copy to USER", systemImage: "plus.square.on.square")
        }
        Button { share(store.exportPreset(preset)) } label: {
            Label("Export preset file", systemImage: "square.and.arrow.up")
        }
        if !preset.isFactory {
            Button { editor = PresetEditorRequest(mode: .editInfo(preset)) } label: {
                Label("Edit info", systemImage: "pencil")
            }
            Button(role: .destructive) { deleteCandidate = preset } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    // MARK: Right: the selected preset

    private var detailColumn: some View {
        let preset = selectedPreset
        return VStack(alignment: .leading, spacing: 12) {
            MatrixDisplayText(text: preset?.name ?? store.currentPresetName, pixelSize: 3.2, spacing: 1.0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)

            if let preset {
                infoLine("BANK", preset.bankName + "  ›  " + preset.category)
                infoLine("BY", preset.author ?? (preset.isFactory ? "MS26 FACTORY" : "—"))
                infoLine("CORDS", "\(preset.cordCount)")
                infoLine("ROUTER", MS26RouterPreset.matching(preset.cables ?? []).map { $0.title }
                         ?? (preset.cordCount == 0 ? "—" : "CUSTOM"))
                if let notes = preset.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(MS26Palette.text.opacity(0.85))
                        .lineLimit(4)
                }
            } else {
                Text("Unsaved patch. Press SAVE AS NEW to keep it.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(MS26Palette.dim)
            }

            Spacer(minLength: 4)

            if let preset {
                MSMemoryButton(title: store.isFavorite(preset) ? "★ FAVORITE" : "☆ ADD FAVORITE",
                             highlighted: store.isFavorite(preset)) {
                    store.toggleFavorite(preset)
                }
            }

            HStack(spacing: 8) {
                // SAVE overwrites the selected user preset with what is on the panel now.
                MSMemoryButton(title: "SAVE", systemImage: "square.and.arrow.down.fill",
                             enabled: canOverwrite, highlighted: canOverwrite && history.isEdited) {
                    if let preset { store.overwrite(preset) }
                }
                MSMemoryButton(title: "SAVE AS NEW", systemImage: "plus") {
                    editor = PresetEditorRequest(mode: .saveNew)
                }
            }

            if let preset {
                HStack(spacing: 8) {
                    MSMemoryButton(title: "EDIT INFO", systemImage: "pencil", enabled: !preset.isFactory) {
                        editor = PresetEditorRequest(mode: .editInfo(preset))
                    }
                    MSMemoryButton(title: "COPY", systemImage: "plus.square.on.square") {
                        selectedID = store.duplicate(preset).id
                    }
                }
                HStack(spacing: 8) {
                    MSMemoryButton(title: "EXPORT", systemImage: "square.and.arrow.up") {
                        share(store.exportPreset(preset))
                    }
                    MSMemoryButton(title: "EXPORT BANK", systemImage: "shippingbox") {
                        share(store.exportBank(preset.bankName))
                    }
                }
                if deleteCandidate?.id == preset.id {
                    // Asked right here instead of in a pop-up.
                    Text("DELETE \"\(preset.name.uppercased())\"? THIS CAN'T BE UNDONE.")
                        .font(.system(size: 14, weight: .black, design: .monospaced))
                        .foregroundStyle(MS26Palette.memoryRed)
                        .lineLimit(2)
                    HStack(spacing: 8) {
                        MSMemoryButton(title: "KEEP IT") { deleteCandidate = nil }
                        MSMemoryButton(title: "DELETE", systemImage: "trash", highlighted: true, destructive: true) {
                            store.delete(preset)
                            if selectedID == preset.id { selectedID = nil }
                            deleteCandidate = nil
                        }
                    }
                } else {
                    MSMemoryButton(title: "DELETE", systemImage: "trash", enabled: !preset.isFactory, destructive: true) {
                        deleteCandidate = preset
                    }
                }
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.black.opacity(0.22))
    }

    private func infoLine(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 13, weight: .black, design: .monospaced))
                .foregroundStyle(MS26Palette.dim)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(MS26Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    // MARK: Data for the views

    private var categoriesInBank: [String] {
        bank == Self.favoritesKey ? [] : store.categories(inBank: bank)
    }

    private var visiblePresets: [MS26Preset] {
        if !search.isEmpty {
            let query = search.uppercased()
            return store.allPresets.filter {
                $0.name.uppercased().contains(query)
                    || $0.category.contains(query)
                    || ($0.author?.uppercased().contains(query) ?? false)
                    || $0.bankName.contains(query)
            }
        }
        let list = bank == Self.favoritesKey ? store.favoritePresets : store.presets(inBank: bank)
        guard let category else { return list }
        return list.filter { $0.category == category }
    }

    /// The preset shown on the right: the one tapped last, else the one loaded.
    private var selectedPreset: MS26Preset? {
        if let selectedID, let preset = store.preset(withID: selectedID) { return preset }
        return store.currentPreset
    }

    /// SAVE works on your own presets, and only on the one that is loaded (so you can't
    /// accidentally write the panel over a different preset you just tapped in the list).
    private var canOverwrite: Bool {
        guard let preset = selectedPreset else { return false }
        return !preset.isFactory && preset.id == store.currentPresetID
    }

    /// SAVE in the save form: store a new preset, or update the info of an existing one.
    private func finishEditing(_ request: PresetEditorRequest, _ info: MSPresetInfo) {
        if !info.author.trimmingCharacters(in: .whitespaces).isEmpty { authorName = info.author }
        switch request.mode {
        case .saveNew:
            if let saved = store.saveNew(name: info.name, category: info.category, bank: info.bank,
                                         author: info.author, notes: info.notes) {
                bank = saved.bankName
                category = nil
                search = ""
                selectedID = saved.id
            }
        case .editInfo(let preset):
            store.updateInfo(preset, name: info.name, category: info.category, bank: info.bank,
                             author: info.author, notes: info.notes)
            bank = PresetStore.cleanBank(info.bank)
            category = nil
        }
        editor = nil
    }

    private func showCurrentPreset() {
        if let initialBank {
            bank = initialBank
            return
        }
        guard let current = store.currentPreset else { return }
        bank = current.bankName
        category = nil
        selectedID = current.id
    }

    private func share(_ url: URL?) {
        guard let url else { return }
        shareFile = ShareableFile(url: url)
    }
}

// MARK: - SAVE AS / EDIT INFO form

struct PresetEditorRequest: Identifiable {
    enum Mode {
        case saveNew
        case editInfo(MS26Preset)
    }
    let id = UUID()
    let mode: Mode
}

struct MSPresetInfo {
    var name: String
    var category: String
    var bank: String
    var author: String
    var notes: String
}

/// SAVE AS NEW / EDIT INFO, drawn inside PATCH MEMORY in the same style.
/// Every choice is a button (no Apple menus), and the name field gets the keyboard right away.
private struct PresetSaveForm: View {
    let request: PresetEditorRequest
    let banks: [String]
    let defaultAuthor: String
    /// Filled in for you, so SAVE works straight away even without typing.
    let suggestedName: String
    let suggestedCategory: String
    let onCancel: () -> Void
    let onSave: (MSPresetInfo) -> Void

    private enum Field: Hashable { case name, newBank, author, notes }
    @FocusState private var focus: Field?
    @State private var name = ""
    @State private var category = "OTHER"
    @State private var bank = MS26Banks.user
    @State private var makingNewBank = false
    @State private var newBank = ""
    @State private var author = ""
    @State private var notes = ""

    private var isEditing: Bool {
        if case .editInfo = request.mode { return true }
        return false
    }

    private var chosenBank: String { makingNewBank ? newBank : bank }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !(makingNewBank && newBank.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var categories: [String] {
        MS26Banks.userCategories.contains(category) ? MS26Banks.userCategories : MS26Banks.userCategories + [category]
    }

    private let chipColumns = [GridItem(.adaptive(minimum: 128, maximum: 200), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Title row with the two buttons up top, so they stay above the on-screen keyboard.
            HStack(spacing: 12) {
                Text(isEditing ? "EDIT PRESET INFO" : "SAVE AS NEW PRESET")
                    .font(.system(size: 22, weight: .black, design: .monospaced))
                    .foregroundStyle(MS26Palette.memoryRed)
                Text("Saves every knob, switch, cord and the sequencer.")
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(MS26Palette.dim)
                    .lineLimit(1)
                Spacer(minLength: 8)
                MSMemoryButton(title: "CANCEL", systemImage: "xmark", action: onCancel)
                    .frame(width: 150)
                MSMemoryButton(title: isEditing ? "SAVE INFO" : "SAVE", systemImage: "square.and.arrow.down.fill",
                             enabled: canSave, highlighted: canSave, action: save)
                    .frame(width: 170)
            }

            if AudioEngineHost.isDesignPreview {
                Text("YOU'RE IN THE SWIFT PLAYGROUNDS PREVIEW, WHICH CAN'T TAKE KEYBOARD TYPING. PRESS ▶ RUN TO TYPE A NAME, OR JUST TAP SAVE TO KEEP THE NAME BELOW.")
                    .font(.system(size: 13, weight: .black, design: .monospaced))
                    .foregroundStyle(MS26Palette.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(alignment: .top, spacing: 18) {
                // Left: the text you type.
                VStack(alignment: .leading, spacing: 12) {
                    textField("NAME", text: $name, prompt: "PATCH NAME", field: .name, big: true)
                        .onSubmit { if canSave { save() } else { focus = .author } }
                    textField("YOUR NAME", text: $author, prompt: "SOUND DESIGNER", field: .author)
                        .onSubmit { focus = .notes }
                    textField("NOTES", text: $notes, prompt: "HOW TO PLAY IT, WHAT THE WHEEL DOES…", field: .notes, multiline: true)
                }
                .frame(width: 520)

                // Right: category and bank, as buttons.
                VStack(alignment: .leading, spacing: 10) {
                    MemorySectionLabel("CATEGORY")
                    LazyVGrid(columns: chipColumns, alignment: .leading, spacing: 6) {
                        ForEach(categories, id: \.self) { item in
                            chip(item, active: category == item) { category = item }
                        }
                    }
                    MemorySectionLabel("BANK")
                    LazyVGrid(columns: chipColumns, alignment: .leading, spacing: 6) {
                        ForEach(banks, id: \.self) { item in
                            chip(item, active: !makingNewBank && bank == item) {
                                makingNewBank = false
                                bank = item
                            }
                        }
                        chip("+ NEW BANK", active: makingNewBank) {
                            makingNewBank = true
                            // The field appears first, then gets the keyboard.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { focus = .newBank }
                        }
                    }
                    if makingNewBank {
                        textField("NEW BANK NAME", text: $newBank, prompt: "FOR EXAMPLE NIGHT DRIVE VOL 1", field: .newBank)
                            .onSubmit { if canSave { save() } }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(MemoryPanelMetrics.background)
        .onAppear(perform: fillIn)
    }

    private func textField(_ label: String, text: Binding<String>, prompt: String, field: Field,
                           big: Bool = false, multiline: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 13, weight: .black, design: .monospaced))
                .foregroundStyle(MS26Palette.dim)
            Group {
                if multiline {
                    TextField(prompt, text: text, axis: .vertical)
                        .lineLimit(2...4)
                } else {
                    TextField(prompt, text: text)
                }
            }
            .textFieldStyle(.plain)
            .textInputAutocapitalization(field == .notes ? .sentences : .characters)
            .autocorrectionDisabled(field != .notes)
            .submitLabel(field == .notes ? .done : .next)
            .focused($focus, equals: field)
            .font(.system(size: big ? 26 : 18, weight: .black, design: .monospaced))
            .foregroundStyle(MS26Palette.text)
            .padding(.horizontal, 14)
            .padding(.vertical, big ? 14 : 10)
            .background(Color.black.opacity(0.6))
            .overlay(Rectangle().stroke(focus == field ? MS26Palette.memoryRed : MS26Palette.line,
                                        lineWidth: focus == field ? 2 : 1))
            .contentShape(Rectangle())
            // Tapping anywhere in the box (not just on the text) gives it the keyboard.
            .simultaneousGesture(TapGesture().onEnded { focus = field })
        }
    }

    /// Tapping a choice also puts the keyboard away, so the whole form is visible again.
    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            focus = nil
            action()
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .black, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(active ? Color.black : MS26Palette.text)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(active ? MS26Palette.memoryRed : MS26Palette.panelRaised)
                .overlay(Rectangle().stroke(active ? MS26Palette.memoryRed : MS26Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard canSave else { return }
        focus = nil
        onSave(MSPresetInfo(name: name, category: category, bank: chosenBank, author: author, notes: notes))
    }

    private func fillIn() {
        switch request.mode {
        case .saveNew:
            name = suggestedName
            if MS26Banks.userCategories.contains(suggestedCategory) { category = suggestedCategory }
            author = defaultAuthor
            bank = banks.first ?? MS26Banks.user
        case .editInfo(let preset):
            name = preset.name
            category = preset.category
            bank = banks.contains(preset.bankName) ? preset.bankName : (banks.first ?? MS26Banks.user)
            author = preset.author ?? defaultAuthor
            notes = preset.notes ?? ""
        }
        // Give the name field the keyboard once the form is on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focus = .name }
    }
}

// MARK: - Share sheet (AirDrop, Messages, Mail, Save to Files)

struct ShareableFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct MS26ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
