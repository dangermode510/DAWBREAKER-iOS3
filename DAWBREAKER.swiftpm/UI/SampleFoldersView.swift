// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import UIKit

// MARK: - Sample Folders (Browser → YOUR SOUNDS)
//
// Folders the user picks from Files (iCloud Drive, On My iPad, a USB drive…) are kept as
// security-scoped bookmarks, so they come back after a relaunch. Their audio files list here.
// Tap a sound to select it and hear it in the preview player at the bottom (play / stop, a
// cursor you drag back and forth to scrub, preview volume). Nothing is added by a tap (user's
// call, 2026-11-03): drag a sound, or a whole folder, onto a track lane, the empty space under
// the tracks, or an editor. On the tracks the clip plays the file where it is (Settings › General ›
// Sample Files › Reference in Place, Model/SampleReference.swift; OFFLINE while the drive is
// away), or a copy in the project's Audio folder with Copy into Project.
//
// SELECT (in an open folder): taps pick sounds instead of previewing them; dragging any picked
// sound drags them all, in list order: on the tracks they load as audio end to end; on a Step
// Sequencer they become one row each (Model/Session+BeatSequencer.swift).
//
// Security scope: only the bookmarked top folder can be opened; its subfolders and files are
// readable while it is open. Every folder here remembers its top folder's bookmark (`scope`).

final class SampleFolders: ObservableObject {
    struct Folder: Identifiable, Equatable {
        let id: String
        let name: String
        let url: URL
        /// The bookmark of the top folder the user added (opens this folder and everything in it).
        let scope: Data
    }
    @Published private(set) var folders: [Folder] = []
    private let key = SampleFolders.storeKey
    static let storeKey = "DAWBREAKER.SampleFolders"

    private var changeWatch: NSObjectProtocol?

