// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
import CryptoKit

// MARK: - Files: save, load, autosave, recovery
//
// Projects live in the app's Documents folder (visible in Files as "On My iPad › DAWBREAKER")
// as `<name>.dawbreaker`, JSON inside. Autosave writes `Autosave/<id>.dawbreaker` shortly
// after an edit (Session+Files: every plug-in's live state and the song's view go in too), to
// a temporary file first and then an atomic rename, so a crash mid-write never leaves a half
// project. On launch the newest autosave is offered as recovery; opening a song whose autosave
// is newer than its file opens the autosave (the work since the last save).

final class ProjectStore {
    let documents: URL
    let autosaveFolder: URL
    let chainsFolder: URL
    /// Mixer strip menu › Save Patch: channel strip settings (.dbpatch) and whole track stacks (.dbstack).
    let patchesFolder: URL
    /// Imported audio lives here, one file per AudioClip (copied in on import).
    let audioFolder: URL
    /// Autosaves are written here, in order, off the main thread.
    private let autosaveQueue = DispatchQueue(label: "DAWBREAKER.autosave", qos: .utility)
    /// The app's own store: new tracks pick up this iPad's Set as Default for New patches. A
    /// self-test's throwaway store doesn't (its checks expect empty new tracks), unless it asks.
    var usesAppDefaults = false

