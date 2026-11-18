// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Drag and drop from the Library (Browser) to the Tracks Area and the editors
//
// A Library row drags a small JSON payload: a plug-in (its source and kind), a sample file,
// or a whole sample folder. Sample payloads carry the Sample Folder's bookmark, because a URL
// that went through a drag has lost the folder's security scope; the drop opens the folder
// again from the bookmark before it reads anything, and a referenced clip keeps it as its second
// way back to the file (Model/SampleReference.swift).
//
// Where it lands
//   Tracks Area lane      the track under the finger (instrument / MIDI FX / Audio FX, or the
//                         audio at that beat); empty space below the tracks = a new track.
//   Track headers         sound(s): "Create new track with…" Q-Sampler / Sequencer Stack /
//                         Add to SEQ n / Cancel; an instrument: a new track with it
//                         (Model/HeaderDrop.swift). The arrangement never makes a sequencer stack.
//   Piano Roll, Step      the editor's track, at the beat under the finger. Audio dropped on a
//   Sequencer, Audio      MIDI track's editor goes on a new audio track at that beat.
//   Editor
//   Editor with no track  a new track.
//   MIDI file             (Library › MIDI Files, or a .mid from outside) on a lane, the empty
//                         space or a header: Import Tempo / Match Project Tempo, then the clip(s)
//                         (Model/Session+MIDIFileDrop.swift).
//   Chords                LOCKSMITH's sphere (Model/Session+ChordGenerator.swift): a
//                         MIDI clip where it lands, on that MIDI track or a new one; on a header,
//                         at the playhead.
//
// Files from outside the app (Files, another app beside DAWBREAKER, a mail or message, iCloud
// Drive) come in through `FileDrop`: copied out of the drop in the background, then handed over
// on the main thread. The Tracks area, its headers, the Step Sequencer and the Library share it.
//
// Starting a drag closes any open app-drawn menu (`DragPayload.dragBegan`): a menu left open
// (a two-finger tap or right-click just before) must never leave its tap-outside catcher over the
// drop targets while the drag is on its way to them.

struct DragPayload: Codable {
    enum Kind: String, Codable { case plugin, sample, folder, midiFile, chords }
    var kind: Kind
    var source: PluginSource? = nil
    var pluginKind: PluginKind? = nil
    /// The sample file (`.sample`), the folder (`.folder`) or the MIDI file (`.midiFile`).
    var fileURL: URL? = nil
    /// Several sounds picked in Sample Folders (SELECT) and dragged together, in list order;
    /// `fileURL` is the one under the finger. nil = just `fileURL`.
    var fileURLs: [URL]? = nil
    /// The Sample Folder's security-scoped bookmark the file or folder lives under.
    var scopeBookmark: Data? = nil
    /// LOCKSMITH's clip (`.chords`).
    var chordClip: ChordClipPayload? = nil

    static let prefix = "dawbreaker:"
    /// What every drop target accepts (the payload travels as plain text).
    static let types: [UTType] = [.text, .plainText]
    /// Posted when a Library drag starts (main thread).
    static let dragBegan = Notification.Name("DAWBREAKER.LibraryDragBegan")
    /// The most files one folder drop places.
    static let folderLimit = 64

    /// Built when the drag lifts: closes open menus, then hands the payload to the system.
    var itemProvider: NSItemProvider {
        NotificationCenter.default.post(name: DragPayload.dragBegan, object: nil)
        return NSItemProvider(object: encoded as NSString)
    }

    var encoded: String {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        return DragPayload.prefix + (String(data: data, encoding: .utf8) ?? "")
    }

    /// The sounds a `.sample` payload brings (several when they were picked together).
    var sounds: [URL] {
        if let many = fileURLs, !many.isEmpty { return many }
        return fileURL.map { [$0] } ?? []
    }

    static func decode(_ string: String) -> DragPayload? {
        guard string.hasPrefix(prefix), let data = string.dropFirst(prefix.count).data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(DragPayload.self, from: data)
    }