    init() {
        reload()
        // A folder added elsewhere (Library › Loops / Samples IMPORT with Reference in Place).
        changeWatch = NotificationCenter.default.addObserver(forName: SampleFolders.changed, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    deinit { if let changeWatch { NotificationCenter.default.removeObserver(changeWatch) } }

    func add(_ url: URL) { SampleFolders.addFolder(url) }

    /// Keeps `url` (a folder picked in Files, its scope not yet open) as a Sample Folder: its
    /// bookmark is saved and every Sample Folders list reloads. Main thread. False when iOS won't
    /// bookmark it; true (nothing added twice) when it is already one.
    @discardableResult
    static func addFolder(_ url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        let path = url.standardizedFileURL.path
        guard !bookmarkedFolders().contains(where: { $0.url.standardizedFileURL.path == path }) else { return true }
        var list = UserDefaults.standard.array(forKey: storeKey) as? [Data] ?? []
        list.append(bookmark)
        UserDefaults.standard.set(list, forKey: storeKey)
        NotificationCenter.default.post(name: SampleFolders.changed, object: nil)
        return true
    }

    func remove(_ folder: Folder) {
        var list = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        list.removeAll { $0 == folder.scope }
        UserDefaults.standard.set(list, forKey: key)
        reload()
        NotificationCenter.default.post(name: SampleFolders.changed, object: nil)
    }

    private func reload() {
        folders = SampleFolders.bookmarkedFolders()
    }

    /// Posted (main thread) when a folder is added or removed: the Library search walks them again.
    static let changed = Notification.Name("DAWBREAKER.SampleFoldersChanged")

    /// The top folders the user added, from their saved bookmarks (no file is opened).
    static func bookmarkedFolders() -> [Folder] {
        let list = UserDefaults.standard.array(forKey: storeKey) as? [Data] ?? []
        return list.compactMap { data in
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
            return Folder(id: data.base64EncodedString(), name: url.lastPathComponent, url: url, scope: data)
        }
    }

    static let audioExtensions: Set<String> = ["wav", "aif", "aiff", "caf", "m4a", "mp3", "flac", "aac"]

    /// Runs `body` with a top folder open (security scope). `nil` runs it as it is.
    static func withAccess<T>(bookmark: Data?, _ body: () -> T) -> T {
        guard let bookmark else { return body() }
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return body() }
        let access = root.startAccessingSecurityScopedResource()
        defer { if access { root.stopAccessingSecurityScopedResource() } }
        return body()
    }

    /// The audio files directly in a folder, by name (the caller has the folder open).
    static func audioFiles(in url: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { audioExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Every audio file under a folder, its subfolders too, up to `limit` (the caller has the
    /// folder open). Library index, Find Offline Sounds in Folder….
    static func audioFilesDeep(in url: URL, limit: Int = 20_000) -> [URL] {
        var out: [URL] = []
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        for case let file as URL in walker where audioExtensions.contains(file.pathExtension.lowercased()) {
            out.append(file)
            if out.count >= limit { break }
        }
        return out
    }

    func files(in folder: Folder) -> [URL] {
        SampleFolders.withAccess(bookmark: folder.scope) { SampleFolders.audioFiles(in: folder.url) }
    }

    func subfolders(in folder: Folder) -> [Folder] {
        SampleFolders.withAccess(bookmark: folder.scope) { () -> [Folder] in
            let items = (try? FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            return items.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
                .map { Folder(id: folder.id + "/" + $0.lastPathComponent, name: $0.lastPathComponent, url: $0, scope: folder.scope) }
        }
    }
}

struct SampleFoldersView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @EnvironmentObject var session: Session
    /// A folder to open straight away (a folder picked in the Library's search results).
    var startAt: SampleFolders.Folder? = nil
    @StateObject private var store = SampleFolders()
    @StateObject private var preview = SamplePreview()
    @State private var open: SampleFolders.Folder? = nil
    /// The last move went into a folder (not ‹ back): which side the next page slides in from.
    @State private var deeper = true
    @State private var showPicker = false
    /// SELECT is on: taps pick sounds (several drag together).
    @State private var picking = false
    @State private var picked: [URL] = []
    /// Bumped when the app comes back to the front (sounds may have been saved from
    /// another app meanwhile): the open folder lists again.
    @State private var relist = 0

    var body: some View {
        let _ = relist
        VStack(spacing: 0) {
            HStack {
                if let open {
                    Button { deeper = false; Motion.run(.page) { self.open = nil } } label: {
                        HStack(spacing: 4) { Image(systemName: "chevron.left"); Text("Folders") }.font(.system(size: 13)).foregroundStyle(Hardware.accent)
                    }.buttonStyle(.plain)
                    Spacer()
                    Text(open.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    Spacer()
                    Button {
                        picking.toggle()
                        if !picking { picked = [] }
                    } label: {
                        Text(picking ? (picked.isEmpty ? "DONE" : "\(picked.count) PICKED") : "SELECT").font(Hardware.label(9)).kerning(1)
                            .foregroundStyle(picking ? Hardware.accentInk : Hardware.textPrimary)
                            .padding(.horizontal, 8).frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: 4).fill(picking ? Hardware.accent : Hardware.control))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(picking ? "Done picking sounds" : "Select several sounds")
                    .accessibilityValue(picked.isEmpty ? "" : "\(picked.count) picked")
                } else {
                    Text("Folders from Files").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                }
                Spacer()
                Button { showPicker = true } label: {
                    HStack(spacing: 4) { Image(systemName: "plus"); Text("ADD FOLDER") }.font(Hardware.label(9)).kerning(1)
                        .foregroundStyle(Hardware.onAccent).padding(.horizontal, 8).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.accent))
                }.buttonStyle(.plain)
            }
            .padding(10)
            Rectangle().fill(Hardware.hairline).frame(height: 1)
            // Opening a folder slides its page in from the right; ‹ Folders slides the list
            // back in from the left (UI/Motion.swift).
            ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let open {
                        let subs = store.subfolders(in: open)
                        let files = store.files(in: open)
                        ForEach(subs) { sub in folderRow(sub).dawContextMenu { FavoriteMenuButton(id: "folder." + sub.id) } }
                        ForEach(files, id: \.self) { url in
                            fileRow(url, in: open, files: files)
                                .dawContextMenu { FavoriteMenuButton(id: "sound." + open.id + "/" + url.lastPathComponent) }
                        }
                        if files.isEmpty && subs.isEmpty {
                            Text("No audio files here.").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary).padding(14)
                        }
                    } else if store.folders.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Add a folder from Files — iCloud Drive, On My iPad, a USB drive.").font(.system(size: 12)).foregroundStyle(Hardware.textPrimary)
                            Text("Tap a sound to preview it. Drag a sound, or a whole folder, onto a track, the space under the tracks, or an editor to add it.")
                                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                            Text("Sounds whose names carry a tempo and key (\"Keys_Loop_90_Am\") show them.")
                                .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                        }.padding(14)
                    } else {
                        ForEach(store.folders) { f in
                            folderRow(f).dawContextMenu {
                                FavoriteMenuButton(id: "folder." + f.id)
                                Button("Remove from DAWBREAKER", role: .destructive) { store.remove(f) }
                            }
                        }
                    }
                }
                .reportsScrollMotion(.library)
            }
            .background(LibraryPageFill())
            .id(open?.id ?? "")
            .transition(.pageSwap(deeper: deeper))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped().contentShape(Rectangle())
            // The preview player sits under the list in its own box (it never covers a row).
            if preview.fileURL != nil {
                Rectangle().fill(Hardware.hairline).frame(height: 1)
                SamplePreviewPanel(preview: preview)
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { store.add(url) }
        }
        .onAppear { if let startAt, open == nil { open = startAt } }
        .onDisappear { preview.unload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            relist &+= 1
            // The Library search walks the added folders again (in the background) for new downloads.
            if !store.folders.isEmpty { NotificationCenter.default.post(name: SampleFolders.changed, object: nil) }
        }
        // Picks belong to one folder.
        .onChange(of: open?.id) { _ in picking = false; picked = [] }
    }

    private func folderRow(_ f: SampleFolders.Folder) -> some View {
        Button { deeper = true; Motion.run(.page) { open = f } } label: {
            if ShellTheme.isAlternate {
                // The Library's rounded folder header (UI/LibraryLook.swift).
                LibraryFolderHeader(title: f.name, icon: "folder", iconTint: Hardware.accent, goes: true, height: 44)
                    .padding(.horizontal, LibraryLook.inset).padding(.top, 8)
            } else {
            HStack(spacing: 10) {
                Image(systemName: "folder").foregroundStyle(Hardware.accent).frame(width: 22)
                Text(f.name).font(.system(size: 13)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Hardware.textSecondary)
            }
            .libraryRow(height: 38)
            }
        }
        .buttonStyle(.plain)
        // A whole folder drags too: its sounds land end to end on one audio track.
        .onDrag { DragPayload(kind: .folder, fileURL: f.url, scopeBookmark: f.scope).itemProvider }
        .accessibilityHint("Drag onto a track or an editor to add every sound in it")
    }

    private func fileRow(_ url: URL, in folder: SampleFolders.Folder, files: [URL]) -> some View {
        let selected = preview.fileURL == url
        let isPicked = picked.contains(url)
        // Names that carry tempo and key ("88 BPM · C# MIN"), Model/SoundNameTags.swift.
        let tag = SoundNameTags.readsName(url) ? SoundNameTags.info(name: url.lastPathComponent).tag : ""
        return Button {
            if picking {
                if let i = picked.firstIndex(of: url) { picked.remove(at: i) } else { picked.append(url) }
            } else {
                preview.select(url, scope: folder.scope)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: picking ? (isPicked ? "checkmark.circle.fill" : "circle")
                                          : SamplePreviewPanel.rowIcon(selected ? preview.phase : .idle, playing: selected && preview.isPlaying))
                    .foregroundStyle(picking ? (isPicked ? Hardware.accent : Hardware.textSecondary) : (selected ? Hardware.accent : Hardware.capBlue)).frame(width: 22)
                Text(url.lastPathComponent).font(.system(size: 13, weight: selected || isPicked ? .semibold : .regular))
                    .foregroundStyle(Hardware.textPrimary).lineLimit(1)
                Spacer()
                if !tag.isEmpty {
                    Text(tag).font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                        .lineLimit(1).fixedSize()
                }
            }
            .libraryRow(height: 36, fill: selected || isPicked ? Hardware.accent.opacity(0.18) : Hardware.panel)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected || isPicked ? .isSelected : [])
        .accessibilityValue(tag)
        .accessibilityHint(picking ? "Tap to pick. Drag a picked sound to drag every picked sound."
                                   : "Tap to preview. Drag onto a track or an editor to add it.")
        .onDrag {
            // A picked sound brings every picked sound with it, in list order.
            let together = isPicked && picked.count > 1 ? files.filter { picked.contains($0) } : nil
            return DragPayload(kind: .sample, fileURL: url, fileURLs: together, scopeBookmark: folder.scope).itemProvider
        }
    }
}