    convenience init() {
        self.init(root: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory()))
        usesAppDefaults = true
    }

    /// The self-test uses a throwaway folder so it never touches real projects or autosaves.
    init(root: URL) {
        documents = root
        autosaveFolder = documents.appendingPathComponent("Autosave", isDirectory: true)
        chainsFolder = documents.appendingPathComponent("Chains", isDirectory: true)
        patchesFolder = documents.appendingPathComponent("Patches", isDirectory: true)
        audioFolder = documents.appendingPathComponent("Audio", isDirectory: true)
        for folder in [autosaveFolder, chainsFolder, patchesFolder, audioFolder] {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        recoverInterruptedRenames()
    }

    /// A crash between the two filesystem moves of a case-only rename may leave the
    /// intact old bytes in a hidden recovery file. Restore the old name only when free.
    private func recoverInterruptedRenames() {
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? []
        for file in entries where file.lastPathComponent.hasPrefix(".") && file.pathExtension == "rename-backup" {
            guard InputPath.inside(documents, file.lastPathComponent) == file,
                  let p = try? load(file),
                  ProjectRename.problem(p.name, current: "", takenStems: projectStems()) == nil else { continue }
            let target = url(for: p)
            guard InputPath.inside(documents, target.lastPathComponent, existing: false) == target,
                  let bytes = try? Data(contentsOf: file),
                  let id = try? Self.diskIdentity(bytes, at: target) else { continue }
            // If the new tape already published before the crash, leave the old bytes
            // hidden as a recovery copy instead of creating two active copies with one ID.
            guard !listProjects().contains(where: { (try? load($0))?.id == id }) else { continue }
            try? fm.moveItem(at: file, to: target)
        }
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }
    private static var decoder: JSONDecoder { JSONDecoder() }

    // A successful backup recovery may replace precisely the damaged bytes we inspected.
    // The original bytes and identity are retained until that write succeeds.
    private var recovered: [URL: (id: UUID, data: Data)] = [:]
    func allowRecoveredSave(_ project: Project, at url: URL) {
        autosaveQueue.sync {
            let target = self.url(for: project)
            guard let safe = InputPath.inside(documents, url.lastPathComponent),
                  Self.sameTapeLocation(safe, url), Self.sameTapeLocation(safe, target),
                  (try? load(safe)) == nil, let data = try? Data(contentsOf: safe) else { return }
            recovered[target.standardizedFileURL] = (project.id, data)
        }
    }

    // MARK: Projects

    func url(for project: Project) -> URL {
        url(forName: project.name)
    }

    /// The file a project called `name` is saved as (Model/ProjectRename.swift).
    func url(forName name: String) -> URL {
        documents.appendingPathComponent("\(ProjectRename.fileStem(name)).dawbreaker")
    }

    /// The file names (without `.dawbreaker`) of every saved project, for the rename rule.
    func projectStems() -> [String] {
        listProjects().map { $0.deletingPathExtension().lastPathComponent }
    }

    /// Writes the song to its file; the file it replaces is kept as a backup first
    /// (Model/ProjectVersions.swift).
    func save(_ project: Project) throws {
        try autosaveQueue.sync {
            let target = url(for: project)
            try checkDestination(project, target: target)
            try saveToFile(project, target: target)
        }
    }

    /// Must be called on the persistence queue. An existing song is never overwritten
    /// merely because another project happens to have the same filename.
    private static func samePhysicalFile(_ a: URL, _ b: URL) -> Bool {
        let fm = FileManager.default
        guard let aa = try? fm.attributesOfItem(atPath: a.path),
              let bb = try? fm.attributesOfItem(atPath: b.path),
              let inode = aa[.systemFileNumber] as? NSNumber,
              let device = aa[.systemNumber] as? NSNumber else { return false }
        return inode == bb[.systemFileNumber] as? NSNumber && device == bb[.systemNumber] as? NSNumber
    }

    /// Foundation may return the same sandbox file with a different ancestor spelling
    /// (for example /var versus /private/var). Require the same leaf and physical parent
    /// and file, never accept a differently named hard link or a final symlink.
    static func sameTapeLocation(_ a: URL, _ b: URL) -> Bool {
        guard a.isFileURL, b.isFileURL, a.lastPathComponent == b.lastPathComponent else { return false }
        let fm = FileManager.default
        guard (try? fm.destinationOfSymbolicLink(atPath: a.path)) == nil,
              (try? fm.destinationOfSymbolicLink(atPath: b.path)) == nil else { return false }
        if a.standardizedFileURL.path == b.standardizedFileURL.path { return true }
        return samePhysicalFile(a.deletingLastPathComponent(), b.deletingLastPathComponent()) &&
               samePhysicalFile(a, b)
    }

    private func checkDestination(_ project: Project, target: URL) throws {
        if let why = ProjectRename.problem(project.name, current: project.name, takenStems: []) {
            throw ImportLimits.Refused(reason: why)
        }
        guard let safe = InputPath.inside(documents, target.lastPathComponent, existing: false),
              Self.sameTapeLocation(safe, target) else {
            throw ImportLimits.Refused(reason: "INVALID SONG FILE")
        }
        let fm = FileManager.default
        // Check case aliases as well, even on a case-sensitive filesystem.
        let aliases = listProjects().filter { $0.lastPathComponent.caseInsensitiveCompare(target.lastPathComponent) == .orderedSame }
        guard aliases.allSatisfy({ Self.sameTapeLocation($0, target) }) else {
            throw ImportLimits.Refused(reason: "ANOTHER PROJECT HAS THAT NAME")
        }
        if fm.fileExists(atPath: target.path) {
            if let saved = try? load(target) {
                guard saved.id == project.id else { throw ImportLimits.Refused(reason: "ANOTHER PROJECT HAS THAT NAME") }
            } else {
                guard let permit = recovered[target.standardizedFileURL], permit.id == project.id,
                      (try? Data(contentsOf: target)) == permit.data else {
                    throw ImportLimits.Refused(reason: "SONG FILE COULD NOT BE READ — SAVE AS A NEW TAPE")
                }
            }
        }
    }

    private func saveToFile(_ project: Project, target: URL) throws {
        backUp(target, id: project.id)
        try write(project, to: target)
        recovered[target.standardizedFileURL] = nil
        // The explicit save is ordered after all pending autosaves; removing the old
        // recovery file prevents a stale version from winning on close timestamps.
        try? FileManager.default.removeItem(at: autosaveURL(for: project.id))
    }

    /// A project written to any file the same safe way (temporary file, then a swap).
    func writeProject(_ project: Project, to url: URL) throws {
        try write(project, to: url)
    }

    private struct DiskIdentity: Decodable { var id: UUID? }

    /// Before project UUIDs were written, derive an identity from exact persisted bytes and
    /// their source path. It stays stable across Load/Save, but a different file or a foreign
    /// edit cannot claim that legacy tape. Modern files use their saved UUID unchanged.
    private static func diskIdentity(_ data: Data, at url: URL) throws -> UUID {
        if let id = try decoder.decode(DiskIdentity.self, from: data).id { return id }
        var sha = SHA256()
        sha.update(data: Data(url.standardizedFileURL.path.utf8))
        sha.update(data: Data([0]))
        sha.update(data: data)
        var b = Array(sha.finalize().prefix(16))
        b[6] = (b[6] & 0x0f) | 0x50
        b[8] = (b[8] & 0x3f) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    func load(_ url: URL) throws -> Project {
        if let why = ImportLimits.refusal(url, kind: .project, checkExtension: false) { throw ImportLimits.Refused(reason: why) }
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink != true else {
            throw ImportLimits.Refused(reason: "A SONG MUST BE A REGULAR FILE")
        }
        let data = try Data(contentsOf: url)
        var p = try ProjectStore.decoder.decode(Project.self, from: data)
        let managed = documents.appendingPathComponent(url.lastPathComponent)
        // A legacy missing-ID tape derives its identity from the store's consistent
        // path, even when a directory enumeration supplied an equivalent sandbox alias.
        p.id = try ProjectStore.diskIdentity(data, at: Self.sameTapeLocation(managed, url) ? managed : url)
        return try ProjectStore.migrate(p)
    }

    func delete(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    /// Deletes a project for good: its file and its autosaves, so the recovery prompt never
    /// brings it back (an autosave still being written lands first). Audio takes stay in the
    /// Audio folder (other projects can use them).
    @discardableResult
    func deleteProject(_ url: URL, id: UUID?) -> Bool {
        autosaveQueue.sync {
            guard let safe = InputPath.inside(documents, url.lastPathComponent),
                  Self.sameTapeLocation(safe, url) else { return false }
            do { try FileManager.default.removeItem(at: url) }
            catch { return false }
            if let id {
                try? FileManager.default.removeItem(at: autosaveURL(for: id))
                try? FileManager.default.removeItem(at: setAsideURL(for: id))
                try? FileManager.default.removeItem(at: versionsFolder(for: id))
            }
            return true
        }
    }

    /// Rename at the same transaction boundary as Save. A caller can supply the open
    /// tape's current state, rather than losing unsaved changes in its older disk copy.
    func rename(_ url: URL, to name: String, openProject: Project? = nil) throws -> URL {
        try autosaveQueue.sync {
            var p: Project
            if let openProject { p = openProject } else { p = try loadLatest(url) }
            let oldName = p.name
            if let why = ProjectRename.problem(name, current: oldName, takenStems: projectStems()) {
                throw ImportLimits.Refused(reason: why)
            }
            let target = self.url(forName: name)
            let fm = FileManager.default
            let exists = fm.fileExists(atPath: url.path)
            if exists {
                guard let safe = InputPath.inside(documents, url.lastPathComponent),
                      Self.sameTapeLocation(safe, url), let old = try? load(url), old.id == p.id else {
                    throw ImportLimits.Refused(reason: "ORIGINAL SONG FILE COULD NOT BE VERIFIED")
                }
            }
            guard let safe = InputPath.inside(documents, target.lastPathComponent, existing: false),
                  Self.sameTapeLocation(safe, target) else {
                throw ImportLimits.Refused(reason: "INVALID SONG FILE")
            }
            p.name = name
            if !exists || Self.sameTapeLocation(url, target) {
                try checkDestination(p, target: target)
                try saveToFile(p, target: target)
                return target
            }
            // Encode before touching the original. Keep its intact bytes in a uniquely
            // named recovery file while publishing the complete destination via a
            // no-overwrite move. The startup recovery handles a process death between
            // moves without leaving two visible tapes of the same identity.
            let staged = documents.appendingPathComponent("." + UUID().uuidString + ".tmp")
            let original = documents.appendingPathComponent("." + UUID().uuidString + ".rename-backup")
            defer { try? fm.removeItem(at: staged) }
            try ProjectStore.encoder.encode(p).write(to: staged, options: .atomic)
            if fm.fileExists(atPath: target.path) {
                let caseOnly = url.lastPathComponent.caseInsensitiveCompare(target.lastPathComponent) == .orderedSame
                guard caseOnly && Self.samePhysicalFile(url, target) else {
                    throw ImportLimits.Refused(reason: "ANOTHER PROJECT HAS THAT NAME")
                }
            }
            try fm.moveItem(at: url, to: original)
            do { try fm.moveItem(at: staged, to: target) }
            catch {
                do { try fm.moveItem(at: original, to: url) }
                catch { throw ImportLimits.Refused(reason: "RENAME FAILED; ORIGINAL PRESERVED AT \(original.lastPathComponent)") }
                throw error
            }
            backUp(original, id: p.id)
            // If cleanup fails the old contents remain in the hidden recovery file.
            try? fm.removeItem(at: original)
            try? fm.removeItem(at: autosaveURL(for: p.id))
            return target
        }
    }

    func duplicate(_ url: URL) throws -> URL {
        var p = try load(url)
        p.id = UUID()
        p.name = ProjectRename.firstFree(p.name, takenStems: projectStems())
        try save(p)
        return self.url(for: p)
    }

    /// Copies a .dawbreaker file picked in Files into the projects folder (refused past the song
    /// size limit or by another extension: Model/ImportLimits.swift). A picked folder is a project
    /// package: its song is imported with its sounds (Model/ProjectPackage.swift).
    func importProject(from picked: URL, requireAllPackageMedia: Bool = false) throws -> URL {
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }
        var source = picked
        var isFolder: ObjCBool = false
        if FileManager.default.fileExists(atPath: picked.path, isDirectory: &isFolder), isFolder.boolValue {
            let items = (try? FileManager.default.contentsOfDirectory(at: picked, includingPropertiesForKeys: nil)) ?? []
            guard let song = items.first(where: { $0.pathExtension == "dawbreaker" && InputPath.inside(picked, $0.lastPathComponent) != nil }) else {
                throw ImportLimits.Refused(reason: "NO SONG IN THIS FOLDER — PICK A PROJECT PACKAGE")
            }
            source = song
        }
        if let why = ImportLimits.refusal(source, kind: .project) { throw ImportLimits.Refused(reason: why) }
        var p = try load(source)
        guard Set(p.allChannels.map(\.id)).count == p.allChannels.count else { throw ImportLimits.Refused(reason: "DUPLICATE CHANNEL ID") }
        guard Set(p.audioClips.map(\.id)).count == p.audioClips.count else { throw ImportLimits.Refused(reason: "DUPLICATE AUDIO CLIP ID") }
        // An imported project has no authority over this device's existing audio, local
        // bookmarks or project filenames. Its package media is copied to fresh names.
        var references = p.audioClips.filter { !$0.isReferenced }.map(\.fileName)
        for c in p.allChannels {
            references += ProjectPackage.mediaNames(typeID: c.instrument?.source.internalTypeID, state: c.instrument?.auState)
            for case let slot? in c.rack.slots {
                references += ProjectPackage.mediaNames(typeID: slot.source.internalTypeID, state: slot.auState)
            }
            for case let slot? in c.midiRack.slots {
                references += ProjectPackage.mediaNames(typeID: slot.source.internalTypeID, state: slot.auState)
            }
        }
        let copied = importPackageAudio(beside: source, references: references)
        var committed = false
        defer {
            if !committed {
                for local in copied.values {
                    if let url = InputPath.inside(audioFolder, local, media: true) { try? FileManager.default.removeItem(at: url) }
                }
            }
        }
        // A generated interchange package has just been previewed. Refuse to publish
        // if a copy failed after the compatibility report, rather than silently making
        // previously verified media offline. The defer above rolls back only our copies.
        if requireAllPackageMedia, !Set(references).isSubset(of: Set(copied.keys)) {
            throw ImportLimits.Refused(reason: "COULDN’T COPY ALL IMPORTED AUDIO — CHECK FREE STORAGE")
        }
        for i in p.audioClips.indices {
            let old = p.audioClips[i].fileName
            if !p.audioClips[i].isReferenced, let local = copied[old] {
                p.audioClips[i].fileName = local
                p.audioClips[i].source = nil
            } else {
                // Keep the original label for Relink; do not resolve foreign path/bookmark data.
                let label = (old as NSString).lastPathComponent
                p.audioClips[i].fileName = InputPath.mediaLeaf(label) ? label : "Offline.wav"
                p.audioClips[i].source = ClipSource(path: p.audioClips[i].fileName)
            }
        }
        let localName: (String) -> String = { name in copied[name] ?? "Offline-" + UUID().uuidString + ".wav" }
        for id in p.allChannels.map(\.id) {
            p.update(id) { c in
                if var instrument = c.instrument {
                    instrument.auState = ProjectPackage.rewriteMedia(typeID: instrument.source.internalTypeID, state: instrument.auState, map: localName)
                    c.instrument = instrument
                }
                for i in c.midiRack.slots.indices {
                    if var slot = c.midiRack.slots[i] {
                        slot.auState = ProjectPackage.rewriteMedia(typeID: slot.source.internalTypeID, state: slot.auState, map: localName)
                        c.midiRack.slots[i] = slot
                    }
                }
                for i in c.rack.slots.indices {
                    if var slot = c.rack.slots[i] {
                        slot.auState = ProjectPackage.rewriteMedia(typeID: slot.source.internalTypeID, state: slot.auState, map: localName)
                        // Impulses were never included in a project package; don't bind a foreign name locally.
                        slot.impulseFile = nil; slot.impulseName = nil
                        c.rack.slots[i] = slot
                    }
                }
            }
        }
        p.id = UUID()
        let cleanName = ProjectRename.importName(p.name)
        p.name = ProjectRename.firstFree(cleanName, takenStems: projectStems())
        let target = url(for: p)
        guard InputPath.inside(documents, target.lastPathComponent, existing: false) == target else {
            throw ImportLimits.Refused(reason: "INVALID IMPORT DESTINATION")
        }
        // Publish only a complete new tape. moveItem refuses an existing destination even
        // if another import created it between the name check and the atomic move.
        let temporary = documents.appendingPathComponent("." + UUID().uuidString + ".dawbreaker")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try ProjectStore.encoder.encode(p).write(to: temporary, options: .atomic)
        try FileManager.default.moveItem(at: temporary, to: target)
        committed = true
        return target
    }

    /// A song imported from a project package (Model/ProjectPackage.swift): the package's Audio
    /// folder's sounds are copied into this iPad's Audio folder, never over a file already there.
    private func importPackageAudio(beside source: URL, references: [String]) -> [String: String] {
        let pack = source.deletingLastPathComponent().appendingPathComponent(ProjectPackage.audioFolderName, isDirectory: true)
        let fm = FileManager.default
        guard pack.resolvingSymlinksInPath().standardizedFileURL != audioFolder.resolvingSymlinksInPath().standardizedFileURL,
              let names = try? fm.contentsOfDirectory(atPath: pack.path) else { return [:] }
        var result: [String: String] = [:]
        var total: Int64 = 0
        for name in ProjectPackage.namedFiles(available: names, references: references) {
            guard result.count < 4096, let from = InputPath.inside(pack, name, media: true),
                  ImportLimits.refusal(from, kind: .audio, checkExtension: false) == nil,
                  let size = try? from.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0,
                  total <= 8 * 1024 * ImportLimits.mebibyte - Int64(size) else { continue }
            let local = UUID().uuidString + "." + from.pathExtension.lowercased()
            guard let target = InputPath.inside(audioFolder, local, media: true, existing: false),
                  !fm.fileExists(atPath: target.path) else { continue }
            if (try? fm.copyItem(at: from, to: target)) != nil { result[name] = local; total += Int64(size) }
        }
        return result
    }

    func modifiedDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    func listProjects() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return items.filter { $0.pathExtension == "dawbreaker" }
            .sorted { (modified($0) ?? .distantPast) > (modified($1) ?? .distantPast) }
    }

    // MARK: Autosave

    func autosaveURL(for id: UUID) -> URL { autosaveFolder.appendingPathComponent("\(id.uuidString).dawbreaker") }
    /// Where a recovery turned down (Start fresh) is kept: never offered again, never deleted.
    private func setAsideURL(for id: UUID) -> URL { autosaveFolder.appendingPathComponent("\(id.uuidString).declined") }

    /// Writes `project` (already holding its plug-ins' live states) as its autosave, off the
    /// main thread; `wait` (the app going to the background) returns once it is on disk.
    func writeAutosave(_ project: Project, wait: Bool = false,
                       completion: ((Result<Void, Error>) -> Void)? = nil) {
        let target = autosaveURL(for: project.id)
        let work: () -> Result<Void, Error> = { [self] in Result { try write(project, to: target) } }
        if wait { let result = autosaveQueue.sync(execute: work); completion?(result) }
        else {
            autosaveQueue.async {
                let result = work()
                DispatchQueue.main.async { completion?(result) }
            }
        }
    }

    /// An autosave that holds work newer than its project's own saved file (or a song never saved).
    private func holdsNewerWork(_ autosave: URL, than saved: URL) -> Bool {
        guard let autoDate = modified(autosave) else { return false }
        guard let savedDate = modified(saved) else { return true }
        return autoDate > savedDate
    }

    /// The newest autosave, if any, for the recovery prompt.
    func newestAutosave() -> (url: URL, project: Project)? {
        let items = (try? FileManager.default.contentsOfDirectory(at: autosaveFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let sorted = items.filter { $0.pathExtension == "dawbreaker" }
            .sorted { (modified($0) ?? .distantPast) > (modified($1) ?? .distantPast) }
        for url in sorted {
            guard let p = try? load(url), url.lastPathComponent == autosaveURL(for: p.id).lastPathComponent,
                  holdsNewerWork(url, than: self.url(for: p)) else { continue }
            return (url, p)
        }
        return nil
    }

    /// The song at `url` as it was last left: its file, or its autosave when that is newer (the
    /// app was closed or stopped before a save), so nothing set since the last save is lost.
    func loadLatest(_ url: URL) throws -> Project {
        var saved = try load(url)
        let expected = self.url(for: saved)
        // Files can rename or copy a tape outside DAWBREAKER. Never save an opened
        // external copy back over its original just because the JSON name still matches.
        if !Self.sameTapeLocation(expected, url) {
            // Case-only renames on a case-insensitive volume still refer to one
            // directory entry. A hard link in another directory or with a different
            // name is not authority to save over the original tape.
            let names = Set(listProjects().map(\.lastPathComponent))
            let caseAlias = expected.lastPathComponent.caseInsensitiveCompare(url.lastPathComponent) == .orderedSame &&
                Self.samePhysicalFile(expected.deletingLastPathComponent(), url.deletingLastPathComponent()) &&
                Self.samePhysicalFile(expected, url) &&
                !(names.contains(expected.lastPathComponent) && names.contains(url.lastPathComponent))
            if FileManager.default.fileExists(atPath: expected.path),
               !caseAlias, (try? load(expected))?.id == saved.id {
                throw ImportLimits.Refused(reason: "DUPLICATE PROJECT ID — IMPORT THE COPY AS A NEW TAPE")
            }
            let stem = url.deletingPathExtension().lastPathComponent
            if let why = ProjectRename.problem(stem, current: stem, takenStems: []) { throw ImportLimits.Refused(reason: why) }
            saved.name = stem
        }
        let auto = autosaveURL(for: saved.id)
        if holdsNewerWork(auto, than: url), var newer = try? load(auto), newer.id == saved.id {
            newer.name = saved.name          // a rename since then is the file's
            return newer
        }
        return saved
    }

    /// Start fresh on the recovery prompt: that autosave is put aside (kept, not offered again,
    /// not opened in place of its song's file).
    func setAsideAutosave(of id: UUID) {
        autosaveQueue.sync {}
        let from = autosaveURL(for: id), to = setAsideURL(for: id)
        try? FileManager.default.removeItem(at: to)
        try? FileManager.default.moveItem(at: from, to: to)
    }

    // MARK: Chains

    func saveChain(_ chain: ChainPreset) throws {
        let safe = chain.name.replacingOccurrences(of: "/", with: "-")
        try write(chain, to: chainsFolder.appendingPathComponent("\(safe).dbchain"))
        chainCache.clear()
    }

    /// The saved chains, read once and kept until a chain is saved or the folder changes (a file
    /// added or removed in Files): the Efx Rack's menu asks on every redraw, and each read used
    /// to list the folder and decode every file on the main thread.
    private let chainCache = ChainCache()

    func listChains() -> [ChainPreset] {
        let date = (try? chainsFolder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let date, let hit = chainCache.chains(at: date) { return hit }
        let chains = readChains()
        chainCache.keep(chains, at: date)
        return chains
    }

    private func readChains() -> [ChainPreset] {
        let items = (try? FileManager.default.contentsOfDirectory(at: chainsFolder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == "dbchain" }.compactMap { url in
            guard InputPath.inside(chainsFolder,url.lastPathComponent) != nil, ImportLimits.refusal(url,kind:.preset) == nil,
                  let data = try? Data(contentsOf: url) else { return nil }
            guard var chain = try? ProjectStore.decoder.decode(ChainPreset.self, from: data) else { return nil }
            if chain.name.replacingOccurrences(of: "/", with: "-") != url.deletingPathExtension().lastPathComponent { chain.name = url.deletingPathExtension().lastPathComponent }
            chain.slots = RetiredModules.replaced(chain.slots)
            ProjectStore.droppingRemoved(&chain.slots)
            return chain
        }.sorted { $0.name < $1.name }
    }

    // MARK: Patches (channel strip settings)

    private func patchURL(_ name: String) -> URL {
        patchesFolder.appendingPathComponent(PatchDiskName.leaf(name))
    }

    /// The file behind a saved patch (Library › Share / Save to Files…).
    func patchFileURL(_ name: String) -> URL { patchURL(name) }
    func stackPatchFileURL(_ name: String) -> URL { stackPatchURL(name) }

    func savePatch(_ patch: ChannelStripSetting) throws {
        let name = patch.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name == patch.name else { throw ImportLimits.Refused(reason: "ENTER A PATCH NAME") }
        try FileManager.default.createDirectory(at: patchesFolder, withIntermediateDirectories: true)
        let leaf = PatchDiskName.leaf(name)
        guard let valid = InputPath.inside(patchesFolder, leaf, existing: false) else {
            throw ImportLimits.Refused(reason: "INVALID PATCH NAME")
        }
        // Do not overwrite a different display name which mapped to the same filename.
        if FileManager.default.fileExists(atPath: valid.path) {
            guard let existing = readPatch(fileLeaf: valid.lastPathComponent), existing.name == name else {
                throw ImportLimits.Refused(reason: "A DIFFERENT PATCH HAS THAT FILE NAME")
            }
        }
        try writePatch(patch, to: valid)
    }

    private func writePatch(_ patch: ChannelStripSetting, to target: URL) throws {
        let data = try ProjectStore.encoder.encode(patch)
        if let reason = ImportLimits.refusal(name: target.lastPathComponent, bytes: Int64(data.count), kind: .preset) {
            throw ImportLimits.Refused(reason: reason)
        }
        try writeData(data, to: target)
        // Report success only if the same reader used by the Library can open it.
        guard let saved = readPatch(fileLeaf: target.lastPathComponent), saved.name == patch.name else {
            throw ImportLimits.Refused(reason: "PATCH COULD NOT BE READ BACK")
        }
    }

    /// The leaf comes from the chosen folder, not embedded metadata or an
    /// enumerator's absolute URL spelling. Use the validated path for the read.
    private func readPatch(fileLeaf: String) -> ChannelStripSetting? {
        guard let url = InputPath.inside(patchesFolder, fileLeaf),
              url.pathExtension == "dbpatch",
              ImportLimits.refusal(url, kind: .preset) == nil,
              let data = try? Data(contentsOf: url),
              var patch = try? ProjectStore.decoder.decode(ChannelStripSetting.self, from: data) else { return nil }
        let declared = PatchDiskName.leaf(patch.name)
        // On case-insensitive filesystems a case-only rename can keep the physical
        // directory entry spelling. Verify identity, not mere case folding.
        if declared != fileLeaf,
           !(InputPath.inside(patchesFolder, declared).map { Self.samePhysicalFile($0, url) } ?? false) {
            patch.name = PatchDiskName.displayName(patch.name, fileLeaf: fileLeaf)
        }
        // Classify legacy patches before unavailable instruments are pruned.
        if patch.sourceKind == nil { patch.sourceKind = patch.instrument == nil ? .audio : .midi }
        if patch.sourceKind != .midi { patch.instrument = nil; patch.midiRack = MidiRack() }
        return patch
    }

    func listPatches() -> [ChannelStripSetting] {
        let items = (try? FileManager.default.contentsOfDirectory(at: patchesFolder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == "dbpatch" }.compactMap { entry in
            guard var patch = readPatch(fileLeaf: entry.lastPathComponent) else { return nil }
            patch.instrument = ProjectStore.available(patch.instrument.map { BuiltInApps.builtIn($0) })
            BuiltInApps.builtIn(&patch.rack)
            patch.rack.slots = RetiredModules.replaced(patch.rack.slots)
            ProjectStore.droppingRemoved(&patch.rack.slots)
            return patch
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    func deletePatch(named name: String) -> Bool {
        guard let target = InputPath.inside(patchesFolder, PatchDiskName.leaf(name)),
              readPatch(fileLeaf: target.lastPathComponent)?.name == name else { return false }
        do { try FileManager.default.removeItem(at: target); return true }
        catch { return false }
    }

    /// Rename: write under the new name before removing the old file. On a
    /// case-insensitive filesystem or a same-leaf display rename, edit in place.
    func renamePatch(_ patch: ChannelStripSetting, to name: String) throws {
        guard !name.isEmpty, let old = InputPath.inside(patchesFolder, PatchDiskName.leaf(patch.name)),
              let target = InputPath.inside(patchesFolder, PatchDiskName.leaf(name), existing: false),
              let original = readPatch(fileLeaf: old.lastPathComponent), original.name == patch.name else {
            throw ImportLimits.Refused(reason: "PATCH NOT FOUND OR INVALID NAME")
        }
        var renamed = original
        renamed.name = name
        if old.lastPathComponent == target.lastPathComponent || Self.samePhysicalFile(old, target) {
            try writePatch(renamed, to: old)
        } else {
            // Renaming must never replace another patch.
            guard !FileManager.default.fileExists(atPath: target.path) else {
                throw ImportLimits.Refused(reason: "A PATCH ALREADY HAS THAT NAME")
            }
            try savePatch(renamed)
            try FileManager.default.removeItem(at: old)
        }
    }

    // MARK: Track stack patches (a whole Folder / Summing Stack, .dbstack)

    private func stackPatchURL(_ name: String) -> URL {
        patchURL(name).deletingPathExtension().appendingPathExtension("dbstack")
    }

    func saveStackPatch(_ patch: TrackStackPatch) throws {
        try write(patch, to: stackPatchURL(patch.name))
    }

    func listStackPatches() -> [TrackStackPatch] {
        let items = (try? FileManager.default.contentsOfDirectory(at: patchesFolder, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.pathExtension == "dbstack" }.compactMap { url in
            guard InputPath.inside(patchesFolder,url.lastPathComponent) != nil, ImportLimits.refusal(url,kind:.preset) == nil,
                  let data = try? Data(contentsOf: url) else { return nil }
            guard var patch = try? ProjectStore.decoder.decode(TrackStackPatch.self, from: data) else { return nil }
            if stackPatchURL(patch.name) != url { patch.name = url.deletingPathExtension().lastPathComponent }
            guard stackPatchURL(patch.name) == url else { return nil }
            for i in patch.tracks.indices {
                BuiltInApps.builtIn(&patch.tracks[i])
                patch.tracks[i].instrument = ProjectStore.available(patch.tracks[i].instrument)
            }
            return patch
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func deleteStackPatch(named name: String) {
        let target = stackPatchURL(name)
        if InputPath.inside(patchesFolder,target.lastPathComponent) == target { try? FileManager.default.removeItem(at: target) }
    }

    // MARK: Helpers

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try writeData(ProjectStore.encoder.encode(value), to: url)
    }

    private func writeData(_ data: Data, to url: URL) throws {
        guard let url = InputPath.inside(url.deletingLastPathComponent(), url.lastPathComponent, existing: false) else {
            throw ImportLimits.Refused(reason: "INVALID FILE DESTINATION")
        }
        if FileManager.default.fileExists(atPath: url.path) {
            // Atomic replace keeps the previous file if writing the new data fails.
            // Do not stage a second copy first: that doubles required free space.
            try data.write(to: url, options: .atomic)
        } else {
            let temp = url.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".tmp")
            defer { try? FileManager.default.removeItem(at: temp) }
            try data.write(to: temp, options: .atomic)
            try FileManager.default.moveItem(at: temp, to: url)
        }
    }

    private func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Empties every slot holding an internal effect this build no longer has (a plug-in removed
    /// from the app); the rest of the chain stays where it is. Returns the emptied slots' instance IDs.
    @discardableResult
    static func droppingRemoved(_ slots: inout [RackSlot?]) -> Set<UUID> {
        var dropped = Set<UUID>()
        for i in slots.indices {
            guard let s = slots[i], let typeID = s.source.internalTypeID, !isAvailable(typeID) else { continue }
            dropped.insert(s.instanceID)
            slots[i] = nil
        }
        return dropped
    }

    /// An instrument slot, or nil when it names a built-in instrument this build doesn't have
    /// (a patch saved with one loads with an empty Instrument slot). AUv3s stay.
    static func available(_ slot: InstrumentSlot?) -> InstrumentSlot? {
        guard let typeID = slot?.source.internalTypeID else { return slot }
        return StockCatalog.descriptor(for: typeID) == nil ? nil : slot
    }

    /// An internal plug-in type this build has (500-series module, stock plug-in or MIDI FX).
    static func isAvailable(_ typeID: String) -> Bool {
        EffectCatalog.descriptor(for: typeID) != nil || StockCatalog.descriptor(for: typeID) != nil
            || MidiEffectCatalog.descriptor(for: typeID) != nil
    }

    /// Older formats are brought up to date here. Version 2 adds the optional chord track;
    /// Project decoding supplies an empty guide for a version 1 song.
    static func migrate(_ project: Project) throws -> Project {
        var p = project
        guard p.formatVersion <= Project.currentFormatVersion else {
            throw NSError(domain: "DAWBREAKER", code: 1, userInfo: [NSLocalizedDescriptionKey: "This project was saved by a newer DAWBREAKER."])
        }
        // Repair rule: every channel has its eight Efx Rack bays and at least eight Audio FX
        // slots (any number more is kept: Audio FX have no limit). An older eight-slot rack moves
        // its AUv3 effects to Audio FX and keeps its Danger Audio modules in their bays.
        func repair(_ t: inout Track) {
            if t.rack.slots.count <= Rack.slotCount {
                t.rack.slots = Rack.migrated(fromOldSlots: t.rack.slots)
            }
            while t.rack.slots.count < Rack.totalSlots { t.rack.slots.append(nil) }
            // Only 500-series faces sit in the Efx Rack: anything else saved in a bay moves to
            // Quick Track Audio FX with its settings.
            t.rack.slots = Rack.rehomed(t.rack.slots)
            // A module removed from the app opens as its replacement (Catalog/RetiredModules.swift).
            RetiredModules.replaced(&t)
            // Drop internal modules whose effect no longer exists rather than loading a
            // pass-through, with their automation lanes. AUv3 slots stay: a missing plug-in is
            // shown as MISSING.
            let dropped = ProjectStore.droppingRemoved(&t.rack.slots)
            if !dropped.isEmpty {
                NSLog("DAWBREAKER: %ld plug-in slot(s) hold a plug-in no longer in the app and open empty", dropped.count)
                t.removeAutomation(of: dropped)
            }
            // Danger Audio's own apps are built in (MS26, Red Clip, BreaKing, 500 RACK): a track
            // that used one of their AUv3s gets the built-in with the same sound, so the project
            // never needs the separate app (Stock/BuiltInApps.swift). A Console E AUv3 insert is
            // removed: Console E is on every channel strip, not a plug-in.
            BuiltInApps.builtIn(&t)
            t.rack.promoteLegacy500()
            // A built-in instrument this build doesn't have leaves the Instrument slot empty; the
            // track and its MIDI regions stay. AUv3s stay MISSING.
            t.instrument = ProjectStore.available(t.instrument)
            while t.midiRack.slots.count < MidiRack.slotCount { t.midiRack.slots.append(nil) }     // no upper limit
            // The same for MIDI FX: one renamed opens as its replacement with its settings (the
            // 500-series ARP as the ARPEGGIATOR); one this build doesn't have leaves its slot empty.
            for i in t.midiRack.slots.indices {
                if let typeID = t.midiRack.slots[i]?.source.internalTypeID, let now = MidiEffectCatalog.renamed[typeID] {
                    t.midiRack.slots[i]?.source = .internalModule(typeID: now)
                }
                if let s = t.midiRack.slots[i], let typeID = s.source.internalTypeID,
                   MidiEffectCatalog.descriptor(for: typeID) == nil {
                    t.midiRack.slots[i] = nil
                }
            }
        }
        for i in p.tracks.indices { repair(&p.tracks[i]) }
        for i in p.buses.indices { repair(&p.buses[i]) }
        repair(&p.master)

        // DSP instances are project-global identities, not merely unique inside one rack.
        // AudioEngine reuses SlotNodes, AUv3 units and stock instances by this ID. A copied
        // or older/corrupt project with the same ID on two channels would therefore make both
        // channels drive the SAME processor state: moving one channel's Gain control could
        // change every track that accidentally shared the identity.
        var seenPluginIDs = Set<UUID>()
        var repairedIdentityCount = 0
        func repairIdentities(_ track: inout Track) {
            var remapped: [UUID: UUID] = [:]
            func unique(_ old: UUID) -> UUID {
                guard seenPluginIDs.insert(old).inserted else {
                    var fresh = UUID()
                    while !seenPluginIDs.insert(fresh).inserted { fresh = UUID() }
                    remapped[old] = fresh
                    repairedIdentityCount += 1
                    return fresh
                }
                return old
            }
            if var instrument = track.instrument {
                instrument.instanceID = unique(instrument.instanceID)
                track.instrument = instrument
            }
            for i in track.rack.slots.indices {
                guard var slot = track.rack.slots[i] else { continue }
                slot.instanceID = unique(slot.instanceID)
                // The modules inside a 500 RACK insert are found by their saved IDs too
                // (automation, controls, MIDI Learn): no two channels share one either.
                slot.uniqueNestedModules(unique)
                track.rack.slots[i] = slot
            }
            let oldRecordAfter = track.midiRack.recordAfter
            for i in track.midiRack.slots.indices {
                guard var slot = track.midiRack.slots[i] else { continue }
                slot.instanceID = unique(slot.instanceID)
                track.midiRack.slots[i] = slot
            }
            if let oldRecordAfter, let newID = remapped[oldRecordAfter] {
                track.midiRack.recordAfter = newID
            }
            for i in track.automation.indices {
                switch track.automation[i].target {
                case .parameter(let instance, let parameter):
                    if let newID = remapped[instance] {
                        track.automation[i].target = .parameter(instance: newID, id: parameter)
                    }
                case .dryWet(let instance):
                    if let newID = remapped[instance] {
                        track.automation[i].target = .dryWet(instance: newID)
                    }
                default: break
                }
            }
        }
        for i in p.tracks.indices { repairIdentities(&p.tracks[i]) }
        for i in p.buses.indices { repairIdentities(&p.buses[i]) }
        repairIdentities(&p.master)
        if repairedIdentityCount > 0 {
            NSLog("DAWBREAKER: repaired %ld duplicate plug-in instance ID(s); each channel now owns independent DSP state", repairedIdentityCount)
        }

        p.migrateLanePatterns()
        p.formatVersion = Project.currentFormatVersion
        return p
    }
}

// MARK: - Undo
//
// Whole-project snapshots. A project is small (no audio inside it), so copying it is cheap
// and every edit — add a module, reorder, a knob gesture, a fader move — is one entry.
// The history has no step limit: a snapshot shares every part of the song it did not change
// with its neighbours (copy-on-write), so a step costs about the size of what it changed.
// The Undo key's context menu lists every step (UI/UndoHistoryMenu.swift).

final class UndoHistory: ObservableObject {
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var undoLabel = ""
    @Published private(set) var redoLabel = ""

    private var undoStack: [(label: String, project: Project)] = []
    private var redoStack: [(label: String, project: Project)] = []

    func push(_ before: Project, label: String) {
        undoStack.append((label, before))
        redoStack.removeAll()
        refresh()
    }

    /// How many steps can be undone.
    var undoCount: Int { undoStack.count }

    /// The name of an undo step, newest first: 0 is the step the Undo key takes back next.
    func undoLabel(at stepsBack: Int) -> String {
        guard stepsBack >= 0, stepsBack < undoStack.count else { return "" }
        return undoStack[undoStack.count - 1 - stepsBack].label
    }

    func undo(current: Project) -> Project? {
        undo(steps: 1, current: current)?.project
    }

    /// Takes back the newest `steps` steps at once (clamped to what there is): the song as it
    /// was before the oldest of them, and their names newest first. Each step goes onto the
    /// redo list on its own, so Redo brings them back one at a time in order.
    func undo(steps: Int, current: Project) -> (project: Project, labels: [String])? {
        let n = min(steps, undoStack.count)
        guard n > 0 else { return nil }
        var state = current
        var labels: [String] = []
        labels.reserveCapacity(n)
        for _ in 0..<n {
            let entry = undoStack.removeLast()
            redoStack.append((entry.label, state))
            labels.append(entry.label)
            state = entry.project
        }
        refresh()
        return (state, labels)
    }

    func redo(current: Project) -> Project? {
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append((entry.label, current))
        refresh()
        return entry.project
    }

    /// A history step that requires a disk rename must leave both stacks unchanged if
    /// the file transaction fails. Snapshot arrays are copy-on-write, not deep copies.
    func transaction(_ action: () -> Bool) {
        let undo = undoStack, redo = redoStack
        guard action() else { undoStack = undo; redoStack = redo; refresh(); return }
    }

    /// Writes a change that is not an undo step into every undo and redo state (automatic
    /// analysis readouts, Model/Session+AutoAnalysis.swift), so undo never takes it away.
    func patchAll(_ change: (inout Project) -> Void) {
        for i in undoStack.indices { change(&undoStack[i].project) }
        for i in redoStack.indices { change(&redoStack[i].project) }
    }

    func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
        refresh()
    }

    private func refresh() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        undoLabel = undoStack.last?.label ?? ""
        redoLabel = redoStack.last?.label ?? ""
    }
}

/// ProjectStore's saved-chain list and the Chains folder date it was read at (any thread).
private final class ChainCache {
    private let lock = NSLock()
    private var date: Date?
    private var list: [ChainPreset] = []

    func chains(at folderDate: Date) -> [ChainPreset]? {
        lock.lock(); defer { lock.unlock() }
        return date == folderDate ? list : nil
    }
    func keep(_ chains: [ChainPreset], at folderDate: Date?) {
        lock.lock(); defer { lock.unlock() }
        date = folderDate; list = chains
    }
    func clear() {
        lock.lock(); defer { lock.unlock() }
        date = nil; list = []
    }
}
