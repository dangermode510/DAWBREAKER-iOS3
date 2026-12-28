// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Samplers' sounds played from where they live
//
// Every sampler names its sound with a string in its saved state (Q-Sampler's patch, a kit
// instrument's extras, a Step Sequencer lane's Q-Sampler). A copied sound's
// name is a file in the shared Audio folder; with Settings › General › Sample Files on Reference
// in Place, a sound from Files / a drive / the Library gets the name "Ref-<id>.<ext>" instead
// (`QuickSamplerHost.importFile`), and this list keeps each id's bookmark (a ClipSource, like an
// arrangement clip's), on the iPad in Application Support, never deleted, like the Audio folder.
//
//   `fileURL(_:)`  any thread: the file a sampler reads. Off the main thread an id is opened on
//                  first use (bookmark → scope → brought down from iCloud), and stays open; on the
//                  main thread only an id already open answers (nothing waits there).
//   offline       ids that couldn't be reached: the sampler says OFFLINE (`missingNote`), and
//                  they are looked for again every few seconds; when one comes back,
//                  `cameBack` tells the samplers using it to load it again.
//   relink        Find Offline Sounds in Folder… (Model/Session+SampleReference.swift) and
//                  Settings › General › Sample Files point an offline id at a new file: every
//                  sampler using it follows (`cameBack`).

final class SampleReferences {
    static let shared = SampleReferences()

    /// Posted on the main thread when referenced sounds are reachable again (relinked, or the
    /// drive is back); `object` is the Set<String> of their sound names.
    static let cameBack = Notification.Name("DAWBREAKER.SampleReferencesCameBack")
    /// Posted on the main thread when the offline list changes (the Settings row counts it).
    static let offlineChanged = Notification.Name("DAWBREAKER.SampleReferencesOffline")
    static let recheckSeconds: TimeInterval = 5

    private let lock = NSLock()
    private var entries: [UUID: ClipSource] = [:]
    private var held: [UUID: (url: URL, close: () -> Void)] = [:]
    private var offlineIDs: Set<UUID> = []
    private var opening: Set<UUID> = []
    private var watch: Timer?
    private let storeURL: URL
    var documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory

    init(storeURL: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.storeURL = storeURL ?? support.appendingPathComponent("DAWBREAKER/SampleReferences.json")
        if let data = try? Data(contentsOf: self.storeURL),
           let saved = try? JSONDecoder().decode([String: ClipSource].self, from: data) {
            for (k, v) in saved { if let id = UUID(uuidString: k) { entries[id] = v } }
        }
    }

    // MARK: Where a handed-over sound sits

    /// Where `url` sits as far as referencing goes (Model/SampleReference.swift): tmp, caches and
    /// the app's own bundle are always copied, as is the Audio folder.
    static func origin(of url: URL, documents: URL, audioFolder: URL) -> SampleOrigin {
        let fm = FileManager.default
        let copied = [fm.temporaryDirectory.path, Bundle.main.bundleURL.path] + fm.urls(for: .cachesDirectory, in: .userDomainMask).map(\.path)
        return SampleReferenceRules.origin(path: url.standardizedFileURL.path, documents: documents.standardizedFileURL.path,
                                           audioFolder: audioFolder.standardizedFileURL.path,
                                           copied: copied.map { URL(fileURLWithPath: $0).standardizedFileURL.path })
    }

    // MARK: Adding and reading

    /// The caller has `url`'s scope open and the file on the iPad. A new reference to it (its
    /// scope kept open from now on): the sound name samplers save, or nil when iOS won't
    /// bookmark it. `scope`: the Library Sample Folder's bookmark it came through.
    func register(_ url: URL, origin: SampleOrigin, scope: Data? = nil) -> String? {
        var stale = false
        let root = scope.flatMap { try? URL(resolvingBookmarkData: $0, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) }
        guard let source = ClipLocator.source(for: url, origin: origin, folderBookmark: scope, folderRoot: root, documents: documents) else { return nil }
        let id = UUID()
        let close = ClipLocator.holdScopes(url: url, folderBookmark: source.folderBookmark)
        lock.lock()
        entries[id] = source
        held[id] = (url, close)
        lock.unlock()
        save()
        return SampleReferenceRules.referenceFileName(id: id, pathExtension: url.pathExtension)
    }

    /// The file a referenced sound name reads, or nil (offline, unknown, or not open yet on the
    /// main thread: then it is opened in the background and `cameBack` follows).
    func url(forFileName name: String) -> URL? {
        guard let id = SampleReferenceRules.referenceID(inFileName: name) else { return nil }
        lock.lock()
        if let h = held[id] { lock.unlock(); return h.url }
        guard let source = entries[id] else { lock.unlock(); return nil }
        lock.unlock()
        if Thread.isMainThread {
            openLater([id])
            return nil
        }
        return open(id, source)
    }

