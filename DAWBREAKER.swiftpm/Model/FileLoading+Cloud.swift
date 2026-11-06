// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Bringing a sound down from iCloud / Files before anything reads it
//
// The iOS half of Model/FileLoading.swift. Everything here runs on a background queue; the
// main thread only hears the result. See that file for why (build 30's watchdog kill).

extension FileLoading {
    /// Background work for user files. Concurrent: a file stuck on a slow provider never holds
    /// up the next one the user taps.
    static let queue = DispatchQueue(label: "DAWBREAKER.FileLoading", qos: .userInitiated, attributes: .concurrent)
    /// Posted on the main thread with a control-bar message (`object` is the String); the
    /// Session flashes it (Model/Session.swift).
    static let message = Notification.Name("DAWBREAKER.FileLoadingMessage")

    static func post(_ text: String) {
        guard !text.isEmpty else { return }
        let send = { NotificationCenter.default.post(name: message, object: text) }
        if Thread.isMainThread { send() } else { DispatchQueue.main.async(execute: send) }
    }

    /// The file's cloud state, read fresh (cached resource values would never change).
    static func readiness(_ url: URL) -> FileReadiness {
        var u = url
        u.removeAllCachedResourceValues()
        let v = try? u.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey,
                                                .ubiquitousItemIsDownloadingKey, .ubiquitousItemDownloadingErrorKey])
        return FileReadiness.of(isUbiquitous: v?.isUbiquitousItem, status: v?.ubiquitousItemDownloadingStatus?.rawValue,
                                isDownloading: v?.ubiquitousItemIsDownloading, hasError: v?.ubiquitousItemDownloadingError != nil)
    }

    /// Background thread only (it waits). The caller has the file's security scope open.
    /// iCloud Drive files are asked for and waited on (cancellable, `downloadLimit`); then a
    /// coordinated read makes any other Files provider (Dropbox, a server, a USB drive) hand over
    /// the real bytes, so the read that follows never has to fetch anything.
    /// `onDownloading` runs (on this thread) once if the file wasn't on the iPad.
    static func makeLocal(_ url: URL, ticket: LoadTicket, onDownloading: (() -> Void)? = nil) -> Wait {
        guard !Thread.isMainThread else {
            assertionFailure("FileLoading.makeLocal waits; never call it on the main thread")
            return .failed
        }
        var told = false
        let wait = waitUntilLocal(state: {
            let r = readiness(url)
            if r != .local, !told { told = true; onDownloading?() }
            return r
        }, request: {
            (try? FileManager.default.startDownloadingUbiquitousItem(at: url)) != nil
        }, ticket: ticket)
        guard wait == .local, !ticket.isCancelled else { return ticket.isCancelled ? .cancelled : wait }
        var coordinated = false
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { _ in coordinated = true }
        if ticket.isCancelled { return .cancelled }
        return coordinated && error == nil ? .local : .failed
    }

    /// Opens a Sample Folder's security scope from its bookmark and returns how to close it.
    /// Any thread. nil bookmark = nothing to open.
    static func openScope(_ bookmark: Data?) -> () -> Void {
        guard let bookmark else { return {} }
        var stale = false
        guard let root = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return {} }
        let open = root.startAccessingSecurityScopedResource()
        return { if open { root.stopAccessingSecurityScopedResource() } }
    }

    /// Makes `urls` local in the background (inside `bookmark`'s Sample Folder scope and each
    /// file's own scope), says in the control bar when sounds are downloading or were skipped,
    /// then calls `done` on the main thread with the ones that are ready, in order. Files that
    /// are already on the iPad cost one trip to the background and back.
    static func whenLocal(_ urls: [URL], bookmark: Data?, ticket: LoadTicket = LoadTicket(), done: @escaping ([URL]) -> Void) {
        whenLocal(listing: { urls }, bookmark: bookmark, ticket: ticket, done: done)
    }

    /// The same, with the file list itself made in the background inside the scope (a dropped
    /// folder's sounds: listing a cloud folder can wait on the provider too).
    static func whenLocal(listing: @escaping () -> [URL], bookmark: Data?, ticket: LoadTicket = LoadTicket(), done: @escaping ([URL]) -> Void) {
        queue.async {
            let close = openScope(bookmark)
            defer { close() }
            let urls = listing()
            var downloading = 0
            var ready: [URL] = []
            for url in urls {
                if ticket.isCancelled { return }
                let own = url.startAccessingSecurityScopedResource()
                let wait = makeLocal(url, ticket: ticket) {
                    downloading += 1
                    post(waitingMessage(downloading: downloading))
                }
                if own { url.stopAccessingSecurityScopedResource() }
                if wait == .cancelled { return }
                if wait == .local { ready.append(url) }
            }
            post(skippedMessage(skipped: urls.count - ready.count, total: urls.count))
            DispatchQueue.main.async {
                guard !ticket.isCancelled else { return }
                done(ready)
            }
        }
    }
}
