// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Library › Loops / Samples: sounds linked where they live
//
// With Settings › General › Sample Files on Reference in Place, IMPORT FROM FILES copies nothing
// (Model/SampleReference.swift):
//   - a picked folder becomes a Library Sample Folder (browsed where it is, like adding it there);
//   - picked sounds are kept as links: a bookmark each, listed at the top of Loops / Samples with
//     a link mark, previewed, analysed, searched and dragged like imported ones (the drag carries
//     the link's bookmark, so the song or sampler references the file in turn).
// A link whose file can't be reached shows OFFLINE on its row. Remove Link forgets it (the file
// is never touched). Copy into Project mode imports by copying, as before.
// The list is kept on the iPad (Application Support/DAWBREAKER/LibraryLinks-<Loops|Samples>.json).

struct LibraryLink: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var bookmark: Data
    /// Where it was last found (shown when it is offline).
    var path: String
    var volume: String? = nil
}

extension ImportedSounds {
    private var linksURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("DAWBREAKER/LibraryLinks-\(rawValue).json")
    }

    /// The linked sounds, in the order they were linked. Any thread.
    var links: [LibraryLink] {
        guard let data = try? Data(contentsOf: linksURL) else { return [] }
        return (try? JSONDecoder().decode([LibraryLink].self, from: data)) ?? []
    }

    private func saveLinks(_ list: [LibraryLink]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: linksURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: linksURL, options: .atomic)
    }

    /// Reference in Place's IMPORT FROM FILES: folders become Sample Folders, sounds become links
    /// (each brought down from iCloud first, so its tempo and key can be found). `done` on the main
    /// thread with how many sounds were linked, folders added and items skipped.
    func linkFiles(_ urls: [URL], done: @escaping (_ linked: Int, _ folders: Int, _ skipped: Int) -> Void) {
        let isFolder: (URL) -> Bool = { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        var folders = 0, skipped = 0
        for url in urls where isFolder(url) {
            if SampleFolders.addFolder(url) { folders += 1 } else { skipped += 1 }
        }
        let sounds = urls.filter { !isFolder($0) }
        let addedFolders = folders, skippedFolders = skipped
        FileLoading.queue.async {
            var skipped = skippedFolders
            var list = self.links
            var linked: [URL] = []
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            let home: String? = docs.flatMap { try? $0.resourceValues(forKeys: [.volumeNameKey]).volumeName }
            for url in sounds {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard SampleFolders.audioExtensions.contains(url.pathExtension.lowercased()),
                      FileLoading.makeLocal(url, ticket: LoadTicket()) == .local,
                      ImportLimits.refusal(url, kind: .audio) == nil,
                      let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
                else { skipped += 1; continue }
                let path = url.standardizedFileURL.path
                if list.contains(where: { $0.path == path }) { continue }      // linked already
                let drive: String? = try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName
                list.append(LibraryLink(name: url.deletingPathExtension().lastPathComponent, bookmark: bookmark, path: path,
                                        volume: drive == home ? nil : drive))
                linked.append(url)
            }
            self.saveLinks(list)
            let saved = list, newlyLinked = linked, skippedAll = skipped
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: ImportedSounds.changed, object: nil)
                // Tempo, key and scale, like imported sounds (their scope opened by `open`).
                for link in saved where newlyLinked.contains(where: { $0.standardizedFileURL.path == link.path }) {
                    if let url = LibraryLinks.open(link) { AudioAnalysisCenter.shared.analyse(url, backgroundStemEligible: true) }
                }
                done(newlyLinked.count, addedFolders, skippedAll)
            }
        }
    }

    /// Remove Link: the link is forgotten (the file itself is never touched).
    func removeLink(_ link: LibraryLink) {
        saveLinks(links.filter { $0.id != link.id })
        LibraryLinks.close(link)
        LibraryFavorites.shared.remove(LibraryFavorites.importedSoundID(URL(fileURLWithPath: link.path)))
        NotificationCenter.default.post(name: ImportedSounds.changed, object: nil)
    }
}

/// The linked sounds' files, opened once (security scope kept while the app runs, so preview,
/// analysis and drags read them like any Library sound).
enum LibraryLinks {
    private static let lock = NSLock()
    private static var opened: [UUID: URL] = [:]

    /// Any thread. The link's file with its scope open, or nil when it can't be reached (the
    /// drive is unplugged: the row says OFFLINE). Only the bookmark is resolved: nothing is read.
    static func open(_ link: LibraryLink) -> URL? {
        lock.lock()
        if let url = opened[link.id] { lock.unlock(); return url }
        lock.unlock()
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: link.bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let access = url.startAccessingSecurityScopedResource()
        guard FileManager.default.fileExists(atPath: url.path) else {
            if access { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        lock.lock()
        if let already = opened[link.id] {
            lock.unlock()
            if access { url.stopAccessingSecurityScopedResource() }
            return already
        }
        opened[link.id] = url
        lock.unlock()
        return url
    }

    static func close(_ link: LibraryLink) {
        lock.lock()
        let url = opened.removeValue(forKey: link.id)
        lock.unlock()
        url?.stopAccessingSecurityScopedResource()
    }
}
