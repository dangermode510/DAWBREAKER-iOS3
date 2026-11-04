// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - PROJECTS (the reel-to-reel project menu)
//
// Left: every saved project as a tape (name, BPM · key, last edited), search and sort, ⋯ menu
// (Open, Dub, Rename, Duplicate, Delete) and NEW TAPE. Right: the deck. Tapping a tape loads
// that project onto the reels: the song is rendered to a WAV tape (Model/TapeDeck.swift). PREVIEW
// (and Space / Return) plays, stops and rewinds that WAV; the L / R VU needles read its samples,
// the counter is its position, the reels turn while it plays. DUB exports the tape (WAV, AIFF,
// CAF, FLAC, ALAC, AAC, M4A, MP4A, M4R, M4B). OPEN PROJECT goes to the arrangement.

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
    @PaletteWatch() private var paletteWatch: ColorPalette
    @Binding var isPresented: Bool
    @EnvironmentObject var session: Session
    @EnvironmentObject var clock: DisplayClock
    @ObservedObject var deck: TapeDeck

    enum Sort: String, CaseIterable { case recent = "RECENT", name = "NAME", tempo = "BPM" }

    @State private var summaries: [ProjectSummary] = []
    @State private var query = ""
    @State private var sort: Sort = .recent
    @State private var loadedURL: URL? = nil
    @State private var renameTarget: ProjectSummary? = nil
    @State private var renameText = ""
    @State private var deleteTarget: ProjectSummary? = nil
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
            header
            GeometryReader { geo in
                HStack(spacing: 10) {
                    tapeList.frame(width: max(300, geo.size.width * 0.32))
                    deckPanel
                }
                .padding(10)
            }
        }
        .background(Analog.graphiteDeep.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            session.stop()
            if !session.project.tracks.isEmpty { session.save() }
            reload()
            loadedURL = session.store.url(for: session.project)
            deck.threadCurrent()
            clock.wake()
        }
        .onDisappear { deck.leave() }
        .alert("Rename tape", isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") { rename() }
            Button("Cancel", role: .cancel) { renameTarget = nil }
        }
        .confirmationDialog("Delete \(deleteTarget?.name ?? "")?", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let t = deleteTarget { session.store.delete(t.url); reload() }
                deleteTarget = nil
            }
            Button("Cancel", role: .cancel) { deleteTarget = nil }
        } message: { Text("The project file is removed from this iPad. Audio takes stay in the Audio folder.") }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType(filenameExtension: "dawbreaker") ?? .json, .json]) { result in
            if case .success(let url) = result, let imported = try? session.store.importProject(from: url) {
                reload(); load(imported)
            } else if case .failure = result { session.flash("IMPORT CANCELLED") }
        }
        .sheet(item: $dubbedFile) { f in DubShareSheet(items: [f.url]) }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            Button { isPresented = false } label: {
                Image(systemName: "chevron.left").font(.system(size: 22, weight: .semibold)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 48, height: 44).background(RoundedRectangle(cornerRadius: 4).fill(Analog.graphite))
            }.buttonStyle(.plain).accessibilityLabel("Back to the arrangement")
            Text("DAWBREAKER").font(.system(size: 24, weight: .heavy)).kerning(1).foregroundStyle(Hardware.textPrimary)
            Rectangle().fill(Hardware.textSecondary).frame(width: 1, height: 28)
            Text("PROJECTS").font(.system(size: 20, weight: .semibold)).kerning(1.5).foregroundStyle(Hardware.textPrimary)
            Spacer()
            headerKey("plus", "NEW PROJECT") { newTape() }
            headerKey("square.and.arrow.up", "IMPORT") { showImporter = true }
        }
        .padding(.horizontal, 14).frame(height: 64)
        .background(Analog.graphiteDeep)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.black).frame(height: 1) }
    }

    private func headerKey(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(title).font(.system(size: 14, weight: .semibold)).kerning(0.5)
            }
            .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 18).frame(height: 46)
            .background(RoundedRectangle(cornerRadius: 4).fill(Analog.graphite).overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.black)))
        }.buttonStyle(.plain)
    }

    // MARK: Tapes

    private var tapeList: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Hardware.textPrimary)
                    TextField("Search projects…", text: $query).foregroundStyle(Hardware.textPrimary)
                }
                .padding(.horizontal, 12).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.6)))
                Menu {
                    ForEach(Sort.allCases, id: \.self) { s in Button(s.rawValue) { sort = s } }
                } label: {
                    HStack { Text(sort.rawValue).font(.system(size: 14, weight: .semibold)); Image(systemName: "chevron.down") }
                        .foregroundStyle(Hardware.textPrimary).padding(.horizontal, 14).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.6)))
                }
            }
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 10) {
                    if shown.isEmpty {
                        Text(summaries.isEmpty ? "No saved tapes yet. Make one with NEW TAPE." : "No tape matches “\(query)”.")
                            .font(.system(size: 13)).foregroundStyle(Hardware.textSecondary).padding(.top, 30)
                    }
                    ForEach(shown) { s in tapeCard(s) }
                }
            }
            Button { newTape() } label: {
                HStack(spacing: 18) {
                    Image(systemName: "plus").font(.system(size: 26, weight: .medium))
                    Text("NEW TAPE").font(.system(size: 20, weight: .semibold)).kerning(1.5)
                }
                .foregroundStyle(Hardware.textPrimary).frame(maxWidth: .infinity).frame(height: 84)
                .background(RoundedRectangle(cornerRadius: 6).fill(Analog.graphite).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.black)))
            }.buttonStyle(.plain)
        }
        .padding(10)
        .background(GraphitePanel())
    }

    private func tapeCard(_ s: ProjectSummary) -> some View {
        let selected = loadedURL?.standardizedFileURL == s.url.standardizedFileURL
        return HStack(spacing: 10) {
            ZStack(alignment: .topLeading) {
                if let img = TapeArt.image("TapeReelFace") {
                    Image(uiImage: img).resizable().scaledToFit().frame(width: 104, height: 104)
                }
                Circle().fill(selected ? Hardware.accent : Hardware.popover).frame(width: 10, height: 10)
                    .shadow(color: selected ? .orange : .clear, radius: 4)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(s.name).font(.system(size: 18, weight: .semibold, design: .rounded)).foregroundStyle(Color(red: 0.12, green: 0.1, blue: 0.08)).lineLimit(1)
                Rectangle().fill(Color(red: 0.12, green: 0.1, blue: 0.08).opacity(0.5)).frame(height: 1)
                Text("\(Int(s.tempo.rounded())) BPM · \(s.keyLabel)").font(.system(size: 13)).foregroundStyle(Color(red: 0.2, green: 0.17, blue: 0.13))
                Text(edited(s.modified)).font(.system(size: 13)).foregroundStyle(Color(red: 0.2, green: 0.17, blue: 0.13))
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).frame(height: 104)
            .background(RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Color(red: 0.93, green: 0.88, blue: 0.76), Color(red: 0.85, green: 0.78, blue: 0.62)], startPoint: .top, endPoint: .bottom)))
            Menu {
                Button("Open") { open(s.url) }
                Menu("Dub (export audio)") { dubMenu(for: s) }
                Button("Rename…") { renameText = s.name; renameTarget = s }
                Button("Duplicate") { if let u = try? session.store.duplicate(s.url) { reload(); _ = u } }
                Divider()
                Button("Delete…", role: .destructive) { deleteTarget = s }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    .frame(width: 44, height: 44).background(RoundedRectangle(cornerRadius: 4).fill(Analog.graphite))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Hardware.accent : Color.black, lineWidth: selected ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { open(s.url) }
        .onTapGesture { load(s.url) }
    }

    // MARK: Deck

    private var deckPanel: some View {
        HStack(spacing: 0) {
            walnut
            VStack(spacing: 8) {
                ZStack {
                    if let plate = TapeArt.image("TapeDeckPlate") {
                        Image(uiImage: plate).resizable().aspectRatio(DATapeReelsUIView.artSize, contentMode: .fit)
                    }
                    TapeDeckReels(deck: deck, position: deck.position, isVisible: isPresented, label: session.project.name)
                        .aspectRatio(DATapeReelsUIView.artSize, contentMode: .fit)
                        .allowsHitTesting(false)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                labelStrip
                HStack(spacing: 8) {
                    VUMeterView(meter: deck.meter, caption: "L").frame(maxWidth: .infinity).frame(height: 110)
                    VUMeterView(meter: deck.meter, caption: "R").frame(maxWidth: .infinity).frame(height: 110)
                    tapeCounter
                }
                previewRow
            }
            .padding(10)
            .background(GraphitePanel())
            walnut
        }
    }

    private var walnut: some View {
        LinearGradient(colors: [Color(red: 0.36, green: 0.20, blue: 0.10), Color(red: 0.24, green: 0.13, blue: 0.07)], startPoint: .leading, endPoint: .trailing)
            .frame(width: 22)
            .overlay(Rectangle().strokeBorder(Color.black.opacity(0.6)))
    }

    private var labelStrip: some View {
        HStack(spacing: 16) {
            Text(session.project.name).font(.system(size: 22, weight: .bold)).foregroundStyle(Color(red: 0.1, green: 0.09, blue: 0.08)).lineLimit(1)
            Spacer()
            Rectangle().fill(Color.black.opacity(0.4)).frame(width: 1, height: 22)
            Text("\(Int(session.project.tempo.rounded())) BPM").font(.system(size: 15, weight: .semibold))
            Text(session.project.key.label).font(.system(size: 15, weight: .semibold))
            Rectangle().fill(Color.black.opacity(0.4)).frame(width: 1, height: 22)
            Text("\(session.project.tracks.count) TRACKS").font(.system(size: 15, weight: .semibold))
            Rectangle().fill(Color.black.opacity(0.4)).frame(width: 1, height: 22)
            Text(tapeStatus).font(.system(size: 13, weight: .bold, design: .monospaced)).lineLimit(1)
                .frame(minWidth: 120, alignment: .trailing)
        }
        .foregroundStyle(Color(red: 0.15, green: 0.13, blue: 0.1))
        .padding(.horizontal, 30).frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Color(red: 0.92, green: 0.89, blue: 0.80), Color(red: 0.80, green: 0.77, blue: 0.68)], startPoint: .top, endPoint: .bottom)))
    }

    /// What is on the tape, or the deck's latest note (dub done, blank tape…).
    private var tapeStatus: String {
        if let m = deck.message { return m }
        if deck.dubbing { return "DUBBING…" }
        switch deck.status {
        case .unloaded: return "NO TAPE"
        case .blank: return "BLANK TAPE"
        case .threading(let p): return "THREADING \(Int(p * 100))%"
        case .ready: return "TAPE \(TapeCounterReadout.clock(deck.position.duration, hundredths: false))"
        case .failed(let why): return why
        }
    }

    private var tapeCounter: some View {
        VStack(spacing: 8) {
            Text("TAPE COUNTER").font(.system(size: 11, weight: .semibold)).kerning(1).foregroundStyle(Hardware.textPrimary)
            HStack(spacing: 12) {
                TapeCounterReadout(position: deck.position)
                Button { deck.stop(rewind: true) } label: {
                    VStack(spacing: 4) {
                        Circle().fill(RadialGradient(colors: [Color(white: 0.6), Hardware.panel], center: .topLeading, startRadius: 1, endRadius: 18)).frame(width: 30, height: 30)
                        Text("RESET").font(.system(size: 10, weight: .bold)).foregroundStyle(Hardware.textPrimary)
                    }
                }.buttonStyle(.plain).accessibilityLabel("Reset tape counter")
            }
        }
        .padding(10).frame(height: 110)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.35)))
    }

    private var previewRow: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("PREVIEW").font(.system(size: 11, weight: .semibold)).kerning(1).foregroundStyle(Hardware.textPrimary)
                HStack(spacing: 12) {
                    deckKey("backward.fill", lit: false) { deck.rewind() }
                    deckKey("stop.fill", lit: false) { deck.stop(rewind: false) }
                    deckKey("play.fill", lit: deck.playing, tint: Analog.playGreen) { deck.togglePlay(); clock.wake() }
                }
            }
            Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 70)
            Menu { dubMenu(for: nil) } label: {
                VStack(spacing: 4) {
                    Image(systemName: deck.dubbing ? "hourglass" : "waveform.badge.plus").font(.system(size: 22))
                    Text("DUB").font(.system(size: 13, weight: .bold)).kerning(1)
                }
                .foregroundStyle(Hardware.textPrimary).frame(width: 96, height: 84)
                .background(RoundedRectangle(cornerRadius: 6).fill(Analog.graphite).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.black)))
            }
            Button { isPresented = false } label: {
                HStack(spacing: 16) {
                    Circle().fill(Hardware.amber).frame(width: 16, height: 16).shadow(color: .orange, radius: 6)
                    Text("OPEN PROJECT").font(.system(size: 26, weight: .semibold)).kerning(1.5).foregroundStyle(Hardware.amber)
                }
                .frame(maxWidth: .infinity).frame(height: 84)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.16, green: 0.12, blue: 0.06)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Hardware.amber.opacity(0.7), lineWidth: 2)))
            }.buttonStyle(.plain)
        }
    }

    private func deckKey(_ icon: String, lit: Bool, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack(alignment: .topLeading) {
                Image(systemName: icon).font(.system(size: 30, weight: .bold)).foregroundStyle(tint == .white ? .white : tint)
                    .frame(width: 96, height: 84)
                    .background(RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Hardware.popover, Hardware.surround], startPoint: .top, endPoint: .bottom)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.black))
                if tint != .white {
                    Circle().fill(lit ? Hardware.ledGreen : Hardware.popover).frame(width: 8, height: 8).padding(10)
                }
            }
        }.buttonStyle(.plain)
    }

    // MARK: Dubbing

    @ViewBuilder private func dubMenu(for target: ProjectSummary?) -> some View {
        ForEach(DubFormat.allCases) { f in
            Button {
                if let target { loadedURL = target.url }
                deck.dub(f, target: target?.url) { url in
                    if let url { dubbedFile = DubbedFile(url: url) }
                }
            } label: {
                Text("\(f.label) — \(f.detail)")
            }
            .disabled(!f.isSupported)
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

    /// Tapping a tape: that song goes onto the deck (rendered to its WAV tape).
    private func load(_ url: URL) {
        loadedURL = url
        deck.select(url)
    }

    /// Open / double-tap: that song in the arrangement (waits for a tape still rendering).
    private func open(_ url: URL) {
        loadedURL = url
        deck.select(url, thread: false) { isPresented = false }
    }

    private func newTape() {
        guard !deck.isThreading else { return }
        deck.stop(rewind: true)
        if !session.project.tracks.isEmpty { session.save() }
        session.newProject()
        var n = 1
        let existing = Set(summaries.map { $0.name.lowercased() })
        while existing.contains("untitled \(n)".lowercased()) || (n == 1 && existing.contains("untitled")) { n += 1 }
        session.renameProject(n == 1 ? "Untitled" : "Untitled \(n)")
        session.save()
        reload()
        loadedURL = session.store.url(for: session.project)
        deck.threadCurrent()
    }

    private func rename() {
        guard let t = renameTarget else { return }
        let name = renameText.trimmingCharacters(in: .whitespaces)
        renameTarget = nil
        guard !name.isEmpty, let newURL = try? session.store.rename(t.url, to: name) else { return }
        if loadedURL?.standardizedFileURL == t.url.standardizedFileURL {
            session.renameProject(name)
            loadedURL = newURL
        }
        reload()
    }

    private func edited(_ d: Date?) -> String {
        guard let d else { return "Edited —" }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: d), to: Calendar.current.startOfDay(for: Date())).day ?? 0
        switch days {
        case 0: return "Edited today"
        case 1: return "Edited yesterday"
        case 2..<7: return "Edited \(days) days ago"
        case 7..<14: return "Edited 1 week ago"
        case 14..<60: return "Edited \(days / 7) weeks ago"
        default:
            let f = DateFormatter(); f.dateStyle = .medium
            return "Edited \(f.string(from: d))"
        }
    }
}

