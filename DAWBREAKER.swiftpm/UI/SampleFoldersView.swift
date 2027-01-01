// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import UIKit

// MARK: - Sample Folders (Browser → YOUR SOUNDS)
//
// Folders the user picks from Files (iCloud Drive, On My iPad, a USB drive…) are kept as
// security-scoped bookmarks, so they come back after a relaunch. Their audio files list here.
// A folder opens in place: a tap drops its folders and sounds down under its header, another
// slides them back up; folders inside open the same way one step in, any number at once, each
// remembered (Model/LibraryFolderMemory.swift, UI/LibraryAccordion.swift).
// Tap a sound to select it and hear it in the preview player at the bottom (play / stop, a
// cursor you drag back and forth to scrub, preview volume). Nothing is added by a tap (user's
// call, 2026-11-03): drag a sound, or a whole folder, onto a track lane, the empty space under
// the tracks, or an editor. On the tracks the clip plays the file where it is (Settings › General ›
// Sample Files › Reference in Place, Model/SampleReference.swift; OFFLINE while the drive is
// away), or a copy in the project's Audio folder with Copy into Project.
//
// SELECT: taps pick sounds instead of previewing them (across the open folders of one added
// folder; a pick in another added folder starts again); dragging any picked sound drags them
// all, in list order: on the tracks they load as audio end to end; on a Step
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
    @Published private(set) var resolvingFolders = true
    // Bookmark resolution can call a Files provider too. Keep one request in flight,
    // even when several notifications arrive in the middle of a refresh.
    private static let rootsQueue = DispatchQueue(label: "dawbreaker.folder-bookmarks", qos: .utility)
    private var rootsGeneration = 0
    private var rootsInFlight = false
    private var visible = false
    private let key = SampleFolders.storeKey
    static let storeKey = "DAWBREAKER.SampleFolders"

    private var changeWatch: NSObjectProtocol?

    init() {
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
        // Hide the removed folder promptly. The change notification below reloads every
        // view, and the in-flight generation cannot restore this removed bookmark.
        folders.removeAll { $0.id == folder.id }
        NotificationCenter.default.post(name: SampleFolders.changed, object: nil)
    }

    /// A closed browser must never start a file-provider read. The next appearance
    /// refreshes bookmarks that changed while it was away.
    func appear() { visible = true; reload() }
    func disappear() { visible = false; rootsGeneration &+= 1 }

    private func reload() {
        rootsGeneration &+= 1
        guard visible else { return }
        if folders.isEmpty && !resolvingFolders { resolvingFolders = true }
        resolveLatestRoots()
    }

    private func resolveLatestRoots() {
        guard visible, !rootsInFlight else { return }
        rootsInFlight = true
        let generation = rootsGeneration
        Self.rootsQueue.async { [weak self] in
            guard self != nil else { return }
            let resolved = SampleFolders.bookmarkedFolders()
            DispatchQueue.main.async {
                guard let self else { return }
                self.rootsInFlight = false
                guard self.rootsGeneration == generation, self.visible else { self.resolveLatestRoots(); return }
                // Identical values do not invalidate the open tree.
                if self.folders != resolved { self.folders = resolved }
                if self.resolvingFolders { self.resolvingFolders = false }
            }
        }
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

    static let audioExtensions = ImportLimits.audioExtensions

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

    struct Listing {
        var folders: [Folder] = []
        var files: [URL] = []
        var unavailable = false
    }

    /// Utility worker only. A single scoped access and directory read yields both
    /// subfolders and sounds, sorted exactly as before. A provider error is not an
    /// empty folder and can be retried.
    static func listing(in folder: Folder) -> Listing {
        withAccess(bookmark: folder.scope) {
            do {
                let entries = try LibraryFolderEntries.read(folder.url, audioExtensions: audioExtensions)
                return Listing(folders: entries.folders.map {
                    Folder(id: folder.id + "/" + $0.lastPathComponent,
                           name: $0.lastPathComponent, url: $0, scope: folder.scope)
                }, files: entries.files)
            } catch { return Listing(unavailable: true) }
        }
    }
}

