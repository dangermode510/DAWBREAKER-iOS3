// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Sounds played from where they live (reference in place)
//
// Settings › General › Sample Files decides what happens to a sound that comes into the song:
//   Reference in Place (default)  the clip plays the user's own file where it sits (Files, an
//                                 external drive, iCloud Drive, another app's Files folder, the
//                                 Library); the song keeps a bookmark to it (AudioClip.source),
//                                 nothing is copied into the app.
//   Copy into Project             the old way: a copy in the project's Audio folder.
//
// What iPadOS lets us reference, and what it doesn't:
//   - Picked in Files (Import Audio…), dropped from the Files app, a Library Sample Folder, or
//     "Open in DAWBREAKER" from Files: the original file, bookmarkable → referenced.
//   - Already in the app's Library (Loops, Samples): referenced by its place in the Library.
//   - Shared from another app's share sheet, or dragged out of another app's own browser: iOS
//     hands over a COPY (Documents/Inbox, or a temporary drop file) that goes away; there is no
//     original to point at, so it is kept once (the drop: in the project's Audio folder; the
//     share sheet: in Library › Samples › Opened, which the clip then references).
//   - Recordings, bounces, Reverse / Transpose / stretch renders, stems: new audio the app made,
//     always in the project's Audio folder.
//
// Samplers (Q-Sampler, Sample to Keyboard, kit pads and zones, Step Sequencer lanes, DANGER
// CHOP, the reference sound of the matching EQ) follow the same setting: the sound's name in the
// instrument's state is "Ref-<id>.<ext>", and the id's bookmark lives in the app's sample
// reference list (Model/SampleReferences.swift), the way a copied sound's name points into the
// shared Audio folder. Library › Loops / Samples IMPORT FROM FILES links instead of copying:
// picked folders become Library Sample Folders, picked files are listed as links
// (Model/LibraryLinks.swift).
//
// A referenced file that can't be reached when the song opens (the drive unplugged, the file
// moved or deleted) leaves its clips OFFLINE: they play silence, show OFFLINE on the region and
// offer Relink… / Find Offline Sounds in Folder… in the clip menu. Nothing is ever copied in its
// place, and the song keeps its bookmarks, so plugging the drive back in brings them back
// (checked again when the app comes back to the front).
//
// This file is the pure part (no iOS calls), checked on Linux by tools/samplereference/check.sh.
// The iOS half: Model/ClipLocator.swift (bookmarks, scopes, the background look-up),
// Model/Session+SampleReference.swift (import, relink, Copy into Project).

/// Settings › General › Sample Files.
enum SampleImportMode: String, CaseIterable, Identifiable {
    case referenceInPlace = "Reference in Place"
    case copyIntoProject = "Copy into Project"
    var id: String { rawValue }
    static let standard: SampleImportMode = .referenceInPlace

    /// Settings › General › Sample Files: what the choice does, and what iPadOS can't reference.
    static func footer(_ mode: SampleImportMode) -> String {
        switch mode {
        case .referenceInPlace:
            return "Sounds picked in Files, dropped from the Files app, opened from Files, or from the Library play where they are (an external drive, iCloud Drive, the Library), in songs and in samplers: nothing is copied into the app, and Library imports are linked. Unplug the drive and their clips show OFFLINE until it is back, or relink them from the clip menu or with Find Offline Sounds below. A sound shared from another app's share sheet, or dragged out of another app, arrives as a copy iOS makes: that copy is kept once. Recordings, bounces and edits are always saved in the project."
        case .copyIntoProject:
            return "Every sound put in a song or a sampler, and every Library import, is copied into the app, so nothing needs the drive or folder it came from. Takes more space on the iPad."
        }
    }
}

/// What a sound handed to the app is, as far as referencing goes.
enum SampleOrigin: Equatable {
    /// The user's own file (Files, an external drive, iCloud Drive): bookmark it.
    case original
    /// A sound in the app's own Library (Documents/Loops, Documents/Samples …): its path there.
    case library(String)
    /// A copy iOS made for us (Documents/Inbox, a drop's temporary file), the project's own
    /// Audio folder or the app's bundled sounds: there is nothing to point at that will last.
    case handedCopy
}

enum SampleReferenceRules {
    /// Where `path` sits. `documents`: the app's Documents folder; `audioFolder`: the project's
    /// Audio folder; `copied`: folders whose files are always copied (tmp, caches and a drop's
    /// copy go away; the app's own bundled sounds move with every update).
    /// Paths are compared as standardized folder prefixes ("/a/b" never matches "/a/bc").
    static func origin(path: String, documents: String, audioFolder: String, copied: [String]) -> SampleOrigin {
        let p = standard(path)
        if copied.contains(where: { isInside(p, folder: $0) }) { return .handedCopy }
        if isInside(p, folder: audioFolder) { return .handedCopy }
        if isInside(p, folder: documents) {
            let rel = relative(p, to: documents)
            // iOS's Inbox copies (share sheet, Open In from another app) are never kept there.
            if rel == "Inbox" || rel.hasPrefix("Inbox/") { return .handedCopy }
            return rel.isEmpty ? .handedCopy : .library(rel)
        }
        return .original
    }

