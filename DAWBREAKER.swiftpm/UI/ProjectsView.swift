// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - PROJECTS (open, make, rename, dub and delete projects)
//
// Left: every saved project as a tape (name, BPM · key, last edited), search and sort, ⋯ menu
// (Open, Dub, Rename, Duplicate, Delete) and NEW TAPE (a pop-up: name, template, tempo, key and
// scale, beats per bar, audio / MIDI tracks with their instruments, CREATE PROJECT). Swipe a tape
// left to show its DELETE key (swipe all the way to ask straight away); deleting always asks first.
// Right: the picked project. Tapping a tape picks it: its file is read (name, BPM, metre, key,
// tracks, length, last edited) and nothing of the song loads or plays (Model/ProjectsDeck.swift).
// OPEN PROJECT (or a double-tap) opens it in the arrangement, the only load. DUB exports its mix
// in any format (WAV, MP3, AIFF, CAF, FLAC, ALAC, AAC, M4A, MP4A, M4R, M4B) with the export options
// chosen in the same menu (bit depth, sample rate, 16-bit dither, MP3 bit rate), shared with the
// Export Mix window. Rename renames the picked project. No key plays a note here.

struct ProjectSummary: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    let name: String
    let tempo: Double
    let keyLabel: String
    let trackCount: Int
    let modified: Date?
}

/// The page measures the proposed window, not the physical device. No fixed
/// 340-point minimum can consume the detail pane on landscape iPhone.
struct ProjectDeckLayout {
    let width: CGFloat
    let height: CGFloat
    var stacked: Bool { width < 460 }
    var compactToolbar: Bool { width < 760 }
    var listWidth: CGFloat {
        stacked ? width : min(420, max(192, width * 0.34))
    }
    static let listInset: CGFloat = 12
    static let cardInset: CGFloat = 12
    static let reelWidth: CGFloat = 28
    static let cardGap: CGFloat = 10
    /// The pane owns the width. Never derive the width of a clipped row from the
    /// row's intrinsic content, which can create a self-reinforcing narrow measurement.
    var cardWidth: CGFloat { max(0, listWidth - 2 * Self.listInset) }
    var cardTextWidth: CGFloat {
        max(0, cardWidth - 2 * Self.cardInset - Self.reelWidth - Self.cardGap)
    }
    var listHeight: CGFloat {
        // Header + toolbar + footer leave a minimum scroll area for details.
        min(230, max(44, min(height * 0.30, height - 218)))
    }
    var compactDetail: Bool { stacked || width - listWidth - 1 < 480 }
}

