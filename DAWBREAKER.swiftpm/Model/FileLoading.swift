// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Loading the user's sound files without freezing the app
//
// Build 30 was killed by iOS (watchdog 0x8BADF00D): a tap on a sound in Library › Sample
// Folders opened it with AVAudioPlayer on the main thread, and the file lived in iCloud Drive
// (or another Files provider) without being on the iPad yet. Reading a file like that makes
// iOS fetch it first, inside read(), so the main thread waited on the network until the
// watchdog killed the app.
//
// The rule now: a sound the user picked from Files is never opened on the main thread before
// it is on the iPad. Model/FileLoading+Cloud.swift asks iOS to download it on a background
// thread (`FileLoading.makeLocal`), waits here (`waitUntilLocal`, cancellable, with a time
// limit), and only then is it read: the Library preview opens its player in the background too,
// and drops / Files imports go on once their sounds are local.
//
// This file is the pure part (no iOS calls), checked on Linux by tools/fileloading/check.sh.

/// Where a file stands before it can be read without waiting on the network.
enum FileReadiness: Equatable {
    /// On the iPad (or not a cloud file at all): read it now.
    case local
    /// A cloud placeholder: ask for it, then wait.
    case needsDownload
    /// Already on its way down: just wait.
    case downloading
    /// The provider says it can't be fetched (offline, quota, deleted on the server).
    case failed

    /// iOS's ubiquitous-item answers as plain values. `status` is the raw value of
    /// URLUbiquitousItemDownloadingStatus ("…Current", "…Downloaded", "…NotDownloaded").
    /// A file that isn't a cloud file, or whose status can't be read, is treated as local:
    /// nothing better can be done than to read it.
    static func of(isUbiquitous: Bool?, status: String?, isDownloading: Bool?, hasError: Bool) -> FileReadiness {
        guard isUbiquitous == true, let status else { return .local }
        // ("…NotDownloaded" also ends in "Downloaded": it is the one case that isn't local.)
        if status.hasSuffix("Current") || (status.hasSuffix("Downloaded") && !status.hasSuffix("NotDownloaded")) { return .local }
        if hasError { return .failed }
        return isDownloading == true ? .downloading : .needsDownload
    }
}

/// A load the user can walk away from: a newer tap, closing the Library, or a time limit
/// cancels it. Safe to read from any thread.
final class LoadTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }
}

enum FileLoading {
    enum Wait: Equatable {
        case local
        case cancelled
        case timedOut
        case failed
    }

    /// How long one file may take to come down before it is skipped / reported.
    static let downloadLimit: TimeInterval = 90
    /// How often the download is checked while waiting.
    static let pollStep: TimeInterval = 0.1

    /// Background thread only. Asks for the file once if it is a placeholder, then checks every
    /// `step` until it is local, the ticket is cancelled, the provider fails, or `limit` passes.
    /// `state` reads the file's readiness fresh each time; `request` starts the download;
    /// `sleep` waits (injected so the rule can be checked without real time passing).
    static func waitUntilLocal(state: () -> FileReadiness,
                               request: () -> Bool,
                               ticket: LoadTicket,
                               limit: TimeInterval = downloadLimit,
                               step: TimeInterval = pollStep,
                               sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) -> Wait {
        var waited: TimeInterval = 0
        var asked = false
        while true {
            if ticket.isCancelled { return .cancelled }
            switch state() {
            case .local: return .local
            case .failed: return .failed
            case .needsDownload where !asked:
                asked = true
                if !request() { return .failed }
            case .needsDownload, .downloading:
                break
            }
            if waited >= limit { return .timedOut }
            sleep(step)
            waited += step
        }
    }

    /// What the user is told while sounds come down from the cloud ("" = nothing to say).
    static func waitingMessage(downloading: Int) -> String {
        switch downloading {
        case ..<1: return ""
        case 1: return "DOWNLOADING SOUND FROM ICLOUD…"
        default: return "DOWNLOADING \(downloading) SOUNDS FROM ICLOUD…"
        }
    }

    /// After a wait: what the user is told about the sounds that didn't come down.
    static func skippedMessage(skipped: Int, total: Int) -> String {
        guard skipped > 0 else { return "" }
        if skipped == total {
            return total == 1 ? "COULDN'T DOWNLOAD THAT SOUND — CHECK THE CONNECTION" : "COULDN'T DOWNLOAD THOSE SOUNDS — CHECK THE CONNECTION"
        }
        return "\(skipped) OF \(total) SOUNDS COULDN'T DOWNLOAD — SKIPPED"
    }
}