// MARK: - Preview player

/// The Library's preview: one sound at a time, outside the project and the mixer (like
/// The browser preview). It keeps the sound's folder open while the sound is selected.
///
/// Opening the sound never happens on the main thread (build 30 was killed by the watchdog
/// when a tap opened an iCloud sound that wasn't on the iPad yet): `select` returns at once,
/// the file is brought down and its player made on `FileLoading.queue`, and the newest tap
/// wins: an older load that finishes late is thrown away (Model/FileLoading.swift).
final class SamplePreview: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// Opening the file (a moment for a local file).
        case loading
        /// Coming down from iCloud / the Files provider first.
        case downloading
        case ready
        case failed(String)
    }

    @Published private(set) var fileURL: URL? = nil
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var isPlaying = false
    /// Peak overview, 0…1, for the scrub strip.
    @Published private(set) var peaks: [Float] = []
    @Published var volume: Double = SamplePreview.savedVolume { didSet { applyVolume() } }

    static let volumeKey = "DAWBREAKER.PreviewVolume"
    static let peakCount = 160
    static var savedVolume: Double {
        let v = UserDefaults.standard.object(forKey: volumeKey) as? Double ?? 0.8
        return min(max(v, 0), 1)
    }

    private var player: AVAudioPlayer?
    private var scopeRoot: URL?
    private var scopeOpen = false
    private var wasPlayingBeforeScrub = false
    private var endCheck: Timer?
    /// The load in flight (cancelled by the next tap, `unload`, or leaving the Library).
    private var ticket: LoadTicket?

    var currentTime: TimeInterval { player?.currentTime ?? 0 }
    var isBusy: Bool { phase == .loading || phase == .downloading }

    /// Selects a sound and plays it from the start (tap the same sound again to replay).
    /// Main thread; never touches the file here.
    func select(_ url: URL, scope: Data?) {
        if url == fileURL, player != nil { player?.currentTime = 0; play(); return }
        if url == fileURL, isBusy { return }                 // already on its way
        unload()
        if let scope {
            var stale = false
            if let root = try? URL(resolvingBookmarkData: scope, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                scopeOpen = root.startAccessingSecurityScopedResource()
                scopeRoot = root
            }
        }
        fileURL = url
        phase = .loading
        let mine = LoadTicket()
        ticket = mine
        FileLoading.queue.async { [weak self] in
            let wait = FileLoading.makeLocal(url, ticket: mine) {
                DispatchQueue.main.async { if self?.ticket === mine { self?.phase = .downloading } }
            }
            let result: Result<AVAudioPlayer, SamplePreview.LoadError> = wait == .local
                ? SamplePreview.openPlayer(url)
                : .failure(wait == .timedOut ? .timedOut : .unavailable)
            DispatchQueue.main.async {
                guard let self, self.ticket === mine, !mine.isCancelled, self.fileURL == url else { return }
                self.finishLoad(result)
                if case .success = result { self.loadPeaks(url) }
            }
        }
    }

    enum LoadError: Error, Equatable { case unavailable, timedOut, unreadable }

    /// Background thread: the player, ready to play (`prepareToPlay` reads the file's start).
    static func openPlayer(_ url: URL) -> Result<AVAudioPlayer, LoadError> {
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return .failure(.unreadable) }
        p.prepareToPlay()
        return .success(p)
    }

    /// Main thread: the load landed (and is still the one the user wants).
    func finishLoad(_ result: Result<AVAudioPlayer, LoadError>) {
        ticket = nil
        switch result {
        case .success(let p):
            player = p
            duration = p.duration
            phase = .ready
            applyVolume()
            play()
        case .failure(let e):
            duration = 0
            switch e {
            case .timedOut: phase = .failed("STILL DOWNLOADING — TAP AGAIN IN A MOMENT")
            case .unavailable: phase = .failed("COULDN'T DOWNLOAD — CHECK THE CONNECTION")
            case .unreadable: phase = .failed("COULDN'T READ THIS FILE")
            }
        }
    }

    func play() {
        guard let player else { return }
        if player.currentTime >= duration - 0.01 { player.currentTime = 0 }
        player.play()
        isPlaying = true
        watchEnd()
    }

    func stop() {
        player?.pause()
        isPlaying = false
        endCheck?.invalidate(); endCheck = nil
    }

    func togglePlay() { isPlaying ? stop() : play() }

    /// Scrubbing: the sound pauses under the finger and picks up from there when it lets go.
    func scrub(to fraction: Double, ended: Bool) {
        guard let player, duration > 0 else { return }
        if !ended, isPlaying || wasPlayingBeforeScrub {
            if isPlaying { wasPlayingBeforeScrub = true; player.pause(); isPlaying = false }
        }
        player.currentTime = min(max(fraction, 0), 1) * duration
        objectWillChange.send()
        if ended {
            if wasPlayingBeforeScrub { wasPlayingBeforeScrub = false; play() }
        }
    }

    func unload() {
        ticket?.cancel()
        ticket = nil
        stop()
        player = nil
        fileURL = nil
        phase = .idle
        duration = 0
        peaks = []
        wasPlayingBeforeScrub = false
        if scopeOpen, let scopeRoot { scopeRoot.stopAccessingSecurityScopedResource() }
        scopeOpen = false
        scopeRoot = nil
    }

    private func applyVolume() {
        player?.volume = Float(min(max(volume, 0), 1))
        UserDefaults.standard.set(volume, forKey: SamplePreview.volumeKey)
    }

    /// The player finished by itself: the cursor stops at the end, the play key goes out.
    private func watchEnd() {
        endCheck?.invalidate()
        endCheck = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if self.player?.isPlaying != true, self.isPlaying {
                self.isPlaying = false
                t.invalidate()
                self.endCheck = nil
            }
        }
    }

    /// Reads the file once in the background for the strip's overview (the sound already plays).
    private func loadPeaks(_ url: URL) {
        let count = SamplePreview.peakCount
        FileLoading.queue.async { [weak self] in
            let result = SamplePreview.peaks(of: url, count: count)
            DispatchQueue.main.async {
                guard let self, self.fileURL == url, self.player != nil else { return }
                self.peaks = result
            }
        }
    }

    /// Background thread: peak overview, 0…1.
    static func peaks(of url: URL, count: Int) -> [Float] {
        guard count > 0, let file = try? AVAudioFile(forReading: url) else { return [] }
        let total = file.length
        guard total > 0 else { return [] }
        let chunk: AVAudioFrameCount = 16384
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: chunk) else { return [] }
        var out = [Float](repeating: 0, count: count)
        var position: AVAudioFramePosition = 0
        while position < total {
            buffer.frameLength = 0
            do { try file.read(into: buffer, frameCount: chunk) } catch { break }
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let data = buffer.floatChannelData else { break }
            let channels = Int(buffer.format.channelCount)
            for i in 0..<n {
                var v: Float = 0
                for c in 0..<channels { v = max(v, abs(data[c][i])) }
                let bin = min(count - 1, Int(Double(position + AVAudioFramePosition(i)) / Double(total) * Double(count)))
                if v > out[bin] { out[bin] = v }
            }
            position += AVAudioFramePosition(n)
        }
        let top = max(out.max() ?? 0, 0.0001)
        return out.map { min($0 / top, 1) }
    }
}