struct ProjectsView: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var isPresented: Bool
    @EnvironmentObject var session: Session
    @ObservedObject var deck: ProjectsDeck
    /// DUB's options menu shows and changes the saved export options.
    @ObservedObject private var app = AppSettings.shared

    enum Sort: String, CaseIterable {
        case recent = "RECENT", name = "NAME", tempo = "BPM"
        var altTitle: String { self == .tempo ? "BPM" : rawValue.capitalized }
    }

    @State private var summaries: [ProjectSummary] = []
    @State private var query = ""
    @State private var sort: Sort = .recent
    @State private var loadedURL: URL? = nil
    /// Rename…: the tape being renamed while its name prompt is up (UI/ProjectRenameAlert.swift).
    @State private var renameTarget: ProjectSummary? = nil
    @State private var renaming = false
    /// New Tape: its pop-up (UI/NewTapeWindow.swift) is up; the tape it just made, scrolled into view.
    @State private var newTapeOpen = false
    @State private var revealURL: URL? = nil
    @State private var deleteTarget: ProjectSummary? = nil
    /// Swipe to delete: only the row identity and offset are state. Its width is a pure
    /// calculation of the current window, not a measurement published by its contents.
    @State private var swipedURL: URL? = nil
    @State private var swipeURL: URL? = nil
    @State private var swipeStart: CGFloat = 0
    @State private var swipeReveal: CGFloat = 0
    private static let deleteKeyWidth: CGFloat = 104
    private static let fullSwipe: CGFloat = 220
    @State private var showImporter = false
    @State private var interchangeTicket: LoadTicket?
    @State private var preparedImport: ProjectInterchangeImport.Prepared?
    @State private var showImportReport = false
    @State private var importError: String?
    @State private var committingImport = false
    private var importTypes: [UTType] {
        [.json, .folder, .zip, .midi, UTType(filenameExtension: "dawbreaker") ?? .json] +
            ProjectInterchangeImport.selectableExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
    }
    @State private var dubbedFile: DubbedFile? = nil

    private var shown: [ProjectSummary] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered = q.isEmpty ? summaries : summaries.filter { $0.name.lowercased().contains(q) }
        switch sort {
        case .recent: return filtered.sorted { ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast) }
        case .name: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .tempo: return filtered.sorted { $0.tempo < $1.tempo }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = ProjectDeckLayout(width: geometry.size.width, height: geometry.size.height)
            VStack(spacing: 0) {
                altHeader(compact: layout.compactToolbar)
                altToolbar(compact: layout.compactToolbar)
                if layout.stacked {
                    // A narrow Stage Manager/portrait window retains both list and details.
                    tapeList(layout).frame(height: layout.listHeight)
                    Rectangle().fill(DeckLook.separator).frame(height: 1)
                    altDeckPanel(compact: true)
                } else {
                    HStack(spacing: 0) {
                        tapeList(layout)
                        Rectangle().fill(DeckLook.separator).frame(width: 1)
                        altDeckPanel(compact: layout.compactDetail)
                    }
                }
            }
        }
        // No arrangement floating controls. Both columns share the workstation backdrop.
        .ignoresSafeArea(.container, edges: .bottom)
        .background(ShellBackdrop().ignoresSafeArea())
        .interactiveDismissDisabled()
        .onAppear {
            session.enterProjectsManager()
            reload()
            // Only actual saved tapes appear on this page; no phantom Untitled.
            if let first = shown.first { load(first.url) }
            else { loadedURL = nil; deck.clearSelection() }
        }
        // New Tape's pop-up, over the whole page on its own scrim.
        .overlay {
            if newTapeOpen {
                NewTapeWindow(isPresented: $newTapeOpen) { createTape($0) }
                    .transition(.modalCard)
            }
        }
        .motion(.modal, open: newTapeOpen)
        .modifier(ProjectNamePrompt(title: "Rename tape", isPresented: $renaming, current: renameTarget?.name ?? "") { rename(to: $0) })
        .confirmationDialog("Delete \(deleteTarget?.name ?? "")?", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let t = deleteTarget { delete(t) }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil; closeSwipe() }
        } message: { Text(deleteMessage) }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: importTypes) { result in
            switch result {
            case .success(let url): prepareProjectImport(url)
            case .failure: session.flash("IMPORT CANCELLED")
            }
        }
        .sheet(isPresented: $showImportReport, onDismiss: {
            preparedImport?.discard(); preparedImport = nil
        }) {
            if let prepared = preparedImport {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Import Project").font(.title2.weight(.semibold)).foregroundStyle(DeckLook.text)
                    Text("Review compatibility before creating a new tape. The source project will not be changed.")
                        .font(.subheadline).foregroundStyle(DeckLook.text)
                    ScrollView {
                        Text(prepared.summary).font(.body).foregroundStyle(DeckLook.text)
                            .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                    HStack {
                        Button { showImportReport = false } label: { DeckKeyFace { Text("Cancel") } }
                        Spacer()
                        Button {
                            // Transfer ownership of staged media to the committing worker
                            // before dismissing the report, whose cancel path deletes it.
                            preparedImport = nil
                            showImportReport = false
                            commitPreparedImport(prepared)
                        } label: { DeckKeyFace(lit: true) { Text("Create Imported Tape") } }
                    }
                    .buttonStyle(.plain)
                }
                .padding(24)
                .background(DeckLook.panel)
                .presentationDetents([.medium, .large])
            }
        }
        .alert("Project import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK", role: .cancel) { importError = nil }
        } message: { Text(importError ?? "") }
        .overlay {
            if let ticket = interchangeTicket {
                ZStack {
                    DeckLook.modalScrim.ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView().tint(DeckLook.accent)
                        Text("Importing project…").foregroundStyle(DeckLook.text).font(.headline)
                        if !committingImport && !ticket.isCancelled {
                            Button {
                                ticket.cancel(); interchangeTicket = nil
                                session.flash("IMPORT CANCELLED")
                            } label: { DeckKeyFace { Text("Cancel") } }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(24)
                    .background(RoundedRectangle(cornerRadius: 12).fill(DeckLook.panel))
                }
            }
        }
        .onDisappear {
            interchangeTicket?.cancel(); interchangeTicket = nil
            preparedImport?.discard(); preparedImport = nil
        }
        .sheet(item: $dubbedFile) { f in DubShareSheet(items: [f.url]) }
    }

    private func prepareProjectImport(_ url: URL) {
        let ticket = LoadTicket()
        interchangeTicket?.cancel(); interchangeTicket = ticket
        let store = session.store
        FileLoading.queue.async {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let result: Result<ProjectInterchangeImport.Prepared?, Error>
            do {
                guard FileLoading.makeLocal(url, ticket: ticket) == .local else {
                    throw InterchangeFailure.invalid("Could not open the selected file.")
                }
                if ProjectInterchangeImport.isNative(url) { result = .success(nil) }
                else { result = .success(try ProjectInterchangeImport.prepare(url, store: store, ticket: ticket)) }
            } catch { result = .failure(error) }
            DispatchQueue.main.async {
                guard interchangeTicket === ticket, !ticket.isCancelled else {
                    if case .success(let prepared) = result { prepared?.discard() }
                    return
                }
                interchangeTicket = nil
                switch result {
                case .success(let prepared?):
                    preparedImport = prepared; showImportReport = true
                case .success(nil):
                    // The existing native import path is unchanged, including its original
                    // security and package checks. A native project is never reinterpreted.
                    do { let imported = try store.importProject(from: url); reload(); load(imported) }
                    catch let error as ImportLimits.Refused { importError = error.reason }
                    catch { importError = error.localizedDescription }
                case .failure(let error): importError = error.localizedDescription
                }
            }
        }
    }

    private func commitPreparedImport(_ prepared: ProjectInterchangeImport.Prepared) {
        let ticket = LoadTicket()
        committingImport = true; interchangeTicket = ticket
        let store = session.store
        FileLoading.queue.async {
            let result = Result { try store.importProject(from: prepared.directory, requireAllPackageMedia: true) }
            prepared.discard()
            DispatchQueue.main.async {
                committingImport = false
                guard interchangeTicket === ticket else { return }
                interchangeTicket = nil
                switch result {
                case .success(let url):
                    query = ""; reload(); load(url); revealURL = url
                    session.flash("PROJECT IMPORTED — OPEN TAPE WHEN READY")
                case .failure(let error):
                    if let refused = error as? ImportLimits.Refused { importError = refused.reason }
                    else { importError = error.localizedDescription }
                }
            }
        }
    }

    // MARK: Tapes

    private func tapeList(_ layout: ProjectDeckLayout) -> some View {
        // Explicitly propose the pane's usable width before the ScrollView lays out
        // its contents. A swipe row cannot feed its intrinsic size back into this width.
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if shown.isEmpty {
                        Text(summaries.isEmpty ? "No saved tapes yet. Make one with NEW TAPE." : "No tape matches “\(query)”.")
                            .font(.system(size: 13)).foregroundStyle(DeckLook.textDim)
                            .multilineTextAlignment(.center).padding(16)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(shown) { s in
                        swipeRow(s, width: layout.cardWidth).id(s.url)
                    }
                }
                .frame(width: layout.cardWidth, alignment: .leading)
            }
            // A new tape is scrolled into view, whatever the sort.
            .onChange(of: revealURL) { url in
                guard let url else { return }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(url, anchor: .top) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(ProjectDeckLayout.listInset)
        .frame(width: layout.listWidth, alignment: .topLeading)
        .background(DeckLook.listColumn)
    }

    @ViewBuilder private func tapeCard(_ s: ProjectSummary) -> some View {
        altTapeCard(s)
    }

    private func tapeMenu(_ s: ProjectSummary) -> some View {
        Group {
            Button("Open") { open(s.url) }
            Menu("Dub (export audio)") { dubMenu(for: s) }
            Button("Rename…") { renameTarget = s; renaming = true }
            Button("Duplicate") { if let u = try? session.store.duplicate(s.url) { reload(); _ = u } }
            Divider()
            Button("Delete…", role: .destructive) { deleteTarget = s }
        }
    }

    // MARK: The page
    //
    // Laid out from the Projects mockup's measurements and colour roles (`DeckLook`, UI/ProjectsLook.swift):
    // header // DAWBREAKER | Projects; toolbar with Search Projects, Sort, New Tape and Import;
    // the tape column (reel mark | name, BPM | key, date; the picked tape outlined in the accent;
    // tap picks, double-tap opens, swipe left deletes, long-press for Open / Dub / Rename /
    // Duplicate / Delete); the right column with the name, BPM | metre | key, the project's facts
    // (tracks, length, last edited), then OPEN PROJECT, DUB, Rename. Nothing plays or animates,
    // and nothing is drawn over anything else.

    private func altHeader(compact: Bool) -> some View {
        HStack(spacing: compact ? 10 : 16) {
            DeckWordmark(size: compact ? 18 : 24)
            Rectangle().fill(DeckLook.separator).frame(width: 1, height: 21)
            Text("Projects").font(.system(size: compact ? 16 : 21, weight: .medium)).foregroundStyle(DeckLook.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // Only a failed save can leave an arrangement parked in memory. The user
            // may always return to it without overwriting or discarding their work.
            if !session.studioIsParked && !deck.dubbing && !deck.packing {
                Button { isPresented = false } label: {
                    Text(compact ? "Resume" : "Resume Unsaved Project")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DeckLook.accent)
                        .padding(.horizontal, 8).frame(minHeight: 44)
                }.buttonStyle(.plain)
                .accessibilityLabel("Resume unsaved project")
            }
        }
        .padding(.horizontal, compact ? 12 : 20)
        .frame(height: compact ? 42 : 48)
        .background(DeckLook.header)
    }

    private func searchBox(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(DeckLook.textDim)
            TextField(compact ? "Search" : "Search Projects", text: $query)
                .font(.system(size: 15))
                .foregroundStyle(DeckLook.text)
                .tint(DeckLook.accent)
                .accessibilityLabel("Search projects")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(DeckLook.textDim).frame(width: 28, height: 36)
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10).frame(maxWidth: compact ? .infinity : 300).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous).fill(DeckLook.field))
        .overlay(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous).strokeBorder(DeckLook.separator, lineWidth: 1).allowsHitTesting(false))
    }

    private func sortMenu(compact: Bool) -> some View {
        Menu {
            ForEach(Sort.allCases, id: \.self) { s in
                Button { sort = s } label: { MenuCheckedRowLabel(checked: sort == s) { Text(s.altTitle) } }
            }
        } label: {
            if compact {
                DeckKeyFace(width: 44, height: 44) { Image(systemName: "arrow.up.arrow.down").font(.system(size: 17, weight: .semibold)) }
            } else {
                DeckDropdownFace(text: sort.altTitle, width: 132, height: 44)
            }
        }
        .accessibilityLabel("Sort by \(sort.altTitle)")
    }

    private func newTapeKey(compact: Bool) -> some View {
        Button { newTape() } label: {
            DeckKeyFace(lit: true, width: compact ? 44 : nil, height: 44) {
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 17, weight: .semibold))
                    if !compact { Text("New Tape").font(.system(size: 15, weight: .semibold)).fixedSize() }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New tape")
        .accessibilityHint("Name, tempo, key, time signature and tracks, then Create Project")
    }

    private func importKey(compact: Bool) -> some View {
        Button { showImporter = true } label: {
            DeckKeyFace(width: compact ? 44 : nil, height: 44) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.down").font(.system(size: 17, weight: .medium))
                    if !compact { Text("Import").font(.system(size: 15, weight: .medium)).fixedSize() }
                }
            }
        }.buttonStyle(.plain).accessibilityLabel("Import a project")
    }

    private func altToolbar(compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 12) {
            searchBox(compact: compact)
            sortMenu(compact: compact)
            if !compact { Spacer(minLength: 0) }
            newTapeKey(compact: compact)
            importKey(compact: compact)
        }
        .padding(.horizontal, compact ? 12 : 20).padding(.vertical, 8)
        .background(DeckLook.toolbar)
        .overlay(alignment: .bottom) { Rectangle().fill(DeckLook.separator).frame(height: 1) }
    }

    private func altDate(_ d: Date?) -> String {
        guard let d else { return "—" }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: d)
    }

    /// A tape card's second line: BPM | key, and the date it was last edited.
    private func tapeDetails(_ s: ProjectSummary) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(Int(s.tempo.rounded())) BPM  ·  \(s.keyLabel)")
                .fixedSize(horizontal: false, vertical: true)
            Text(altDate(s.modified))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(DeckLook.textDim)
        .accessibilityElement(children: .combine)
    }

    private func altTapeCard(_ s: ProjectSummary) -> some View {
        let selected = loadedURL?.standardizedFileURL == s.url.standardizedFileURL
        let shape = RoundedRectangle(cornerRadius: AltShell.corner + 2, style: .continuous)
        return HStack(spacing: ProjectDeckLayout.cardGap) {
            AltReelGlyph(color: selected ? DeckLook.accent : DeckLook.textDim)
                .frame(width: ProjectDeckLayout.reelWidth, height: ProjectDeckLayout.reelWidth)
            VStack(alignment: .leading, spacing: 4) {
                Text(s.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(DeckLook.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                tapeDetails(s)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, ProjectDeckLayout.cardInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
        .background {
            if ShellTheme.isCrayon { CrayonPlate(shape: shape, fill: selected ? DeckLook.selectedCard : DeckLook.raised, wax: selected) }
            else { shape.fill(selected ? DeckLook.selectedCard : DeckLook.raised) }
        }
        .overlay(shape.strokeBorder(selected ? DeckLook.accent : DeckLook.divider, lineWidth: selected ? 1.5 : 1).allowsHitTesting(false))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { closeSwipe(); open(s.url) }
        .onTapGesture {
            if swipedURL != nil { closeSwipe(); return }
            load(s.url)
        }
        .dawContextMenu { tapeMenu(s) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Open") { open(s.url) }
    }

    private func altDeckPanel(compact: Bool) -> some View {
        let inset: CGFloat = compact ? 12 : 22
        return VStack(alignment: .leading, spacing: 0) {
            GeometryReader { viewport in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: compact ? 12 : 20) {
                        if let deckSong = deck.song {
                            HStack(alignment: .top, spacing: compact ? 10 : 18) {
                                AltReelGlyph(color: DeckLook.accent)
                                    .frame(width: compact ? 34 : 52, height: compact ? 34 : 52)
                                    .frame(width: compact ? 44 : 68, height: compact ? 44 : 68)
                                    .background(RoundedRectangle(cornerRadius: 12).fill(DeckLook.raised))
                                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DeckLook.divider, lineWidth: 1))
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(deckSong.name)
                                        .font(.system(size: compact ? 22 : 30, weight: .semibold))
                                        .foregroundStyle(DeckLook.text)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .accessibilityAddTraits(.isHeader)
                                    Text("\(Int(deckSong.tempo.rounded())) BPM  ·  \(deckSong.timeSignature.beatsPerBar)/\(deckSong.timeSignature.beatUnit)  ·  \(AltShell.keyName(deckSong.key))")
                                        .font(.system(size: compact ? 13 : 15, weight: .medium))
                                        .foregroundStyle(DeckLook.textDim)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            projectFacts(deckSong, compact: compact)
                            if let preview = deck.arrangementPreview, preview.projectID == deckSong.id {
                                ProjectArrangementPreviewView(preview: preview)
                                    .frame(height: ProjectArrangementPreviewLayout.height(in: viewport.size.height, compact: compact))
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("No tape selected").font(.system(size: compact ? 20 : 28, weight: .semibold))
                                    .foregroundStyle(DeckLook.text)
                                Text("Select a saved tape or create a new project.")
                                    .font(.system(size: 14)).foregroundStyle(DeckLook.textDim)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !session.studioIsParked && !deck.dubbing, let failure = session.lastSaveError {
                            Text("Your unsaved project is still in memory. Resume it to save your work. \(failure)")
                                .font(.system(size: 13)).foregroundStyle(DeckLook.textDim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !statusLine.isEmpty {
                            Text(statusLine).font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(DeckLook.textDim)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel(statusLine)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(inset)
                }
            }
            // The primary action is reachable even with a long title or a short
            // window. The facts above scroll rather than forcing a fixed height.
            altDeckActions(compact: compact)
                .padding(.horizontal, inset)
                .padding(.top, 8).padding(.bottom, 18)
                .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The picked project at a glance, all from its file: tracks, length, last edited.
    private func projectFacts(_ deckSong: Project, compact: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let edited = summaries.first { $0.url.standardizedFileURL == loadedURL?.standardizedFileURL }?.modified
        let length = Session.renderSeconds(of: deckSong).map { Self.length($0 - SongEnd.exportTailSeconds) } ?? "Empty"
        return Group {
            if compact {
                VStack(spacing: 10) {
                    compactFact("Tracks", "\(deckSong.tracks.count)")
                    Rectangle().fill(DeckLook.separator).frame(height: 1)
                    compactFact("Length", length)
                    Rectangle().fill(DeckLook.separator).frame(height: 1)
                    compactFact("Last Edited", altDate(edited))
                }.padding(10)
            } else {
                HStack(spacing: 0) {
                    fact("TRACKS", "\(deckSong.tracks.count)")
                    Rectangle().fill(DeckLook.separator).frame(width: 1, height: 44)
                    fact("LENGTH", length)
                    Rectangle().fill(DeckLook.separator).frame(width: 1, height: 44)
                    fact("LAST EDITED", altDate(edited))
                }.frame(minHeight: 88)
            }
        }
        .frame(maxWidth: .infinity)
        .background(shape.fill(DeckLook.raised))
        .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
    }

    private func compactFact(_ caption: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(caption).font(.system(size: 12, weight: .medium)).foregroundStyle(DeckLook.textDim)
            Spacer(minLength: 4)
            Text(value).font(.system(size: 14, weight: .medium, design: .monospaced))
                .foregroundStyle(DeckLook.text).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func fact(_ caption: String, _ value: String) -> some View {
        VStack(spacing: 6) {
            Text(caption).font(.system(size: 13, weight: .semibold)).kerning(0.6).foregroundStyle(DeckLook.textDim)
            Text(value).font(.system(size: 22, weight: .medium, design: .monospaced)).foregroundStyle(DeckLook.text)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Minutes : seconds.
    static func length(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func altDeckActions(compact: Bool) -> some View {
        let openButtonShape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        return HStack(spacing: compact ? 8 : 12) {
            Button { if let loadedURL { open(loadedURL) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.right.circle").font(.system(size: 16, weight: .medium))
                    Text(compact ? "Open" : "OPEN PROJECT").font(.system(size: 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(DeckLook.accentInk)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(openButtonShape.fill(DeckLook.accent))
                .contentShape(openButtonShape)
            }
            .buttonStyle(.plain)
            .disabled(deck.song == nil || loadedURL == nil)
            .accessibilityLabel("Open project")
            Menu { dubMenu(for: nil) } label: {
                DeckKeyFace(width: compact ? 44 : nil, height: 44) {
                    HStack(spacing: 6) {
                        Image(systemName: deck.dubbing ? "hourglass" : "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                        if !compact { Text("Dub").font(.system(size: 15, weight: .medium)).fixedSize() }
                    }
                }
            }
            .disabled(deck.song == nil || deck.dubbing)
            .accessibilityLabel("Dub, export audio")
            Button {
                if let s = summaries.first(where: { $0.url.standardizedFileURL == loadedURL?.standardizedFileURL }) {
                    renameTarget = s; renaming = true
                }
            } label: {
                DeckKeyFace(width: compact ? 44 : nil, height: 44) {
                    HStack(spacing: 8) {
                        Image(systemName: "pencil").font(.system(size: 16, weight: .medium))
                        if !compact { Text("Rename").font(.system(size: 15, weight: .medium)).fixedSize() }
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(loadedURL == nil)
            .accessibilityLabel("Rename this tape")
        }
    }

    // MARK: Swipe to delete

    /// Clip the card and its DELETE key to one explicitly sized row. A drag offsets
    /// the pair without re-proposing the row's width, so the delete key enters from
    /// the right and the card's full title stays laid out under the finger.
    private func swipeRow(_ s: ProjectSummary, width: CGFloat) -> some View {
        let requested = swipeURL == s.url ? swipeReveal : (swipedURL == s.url ? Self.deleteKeyWidth : 0)
        let reveal = min(width, max(0, requested))
        return HStack(spacing: 8) {
            tapeCard(s).frame(width: width)
            deleteKey(s, armed: reveal >= fullSwipeThreshold(width))
                .frame(width: max(Self.deleteKeyWidth - 8, reveal - 8))
                .allowsHitTesting(reveal >= 44)
                .accessibilityHidden(reveal < 44)
        }
        .fixedSize(horizontal: true, vertical: false)
        .offset(x: -reveal)
        .frame(width: width, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(swipe(s, width: width))
    }

    private func fullSwipeThreshold(_ width: CGFloat) -> CGFloat {
        min(Self.fullSwipe, max(Self.deleteKeyWidth, width - 24))
    }

    private func deleteKey(_ s: ProjectSummary, armed: Bool) -> some View {
        Button { deleteTarget = s } label: {
            VStack(spacing: 6) {
                Image(systemName: "trash").font(.system(size: 24, weight: .semibold))
                Text("DELETE").font(.system(size: 13, weight: .bold)).kerning(1)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 6).fill(armed ? Hardware.ledRed : Hardware.ledRed.opacity(0.8)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Delete \(s.name)")
    }

    /// Horizontal drags only (a mostly vertical drag is left to the list's scrolling).
    private func swipe(_ s: ProjectSummary, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { v in
                guard pressGate.admit(v.startLocation) else { return }
                let dx = v.translation.width, dy = v.translation.height
                if swipeURL != s.url {
                    guard abs(dx) > abs(dy) * 1.5 else { return }
                    swipeStart = swipedURL == s.url ? Self.deleteKeyWidth : 0
                    if swipedURL != s.url { swipedURL = nil }
                    swipeURL = s.url
                }
                swipeReveal = min(max(0, swipeStart - dx), width)
            }
            .onEnded { pressStep in
                guard pressGate.end(pressStep.startLocation) else { return }
                guard swipeURL == s.url else { return }
                let reveal = swipeReveal
                withAnimation(.easeOut(duration: 0.18)) {
                    swipeURL = nil
                    swipedURL = reveal > Self.deleteKeyWidth / 2 ? s.url : nil
                }
                if reveal >= fullSwipeThreshold(width) { deleteTarget = s }   // all the way: ask now
            }
    }

    private func closeSwipe() {
        guard swipedURL != nil || swipeURL != nil else { return }
        withAnimation(.easeOut(duration: 0.18)) { swipedURL = nil; swipeURL = nil }
    }

    private var deleteMessage: String {
        guard deleteTarget != nil else { return "" }
        return "The project file and its autosave are removed from this iPad. This can't be undone. Audio takes stay in the Audio folder."
    }

    // MARK: Status

    /// The page's latest note (dub done, empty song…), or DUBBING… while a dub renders.
    private var statusLine: String {
        if let m = deck.message { return m }
        if deck.packing { return "PACKING PROJECT…" }
        return deck.dubbing ? "DUBBING…" : ""
    }

    // MARK: Dubbing

    /// Every format, each with what it will write; then the options every format shares (the
    /// Export Mix window's saved bit depth, sample rate, 16-bit dither and MP3 bit rate).
    @ViewBuilder private func dubMenu(for target: ProjectSummary?) -> some View {
        let options = app.exportOptions
        let rate = session.engine.sampleRate
        Section("Project") {
            Button("Export Project Package…") {
                if let target { load(target.url) }
                deck.exportPackage(target?.url) { url in
                    if let url { dubbedFile = DubbedFile(url: url) }
                }
            }.disabled(deck.packing)
        }
        Section("Export the mix as") {
            ForEach(DubFormat.allCases) { f in dubButton(f, options: options, rate: rate, target: target) }
        }
        Section("Options") {
            Menu("Bit Depth — \(options.bitDepth.label)") {
                ForEach(ExportBitDepth.allCases) { d in
                    Button { setExport { $0.bitDepth = d } } label: { MenuCheckedRowLabel(checked: options.bitDepth == d) { Text(d.label) } }
                }
            }
            Menu("Sample Rate — \(options.sampleRate.label(projectRate: rate))") {
                ForEach(ExportSampleRate.allCases) { r in
                    Button { setExport { $0.sampleRate = r } } label: { MenuCheckedRowLabel(checked: options.sampleRate == r) { Text(r.label(projectRate: rate)) } }
                }
            }
            Button { setExport { $0.dither.toggle() } } label: {
                MenuCheckedRowLabel(checked: options.dither) { Text("Dither 16-bit") }
            }
            Menu("MP3 Bit Rate — \(options.mp3Bitrate) kbps") {
                ForEach(MP3Encoder.bitrates, id: \.self) { b in
                    Button { setExport { $0.mp3Bitrate = b } } label: { MenuCheckedRowLabel(checked: options.mp3Bitrate == b) { Text("\(b) kbps") } }
                }
            }
        }
    }

    /// Changes the saved export options (the same ones the Export Mix window shows).
    private func setExport(_ change: (inout ExportOptions) -> Void) {
        var o = app.exportOptions
        change(&o)
        app.exportOptions = o
    }

    private func dubButton(_ f: DubFormat, options: ExportOptions, rate: Double, target: ProjectSummary?) -> some View {
        Button {
            if let target { load(target.url) }
            deck.dub(f, target: target?.url) { url in
                if let url { dubbedFile = DubbedFile(url: url) }
            }
        } label: {
            Text("\(f.label) — \(f.detail(options, projectRate: rate))")
        }
    }

    // MARK: Actions

    private func reload() {
        summaries = session.store.listProjects().compactMap { url in
            guard let preview = deck.tapePreview(url) else { return nil }
            let p = preview.project
            return ProjectSummary(url: url, name: p.name, tempo: p.tempo, keyLabel: p.key.label,
                                  trackCount: p.tracks.count, modified: session.store.modifiedDate(url))
        }
    }

    /// Tapping a tape: it is picked, read from its file; nothing of it loads or plays.
    private func load(_ url: URL) {
        deck.select(url)
        loadedURL = deck.projectURL
    }

    /// Open / double-tap: that song in the arrangement, the only place it loads (waits for a
    /// dub still rendering).
    private func open(_ url: URL) {
        guard !deck.packing else { deck.say("WAIT FOR THE PROJECT PACKAGE TO FINISH"); return }
        load(url)
        // Allow explicit Open to reach the version-recovery path even if the primary
        // became unreadable after the tape list was populated.
        deck.openSong(url) { isPresented = false }
    }

    /// New Tape: the pop-up asks for the name, template, tempo, key, metre and tracks.
    private func newTape() {
        newTapeOpen = true
    }

    /// Synchronous success/failure is passed straight back to the New Tape form.
    /// Keep the form and its values on disk errors; only successful creation enters Studio.
    private func createTape(_ plan: NewProjectPlan) -> String? {
        guard !deck.dubbing, !deck.packing else { return "Wait for the export to finish." }
        if let problem = session.createProject(plan) { return problem }
        query = ""
        reload()
        let url = session.store.url(for: session.project)
        load(url)
        revealURL = url
        newTapeOpen = false
        isPresented = false
        return nil
    }

    /// Deleting a tape updates the saved list and selection only. No automatic open
    /// or replacement tape. Wait until any internal mix render has finished.
    private func delete(_ t: ProjectSummary) {
        swipedURL = nil
        swipeURL = nil
        deck.whenIdle(note: "DELETING AFTER THE DUB") {
            guard !deck.packing else { deck.say("WAIT FOR THE PROJECT PACKAGE TO FINISH"); return }
            guard session.deleteProject(at: t.url) else { deck.say("PROJECT COULD NOT BE DELETED"); return }
            reload()
            if loadedURL?.standardizedFileURL == t.url.standardizedFileURL {
                if let first = shown.first { load(first.url) }
                else { loadedURL = nil; deck.clearSelection() }
            }
            session.flash("DELETED \(t.name.uppercased())")
        }
    }

    /// Rename… on a tape: the same name rule as the project menu's Rename… (no empty name, no
    /// other project's name). The open song goes through `renameOpenProject` (one undo step);
    /// another tape is renamed in its file. Returns what is wrong with the name, or nil.
    private func rename(to typed: String) -> String? {
        guard let t = renameTarget else { return nil }
        guard !deck.dubbing else { return "Wait for the export to finish." }
        if let problem = renameTape(t, to: typed) { return problem }
        renameTarget = nil
        return nil
    }

    /// Renames tape `t` (the open song through `renameOpenProject`, one undo step; another in
    /// its file), keeps the deck's pick on it and lists it again. Returns what is wrong instead.
    private func renameTape(_ t: ProjectSummary, to typed: String) -> String? {
        let isOpen = session.isCurrentSavedTape(t.url)
        if isOpen {
            if let problem = session.renameOpenProject(to: typed) { return problem }
        } else {
            let name = ProjectRename.cleaned(typed)
            if let problem = ProjectRename.problem(name, current: t.name, takenStems: session.store.projectStems()) { return problem }
            guard name != t.name else { return nil }
            do { _ = try session.store.rename(t.url, to: name) }
            catch { return "That project could not be renamed: \(error.localizedDescription)" }
        }
        let renamed = session.store.url(forName: ProjectRename.cleaned(typed))
        if loadedURL?.standardizedFileURL == t.url.standardizedFileURL { loadedURL = renamed }
        deck.renamed(from: t.url, to: renamed, name: ProjectRename.cleaned(typed))
        reload()
        return nil
    }

}

struct DubbedFile: Identifiable { let url: URL; var id: URL { url } }

/// Share sheet for a dubbed file (Files, AirDrop, Mail…).
struct DubShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