/// The reels, watching only the tape's position (the counter's object), so they follow the
/// tape without redrawing the whole page.
private struct TapeDeckReels: View {
    @ObservedObject var deck: TapeDeck
    @ObservedObject var position: TapePosition
    let isVisible: Bool
    let label: String

    var body: some View {
        DATapeReels(transport: deck.playing ? .playing : .stopped, progress: position.progress,
                    isVisible: isVisible, label: label)
    }
}

/// The amber counter: minutes : seconds : hundredths of the tape that is playing.
struct TapeCounterReadout: View {
    @ObservedObject var position: TapePosition

    static func clock(_ seconds: Double, hundredths: Bool = true) -> String {
        let s = max(0, seconds)
        let m = Int(s) / 60, sec = Int(s) % 60, ff = Int((s - floor(s)) * 100)
        return hundredths ? String(format: "%02d:%02d:%02d", m, sec, ff) : String(format: "%d:%02d", m, sec)
    }

    var body: some View {
        Text(TapeCounterReadout.clock(position.seconds)).font(.system(size: 30, weight: .medium, design: .monospaced))
            .foregroundStyle(Hardware.amber).padding(.horizontal, 12).frame(height: 54)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.black))
    }
}

struct DubbedFile: Identifiable { let url: URL; var id: URL { url } }

/// Share sheet for a dubbed file (Files, AirDrop, Mail…).
struct DubShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
