// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: loading sounds off the main thread (Model/FileLoading.swift), R FILE LOADING
//
// Pure: the cloud-state rule, the wait (with a fake clock), cancelling, the messages. Also run
// on Linux by tools/fileloading/check.sh. The Library preview and drop checks (the preview
// opens nothing on the main thread, a newer tap wins, a drop keeps only ready sounds) are in
// FileLoadingSessionSelfTest.

enum FileLoadingSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let current = "NSURLUbiquitousItemDownloadingStatusCurrent"
        let downloaded = "NSURLUbiquitousItemDownloadingStatusDownloaded"
        let notDownloaded = "NSURLUbiquitousItemDownloadingStatusNotDownloaded"

        // Where a file stands.
        check(FileReadiness.of(isUbiquitous: false, status: nil, isDownloading: nil, hasError: false) == .local
              && FileReadiness.of(isUbiquitous: nil, status: nil, isDownloading: nil, hasError: false) == .local,
              "R FILE LOADING: a file that isn't in iCloud must read at once")
        check(FileReadiness.of(isUbiquitous: true, status: current, isDownloading: false, hasError: false) == .local
              && FileReadiness.of(isUbiquitous: true, status: downloaded, isDownloading: false, hasError: false) == .local,
              "R FILE LOADING: an iCloud file already on the iPad (current or an older copy) must read at once")
        check(FileReadiness.of(isUbiquitous: true, status: notDownloaded, isDownloading: false, hasError: false) == .needsDownload,
              "R FILE LOADING: an iCloud placeholder must be downloaded before anything reads it")
        check(FileReadiness.of(isUbiquitous: true, status: notDownloaded, isDownloading: true, hasError: false) == .downloading,
              "R FILE LOADING: a file already coming down must be waited on, not asked for again")
        check(FileReadiness.of(isUbiquitous: true, status: notDownloaded, isDownloading: false, hasError: true) == .failed,
              "R FILE LOADING: a download the provider refused must fail, not wait forever")

        // The wait: asks once, polls, finishes when the file lands.
        do {
            var states: [FileReadiness] = [.needsDownload, .needsDownload, .downloading, .downloading, .local]
            var asks = 0, slept: TimeInterval = 0
            let r = FileLoading.waitUntilLocal(state: { states.count > 1 ? states.removeFirst() : states[0] },
                                               request: { asks += 1; return true }, ticket: LoadTicket(),
                                               limit: 10, step: 0.1, sleep: { slept += $0 })
            check(r == .local && asks == 1, "R FILE LOADING: a placeholder must be asked for exactly once, then waited on until it is local")
            check(abs(slept - 0.4) < 0.0001, "R FILE LOADING: the wait must check every step, no more")
        }
        do {
            var slept: TimeInterval = 0
            let r = FileLoading.waitUntilLocal(state: { .local }, request: { true }, ticket: LoadTicket(), sleep: { slept += $0 })
            check(r == .local && slept == 0, "R FILE LOADING: a local file must not wait at all")
        }
        do {
            var slept: TimeInterval = 0
            let r = FileLoading.waitUntilLocal(state: { .downloading }, request: { true }, ticket: LoadTicket(),
                                               limit: 2, step: 0.5, sleep: { slept += $0 })
            check(r == .timedOut && abs(slept - 2) < 0.0001, "R FILE LOADING: a download that never lands must give up at the time limit")
        }
        do {
            let r = FileLoading.waitUntilLocal(state: { .needsDownload }, request: { false }, ticket: LoadTicket(), sleep: { _ in })
            check(r == .failed, "R FILE LOADING: a download iOS refuses to start must fail at once")
            let f = FileLoading.waitUntilLocal(state: { .failed }, request: { true }, ticket: LoadTicket(), sleep: { _ in })
            check(f == .failed, "R FILE LOADING: a provider error must end the wait")
        }
        do {
            let ticket = LoadTicket()
            var polls = 0
            let r = FileLoading.waitUntilLocal(state: { polls += 1; if polls == 3 { ticket.cancel() }; return .downloading },
                                               request: { true }, ticket: ticket, limit: 100, step: 0.1, sleep: { _ in })
            check(r == .cancelled && polls == 3, "R FILE LOADING: a newer tap (cancel) must stop the wait at the next check")
            let done = LoadTicket()
            done.cancel()
            var touched = false
            let c = FileLoading.waitUntilLocal(state: { touched = true; return .local }, request: { true }, ticket: done, sleep: { _ in })
            check(c == .cancelled && !touched, "R FILE LOADING: a cancelled load must not touch the file")
        }
        do {
            let ticket = LoadTicket()
            let group = DispatchGroup()
            for _ in 0..<8 { DispatchQueue.global().async(group: group) { ticket.cancel(); _ = ticket.isCancelled } }
            group.wait()
            check(ticket.isCancelled, "R FILE LOADING: a ticket must be safe to cancel and read from any thread")
        }

        // What the user is told.
        check(FileLoading.waitingMessage(downloading: 0).isEmpty
              && FileLoading.waitingMessage(downloading: 1) == "DOWNLOADING SOUND FROM ICLOUD…"
              && FileLoading.waitingMessage(downloading: 3) == "DOWNLOADING 3 SOUNDS FROM ICLOUD…",
              "R FILE LOADING: the control bar must say how many sounds are downloading")
        check(FileLoading.skippedMessage(skipped: 0, total: 4).isEmpty
              && FileLoading.skippedMessage(skipped: 1, total: 4) == "1 OF 4 SOUNDS COULDN'T DOWNLOAD — SKIPPED"
              && FileLoading.skippedMessage(skipped: 1, total: 1).hasPrefix("COULDN'T DOWNLOAD THAT SOUND"),
              "R FILE LOADING: sounds that couldn't come down must be reported, not dropped silently")
    }
}
