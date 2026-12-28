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
    @Published private(set) var dubbing = false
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
        guard url.standardizedFileURL != projectURL?.standardizedFileURL || song == nil else { return }
        projectURL = url
        song = readSong(url)
    }

    /// OPEN PROJECT / double-tap: the song goes into the arrangement, the only way a song loads
    /// from this page. A dub still rendering finishes first (the engine is the render's).
    func openSong(_ url: URL, then: @escaping () -> Void) {
        whenIdle(note: "OPENING AFTER THE DUB") { [weak self] in
            guard let session = self?.session else { return }
            if session.store.url(for: session.project).standardizedFileURL != url.standardizedFileURL {
                guard session.load(projectAt: url) else { return }
            }
            then()
        }
    }

    /// The song at `url` as Open would show it (its file, or its newer autosave). The open song
    /// before it was ever saved has no file: it is read from memory.
    private func readSong(_ url: URL) -> Project? {
        guard let session else { return nil }
        if let p = try? session.store.loadLatest(url) { return p }
        return session.store.url(for: session.project).standardizedFileURL == url.standardizedFileURL ? session.project : nil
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
        projectURL = nil
        song = nil
    }

    // MARK: Dub

    /// Exports the mix of `target` (else the picked song, else the open one) in `format` with
    /// the saved export options. Completion (main thread) gets the file, or nil.
    func dub(_ format: DubFormat, target: URL? = nil, completion: @escaping (URL?) -> Void) {
        guard let session else { completion(nil); return }
        guard !dubbing else { say("STILL DUBBING — ONE AT A TIME"); completion(nil); return }
        guard session.renderJob == nil else { say("WAIT — AN EXPORT IS STILL RENDERING"); completion(nil); return }
        let url = target ?? projectURL ?? session.store.url(for: session.project)
        guard let picked = readSong(url) else { say("DUB FAILED — THE PROJECT FILE COULD NOT BE READ"); completion(nil); return }
        guard Session.renderSeconds(of: picked) != nil else { say("NOTHING TO DUB — THE SONG IS EMPTY"); completion(nil); return }
        dubbing = true
        if session.store.url(for: session.project).standardizedFileURL != url.standardizedFileURL {
            session.load(projectAt: url)
        }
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
        dubbing = false
        say(url.map { "DUB DONE — \($0.lastPathComponent.uppercased())" } ?? "DUB FAILED — THE MIX DID NOT RENDER")
        completion(url)
        let work = afterDub
        afterDub = []
        work.forEach { $0() }
    }

    private func say(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            if self?.message == text { self?.message = nil }
        }
    }
}
