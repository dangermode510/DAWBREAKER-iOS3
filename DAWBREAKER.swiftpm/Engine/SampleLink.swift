// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// Q-Sampler IMPORT LINK: what a typed or pasted link is (Engine/SampleLinkImport.swift reads it).

enum SampleLink {
    /// The link typed or pasted, as a web address (nil = not one). A bare host gets https.
    static func url(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.utf8.count <= 8192, !t.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }), !t.contains("\\") else { return nil }
        let full = t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") ? t : "https://" + t
        guard let u = URL(string: full), permitted(u) else { return nil }
        return u
    }

    /// Direct audio links may point at user-selected web hosts, but never credentials, file URLs
    /// or another scheme. The parser and redirect delegate use the same rule.
    static func permitted(_ url: URL) -> Bool {
        guard let p = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = p.scheme?.lowercased(), ["https","http"].contains(scheme),
              let host = p.host, publicDNS(host), p.user == nil, p.password == nil,
              url.absoluteString.utf8.count <= 8192 else { return false }
        return !host.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Normalize the DNS root dot before comparing names and private suffixes.
    static func normalizedHost(_ host: String) -> String {
        var value = host.lowercased()
        if value.hasSuffix(".") { value.removeLast() }
        return value
    }
    static func publicDNS(_ raw: String) -> Bool {
        let host = normalizedHost(raw)
        guard host != "home.arpa", host.contains("."), !host.hasSuffix("."), !host.contains(":"),
              ![".local",".localhost",".internal",".lan",".home",".home.arpa"].contains(where: { host.hasSuffix($0) }),
              let tld = host.split(separator: ".").last else { return false }
        return tld.utf8.allSatisfy { (97...122).contains($0) } || tld.hasPrefix("xn--")
    }

    /// Redirects cannot silently downgrade transport, transfer credentials, or jump to a
    /// different literal/private host. Legitimate HTTPS CDN redirects remain permitted.
    static func redirect(from: URL, to: URL, providerMedia: Bool = false) -> Bool {
        guard permitted(from), permitted(to), let rawHost = to.host,
              from.scheme?.lowercased() != "https" || to.scheme?.lowercased() == "https" else { return false }
        if providerMedia { return mediaProvider(to) }
        let host = normalizedHost(rawHost)
        if from.host.map(normalizedHost) == host, from.port == to.port { return true }
        guard to.scheme?.lowercased() == "https", to.port == nil || to.port == 443, publicDNS(host) else { return false }
        return true
    }

    static func mediaProvider(_ url: URL) -> Bool {
        guard permitted(url), url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              let host = url.host.map(normalizedHost) else { return false }
        return host == "googlevideo.com" || host.hasSuffix(".googlevideo.com") ||
            host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    /// IDs are case-sensitive and shared between watch, short, live and embed URLs.
    static func videoID(_ url: URL) -> String? {
        guard permitted(url), let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.user == nil, parts.password == nil else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        let id: String?
        switch parts.host.map(normalizedHost) {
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

    /// User-initiated official playback only. Normalize a recognized video page to its
    /// HTTPS watch URL, dropping tracking, redirects, credentials and arbitrary parameters.
    /// This URL is never passed to the sample downloader or to an audio decoder.
    static func playbackPreview(_ url: URL) -> URL? {
        guard url.port == nil || (url.scheme?.lowercased() == "https" && url.port == 443)
                || (url.scheme?.lowercased() == "http" && url.port == 80),
              let id = videoID(url) else { return nil }
        var page = URLComponents()
        page.scheme = "https"
        page.host = "www.youtube.com" // names-check: official provider playback destination
        page.path = "/watch"
        page.queryItems = [URLQueryItem(name: "v", value: id)]
        return page.url
    }

    /// A playback page or provider streaming host is not a direct downloadable original.
    static func playbackProvider(_ url: URL) -> Bool {
        guard let host = url.host.map(normalizedHost) else { return false }
        return ["youtu.be", "youtube.com", "youtube-nocookie.com", "googlevideo.com"].contains {
            host == $0 || host.hasSuffix("." + $0)
        }
    }

    /// Preserve native rate and channels. Rate conversion belongs to the instrument's playback decode.
    struct PCMGeometry: Equatable {
        let sampleRate: Double
        let channels: Int
        init?(sampleRate: Double, channels: Int) {
            guard sampleRate.isFinite, (8_000...384_000).contains(sampleRate),
                  (1...8).contains(channels) else { return nil }
            self.sampleRate = sampleRate
            self.channels = channels
        }
        var bytesPerFrame: Int { channels * 4 }
        func maxFrames(byteLimit: Int64) -> Int64 { max(0, byteLimit - 4096) / Int64(bytesPerFrame) }
        func playbackFrames(sourceFrames: Int64, at playbackRate: Double) -> Int64? {
            guard sourceFrames > 0, playbackRate.isFinite, playbackRate > 0 else { return nil }
            let n = (Double(sourceFrames) * playbackRate / sampleRate).rounded(.up)
            guard n < Double(Int64.max) else { return nil }
            return Int64(n)
        }
    }

    /// The audio files a link may be.
    static let extensions: Set<String> = ["wav", "wave", "aif", "aiff", "aifc", "mp3", "m4a", "aac", "flac", "caf", "alac", "ogg", "oga", "opus", "adts", "mp4a"]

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
        case "audio/mp4", "audio/x-m4a", "audio/m4a": return .audio("m4a")
        case "audio/aac", "audio/x-aac", "audio/aacp": return .audio("aac")
        case "audio/ogg", "application/ogg": return .audio("ogg")
        case "audio/opus": return .audio("opus")
        case "audio/alac": return .audio("m4a")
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
            if extensions.contains(ext) { return .audio(ext == "wave" ? "wav" : (ext == "mp4a" ? "m4a" : ext)) }
        }
        return .other
    }

    /// Some authorized download endpoints omit filenames and send application/octet-stream.
    /// Recognize only a small set of media headers; the native decoder still validates contents.
    static func unnamedKind(_ header: Data) -> Kind {
        let bytes = Array(header.prefix(32))
        func match(_ text: String, at i: Int = 0) -> Bool {
            let pattern = Array(text.utf8)
            return bytes.count >= i + pattern.count && Array(bytes[i..<(i + pattern.count)]) == pattern
        }
        if (match("RIFF") || match("RF64")) && match("WAVE", at: 8) { return .audio("wav") }
        if match("FORM") && (match("AIFF", at: 8) || match("AIFC", at: 8)) { return .audio("aif") }
        if match("fLaC") { return .audio("flac") }
        if match("caff") { return .audio("caf") }
        if match("OggS") { return .audio("ogg") }
        if match("ID3") { return .audio("mp3") }
        if match("ftyp", at: 4) { return .movie("mp4") }
        return .other
    }

    static func allowsHeaderDetection(_ mime: String?) -> Bool {
        let type = (mime ?? "").lowercased().split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return type.isEmpty || type == "application/octet-stream" || type == "binary/octet-stream"
    }

    /// The sound's name: the link's file name without its extension.
    static func name(_ url: URL) -> String {
        let base = url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? url.deletingPathExtension().lastPathComponent
        let clean = base.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty || clean == "/" ? "Link Sound" : clean
    }

    static let originalFileMessage = "This is a playback page, not a downloadable media file. Export or download your authorized original through its provider, then choose it from Files or Photos, or paste a direct media link."

    /// The face's line when a link isn't a sound.
    static func refusal(_ kind: Kind) -> String {
        switch kind {
        case .page: return originalFileMessage
        case .other: return "Choose a supported audio file, MP4 or MOV."
        case .movie, .audio: return ""
        }
    }
}