    /// Reads the payload from dropped providers (main thread callback). Sounds and folders
    /// arrive only once every sound they bring is on the iPad (`readied`), so the drop's copy /
    /// import never reads an iCloud placeholder on the main thread.
    static func load(from providers: [NSItemProvider], _ done: @escaping (DragPayload) -> Void) -> Bool {
        guard let p = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, let payload = decode(s) else { return }
            DispatchQueue.main.async { payload.readied(done) }
        }
        return true
    }

    /// Main thread. Plug-ins go straight through. Sounds / a folder's sounds (up to
    /// `folderLimit`) are brought down from iCloud in the background first; sounds that
    /// couldn't come down are left out (a folder that lost some becomes its ready sounds), and
    /// nothing arrives when none could.
    func readied(_ done: @escaping (DragPayload) -> Void) {
        guard kind != .plugin, let fileURL else { done(self); return }
        let isFolder = kind == .folder
        let picked = sounds
        var listed = 0
        FileLoading.whenLocal(listing: {
            let all = isFolder ? SampleFolders.audioFiles(in: fileURL) : picked
            listed = all.count
            return Array(all.prefix(DragPayload.folderLimit))
        }, bookmark: scopeBookmark) { ready in
            guard !ready.isEmpty || listed == 0 else { return }
            done(DragPayload.keeping(ready, of: self, wanted: min(listed, DragPayload.folderLimit)))
        }
    }

    /// The payload with only `ready` sounds (unchanged when every wanted sound is ready).
    static func keeping(_ ready: [URL], of payload: DragPayload, wanted: Int) -> DragPayload {
        guard ready.count < wanted, let first = ready.first else { return payload }
        var p = payload
        p.kind = .sample
        p.fileURL = payload.kind == .sample && ready.contains(payload.fileURL ?? first) ? payload.fileURL : first
        p.fileURLs = ready.count > 1 ? ready : nil
        return p
    }

    /// Runs `body` with the payload's Sample Folder open (security scope), if it has one.
    func withScope<T>(_ body: () -> T) -> T {
        SampleFolders.withAccess(bookmark: scopeBookmark, body)
    }
}

extension Session {
    /// A payload dropped on a track (`nil` track = empty space below the lanes, or an editor
    /// with no track), at `atBeat`. `point`: where it landed in the dropped-on view (a MIDI
    /// file's tempo choice opens there); `place`: which part of the Tracks area that view is.
    func drop(_ payload: DragPayload, onTrack trackID: UUID?, atBeat: Double, point: CGPoint = .zero,
              place: MIDIFileDropChoice.Place = .lane) {
        let beat = max(0, atBeat)
        switch payload.kind {
        case .chords:
            guard let clip = payload.chordClip else { return }
            placeGeneratedChords(clip, onTrack: trackID, atBeat: beat)
        case .midiFile:
            guard let url = payload.fileURL else { return }
            dropMIDIFile(url, onTrack: trackID, atBeat: beat, point: point, place: place)
        case .plugin:
            guard let source = payload.source, let kind = payload.pluginKind else { return }
            if let trackID, project.track(trackID) != nil {
                select(trackID)
                flash(addToSelectedTrack(source, kind: kind))
            } else if kind == .instrument {
                addInstrumentTrack(source)
                flash("\(source.displayName) → NEW TRACK")
            } else {
                flash("DROP EFFECTS ON A TRACK")
            }
        case .sample:
            guard let url = payload.fileURL else { return }
            let target = trackID.flatMap { project.track($0)?.kind == .audio ? $0 : nil }
            let sounds = payload.sounds
            if sounds.count > 1 {
                // Several picked sounds: end to end, like a folder.
                payload.withScope { () -> Void in
                    importAudioFiles(Array(sounds.prefix(DragPayload.folderLimit)), trackID: target, atBeat: beat,
                                     newTrackName: url.deletingLastPathComponent().lastPathComponent.uppercased(), scope: payload.scopeBookmark)
                }
            } else {
                payload.withScope { () -> Void in importAudio(from: url, trackID: target, atBeat: beat, scope: payload.scopeBookmark) }
            }
            if let id = target ?? project.tracks.last?.id { select(id) }
        case .folder:
            guard let folder = payload.fileURL else { return }
            let target = trackID.flatMap { project.track($0)?.kind == .audio ? $0 : nil }
            payload.withScope { () -> Void in
                let files = SampleFolders.audioFiles(in: folder)
                guard !files.isEmpty else { flash("NO AUDIO FILES IN \(folder.lastPathComponent.uppercased())"); return }
                let used = Array(files.prefix(DragPayload.folderLimit))
                let placed = importAudioFiles(used, trackID: target, atBeat: beat, newTrackName: folder.lastPathComponent.uppercased(),
                                              scope: payload.scopeBookmark)
                if files.count > used.count {
                    flash("\(placed) OF \(files.count) FILES PLACED (\(DragPayload.folderLimit) PER DROP)")
                }
            }
            if let id = target ?? project.tracks.last?.id { select(id) }
        }
    }
}

// MARK: - Files from outside the app

/// Files dropped from outside the app (Files, another app beside DAWBREAKER, a mail or message,
/// iCloud Drive): MIDI files and sounds.
///   - A sound the Files app drops is the original file, opened in place (iOS says so): it is
///     handed over as it is, its security scope held open for `inPlaceHold` seconds, so the
///     drop can reference it where it lives (Model/SampleReference.swift) or copy it.
///   - Anything else (a MIDI file, another app's drag, a mail attachment) is a copy iOS makes
///     that goes away when the drop ends: it is copied out in the background into its own
///     temporary folder, keeping its name.
/// Either way it is on the iPad before it is handed over (an iCloud file is brought down first).
enum FileDrop {
    /// What a drop target that also takes outside files accepts.
    static let types: [UTType] = DragPayload.types + fileTypes
    /// MIDI first: a MIDI file is also an audio type to the system, and must come across as one.
    static let fileTypes: [UTType] = [.midi, .audio, .fileURL]
    /// How long a dropped original's security scope stays open for the drop to use it (a
    /// referenced clip opens its own from its bookmark).
    static let inPlaceHold: TimeInterval = 120

