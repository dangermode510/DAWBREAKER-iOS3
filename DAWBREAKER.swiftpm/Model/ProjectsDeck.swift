// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The Projects page's pick
//
// The PROJECTS page only opens, makes, renames, dubs and deletes projects. Tapping a tape puts it
// on the page's right side: its file is read (name, tempo, metre, key, tracks, length) and nothing
// of the song loads, no instrument, plug-in or audio file, and nothing plays. Only OPEN PROJECT
// (or a double-tap) opens the song in the arrangement (`openSong`).
//
// DUB exports the picked song's mix in the chosen format with the saved export options (the same
// options and render as Export Mix: Model/Session+Export.swift › exportMix). A song that isn't
// open has to be opened for that (its instruments and effects make the mix), so DUB opens it behind
// the page and renders it once; nothing is kept besides the file. While a dub renders, Open, New
// Tape and deleting the open song wait for it (`whenIdle`).

final class ProjectsDeck: ObservableObject {
    /// The picked project's file, and the song as that file holds it. Nil: none picked.
    @Published private(set) var projectURL: URL?
    @Published private(set) var song: Project?
    @Published private(set) var arrangementPreview: ProjectArrangementPreview?
    @Published private(set) var dubbing = false
    @Published private(set) var packing = false
    /// A short note on the page (dub done, empty song…), cleared after a few seconds.
    @Published private(set) var message: String?

    private weak var session: Session?
    /// Work waiting for the dub that is rendering (Open, New Tape, deleting the open song).
    private var afterDub: [() -> Void] = []

    init(session: Session) {
        self.session = session
        ProjectsDeck.clearOldTapes()
    }

    /// The page once kept a WAV of every song it played (Caches/Tapes) and a tape setting per
    /// song: both go, off the main thread, so nothing of them stays on the iPad.
    private static func clearOldTapes() {
        UserDefaults.standard.removeObject(forKey: "dawbreaker.deckTape")
        DispatchQueue.global(qos: .utility).async {
            guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
            try? FileManager.default.removeItem(at: caches.appendingPathComponent("Tapes", isDirectory: true))
        }
    }

    // MARK: Picking and opening

    /// A tape was tapped: only its file is read.
    func select(_ url: URL) {
        // Re-read even for the same selection (rename/import/save may have changed it).
        if let preview = tapePreview(url) {
            song = preview.project
            arrangementPreview = ProjectArrangementPreview(preview.project)
            projectURL = url
            if preview.recoverable { say("SAVED FILE UNREADABLE — OPEN TO RECOVER A BACKUP") }
        } else {
            clearSelection()
            say("SAVED PROJECT FILE COULD NOT BE READ")
        }
    }

    /// OPEN PROJECT / double-tap: the song goes into the arrangement, the only way a song loads
    /// from this page. A dub still rendering finishes first (the engine is the render's).
    func openSong(_ url: URL, then: @escaping () -> Void) {
        whenIdle(note: "OPENING AFTER THE DUB") { [weak self] in
            guard let session = self?.session else { return }
            guard let safe = InputPath.inside(session.store.documents, url.lastPathComponent),
                  ProjectStore.sameTapeLocation(safe, url) else {
                self?.say("SAVED PROJECT FILE COULD NOT BE READ")
                return
            }
            // A launch placeholder may share the filename Untitled with a real saved
            // project. Open the disk tape explicitly, never infer identity from its name.
            guard session.load(projectAt: url) else {
                self?.say(session.lastSaveError ?? "PROJECT COULD NOT BE OPENED")
                return
            }
            then()
        }
    }

    /// Metadata for a real saved tape, including a readable version of a damaged primary.
    /// This does not load any plug-in or grant permission to overwrite the original.
    func tapePreview(_ url: URL) -> (project: Project, recoverable: Bool)? {
        guard let session, let safe = InputPath.inside(session.store.documents, url.lastPathComponent),
              ProjectStore.sameTapeLocation(safe, url) else { return nil }
        if let saved = try? session.store.loadLatest(safe) { return (saved, false) }
        let name = safe.deletingPathExtension().lastPathComponent
        guard let copy = session.store.newestReadableCopy(named: name) else { return nil }
        return (copy.project, true)
    }

    /// Export only an actual readable saved file. Recovery remains an explicit Open action.
    private func readSong(_ url: URL) -> Project? {
        guard let session, let safe = InputPath.inside(session.store.documents, url.lastPathComponent),
              ProjectStore.sameTapeLocation(safe, url) else { return nil }
        return try? session.store.loadLatest(safe)
    }

    func clearSelection() {
        projectURL = nil
        song = nil
        arrangementPreview = nil
    }

