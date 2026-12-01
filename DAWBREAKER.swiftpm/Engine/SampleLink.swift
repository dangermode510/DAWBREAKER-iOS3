// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Q-Sampler IMPORT LINK: what a typed or pasted link is (Engine/SampleLinkImport.swift reads it).

enum SampleLink {
    /// The link typed or pasted, as a web address (nil = not one). A bare host gets https.
    static func url(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        let full = t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") ? t : "https://" + t
        guard let u = URL(string: full), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = u.host, host.contains(".") else { return nil }
        return u
    }

    /// IDs are case-sensitive and shared between watch, short, live and embed URLs.
    static func videoID(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        let id: String?
        switch parts.host?.lowercased() {
        case "youtu.be", "www.youtu.be":
            id = path.count == 1 ? path.first : nil
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "www.youtube-nocookie.com":
            if path == ["watch"] {
                id = parts.queryItems?.first { $0.name == "v" }?.value
            } else {
                id = path.count == 2 && ["shorts", "live", "embed"].contains(path[0]) ? path[1] : nil
            }
        default: return nil
        }
        guard let id, id.utf8.count == 11, id.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        return id
    }

    /// The audio files a link may be.
    static let extensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "mp3", "m4a", "aac", "flac", "caf"]

    enum Kind: Equatable {
        /// An audio file: saved with this extension.
        case audio(String)
        case movie(String)
        /// A web page (HTML), not a sound.
        case page
        /// Something else (a video, an archive, an image…).
        case other
    }

    /// What a download is, from its content type (`mime`, nil = not given) and the link's own
    /// file name extension.
    static func kind(mime: String?, pathExtension: String) -> Kind {
        let ext = pathExtension.lowercased()
        let type = (mime ?? "").lowercased().split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        switch type {
        case "audio/wav", "audio/x-wav", "audio/wave", "audio/vnd.wave": return .audio("wav")
        case "audio/aiff", "audio/x-aiff": return .audio("aif")
        case "audio/mpeg", "audio/mp3", "audio/x-mp3": return .audio("mp3")
        case "audio/mp4", "audio/x-m4a", "audio/m4a", "audio/aac", "audio/x-aac": return .audio("m4a")
        case "audio/flac", "audio/x-flac": return .audio("flac")
        case "audio/x-caf": return .audio("caf")
        case "video/mp4", "video/x-m4v": return .movie("mp4")
        case "video/quicktime": return .movie("mov")
        case "text/html", "application/xhtml+xml": return .page
        default: break
        }
        // A generic type (or none): the link's file name decides.
        if type.isEmpty || type == "application/octet-stream" || type == "binary/octet-stream" || type.hasPrefix("audio/") {
            if ["mp4", "mov", "m4v"].contains(ext) { return .movie(ext) }
            if extensions.contains(ext) { return .audio(ext == "wave" ? "wav" : ext) }
            if type.hasPrefix("audio/") { return .audio("m4a") }
        }
        return .other
    }

    /// The sound's name: the link's file name without its extension.
    static func name(_ url: URL) -> String {
        let base = url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? url.deletingPathExtension().lastPathComponent
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty || clean == "/" ? "Link Sound" : clean
    }

    /// The face's line when a link isn't a sound.
    static func refusal(_ kind: Kind) -> String {
        switch kind {
        case .page: return "Use a direct link to the original audio or video file."
        case .other: return "Choose a supported audio file, MP4 or MOV."
        case .movie, .audio: return ""
        }
    }
}
