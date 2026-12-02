// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Project versions and backups
//
// Every song keeps its past in Documents/Versions/<song id>/ (in Files, beside the songs):
// - Backups: each Save first copies the file it is about to replace there (unless the newest
//   backup already holds exactly that), so the last ten saves can always be gone back to. The
//   oldest backup beyond ten is deleted.
// - Versions: Save Version… keeps the song as it is now under a name ("Before vocals"), for
//   good, until it is deleted by hand.
// A file is named "<yyyyMMdd-HHmmss>_<B or V>_<name>.dawbreaker", so the folder sorts by time
// and the list is read from the names alone. The project menu's Versions… lists them; Open
// Version makes that one the song (the song as it was is saved as a backup first). Rename and
// duplicate keep the id, so a song's versions follow it. This file is the pure part (names,
// pruning) plus the store's file work, checked on Linux by tools/projectversions/check.sh.

struct ProjectVersion: Identifiable, Equatable {
    let url: URL
    let date: Date
    let name: String
    let isBackup: Bool
    var id: URL { url }
}

enum ProjectVersions {
    /// Backups kept per song (named versions are never pruned).
    static let keepBackups = 10
    static let backupName = "Before Save"

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    /// A version name as typed, made safe for a file name: slashes, colons and underscores go
    /// (the underscore separates the parts), at most 40 characters, never empty.
    static func cleanName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|_\n\r\t")
        var out = String(s.unicodeScalars.map { bad.contains($0) ? " " : Character($0) })
        out = out.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        while out.hasPrefix(".") { out.removeFirst() }
        out = String(out.prefix(40)).trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? "Version" : out
    }

    static func fileName(date: Date, name: String, backup: Bool) -> String {
        "\(stamp.string(from: date))_\(backup ? "B" : "V")_\(cleanName(name)).dawbreaker"
    }

    /// The date, name and kind a version's file name holds; nil for any other file.
    static func parse(_ fileName: String) -> (date: Date, name: String, backup: Bool)? {
        guard fileName.hasSuffix(".dawbreaker") else { return nil }
        let stem = String(fileName.dropLast(".dawbreaker".count))
        let parts = stem.split(separator: "_", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let date = stamp.date(from: String(parts[0])), parts[1] == "B" || parts[1] == "V" else { return nil }
        return (date, String(parts[2]), parts[1] == "B")
    }

    /// The backups to delete: all but the newest `keep` (named versions never).
    static func toPrune(_ versions: [ProjectVersion], keep: Int = keepBackups) -> [ProjectVersion] {
        Array(versions.filter(\.isBackup).sorted { $0.date > $1.date }.dropFirst(keep))
    }

    /// "Dec 2, 2026 at 3:40 AM" in the iPad's own time and language.
    static func dateText(_ date: Date) -> String {
        DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
    }
}

extension ProjectStore {
    var versionsFolder: URL { documents.appendingPathComponent("Versions", isDirectory: true) }

    func versionsFolder(for id: UUID) -> URL {
        versionsFolder.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// Every version and backup of a song, newest first.
    func listVersions(of id: UUID) -> [ProjectVersion] {
        let folder = versionsFolder(for: id)
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.compactMap { url in
            ProjectVersions.parse(url.lastPathComponent).map { ProjectVersion(url: url, date: $0.date, name: $0.name, isBackup: $0.backup) }
        }.sorted { $0.date > $1.date }
    }

    /// The file a Save is about to replace, copied in as a backup (nothing when there is no file
    /// yet); then the oldest backups beyond the limit go. A failed copy never stops the save.
    func backUp(_ existing: URL, id: UUID, now: Date = Date()) {
        guard FileManager.default.fileExists(atPath: existing.path) else { return }
        // Saved again with nothing changed since the last backup: no second copy of it, so ten
        // backups are always ten different moments.
        if let last = listVersions(of: id).first(where: \.isBackup),
           let a = try? Data(contentsOf: last.url), let b = try? Data(contentsOf: existing), a == b { return }
        let folder = versionsFolder(for: id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = uniqueVersionURL(in: folder, date: now, name: ProjectVersions.backupName, backup: true)
        try? FileManager.default.copyItem(at: existing, to: target)
        for old in ProjectVersions.toPrune(listVersions(of: id)) { try? FileManager.default.removeItem(at: old.url) }
    }

    /// Save Version…: the song as it is now, kept under `name` until deleted.
    @discardableResult
    func saveVersion(_ project: Project, name: String, now: Date = Date()) throws -> ProjectVersion {
        let folder = versionsFolder(for: project.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = uniqueVersionURL(in: folder, date: now, name: name, backup: false)
        try writeProject(project, to: url)
        return ProjectVersion(url: url, date: now, name: ProjectVersions.cleanName(name), isBackup: false)
    }

    func loadVersion(_ v: ProjectVersion) throws -> Project { try load(v.url) }

    /// A song file that can't be read (damaged, cut short): the newest backup or version of
    /// the song called `name` that still reads, from any song's folder (the damaged file's id
    /// can't be read either). Nil when there is none.
    func newestReadableCopy(named name: String) -> (project: Project, version: ProjectVersion)? {
        let folders = (try? FileManager.default.contentsOfDirectory(at: versionsFolder, includingPropertiesForKeys: nil)) ?? []
        var best: (project: Project, version: ProjectVersion)? = nil
        for folder in folders {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            // Newest first; the first that reads is this folder's candidate.
            for v in listVersions(of: id) {
                if let b = best, v.date <= b.version.date { break }
                guard let p = try? load(v.url) else { continue }
                if p.name.caseInsensitiveCompare(name) == .orderedSame { best = (p, v) }
                break
            }
        }
        return best
    }

    func deleteVersion(_ v: ProjectVersion) { try? FileManager.default.removeItem(at: v.url) }

    /// Two saves in one second get different files (the second a second later in the name).
    private func uniqueVersionURL(in folder: URL, date: Date, name: String, backup: Bool) -> URL {
        var d = date
        var url = folder.appendingPathComponent(ProjectVersions.fileName(date: d, name: name, backup: backup))
        while FileManager.default.fileExists(atPath: url.path) {
            d = d.addingTimeInterval(1)
            url = folder.appendingPathComponent(ProjectVersions.fileName(date: d, name: name, backup: backup))
        }
        return url
    }
}