/// Play / stop, the scrub strip (overview + cursor, drag back and forth), time, and the
/// preview volume under it.
struct SamplePreviewPanel: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var preview: SamplePreview

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button { preview.togglePlay() } label: {
                    Image(systemName: preview.isPlaying ? "stop.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(preview.isPlaying ? Hardware.accentInk : Hardware.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(RoundedRectangle(cornerRadius: 6).fill(preview.isPlaying ? Hardware.accent : Hardware.panelLight))
                }
                .buttonStyle(.plain)
                .disabled(preview.phase != .ready)
                .accessibilityLabel(preview.isPlaying ? "Stop preview" : "Play preview")
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.fileURL?.lastPathComponent ?? "").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hardware.textPrimary).lineLimit(1)
                    if let note = SamplePreviewPanel.note(preview.phase) {
                        // Loading / downloading / failed: said in the time's own line (no overlay).
                        Text(note).font(Hardware.label(9)).kerning(1).lineLimit(1)
                            .foregroundStyle(preview.isBusy ? Hardware.textSecondary : Hardware.accent)
                    } else {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !preview.isPlaying)) { _ in
                            Text("\(SamplePreviewPanel.clock(preview.currentTime)) / \(SamplePreviewPanel.clock(preview.duration))")
                                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            ScrubStrip(preview: preview).frame(height: 48)
            // Preview volume (only the preview; the project's mix is untouched).
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                Slider(value: $preview.volume, in: 0...1)
                    .tint(Hardware.accent)
                    .accessibilityLabel("Preview volume")
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                Text("\(Int((preview.volume * 100).rounded()))%").font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Hardware.textSecondary).frame(width: 36, alignment: .trailing)
            }
        }
        .padding(10)
        .background(Hardware.panel)
    }

    /// The sound row's icon: downloading / failed show on the row the user tapped.
    static func rowIcon(_ phase: SamplePreview.Phase, playing: Bool) -> String {
        switch phase {
        case .downloading: return "icloud.and.arrow.down"
        case .failed: return "exclamationmark.triangle"
        default: return playing ? "speaker.wave.2.fill" : "waveform"
        }
    }

    /// What the time line says instead of the time while the sound isn't playable.
    static func note(_ phase: SamplePreview.Phase) -> String? {
        switch phase {
        case .loading: return "LOADING…"
        case .downloading: return "DOWNLOADING FROM ICLOUD…"
        case .failed(let why): return why
        case .idle, .ready: return nil
        }
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, t)
        return String(format: "%d:%05.2f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60))
    }
}