    /// True when the drop holds files rather than a Library payload (Library drags are only text).
    static func holdsFiles(_ providers: [NSItemProvider]) -> Bool {
        providers.contains { p in fileTypes.contains { p.hasItemConformingToTypeIdentifier($0.identifier) } }
    }

    /// Each dropped file, in place or copied out (off the main thread); `done` gets them, in
    /// drop order, on the main thread.
    static func load(_ providers: [NSItemProvider], done: @escaping ([URL]) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FileDrop-\(UUID().uuidString)", isDirectory: true)
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [(Int, URL)] = []
        var held: [URL] = []
        for (i, p) in providers.enumerated() {
            guard let type = fileTypes.first(where: { p.hasItemConformingToTypeIdentifier($0.identifier) }) else { continue }
            group.enter()
            // MIDI by its own limit; anything else is checked as a sound (dropFiles sorts by kind).
            let kind: ImportLimits.Kind = type == .midi ? .midi : .audio
            let refused: (URL) -> Bool = { url in
                guard let why = ImportLimits.refusal(url, kind: kind, checkExtension: false) else { return false }
                FileLoading.post(why)
                return true
            }
            let copyOut: (URL) -> Void = { url in
                guard !refused(url) else { return }
                let dir = folder.appendingPathComponent("\(i)", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let copy = dir.appendingPathComponent(url.lastPathComponent)
                guard (try? FileManager.default.copyItem(at: url, to: copy)) != nil else { return }
                lock.lock(); urls.append((i, copy)); lock.unlock()
            }
            guard type != .midi else {
                _ = p.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                    defer { group.leave() }
                    if let url { copyOut(url) }
                }
                continue
            }
            _ = p.loadInPlaceFileRepresentation(forTypeIdentifier: type.identifier) { url, inPlace, _ in
                defer { group.leave() }
                guard let url else { return }
                guard inPlace else { copyOut(url); return }
                // The original: kept open for the drop, brought down from iCloud if it has to be.
                let open = url.startAccessingSecurityScopedResource()
                guard FileLoading.makeLocal(url, ticket: LoadTicket()) == .local else {
                    if open { url.stopAccessingSecurityScopedResource() }
                    FileLoading.post(FileLoading.skippedMessage(skipped: 1, total: 1))
                    return
                }
                guard !refused(url) else {
                    if open { url.stopAccessingSecurityScopedResource() }
                    return
                }
                lock.lock(); urls.append((i, url)); if open { held.append(url) }; lock.unlock()
            }
        }
        group.notify(queue: .main) {
            done(urls.sorted { $0.0 < $1.0 }.map(\.1))
            let release = held
            DispatchQueue.main.asyncAfter(deadline: .now() + inPlaceHold) { release.forEach { $0.stopAccessingSecurityScopedResource() } }
        }
    }

    /// Whichever the drop holds: outside files (`files`) or a Library payload (`payload`).
    static func take(_ providers: [NSItemProvider], payload: @escaping (DragPayload) -> Void, files: @escaping ([URL]) -> Void) -> Bool {
        if holdsFiles(providers) {
            load(providers) { urls in if !urls.isEmpty { files(urls) } }
            return true
        }
        return DragPayload.load(from: providers, payload)
    }
}

extension Session {
    /// A drop on the arrangement (a lane, or the empty space when `trackID` is nil): a Library
    /// payload or files from outside, at `atBeat`; `point` / `place` say where a MIDI file's tempo
    /// choice opens.
    func takeArrangementDrop(_ providers: [NSItemProvider], onTrack trackID: UUID?, atBeat: Double, point: CGPoint,
                             place: MIDIFileDropChoice.Place) -> Bool {
        FileDrop.take(providers, payload: { payload in
            self.drop(payload, onTrack: trackID, atBeat: atBeat, point: point, place: place)
        }, files: { urls in
            self.dropFiles(urls, onTrack: trackID, atBeat: atBeat, point: point, place: place)
        })
    }
}

// MARK: - Drop target for the editors

extension View {
    /// Library drops onto an editor: they land on `trackID` (`nil` = a new track) at the beat
    /// under the finger (`beat` turns the drop point, in this view's space, into a song beat).
    func libraryDrop(trackID: UUID?, beat: @escaping (CGPoint) -> Double) -> some View {
        modifier(LibraryDropTarget(trackID: trackID, beat: beat))
    }
}

private struct LibraryDropTarget: ViewModifier {
    let trackID: UUID?
    let beat: (CGPoint) -> Double
    @EnvironmentObject var session: Session

    func body(content: Content) -> some View {
        content.onDrop(of: DragPayload.types, isTargeted: nil) { providers, location in
            let b = session.snapBeat(max(0, beat(location)))
            return DragPayload.load(from: providers) { payload in
                session.drop(payload, onTrack: trackID, atBeat: b)
            }
        }
    }
}
