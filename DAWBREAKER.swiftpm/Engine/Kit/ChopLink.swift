// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - KARATE SAMPLER: IMPORT LINK (pure rules)
//
// A link pasted into IMPORT LINK is downloaded into the Audio folder and loaded like an imported
// file, when it is a link to an audio file (WAV, AIFF, MP3, M4A / AAC, FLAC, CAF): a file on the
// user's own site, a cloud drive's direct download link, a sample store's download. A link to a
// web page (a video or streaming site's page, a store page) is not audio: nothing is downloaded
// from the page and the face says so. Pulling the sound out of a streaming site's page is not
// done: those sites' terms forbid it and the App Store refuses apps that do it. The download
// itself is in Stock/Kit/ChopStock.swift (`ChopWork.importLink`). Checked by R CHOP.

enum ChopLink {
    /// The link typed or pasted, as a web address (nil = not one). A bare host gets https.
    static func url(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        let full = t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") ? t : "https://" + t
        guard let u = URL(string: full), let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = u.host, host.contains(".") else { return nil }
        return u
    }

    /// The audio files a link may be.
    static let extensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "mp3", "m4a", "aac", "mp4", "flac", "caf"]

    enum Kind: Equatable {
        /// An audio file: saved with this extension.
        case audio(String)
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
        case "text/html", "application/xhtml+xml": return .page
        default: break
        }
        // A generic type (or none): the link's file name decides.
        if type.isEmpty || type == "application/octet-stream" || type == "binary/octet-stream" || type.hasPrefix("audio/") {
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
        case .page: return "THAT LINK IS A WEB PAGE, NOT AN AUDIO FILE · PASTE A LINK TO A WAV, AIFF, MP3 OR M4A FILE"
        case .other: return "THAT LINK ISN'T AN AUDIO FILE · PASTE A LINK TO A WAV, AIFF, MP3 OR M4A FILE"
        case .audio: return ""
        }
    }
}
