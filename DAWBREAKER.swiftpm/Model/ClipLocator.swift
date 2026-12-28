// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Finding referenced clips' files (reference in place)
//
// The iOS half of Model/SampleReference.swift. A referenced clip (AudioClip.source) plays the
// user's own file where it lives; this keeps each one open while the song is on the deck:
//   - looked up in the background (bookmark → security scope → brought down from iCloud if it
//     has to be, FileLoading.makeLocal), never on the main thread, so a sleeping drive or a
//     cloud placeholder never holds up the app;
//   - its security scope stays open until another song takes the deck (`reset`), so the engine,
//     the waveform, analysis and every clip edit read it like any other file;
//   - a clip whose file can't be reached is OFFLINE (`offline`): no URL, so the engine leaves it
//     silent and nothing reads it; the region says so and its menu offers Relink….
// A bookmark iOS calls stale (the file moved on the same drive) is made again and handed back
// so the song saves the new one.

final class ClipLocator: ObservableObject {
    static let shared = ClipLocator()

    /// Clips whose files can't be reached (drawn OFFLINE, silent). Changes only when one does.
    @Published private(set) var offline: Set<UUID> = []
    /// Clips still being looked up (a drive waking, an iCloud file coming down).
    @Published private(set) var pending: Set<UUID> = []
    /// Relink… / Find Offline Sounds in Folder…: the picker the root view shows (UI/ClipRelinkPicker.swift).
    @Published var relinkRequest: ClipRelinkRequest? = nil

    /// The drive name of each offline clip (for "connect <drive>").
    private(set) var offlineVolumes: [UUID: String] = [:]

    private struct Held {
        let source: ClipSource
        let url: URL
        let close: () -> Void
    }
    /// Main thread: the open files, by clip.
    private var held: [UUID: Held] = [:]
    /// Main thread: the source each clip was last looked up with (a relink changes it).
    private var looked: [UUID: ClipSource] = [:]
    /// While any clip is offline: looks again every few seconds (a drive plugged back in brings
    /// its clips back by itself). `recheck` is set by the Session.
    private var watch: Timer?
    var recheck: (() -> Void)?
    static let recheckSeconds: TimeInterval = 5
    /// Bumped by `reset`, so a look-up that finishes for a song no longer on the deck is dropped.
    private var generation = 0
    /// Main-thread deck lifetime for explicit asynchronous relink and collect operations.
    var projectEpoch: Int { generation }

    /// The app's Documents folder (Library sounds are kept relative to it).
    var documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory

    /// Main thread. The file a referenced clip plays, or nil while it is offline / being looked up.
    func url(_ clipID: UUID) -> URL? { held[clipID]?.url }

    /// What a look-up batch found, handed to `sync`'s `done` on the main thread.
    struct Result {
        /// Clips that came online (their buffers can load now).
        var opened: [UUID] = []
        /// Clips that couldn't be reached.
        var missing: [UUID] = []
        /// New bookmarks for stale ones (the song keeps them, no undo step).
        var refreshed: [UUID: ClipSource] = [:]
    }

    /// Main thread. Every referenced clip in `clips` not looked up yet (or whose source changed:
    /// a relink) is looked up in the background; `done` runs on the main thread when the batch
    /// is through (not at all when there was nothing new). Clips already open stay open.
    func sync(_ clips: [AudioClip], done: @escaping (Result) -> Void) {
        var fresh: [(UUID, ClipSource)] = []
        var copied: [UUID] = []
        for clip in clips {
            guard let s = clip.source else {
                // Copied into the project since (Copy into Project): no longer ours to hold.
                if looked[clip.id] != nil { copied.append(clip.id) }
                continue
            }
            guard looked[clip.id] != s else { continue }
            looked[clip.id] = s
            if let old = held.removeValue(forKey: clip.id) { old.close() }
            fresh.append((clip.id, s))
        }
        for id in copied {
            looked[id] = nil
            held.removeValue(forKey: id)?.close()
            offlineVolumes[id] = nil
        }
        if !copied.isEmpty, !offline.isDisjoint(with: copied) { offline.subtract(copied) }
        guard !fresh.isEmpty else { return }
        pending.formUnion(fresh.map(\.0))
        lookUp(fresh, done: done)
    }

    /// Main thread. Looks up every offline clip again (the app came back to the front: a drive
    /// may have been plugged in). `done` as for `sync`.
    func recheckOffline(_ clips: [AudioClip], done: @escaping (Result) -> Void) {
        let again = clips.compactMap { c -> (UUID, ClipSource)? in
            guard offline.contains(c.id), let s = c.source else { return nil }
            return (c.id, s)
        }
        guard !again.isEmpty else { return }
        pending.formUnion(again.map(\.0))
        lookUp(again, done: done)
    }

