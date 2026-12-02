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
    /// Swipe to delete: the tape showing its DELETE key, the one under the finger and how far
    /// it is pulled, and the width of a card (the row's frame, so nothing is drawn over it).
    @State private var swipedURL: URL? = nil
    @State private var swipeURL: URL? = nil
    @State private var swipeStart: CGFloat = 0
    @State private var swipeReveal: CGFloat = 0
    @State private var cardWidth: CGFloat = 0
    private static let deleteKeyWidth: CGFloat = 104
    private static let fullSwipe: CGFloat = 220
    @State private var showImporter = false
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
        VStack(spacing: 0) {
            altHeader
            altToolbar
            GeometryReader { geo in
                // The mockup: the tape column and the deck column edge to edge, a hairline between.
                HStack(spacing: 0) {
                    tapeList.frame(width: min(520, max(340, geo.size.width * 0.36)))
                    Rectangle().fill(DeckLook.separator).frame(width: 1)
                    altDeckPanel
                }
            }
        }
        // The Projects deck stays full-bleed without the arrangement's floating
        // window buttons. OPEN PROJECT and tape double-tap remain its navigation.
        .ignoresSafeArea(.container, edges: .bottom)
        .background(DeckLook.canvas.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            session.stop()
            session.saveBeforeLeaving()
            reload()
            loadedURL = session.store.url(for: session.project)
            if let loadedURL { deck.select(loadedURL) }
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
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType(filenameExtension: "dawbreaker") ?? .json, .json, .folder]) { result in
            switch result {
            case .success(let url):
                // Brought down from iCloud off the main thread first (Model/FileLoading.swift).
                FileLoading.whenLocal([url], bookmark: nil) { ready in
                    guard let url = ready.first else { return }
                    do {
                        let imported = try session.store.importProject(from: url)
                        reload(); load(imported)
                    } catch let refused as ImportLimits.Refused {
                        session.flash(refused.reason)
                    } catch {
                        session.flash("COULDN'T READ \(url.lastPathComponent.uppercased())")
                    }
                }
            case .failure: session.flash("IMPORT CANCELLED")
            }
        }
        .sheet(item: $dubbedFile) { f in DubShareSheet(items: [f.url]) }
    }

    // MARK: Tapes

    private var tapeList: some View {
        VStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 10) {
                        if shown.isEmpty {
                            Text(summaries.isEmpty ? "No saved tapes yet. Make one with NEW TAPE." : "No tape matches “\(query)”.")
                                .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).padding(.top, 30)
                        }
                        ForEach(shown) { s in swipeRow(s) }
                    }
                }
                // A new tape is scrolled into view, whatever the sort.
                .onChange(of: revealURL) { url in
                    guard let url else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(url, anchor: .top) }
                }
            }
            // The list's own width (not its content's), so a card follows the panel on rotation.
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { cardWidth = g.size.width }
                    .onChange(of: g.size.width) { cardWidth = $0 }
            })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(12)
        .background {
            DeckLook.listColumn
        }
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

    private var altHeader: some View {
        HStack(spacing: 16) {
            DeckWordmark(size: 25)
            Rectangle().fill(DeckLook.separator).frame(width: 1, height: 26)
            Text("Projects").font(.system(size: 24, weight: .regular)).foregroundStyle(DeckLook.text)
                .accessibilityAddTraits(.isHeader)
            Spacer()
        }
        .padding(.horizontal, 20).frame(height: 51)
        .background(DeckLook.header)
    }

    private var altToolbar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium)).foregroundStyle(DeckLook.textDim)
                TextField("Search Projects", text: $query).font(.system(size: 17)).foregroundStyle(DeckLook.text)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(DeckLook.textDim).frame(width: 28, height: 28)
                    }.buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12).frame(minWidth: 170, maxWidth: 242).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous).fill(DeckLook.field))
            .overlay(RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous).strokeBorder(DeckLook.separator, lineWidth: 1).allowsHitTesting(false))
            Rectangle().fill(DeckLook.separator).frame(width: 1, height: 26)
            Text("Sort").font(.system(size: 17)).foregroundStyle(DeckLook.textDim)
            Menu {
                ForEach(Sort.allCases, id: \.self) { s in
                    Button { sort = s } label: { MenuCheckedRowLabel(checked: sort == s) { Text(s.altTitle) } }
                }
            } label: {
                DeckDropdownFace(text: sort.altTitle, width: 153, height: 38)
            }
            .accessibilityLabel("Sort by \(sort.altTitle)")
            Spacer(minLength: 8)
            Button { newTape() } label: {
                DeckKeyFace(height: 40) {
                    HStack(spacing: 10) {
                        AltReelGlyph(color: DeckLook.text).frame(width: 22, height: 22)
                        Text("New Tape").font(.system(size: 18, weight: .medium))
                    }
                    .padding(.horizontal, 6)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("New tape")
            .accessibilityHint("Name, tempo, key, time signature and tracks, then Create Project")
            Button { showImporter = true } label: {
                DeckKeyFace(height: 40) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.down").font(.system(size: 18, weight: .medium))
                        Text("Import").font(.system(size: 18, weight: .medium))
                    }
                    .padding(.horizontal, 6)
                }
            }.buttonStyle(.plain).accessibilityLabel("Import a project")
        }
        .padding(.horizontal, 20).frame(height: 74)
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
        HStack(spacing: 10) {
            Text("\(Int(s.tempo.rounded())) BPM").lineLimit(1)
            Rectangle().fill(DeckLook.textDim.opacity(0.6)).frame(width: 1, height: 15)
            Text(s.keyLabel).lineLimit(1)
            Spacer(minLength: 6)
            Text(altDate(s.modified)).lineLimit(1)
        }
        .font(.system(size: 15))
        .minimumScaleFactor(0.8)
        .foregroundStyle(DeckLook.textDim)
    }

    private func altTapeCard(_ s: ProjectSummary) -> some View {
        let selected = loadedURL?.standardizedFileURL == s.url.standardizedFileURL
        let shape = RoundedRectangle(cornerRadius: AltShell.corner + 2, style: .continuous)
        return HStack(spacing: 16) {
            AltReelGlyph(color: DeckLook.text).frame(width: 42, height: 42).padding(.leading, 8)
            Rectangle().fill(DeckLook.separator).frame(width: 1, height: 42)
            VStack(alignment: .leading, spacing: 5) {
                Text(s.name).font(.system(size: 20, weight: .semibold)).foregroundStyle(DeckLook.text).lineLimit(2).minimumScaleFactor(0.75)
                tapeDetails(s)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .frame(height: 82)
        .background(shape.fill(selected ? DeckLook.selectedCard : DeckLook.raised))
        .overlay(shape.strokeBorder(selected ? DeckLook.accent : DeckLook.divider, lineWidth: selected ? 2.5 : 1).allowsHitTesting(false))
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

    /// The picked song (read from its file, not loaded), else the open one.
    private var deckSong: Project { deck.song ?? session.project }

    private var altDeckPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(deckSong.name).font(.system(size: 30, weight: .semibold)).foregroundStyle(DeckLook.text).lineLimit(2).minimumScaleFactor(0.6)
                Spacer(minLength: 8)
                Text(statusLine).font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(DeckLook.textDim).lineLimit(1)
            }
            .padding(.horizontal, 8)
            HStack(spacing: 12) {
                Text("\(Int(deckSong.tempo.rounded())) BPM")
                Rectangle().fill(DeckLook.textDim.opacity(0.6)).frame(width: 1, height: 17)
                Text("\(deckSong.timeSignature.beatsPerBar)/\(deckSong.timeSignature.beatUnit)")
                Rectangle().fill(DeckLook.textDim.opacity(0.6)).frame(width: 1, height: 17)
                Text(AltShell.keyName(deckSong.key))
            }
            .font(.system(size: 17)).foregroundStyle(DeckLook.textDim).lineLimit(1)
            .padding(.horizontal, 8).padding(.top, 4)
            projectFacts.padding(.top, 14)
            altDeckActions.padding(.top, 24)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(DeckLook.canvas)
    }

    /// The picked project at a glance, all from its file: tracks, length, last edited.
    private var projectFacts: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let edited = summaries.first { $0.url.standardizedFileURL == loadedURL?.standardizedFileURL }?.modified
        return HStack(spacing: 0) {
            fact("TRACKS", "\(deckSong.tracks.count)")
            Rectangle().fill(DeckLook.separator).frame(width: 1, height: 44)
            fact("LENGTH", Session.renderSeconds(of: deckSong).map { Self.length($0 - SongEnd.exportTailSeconds) } ?? "Empty")
            Rectangle().fill(DeckLook.separator).frame(width: 1, height: 44)
            fact("LAST EDITED", altDate(edited))
        }
        .frame(maxWidth: .infinity).frame(height: 92)
        .background(shape.fill(LinearGradient(colors: [DeckLook.deckTop, DeckLook.deckBottom], startPoint: .top, endPoint: .bottom)))
        .overlay(shape.strokeBorder(DeckLook.divider, lineWidth: 1).allowsHitTesting(false))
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

    private var altDeckActions: some View {
        let openButtonShape = RoundedRectangle(cornerRadius: AltShell.corner, style: .continuous)
        return HStack(spacing: 20) {
            Button { if let loadedURL { open(loadedURL) } else { isPresented = false } } label: {
                Text("OPEN PROJECT").font(.system(size: 22, weight: .bold)).kerning(0.3)
                    .foregroundStyle(DeckLook.accentInk)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity).frame(height: 51)
                    .background(openButtonShape.fill(LinearGradient(colors: [DeckLook.openTop, DeckLook.openBottom], startPoint: .top, endPoint: .bottom)))
                    .contentShape(openButtonShape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open project")
            Rectangle().fill(DeckLook.separator).frame(width: 1, height: 34)
            Menu { dubMenu(for: nil) } label: {
                DeckKeyFace(width: 98, height: 51) {
                    HStack(spacing: 6) {
                        if deck.dubbing { Image(systemName: "hourglass").font(.system(size: 15, weight: .semibold)) }
                        Text("DUB").font(.system(size: 18, weight: .medium))
                    }
                }
            }
            .accessibilityLabel("Dub, export audio")
            Rectangle().fill(DeckLook.separator).frame(width: 1, height: 34)
            Button {
                if let s = summaries.first(where: { $0.url.standardizedFileURL == loadedURL?.standardizedFileURL }) {
                    renameTarget = s; renaming = true
                }
            } label: {
                DeckKeyFace(width: 140, height: 51) {
                    HStack(spacing: 10) {
                        Image(systemName: "pencil").font(.system(size: 18, weight: .medium))
                        Text("Rename").font(.system(size: 18, weight: .medium))
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(loadedURL == nil)
            .accessibilityLabel("Rename this tape")
        }
    }

    // MARK: Swipe to delete

    /// The card and its DELETE key side by side in a row as wide as the card. Swiping left moves
    /// the pair left by layout (negative leading padding), so the key comes in from the right
    /// edge beside the card, never on top of it, and the ⋯ menu still opens where it is drawn.
    @ViewBuilder private func swipeRow(_ s: ProjectSummary) -> some View {
        if cardWidth > 0 {
            let reveal = swipeURL == s.url ? swipeReveal : (swipedURL == s.url ? Self.deleteKeyWidth : 0)
            HStack(spacing: 8) {
                tapeCard(s).frame(width: cardWidth)
                deleteKey(s, armed: reveal >= Self.fullSwipe).frame(width: max(Self.deleteKeyWidth - 8, reveal - 8))
            }
            .padding(.leading, -reveal)
            .frame(width: cardWidth, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(swipe(s))
        } else {
            tapeCard(s)
        }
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
    private func swipe(_ s: ProjectSummary) -> some Gesture {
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
                swipeReveal = min(max(0, swipeStart - dx), max(Self.fullSwipe + 40, cardWidth - 60))
            }
            .onEnded { pressStep in
                guard pressGate.end(pressStep.startLocation) else { return }
                guard swipeURL == s.url else { return }
                let reveal = swipeReveal
                withAnimation(.easeOut(duration: 0.18)) {
                    swipeURL = nil
                    swipedURL = reveal > Self.deleteKeyWidth / 2 ? s.url : nil
                }
                if reveal >= Self.fullSwipe { deleteTarget = s }   // all the way: ask now
            }
    }

    private func closeSwipe() {
        guard swipedURL != nil || swipeURL != nil else { return }
        withAnimation(.easeOut(duration: 0.18)) { swipedURL = nil; swipeURL = nil }
    }

    private var deleteMessage: String {
        guard let t = deleteTarget else { return "" }
        let onDeck = loadedURL?.standardizedFileURL == t.url.standardizedFileURL
            || session.store.url(for: session.project).standardizedFileURL == t.url.standardizedFileURL
        var text = "The project file and its autosave are removed from this iPad. This can't be undone. Audio takes stay in the Audio folder."
        if onDeck {
            let others = summaries.filter { $0.url.standardizedFileURL != t.url.standardizedFileURL }
            let next = others.max { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }
            text += next.map { " It is the open project: \($0.name) opens in its place." }
                ?? " It is the open project and the last one: a new Untitled project opens in its place."
        }
        return text
    }

    // MARK: Status

    /// The page's latest note (dub done, empty song…), or DUBBING… while a dub renders.
    private var statusLine: String {
        if let m = deck.message { return m }
        return deck.dubbing ? "DUBBING…" : ""
    }

    // MARK: Dubbing

    /// Every format, each with what it will write; then the options every format shares (the
    /// Export Mix window's saved bit depth, sample rate, 16-bit dither and MP3 bit rate).
    @ViewBuilder private func dubMenu(for target: ProjectSummary?) -> some View {
        let options = app.exportOptions
        let rate = session.engine.sampleRate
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
            if let target { loadedURL = target.url }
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
            guard let p = try? session.store.load(url) else { return nil }
            return ProjectSummary(url: url, name: p.name, tempo: p.tempo, keyLabel: p.key.label,
                                  trackCount: p.tracks.count, modified: session.store.modifiedDate(url))
        }
    }

    /// Tapping a tape: it is picked, read from its file; nothing of it loads or plays.
    private func load(_ url: URL) {
        loadedURL = url
        deck.select(url)
    }

    /// Open / double-tap: that song in the arrangement, the only place it loads (waits for a
    /// dub still rendering).
    private func open(_ url: URL) {
        loadedURL = url
        deck.select(url)
        deck.openSong(url) { isPresented = false }
    }

    /// New Tape: the pop-up asks for the name, template, tempo, key, metre and tracks.
    private func newTape() {
        newTapeOpen = true
    }

    /// CREATE PROJECT: the open song is saved, the new one is made with the selected template,
    /// tempo, key/scale, time signature and tracks, then the page closes to show the new song in
    /// the arrangement. A dub still rendering finishes first.
    private func createTape(_ plan: NewProjectPlan) -> String? {
        if case .failure(let refused) = plan.resolvedName(takenStems: session.store.projectStems()) { return refused.reason }
        deck.whenIdle(note: "CREATING AFTER THE DUB") {
            if let problem = session.createProject(plan) { session.flash(problem.uppercased()); return }
            query = ""
            reload()
            let url = session.store.url(for: session.project)
            loadedURL = url
            revealURL = url
            newTapeOpen = false
            isPresented = false
        }
        return nil
    }

    /// Delete (after the confirmation). The project on the deck waits for a tape still rendering.
    private func delete(_ t: ProjectSummary) {
        swipedURL = nil
        swipeURL = nil
        let isOpen = session.store.url(for: session.project).standardizedFileURL == t.url.standardizedFileURL
        let work: () -> Void = {
            let now = session.deleteProject(at: t.url)
            reload()
            if isOpen {
                loadedURL = now
            } else if loadedURL?.standardizedFileURL == t.url.standardizedFileURL {
                loadedURL = session.store.url(for: session.project)
            }
            session.flash("DELETED \(t.name.uppercased())")
        }
        if isOpen { deck.whenIdle(note: "DELETING AFTER THE DUB", work) } else { work() }
    }

    /// Rename… on a tape: the same name rule as the project menu's Rename… (no empty name, no
    /// other project's name). The open song goes through `renameOpenProject` (one undo step);
    /// another tape is renamed in its file. Returns what is wrong with the name, or nil.
    private func rename(to typed: String) -> String? {
        guard let t = renameTarget else { return nil }
        if let problem = renameTape(t, to: typed) { return problem }
        renameTarget = nil
        return nil
    }

    /// Renames tape `t` (the open song through `renameOpenProject`, one undo step; another in
    /// its file), keeps the deck's pick on it and lists it again. Returns what is wrong instead.
    private func renameTape(_ t: ProjectSummary, to typed: String) -> String? {
        let isOpen = session.store.url(for: session.project).standardizedFileURL == t.url.standardizedFileURL
        if isOpen {
            if let problem = session.renameOpenProject(to: typed) { return problem }
        } else {
            let name = ProjectRename.cleaned(typed)
            if let problem = ProjectRename.problem(name, current: t.name, takenStems: session.store.projectStems()) { return problem }
            guard name != t.name else { return nil }
            guard (try? session.store.rename(t.url, to: name)) != nil else { return "That project could not be renamed." }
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