/// One page's file-provider reads: no disk I/O during SwiftUI body or frame callbacks.
/// The scheduler is main-thread confined; the serial utility worker holds scoped access
/// only while it reads. At most one job per page can be in flight.
private final class SampleFolderListings: ObservableObject {
    struct Request: Equatable {
        let generation: Int
        let folders: [SampleFolders.Folder]
    }
    private typealias Plan = LibraryListingPlan<SampleFolders.Folder, SampleFolders.Listing>
    private var plan = Plan()
    private var visible = false
    @Published private var revision = 0
    private static let worker = DispatchQueue(label: "dawbreaker.sample-folder-listing", qos: .utility)

    func value(_ id: String, generation: Int) -> SampleFolders.Listing? {
        plan.value(id, generation: generation)
    }

    func appear(_ request: Request) { visible = true; submit(request) }

    func disappear(generation: Int) {
        visible = false
        _ = plan.submit([], generation: generation)
    }

    func submit(_ request: Request) {
        guard visible else { return }
        if let read = plan.submit(request.folders.map { ($0.id, $0) }, generation: request.generation) {
            start(read)
        }
    }

    func retry(_ id: String) {
        plan.invalidate(id)
        revision &+= 1
    }

    private func start(_ read: Plan.Read) {
        Self.worker.async { [weak self] in
            guard self != nil else { return }
            let list = SampleFolders.listing(in: read.request)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.plan.finish(read, value: list) { self.revision &+= 1 }
                if self.visible, let next = self.plan.next() { self.start(next) }
            }
        }
    }
}