    private func lookUp(_ batch: [(UUID, ClipSource)], done: @escaping (Result) -> Void) {
        let gen = generation, docs = documents
        FileLoading.queue.async { [weak self] in
            let found: [(UUID, ClipSource, ClipLocator.Opened?)] = batch.map { ($0.0, $0.1, ClipLocator.open($0.1, documents: docs)) }
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { found.forEach { $0.2?.close() }; return }
                var result = Result()
                var offline = self.offline, pending = self.pending
                for (id, s, opened) in found {
                    pending.remove(id)
                    // Relinked (or forgotten) while this look-up ran: the newer one wins.
                    guard self.looked[id] == s else { opened?.close(); continue }
                    if let opened {
                        self.held[id]?.close()
                        self.held[id] = Held(source: opened.source, url: opened.url, close: opened.close)
                        self.looked[id] = opened.source
                        offline.remove(id)
                        self.offlineVolumes[id] = nil
                        result.opened.append(id)
                        if opened.source != s { result.refreshed[id] = opened.source }
                    } else {
                        offline.insert(id)
                        self.offlineVolumes[id] = s.volume ?? ""
                        result.missing.append(id)
                    }
                }
                // One publish for the whole batch (every OFFLINE badge redraws once).
                if offline != self.offline { self.offline = offline }
                if pending != self.pending { self.pending = pending }
                self.watchWhileOffline()
                done(result)
            }
        }
    }

    /// Main thread. A clip just made from `url` (an import or a relink, the file already on the
    /// iPad and its scope open by the caller): kept open from now on, no look-up needed.
    func adopt(_ clipID: UUID, source: ClipSource, url: URL) {
        held[clipID]?.close()
        held[clipID] = Held(source: source, url: url, close: ClipLocator.holdScopes(url: url, folderBookmark: source.folderBookmark))
        looked[clipID] = source
        if offline.contains(clipID) { offline.remove(clipID) }
        if pending.contains(clipID) { pending.remove(clipID) }
        offlineVolumes[clipID] = nil
        watchWhileOffline()
    }

    /// The look-again timer runs only while something is offline.
    private func watchWhileOffline() {
        if offline.isEmpty { watch?.invalidate(); watch = nil; return }
        guard watch == nil else { return }
        watch = Timer.scheduledTimer(withTimeInterval: ClipLocator.recheckSeconds, repeats: true) { [weak self] _ in
            guard let self, self.pending.isDisjoint(with: self.offline) else { return }
            self.recheck?()
        }
    }

    /// Main thread. Another song takes the deck: every open file is closed.
    func reset() {
        generation += 1
        watch?.invalidate()
        watch = nil
        held.values.forEach { $0.close() }
        held = [:]
        looked = [:]
        offlineVolumes = [:]
        if !offline.isEmpty { offline = [] }
        if !pending.isEmpty { pending = [] }
    }

    // MARK: Opening one file (any thread but main)

    struct Opened {
        let url: URL
        /// The source as it is now (a stale bookmark made again).
        let source: ClipSource
        let close: () -> Void
    }

    /// Background. Finds `s`'s file and opens it: the Library path, else the file's own
    /// bookmark, else the Sample Folder it came through. nil when none of them reaches a file
    /// that is (or can be brought) on the iPad.
    static func open(_ s: ClipSource, documents: URL) -> Opened? {
        if let rel = s.libraryPath, let url = InputPath.inside(documents, rel, nested: true, media: true) {
            return Opened(url: url, source: s, close: {})
        }
        if let data = s.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                let scoped = url.startAccessingSecurityScopedResource()
                let close: () -> Void = { if scoped { url.stopAccessingSecurityScopedResource() } }
                if reachable(url) {
                    var now = s
                    now.path = url.path
                    if stale, let again = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                        now.bookmark = again
                    }
                    return Opened(url: url, source: now, close: close)
                }
                close()
            }
        }
        if let data = s.folderBookmark, let rel = s.folderPath {
            var stale = false
            if let root = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                let scoped = root.startAccessingSecurityScopedResource()
                let close: () -> Void = { if scoped { root.stopAccessingSecurityScopedResource() } }
                if let url = InputPath.inside(root, rel, nested: true, media: true), reachable(url) {
                    var now = s
                    now.path = url.path
                    if stale, let again = try? root.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                        now.folderBookmark = again
                    }
                    return Opened(url: url, source: now, close: close)
                }
                close()
            }
        }
        return nil
    }

    /// Background, scope open: the file is there and on the iPad (an iCloud file is brought
    /// down first, with FileLoading's time limit).
    private static func reachable(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return FileLoading.makeLocal(url, ticket: LoadTicket()) == .local
    }

    /// Opens the file's own scope and its Sample Folder's (when it came through one) and
    /// returns how to close them. Any thread.
    static func holdScopes(url: URL, folderBookmark: Data?) -> () -> Void {
        let own = url.startAccessingSecurityScopedResource()
        let folder = FileLoading.openScope(folderBookmark)
        return {
            if own { url.stopAccessingSecurityScopedResource() }
            folder()
        }
    }

    // MARK: Describing a file the user handed over

    /// Main thread or background, the file's scope open. The source that finds `url` again:
    /// its bookmark (Files, a drive) or its place in the Library, the Sample Folder it came
    /// through (`folderBookmark`, `folderRoot`), and the drive's name when it isn't the iPad's
    /// own storage. nil when iOS won't bookmark it.
    static func source(for url: URL, origin: SampleOrigin, folderBookmark: Data? = nil, folderRoot: URL? = nil,
                       documents: URL) -> ClipSource? {
        var s = ClipSource()
        s.path = url.path
        if case .library(let rel) = origin {
            s.libraryPath = rel
            return s
        }
        s.bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        if let folderBookmark, let folderRoot,
           SampleReferenceRules.isInside(url.path, folder: folderRoot.path) {
            s.folderBookmark = folderBookmark
            s.folderPath = SampleReferenceRules.relative(url.path, to: folderRoot.path)
        }
        guard s.bookmark != nil || s.folderBookmark != nil else { return nil }
        let drive = (try? url.resourceValues(forKeys: [.volumeNameKey]))?.volumeName
        let home = (try? documents.resourceValues(forKeys: [.volumeNameKey]))?.volumeName
        if let drive, drive != home { s.volume = drive }
        return s
    }
}

/// What the relink picker is open for.
enum ClipRelinkRequest: Equatable, Identifiable {
    /// Relink…: one file for this clip.
    case file(UUID)
    /// Find Offline Sounds in Folder…: a folder searched for every offline clip.
    case folder

    var id: String {
        switch self {
        case .file(let c): return "file." + c.uuidString
        case .folder: return "folder"
        }
    }
}
