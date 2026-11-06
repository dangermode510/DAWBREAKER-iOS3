// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Drag and drop from the Library (Browser) to the Tracks Area and the editors
//
// A Library row drags a small JSON payload: a plug-in (its source and kind), a sample file,
// or a whole sample folder. Sample payloads carry the Sample Folder's bookmark, because a URL
// that went through a drag has lost the folder's security scope; the drop opens the folder
// again from the bookmark before it copies anything.
//
// Where it lands
//   Tracks Area lane      the track under the finger (instrument / MIDI FX / Audio FX, or the
//                         audio at that beat); sounds on the empty space below the tracks = a
//                         new sequencer stack (Model/Session+Sequencer.swift), anything else
//                         there = a new track; sounds on a sequencer stack's track = new rows.
//   Track headers         a sound: Sample to Keyboard / Sequencer Stack / Cancel (empty space:
//                         a sequencer stack); an instrument: a new track with it
//                         (Model/HeaderDrop.swift).
//   Piano Roll, Step      the editor's track, at the beat under the finger. Audio dropped on a
//   Sequencer, Audio      MIDI track's editor goes on a new audio track at that beat.
//   Editor
//   Editor with no track  a new track.
//
// Starting a drag closes any open app-drawn menu (`DragPayload.dragBegan`): touch-and-hold on a
// row opens its menu first, and that menu's tap-outside catcher must never sit over the drop
// targets while the drag is on its way to them.

struct DragPayload: Codable {
    enum Kind: String, Codable { case plugin, sample, folder }
    var kind: Kind
    var source: PluginSource? = nil
    var pluginKind: PluginKind? = nil
    /// The sample file (`.sample`) or the folder (`.folder`).
    var fileURL: URL? = nil
    /// Several sounds picked in Sample Folders (SELECT) and dragged together, in list order;
    /// `fileURL` is the one under the finger. nil = just `fileURL`.
    var fileURLs: [URL]? = nil
    /// The Sample Folder's security-scoped bookmark the file or folder lives under.
    var scopeBookmark: Data? = nil

    static let prefix = "dawbreaker:"
    /// What every drop target accepts (the payload travels as plain text).
    static let types: [UTType] = [.text, .plainText]
    /// Posted when a Library drag starts (main thread).
    static let dragBegan = Notification.Name("DAWBREAKER.LibraryDragBegan")
    /// The most files one folder drop places (each is copied into the project).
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

    /// Reads the payload from dropped providers (main thread callback).
    static func load(from providers: [NSItemProvider], _ done: @escaping (DragPayload) -> Void) -> Bool {
        guard let p = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, let payload = decode(s) else { return }
            DispatchQueue.main.async { done(payload) }
        }
        return true
    }

    /// Runs `body` with the payload's Sample Folder open (security scope), if it has one.
    func withScope<T>(_ body: () -> T) -> T {
        SampleFolders.withAccess(bookmark: scopeBookmark, body)
    }
}

extension Session {
    /// A payload dropped on a track (`nil` track = empty space below the lanes, or an editor
    /// with no track), at `atBeat`.
    func drop(_ payload: DragPayload, onTrack trackID: UUID?, atBeat: Double) {
        let beat = max(0, atBeat)
        switch payload.kind {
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
            // Onto a sequencer stack's track: the sounds become rows (Model/Session+Sequencer.swift).
            if sequencerDrop(payload, onTrack: trackID) { return }
            let target = trackID.flatMap { project.track($0)?.kind == .audio ? $0 : nil }
            let sounds = payload.sounds
            if sounds.count > 1 {
                // Several picked sounds: end to end, like a folder.
                payload.withScope { () -> Void in
                    importAudioFiles(Array(sounds.prefix(DragPayload.folderLimit)), trackID: target, atBeat: beat,
                                     newTrackName: url.deletingLastPathComponent().lastPathComponent.uppercased())
                }
            } else {
                payload.withScope { () -> Void in importAudio(from: url, trackID: target, atBeat: beat) }
            }
            if let id = target ?? project.tracks.last?.id { select(id) }
        case .folder:
            guard let folder = payload.fileURL else { return }
            if sequencerDrop(payload, onTrack: trackID) { return }
            let target = trackID.flatMap { project.track($0)?.kind == .audio ? $0 : nil }
            payload.withScope { () -> Void in
                let files = SampleFolders.audioFiles(in: folder)
                guard !files.isEmpty else { flash("NO AUDIO FILES IN \(folder.lastPathComponent.uppercased())"); return }
                let used = Array(files.prefix(DragPayload.folderLimit))
                let placed = importAudioFiles(used, trackID: target, atBeat: beat, newTrackName: folder.lastPathComponent.uppercased())
                if files.count > used.count {
                    flash("\(placed) OF \(files.count) FILES PLACED (\(DragPayload.folderLimit) PER DROP)")
                }
            }
            if let id = target ?? project.tracks.last?.id { select(id) }
        }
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