    /// Runs `work` now, or as soon as the dub that is rendering is written.
    func whenIdle(note: String? = nil, _ work: @escaping () -> Void) {
        guard dubbing else { work(); return }
        afterDub.append(work)
        if let note { say(note) }
    }

    // MARK: Renaming and deleting

    /// A tape was renamed: it stays picked under its new name.
    func renamed(from old: URL, to new: URL, name: String) {
        guard old.standardizedFileURL == projectURL?.standardizedFileURL else { return }
        projectURL = new
        song?.name = name
    }

    /// A project was deleted: if it was picked, nothing is picked.
    func forget(projectAt url: URL) {
        guard url.standardizedFileURL == projectURL?.standardizedFileURL else { return }
        clearSelection()
    }

    // MARK: Project package

    /// Export a saved tape and its media without loading it into the studio.
    func exportPackage(_ target: URL? = nil, completion: @escaping (URL?) -> Void) {
        guard let session, let url = target ?? projectURL, let picked = readSong(url) else {
            say("SELECT A SAVED TAPE FIRST"); completion(nil); return
        }
        guard !packing else { say("A PROJECT PACKAGE IS STILL EXPORTING"); completion(nil); return }
        packing = true
        let locator = ClipLocator()
        locator.documents = session.store.documents
        let pack: () -> Void = { [weak self, weak session] in
            guard let self, let session else { locator.reset(); completion(nil); return }
            session.exportProjectPackage(savedSong: picked, locator: locator) { output, message in
                locator.reset()
                self.packing = false
                self.say(message)
                completion(output)
            }
        }
        // ClipLocator's callback only runs when there are referenced clips to resolve.
        if picked.audioClips.contains(where: { $0.isReferenced }) {
            locator.sync(picked.audioClips) { _ in pack() }
        } else { pack() }
    }

    // MARK: Dub

    /// Exports the mix of `target` (else the picked song, else the open one) in `format` with
    /// the saved export options. Completion (main thread) gets the file, or nil.
    func dub(_ format: DubFormat, target: URL? = nil, completion: @escaping (URL?) -> Void) {
        guard let session else { completion(nil); return }
        guard !dubbing else { say("STILL DUBBING — ONE AT A TIME"); completion(nil); return }
        guard session.renderJob == nil else { say("WAIT — AN EXPORT IS STILL RENDERING"); completion(nil); return }
        guard let url = target ?? projectURL else { say("SELECT A SAVED TAPE FIRST"); completion(nil); return }
        guard let picked = readSong(url) else { say("DUB FAILED — THE PROJECT FILE COULD NOT BE READ"); completion(nil); return }
        guard Session.renderSeconds(of: picked) != nil else { say("NOTHING TO DUB — THE SONG IS EMPTY"); completion(nil); return }
        // During normal tape-manager use the studio is parked. Hold an unsaved draft
        // rather than replacing it; the user can resume it, save it, and try again.
        if session.projectsPageShowing && !session.studioIsParked {
            say("RESUME AND SAVE THE UNSAVED PROJECT FIRST"); completion(nil); return
        }
        // Don't render the wrong arrangement if loading the selected file fails.
        guard session.load(projectAt: url), session.project.id == picked.id else {
            say("DUB FAILED — THE PROJECT COULD NOT BE OPENED"); completion(nil); return
        }
        dubbing = true
        var options = AppSettings.shared.exportOptions
        options.format = format
        render(options, waited: 0, completion: completion)
    }

    /// Renders once every AUv3 of the song has loaded (it waits up to 20 s), so the file has
    /// every instrument and effect on it.
    private func render(_ options: ExportOptions, waited: Double, completion: @escaping (URL?) -> Void) {
        guard let session else { finishDub(nil, completion); return }
        if session.engine.pluginsLoading && waited < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.render(options, waited: waited + 0.25, completion: completion)
            }
            return
        }
        session.exportMix(options) { [weak self] url in
            // The page shows its own share sheet; the arrangement's stays shut.
            session.exportURL = nil
            self?.finishDub(url, completion)
        }
    }

    private func finishDub(_ url: URL?, _ completion: (URL?) -> Void) {
        // This is an internal render, not an Open action. Never leave the exported tape
        // active behind the manager or let it be autosaved by a background transition.
        if let session, session.projectsPageShowing { session.parkStudio() }
        dubbing = false
        say(url.map { "DUB DONE — \($0.lastPathComponent.uppercased())" } ?? "DUB FAILED — THE MIX DID NOT RENDER")
        completion(url)
        let work = afterDub
        afterDub = []
        work.forEach { $0() }
    }

    func say(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.message == text { self?.message = nil }
        }
    }
}