    /// Background: opens one id (bookmark, scope, iCloud), keeps it open, or marks it offline.
    private func open(_ id: UUID, _ source: ClipSource) -> URL? {
        let opened = ClipLocator.open(source, documents: documents)
        lock.lock()
        // A newer relink may have committed while the OS resolved this old bookmark.
        guard entries[id] == source else {
            let current = held[id]?.url
            lock.unlock()
            opened?.close()
            return current
        }
        var changedOffline = false
        var url: URL? = nil
        if let opened {
            if let h = held[id] { opened.close(); url = h.url } else { held[id] = (opened.url, opened.close); url = opened.url }
            if opened.source != source { entries[id] = opened.source }
            changedOffline = offlineIDs.remove(id) != nil
        } else {
            changedOffline = offlineIDs.insert(id).inserted
        }
        lock.unlock()
        if opened?.source != source, opened != nil { save() }
        if changedOffline { DispatchQueue.main.async { self.offlineDidChange() } }
        return url
    }

    /// Opens `ids` in the background; those that open are announced with `cameBack`.
    private func openLater(_ ids: [UUID]) {
        lock.lock()
        let todo = ids.filter { !opening.contains($0) && held[$0] == nil }.compactMap { id in entries[id].map { (id, $0) } }
        todo.forEach { opening.insert($0.0) }
        lock.unlock()
        guard !todo.isEmpty else { return }
        FileLoading.queue.async {
            var back: Set<String> = []
            for (id, s) in todo {
                if let url = self.open(id, s) { back.insert(SampleReferenceRules.referenceFileName(id: id, pathExtension: url.pathExtension)) }
            }
            self.lock.lock(); todo.forEach { self.opening.remove($0.0) }; self.lock.unlock()
            let names = back
            guard !names.isEmpty else { return }
            DispatchQueue.main.async { NotificationCenter.default.post(name: SampleReferences.cameBack, object: names) }
        }
    }

    // MARK: Offline

    /// The offline ids with what is known of them (relinking, the Settings count).
    var offline: [(id: UUID, source: ClipSource)] {
        lock.lock(); defer { lock.unlock() }
        return offlineIDs.compactMap { id in entries[id].map { (id, $0) } }
    }

    /// The source of a referenced sound name (where it was, its drive).
    func source(forFileName name: String) -> ClipSource? {
        guard let id = SampleReferenceRules.referenceID(inFileName: name) else { return nil }
        lock.lock(); defer { lock.unlock() }
        return entries[id]
    }

    func isOffline(_ name: String) -> Bool {
        guard let id = SampleReferenceRules.referenceID(inFileName: name) else { return false }
        lock.lock(); defer { lock.unlock() }
        return offlineIDs.contains(id)
    }

    /// What a sampler shows for a sound that didn't load: OFFLINE and the drive for a referenced
    /// one that can't be reached, else `missing` (the sampler's own words).
    func missingNote(fileName: String, name: String, missing: String) -> String {
        guard isOffline(fileName) else { return missing }
        let label = SampleReferenceRules.offlineLabel(volume: source(forFileName: fileName)?.volume)
        return "\(label): \(name) — connect the drive or relink in Settings › General"
    }

    /// Main thread. Relinked ids (Find Offline Sounds in Folder…): their new file is used from now
    /// on, held open, and every sampler using them loads it again.
    @discardableResult
    func relink(_ found: [(id: UUID, url: URL, source: ClipSource)], expected: [UUID: ClipSource]) -> Int {
        guard !found.isEmpty else { return 0 }
        var back: Set<String> = []
        var count = 0
        lock.lock()
        for f in found where offlineIDs.contains(f.id) && expected[f.id] != nil && entries[f.id] == expected[f.id] {
            count += 1
            held.removeValue(forKey: f.id)?.close()
            entries[f.id] = f.source
            held[f.id] = (f.url, ClipLocator.holdScopes(url: f.url, folderBookmark: f.source.folderBookmark))
            offlineIDs.remove(f.id)
            back.insert(SampleReferenceRules.referenceFileName(id: f.id, pathExtension: f.url.pathExtension))
        }
        lock.unlock()
        guard count > 0 else { return 0 }
        save()
        offlineDidChange()
        NotificationCenter.default.post(name: SampleReferences.cameBack, object: back)
        return count
    }

    /// Main thread: the look-again timer runs only while something is offline.
    private func offlineDidChange() {
        NotificationCenter.default.post(name: SampleReferences.offlineChanged, object: nil)
        let any = !offline.isEmpty
        if !any { watch?.invalidate(); watch = nil; return }
        guard watch == nil else { return }
        watch = Timer.scheduledTimer(withTimeInterval: SampleReferences.recheckSeconds, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.openLater(self.offline.map(\.id))
        }
    }

    /// Main thread: looks for every offline sound again (the app came back to the front).
    func recheckOffline() { openLater(offline.map(\.id)) }

    // MARK: Saving the list

    private func save() {
        let url = storeURL
        FileLoading.queue.async(flags: .barrier) {
            // Snapshot at the actual serialized write, not before queuing. Two callers on
            // different threads cannot publish an older captured registry after a newer one.
            self.lock.lock()
            let snapshot = Dictionary(uniqueKeysWithValues: self.entries.map { ($0.key.uuidString, $0.value) })
            self.lock.unlock()
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