    /// Whether a sound of `origin` is referenced under `mode` (else it is copied).
    static func references(_ origin: SampleOrigin, mode: SampleImportMode) -> Bool {
        guard mode == .referenceInPlace else { return false }
        if case .handedCopy = origin { return false }
        return true
    }

    /// `path` inside `folder` (both standardized; `folder` itself counts).
    static func isInside(_ path: String, folder: String) -> Bool {
        let f = standard(folder)
        guard !f.isEmpty else { return false }
        let p = standard(path)
        return p == f || p.hasPrefix(f.hasSuffix("/") ? f : f + "/")
    }

    /// `path` relative to `folder` ("" when it is the folder; the path itself when outside).
    static func relative(_ path: String, to folder: String) -> String {
        let p = standard(path), f = standard(folder)
        guard isInside(p, folder: f) else { return p }
        return String(p.dropFirst(f.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Trailing slashes off, "/private" (how iOS sometimes spells its own folders) off the front,
    /// so the same folder always reads the same.
    static func standard(_ path: String) -> String {
        var p = path
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        if p.hasPrefix("/private/var/") { p.removeFirst("/private".count) }
        return p
    }

    // MARK: Samplers' sound names

    /// A sampler's sound name for reference `id` ("Ref-<id>.<ext>"; the extension kept so every
    /// reader that looks at it still sees an audio file).
    static func referenceFileName(id: UUID, pathExtension ext: String) -> String {
        "Ref-\(id.uuidString).\(ext.isEmpty ? "wav" : ext.lowercased())"
    }

    /// The reference id in a sampler's sound name, or nil for a copied sound.
    static func referenceID(inFileName name: String) -> UUID? {
        guard name.hasPrefix("Ref-") else { return nil }
        let rest = name.dropFirst(4)
        let id = rest.split(separator: ".", maxSplits: 1).first.map(String.init) ?? String(rest)
        return UUID(uuidString: id)
    }

    // MARK: Finding offline sounds again

    /// Find Offline Sounds in Folder…: for each offline clip's last path (`wanted`), the index
    /// of the candidate (paths of the audio files found under the picked folder) that matches it
    /// best, or nil. A candidate must have the same file name (any case); among several, the
    /// one sharing the longest run of folder names at the end of the path wins (a drive mounted
    /// under a new name keeps "Drums/Kicks/Kick 1.wav"); a tie that can't be broken stays nil,
    /// so a sound is never relinked to the wrong file by guessing.
    static func matches(wanted: [String], candidates: [String]) -> [Int?] {
        let split: (String) -> [String] = { $0.split(separator: "/").map { $0.lowercased() } }
        let cand = candidates.map(split)
        var byName: [String: [Int]] = [:]
        for (i, c) in cand.enumerated() { if let n = c.last { byName[n, default: []].append(i) } }
        return wanted.map { w in
            let parts = split(w)
            guard let name = parts.last, let options = byName[name], !options.isEmpty else { return nil }
            if options.count == 1 { return options[0] }
            let scored = options.map { (i: $0, s: sharedTail(parts, cand[$0])) }
            let best = scored.map(\.s).max() ?? 0
            let top = scored.filter { $0.s == best }
            return top.count == 1 ? top[0].i : nil
        }
    }

    /// How many path parts `a` and `b` share at their ends.
    static func sharedTail(_ a: [String], _ b: [String]) -> Int {
        var n = 0
        while n < a.count, n < b.count, a[a.count - 1 - n] == b[b.count - 1 - n] { n += 1 }
        return n
    }

    // MARK: What the user is told

    /// When a song opens (or the app comes back) with sounds that can't be reached ("" = none).
    static func offlineMessage(count: Int, volumes: [String]) -> String {
        guard count > 0 else { return "" }
        let what = count == 1 ? "1 SOUND IS OFFLINE" : "\(count) SOUNDS ARE OFFLINE"
        let drives = Array(Set(volumes.filter { !$0.isEmpty })).sorted()
        switch drives.count {
        case 0: return what + " — RELINK FROM THE CLIP MENU"
        case 1: return what + " — CONNECT “\(drives[0].uppercased())” OR RELINK"
        default: return what + " — CONNECT \(drives.count) DRIVES OR RELINK"
        }
    }

    /// After offline sounds came back by themselves (drive plugged in again).
    static func backOnlineMessage(count: Int) -> String {
        guard count > 0 else { return "" }
        return count == 1 ? "1 OFFLINE SOUND IS BACK" : "\(count) OFFLINE SOUNDS ARE BACK"
    }

    /// After Find Offline Sounds in Folder….
    static func relinkMessage(found: Int, of total: Int) -> String {
        if total == 0 { return "NO OFFLINE SOUNDS" }
        if found == 0 { return "NONE OF THE OFFLINE SOUNDS ARE IN THAT FOLDER" }
        if found == total { return found == 1 ? "1 SOUND RELINKED" : "ALL \(found) SOUNDS RELINKED" }
        return "\(found) OF \(total) SOUNDS RELINKED"
    }

    /// The line shown on an offline region and as its menu's heading.
    static func offlineLabel(volume: String?) -> String {
        guard let v = volume, !v.isEmpty else { return "OFFLINE" }
        return "OFFLINE · \(v.uppercased())"
    }
}

/// A copy/relink operation belongs to the project and the deck opening it started in. A DUB
/// can preserve region/clip IDs, and reopening the same tape can preserve the project ID.
/// Check both identities and the originating media, ignoring only non-media readouts/labels.
struct SampleReferenceEditTicket {
    private struct Media: Equatable {
        let id: UUID
        let source: ClipSource?
        let fileName: String
        let sampleRate: Double
        let frames: Int64
        let channels: Int
        init(_ clip: AudioClip) {
            id = clip.id; source = clip.source; fileName = clip.fileName
            sampleRate = clip.sampleRate; frames = clip.frames; channels = clip.channels
        }
    }
    let projectID: UUID
    let epoch: Int
    private let media: [Media]
    init(projectID: UUID, epoch: Int, clips: [AudioClip]) {
        self.projectID = projectID; self.epoch = epoch
        media = clips.map(Media.init)
    }
    func isCurrent(projectID: UUID, epoch: Int) -> Bool {
        self.projectID == projectID && self.epoch == epoch
    }
    func matches(projectID: UUID, epoch: Int, clips current: [AudioClip]) -> Bool {
        guard isCurrent(projectID: projectID, epoch: epoch) else { return false }
        // A Collect can include thousands of clips; linear lookup, not a nested scan on main.
        let indexed = Dictionary(current.map { ($0.id, Media($0)) }, uniquingKeysWith: { first, _ in first })
        guard indexed.count == current.count else { return false }
        return media.allSatisfy { indexed[$0.id] == $0 }
    }
}

/// Owns only newly copied files in an exclusive, randomly named directory in the project's
/// Audio folder. A cancelled copy cannot publish data into another project or leave a batch
/// of unreachable audio files. Source URLs are never removed or renamed. Moving the staged
/// files into the same parent filesystem publishes them without re-copying audio on main.
final class SampleReferenceCopyBatch {
    private let folder: URL
    private let staging: URL
    private var ownsStaging = false
    private var staged: [UUID: String] = [:]
    private var published: [UUID: String] = [:]
    private let fm = FileManager.default
    init?(folder: URL) {
        self.folder = folder
        staging = folder.appendingPathComponent(".collect-" + UUID().uuidString, isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            // This exact location did not exist; never take ownership of an existing folder.
            guard !fm.fileExists(atPath: staging.path), (try? fm.destinationOfSymbolicLink(atPath: staging.path)) == nil else { return nil }
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
            ownsStaging = true
        } catch { return nil }
    }
    func copy(id: UUID, url: URL) {
        let name = UUID().uuidString + "." + (url.pathExtension.isEmpty ? "wav" : url.pathExtension)
        let destination = staging.appendingPathComponent(name)
        guard (try? fm.copyItem(at: url, to: destination)) != nil else { return }
        let values = try? destination.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values?.isRegularFile == true, values?.isSymbolicLink != true,
              (try? fm.destinationOfSymbolicLink(atPath: destination.path)) == nil else { return }
        staged[id] = name
    }
    func publish() -> [UUID: String] {
        for (id, name) in staged {
            let target = folder.appendingPathComponent(name)
            // moveItem itself refuses a preexisting destination.
            if (try? fm.moveItem(at: staging.appendingPathComponent(name), to: target)) != nil { published[id] = name }
        }
        staged.removeAll()
        return published
    }
    /// Only names verified to be attached to the committed project become permanent. Undo
    /// needs those files too; neither this class nor a later cancellation removes them.
    func keep(_ adopted: Set<UUID>) { for id in adopted { published.removeValue(forKey: id) } }
    deinit {
        // No user-supplied destination is removed. Both staging and published filenames were
        // created by this batch and never reused; published entries remain here only if no
        // project edit adopted them.
        guard ownsStaging else { return }
        for name in published.values { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        try? fm.removeItem(at: staging)
    }
}