struct SampleFoldersView: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    /// A folder to show open straight away (a folder picked in the Library's search results or
    /// Favorites): its parents open too and the list scrolls to it.
    var startAt: SampleFolders.Folder? = nil
    var outerProxy: ScrollViewProxy? = nil
    var revealSerial = 0
    @StateObject private var store = SampleFolders()
    @StateObject private var preview = SamplePreview()
    /// Folders open in place (and remembered; UI/LibraryAccordion.swift).
    @State private var opened = LibraryOpenFolders()
    /// Each folder's subfolders and sounds, read once while the page is up.
    @StateObject private var listings = SampleFolderListings()
    @State private var showPicker = false
    /// SELECT is on: taps pick sounds (several drag together).
    @State private var picking = false
    @State private var picked: [URL] = []
    /// The top folder the picks are in (one drag opens one folder's scope).
    @State private var pickScope: Data? = nil
    /// Bumped when the app comes back to the front (sounds may have been saved from
    /// another app meanwhile) or a folder is added or removed: open folders list again.
    @State private var relist = 0
    @State private var scrollRequest = UUID()
    @State private var waitingToReveal: SampleFolders.Folder?
    @State private var revealTarget: String?
    /// Tags › New Tag… asked for this sound's Library id (UI/SoundFilterBar.swift).
    @State private var taggingID: String? = nil

    /// A row of the open tree.
    struct Node: Identifiable {
        enum Kind { case folder, file(URL), empty, loading, unavailable }
        let id: String
        let kind: Kind
        /// The folder itself, or the folder the sound / note is in.
        let folder: SampleFolders.Folder
    }

    private func key(_ f: SampleFolders.Folder) -> String { LibraryFolderKey.sampleFolder(f.id) }

    /// What shows inside an open folder: its cached folders and sounds, or its read
    /// status. No bookmark resolution, file enumeration or sorting happens here.
    private func nodes(in f: SampleFolders.Folder, listing l: SampleFolders.Listing?) -> [Node] {
        guard let l else { return [Node(id: "loading:" + f.id, kind: .loading, folder: f)] }
        if l.unavailable { return [Node(id: "unavailable:" + f.id, kind: .unavailable, folder: f)] }
        let inside = l.folders.map { Node(id: "d:" + $0.id, kind: .folder, folder: $0) }
            + l.files.map { Node(id: "f:" + f.id + "/" + $0.lastPathComponent, kind: .file($0), folder: f) }
        return inside.isEmpty ? [Node(id: "e:" + f.id, kind: .empty, folder: f)] : inside
    }

    var body: some View {
        // The open tree as one lazy list. Collect missing listings as data and submit
        // them after this body has finished, in the lifecycle events below.
        var missing: [SampleFolders.Folder] = []
        let rows = LibraryFolderTree.rows(store.folders.map { Node(id: "d:" + $0.id, kind: .folder, folder: $0) },
                                          id: { (n: Node) -> String in if case .folder = n.kind { return key(n.folder) } else { return "" } },
                                          isOpen: { (k: String) -> Bool in !k.isEmpty && opened.isOpen(k) },
                                          children: { (n: Node) -> [Node]? in
                                              guard case .folder = n.kind else { return nil }
                                              let cached = listings.value(n.folder.id, generation: relist)
                                              if cached == nil { missing.append(n.folder) }
                                              return nodes(in: n.folder, listing: cached)
                                          })
        let request = SampleFolderListings.Request(generation: relist, folders: missing)
        let readyTarget = revealTarget.flatMap { target in rows.contains { $0.node.id == target } ? target : nil }
        // Picked sounds in the order they show (a drag brings them all, in this order).
        let pickedSet = Set(picked)
        let pickedInOrder: [URL] = pickedSet.isEmpty ? [] : rows.compactMap { (r: LibraryTreeRow<Node>) -> URL? in
            if case .file(let url) = r.node.kind, pickedSet.contains(url) { return url } else { return nil }
        }
        VStack(spacing: 0) {
            HStack {
                Text("Folders from Files").font(.system(size: 12)).foregroundStyle(Hardware.textSecondary)
                Spacer()
                if !store.folders.isEmpty {
                    Button {
                        picking.toggle()
                        if !picking { picked = []; pickScope = nil }
                    } label: {
                        Text(picking ? (picked.isEmpty ? "DONE" : "\(picked.count) PICKED") : "SELECT").font(Hardware.label(9)).kerning(1)
                            .foregroundStyle(picking ? Hardware.accentInk : Hardware.textPrimary)
                            .padding(.horizontal, 8).frame(height: 24)
                            .neuKey(on: picking, fill: Hardware.control, onFill: Hardware.accent, corner: 6, depth: 2)
                            .contentShape(Rectangle())
                    }
                    .shellKeyPress()
                    .accessibilityLabel(picking ? "Done picking sounds" : "Select several sounds")
                    .accessibilityValue(picked.isEmpty ? "" : "\(picked.count) picked")
                }
                Button { showPicker = true } label: {
                    HStack(spacing: 4) { Image(systemName: "plus"); Text("ADD FOLDER") }.font(Hardware.label(9)).kerning(1)
                        .foregroundStyle(Hardware.onAccent).padding(.horizontal, 8).frame(height: 24)
                        .neuKey(on: true, fill: Hardware.control, onFill: Hardware.accent, corner: 6, depth: 2)
                        .contentShape(Rectangle())
                }.shellKeyPress()
            }
            .padding(10)
            Rectangle().fill(Hardware.hairline).frame(height: 1)
            // A folder opens in place: its contents drop down under its header and slide back
            // up into it; folders inside open the same way, one step in (UI/Motion.swift).
            if let proxy = outerProxy {
                folderListWithReveal(rows, pickedInOrder: pickedInOrder, proxy: proxy, readyTarget: readyTarget)
            } else {
                ScrollViewReader { proxy in
                    ScrollView { folderListWithReveal(rows, pickedInOrder: pickedInOrder, proxy: proxy, readyTarget: readyTarget) }
                        .background(LibraryPageFill())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped().contentShape(Rectangle())
            }
            // The preview player sits under the list in its own box (it never covers a row).
            if preview.fileURL != nil {
                Rectangle().fill(Hardware.hairline).frame(height: 1)
                SamplePreviewPanel(preview: preview)
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { store.add(url) }
        }
        .onAppear { store.appear(); listings.appear(request) }
        .onChange(of: request) { listings.submit($0) }
        .onDisappear {
            preview.unload()
            store.disappear()
            listings.disappear(generation: relist)
            waitingToReveal = nil
            revealTarget = nil
            scrollRequest = UUID() // a queued deep-link scroll must not outlive the page
        }
        .modifier(SoundNewTagAlert(soundID: $taggingID))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            relist &+= 1
            // The Library search walks the added folders again (in the background) for new downloads.
            if UserDefaults.standard.array(forKey: SampleFolders.storeKey)?.isEmpty == false {
                NotificationCenter.default.post(name: SampleFolders.changed, object: nil)
            }
        }
        .onChange(of: store.folders.map(\.id)) { _ in relist &+= 1 }
    }

    private func folderList(_ rows: [LibraryTreeRow<Node>], pickedInOrder: [URL]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if store.folders.isEmpty && store.resolvingFolders {
                LibraryEmptyFolderRow(text: "Loading folders…")
            } else if store.folders.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Add a folder from Files — iCloud Drive, On My iPad, a USB drive.").font(.system(size: 12)).foregroundStyle(Hardware.textPrimary)
                    Text("Tap a folder to open it in place. Tap a sound to preview it. Drag a sound, or a whole folder, onto a track, the space under the tracks, or an editor to add it.")
                        .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                    Text("Sounds whose names carry a tempo and key (\"Keys_Loop_90_Am\") show them.")
                        .font(.system(size: 11)).foregroundStyle(Hardware.textSecondary)
                }.padding(14)
            }
            ForEach(rows, id: \.node.id) { r in
                treeRow(r.node, depth: r.depth, pickedInOrder: pickedInOrder)
                    .id(r.node.id)
                    .transition(.folderDrop)
                    .zIndex(isFolder(r.node) ? 1 : 0)
            }
        }
        .reportsScrollMotion(.library)
    }

    /// Both embedded and standalone lists use the same deferred deep-link rule:
    /// open remembered ancestors, wait for their asynchronous listings, and only
    /// then scroll to the row that actually exists.
    private func folderListWithReveal(_ rows: [LibraryTreeRow<Node>], pickedInOrder: [URL],
                                      proxy: ScrollViewProxy, readyTarget: String?) -> some View {
        folderList(rows, pickedInOrder: pickedInOrder)
            .onAppear { if let startAt { show(startAt) } }
            .onChange(of: revealSerial) { _ in if let startAt { show(startAt) } }
            .onChange(of: store.folders) { _ in if let waitingToReveal { show(waitingToReveal) } }
            .onChange(of: readyTarget) { target in scrollReady(target, proxy: proxy) }
            .onChange(of: scrollRequest) { _ in scrollReady(readyTarget, proxy: proxy) }
    }

    private func show(_ f: SampleFolders.Folder) {
        guard let top = store.folders.first(where: { f.id == $0.id || f.id.hasPrefix($0.id + "/") }) else {
            waitingToReveal = f
            return
        }
        waitingToReveal = nil
        for id in LibraryFolderTree.ancestors(of: f.id, root: top.id) + [f.id] {
            opened.set(LibraryFolderKey.sampleFolder(id), open: true)
        }
        revealTarget = "d:" + f.id
        scrollRequest = UUID()
    }

    private func scrollReady(_ target: String?, proxy: ScrollViewProxy) {
        guard let target else { return }
        let request = scrollRequest
        DispatchQueue.main.async {
            guard scrollRequest == request, revealTarget == target else { return }
            proxy.scrollTo(target, anchor: .top)
            revealTarget = nil
        }
    }

    private func isFolder(_ n: Node) -> Bool { if case .folder = n.kind { return true } else { return false } }

    @ViewBuilder private func treeRow(_ node: Node, depth: Int, pickedInOrder: [URL]) -> some View {
        switch node.kind {
        case .folder:
            folderRow(node.folder, depth: depth)
        case .file(let url):
            let id = "sound." + node.folder.id + "/" + url.lastPathComponent
            fileRow(url, in: node.folder, depth: depth, pickedInOrder: pickedInOrder)
                .dawContextMenu {
                    FavoriteMenuButton(id: id)
                    // Find Similar and Tags (UI/SoundFilterBar.swift): the same as in the search results.
                    Button {
                        LibraryIndex.shared.findSimilar(LibraryItem(id: id, group: .sounds, title: url.deletingPathExtension().lastPathComponent,
                                                                    subtitle: "", icon: "waveform", action: .sound(url, scope: node.folder.scope)))
                    } label: { Label("Find Similar Sounds", systemImage: "waveform.badge.magnifyingglass") }
                    SoundTagMenu(id: id) { taggingID = id }
                }
        case .empty:
            LibraryEmptyFolderRow(depth: depth, text: "No audio files here.")
        case .loading:
            LibraryEmptyFolderRow(depth: depth, text: "Loading folder…")
        case .unavailable:
            Button { listings.retry(node.folder.id) } label: {
                LibraryEmptyFolderRow(depth: depth, text: "Folder unavailable · Retry")
            }.buttonStyle(.plain).accessibilityLabel("Retry loading folder")
        }
    }

    /// A folder: a tap opens it in place under its header, another closes it.
    private func folderRow(_ f: SampleFolders.Folder, depth: Int) -> some View {
        let k = key(f)
        let open = opened.isOpen(k)
        let isTop = depth == 0
        return Button { Motion.run(.folder) { opened.toggle(k) } } label: {
            LibraryFolderLabel(title: f.name, open: open, depth: depth)
                .padding(.horizontal, LibraryLook.inset).padding(.top, 8)
        }
        .buttonStyle(.plain)
        .dawContextMenu {
            FavoriteMenuButton(id: "folder." + f.id)
            if isTop {
                Button("Remove from DAWBREAKER", role: .destructive) {
                    if pickScope == f.scope { picked = []; pickScope = nil }
                    if let playing = preview.fileURL, playing.path.hasPrefix(f.url.path + "/") { preview.unload() }
                    opened.forget(k)
                    store.remove(f)
                }
            }
        }
        // A whole folder drags too: its sounds land end to end on one audio track.
        .onDrag { DragPayload(kind: .folder, fileURL: f.url, scopeBookmark: f.scope).itemProvider }
        .accessibilityHint(open ? "Tap to close. Drag onto a track or an editor to add every sound in it."
                                : "Tap to open in place. Drag onto a track or an editor to add every sound in it.")
    }

    private func fileRow(_ url: URL, in folder: SampleFolders.Folder, depth: Int, pickedInOrder: [URL]) -> some View {
        let selected = preview.fileURL == url
        let isPicked = picked.contains(url)
        // Names that carry tempo and key ("88 BPM · C# MIN"), Model/SoundNameTags.swift.
        let tag = SoundNameTags.readsName(url) ? SoundNameTags.info(name: url.lastPathComponent).tag : ""
        return Button {
            if picking {
                // Picks share one top folder (a drag opens one folder's scope): a sound from
                // another added folder starts the picks again.
                if pickScope != folder.scope { picked = []; pickScope = folder.scope }
                if let i = picked.firstIndex(of: url) { picked.remove(at: i) } else { picked.append(url) }
            } else {
                preview.select(url, scope: folder.scope)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: picking ? (isPicked ? "checkmark.circle.fill" : "circle")
                                          : SamplePreviewPanel.rowIcon(selected ? preview.phase : .idle, playing: selected && preview.isPlaying))
                    .foregroundStyle(picking ? (isPicked ? Hardware.accent : Hardware.textSecondary) : (selected ? Hardware.accent : Hardware.capBlue)).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent).font(.system(size: 13, weight: selected || isPicked ? .semibold : .regular))
                        .foregroundStyle(Hardware.textPrimary).fixedSize(horizontal: false, vertical: true)
                    if !tag.isEmpty {
                        Text(tag).font(.system(size: 10, design: .monospaced)).foregroundStyle(Hardware.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1)
            }
            .padding(.leading, LibraryIndent.of(depth))
            .libraryRow(minHeight: 40, vertical: 5, fill: selected || isPicked ? Hardware.accent.opacity(0.18) : Hardware.listRow)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected || isPicked ? .isSelected : [])
        .accessibilityValue(tag)
        .accessibilityHint(picking ? "Tap to pick. Drag a picked sound to drag every picked sound."
                                   : "Tap to preview. Drag onto a track or an editor to add it.")
        .onDrag {
            // A picked sound brings every picked sound with it, in list order.
            let together = isPicked && pickedInOrder.count > 1 ? pickedInOrder : nil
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

    /// Several library sections may be visible now; only one may audition a sample.
    /// Accessed by main-thread select/play/unload, exactly as the original preview.
    private static weak var activePreview: SamplePreview?
    private func activate() {
        if let previous = Self.activePreview, previous !== self { previous.unload() }
        Self.activePreview = self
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
        activate()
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
        activate()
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
        if Self.activePreview === self { Self.activePreview = nil }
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
                        .neuKey(on: preview.isPlaying, fill: Hardware.panelLight, onFill: Hardware.accent, corner: 6, depth: 2)
                        .contentShape(Rectangle())
                }
                .shellKeyPress()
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
        .background {
            // Spatial: a frosted strip on the card's glass (the frost's light and a light top
            // edge), so the player is glass like the rest of the Library; else the panel.
            if paletteWatch.spatial && !paletteWatch.solidGlass {
                Rectangle().fill(paletteWatch.panel.opacity(SpatialLook.plateOpacity(paletteWatch)))
                    .overlay(alignment: .top) { Rectangle().fill(SpatialLook.rim(paletteWatch)).frame(height: 1) }
            } else {
                Hardware.panel
            }
        }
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
