// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Drag and drop from the Browser to the Tracks Area
//
// A Browser row drags a small JSON payload (the plug-in source and its kind, or a sample
// file's URL). Dropped on a lane it loads onto that track (instrument / MIDI FX / Audio FX,
// or the file at that beat); dropped on empty space it makes a new track.

struct DragPayload: Codable {
    enum Kind: String, Codable { case plugin, sample }
    var kind: Kind
    var source: PluginSource? = nil
    var pluginKind: PluginKind? = nil
    var fileURL: URL? = nil

    static let prefix = "dawbreaker:"

    var itemProvider: NSItemProvider {
        let data = (try? JSONEncoder().encode(self)) ?? Data()
        return NSItemProvider(object: (DragPayload.prefix + (String(data: data, encoding: .utf8) ?? "")) as NSString)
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
}

extension Session {
    /// A payload dropped on a track lane (or `nil` track = empty space below the lanes).
    func drop(_ payload: DragPayload, onTrack trackID: UUID?, atBeat: Double) {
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
            let target: UUID
            if let trackID, project.track(trackID)?.kind == .audio { target = trackID }
            else {
                addTrack(kind: .audio)
                guard let id = project.tracks.last?.id else { return }
                target = id
                let name = url.deletingPathExtension().lastPathComponent.uppercased()
                rename(id, name)
            }
            select(target)
            importAudio(from: url, trackID: target, atBeat: atBeat)
        }
    }
}