/// The sound's overview with the playback cursor. Touch anywhere to put the cursor there and
/// drag back and forth to scrub; letting go carries on playing if it was playing.
private struct ScrubStrip: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    @ObservedObject var preview: SamplePreview

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1), h = geo.size.height
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !preview.isPlaying)) { _ in
                let fraction = preview.duration > 0 ? min(max(preview.currentTime / preview.duration, 0), 1) : 0
                Canvas { ctx, size in
                    let peaks = preview.peaks
                    if !peaks.isEmpty {
                        let step = size.width / CGFloat(peaks.count)
                        for (i, p) in peaks.enumerated() {
                            let bh = max(1, CGFloat(p) * (size.height - 6))
                            let x = CGFloat(i) * step
                            let played = x <= CGFloat(fraction) * size.width
                            ctx.fill(Path(CGRect(x: x, y: (size.height - bh) / 2, width: max(1, step - 1), height: bh)),
                                     with: .color(played ? Hardware.accent : Hardware.textSecondary.opacity(0.6)))
                        }
                    } else {
                        ctx.fill(Path(CGRect(x: 0, y: size.height / 2 - 0.5, width: size.width, height: 1)), with: .color(Hardware.textSecondary.opacity(0.6)))
                    }
                    let cx = min(max(CGFloat(fraction) * size.width, 1), size.width - 1)
                    ctx.fill(Path(CGRect(x: cx - 1, y: 0, width: 2, height: size.height)), with: .color(Hardware.textPrimary))
                }
                .frame(width: w, height: h)
            }
            .background(RoundedRectangle(cornerRadius: 4).fill(Hardware.glass))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in guard pressGate.admit(g.startLocation) else { return }; preview.scrub(to: Double(g.location.x / w), ended: false) }
                .onEnded { g in guard pressGate.end(g.startLocation) else { return }; preview.scrub(to: Double(g.location.x / w), ended: true) })
        }
        .accessibilityElement()
        .accessibilityLabel("Preview position")
        .accessibilityValue(SamplePreviewPanel.clock(preview.currentTime))
        .accessibilityAdjustableAction { dir in
            guard preview.duration > 0 else { return }
            let now = preview.currentTime / preview.duration
            preview.scrub(to: now + (dir == .increment ? 0.05 : -0.05), ended: true)
        }
    }
}
