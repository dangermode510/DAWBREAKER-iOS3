// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// What may come in from outside the app (Files, drops, Open In, shared files) and how big it may
/// be. Every import path asks `refusal` before it reads or copies a file, so a wrong kind of file
/// or one far too big for its kind is turned down with a reason instead of being copied into the
/// Library or read whole into memory.
///
/// Kinds are checked by extension; the readers that follow (audio decode, MIDI header, JSON
/// decode) still check the contents. Sizes are generous for real material and stop only files no
/// song could need: a long multitrack take, never a mistaken disk image.
enum ImportLimits {
    enum Kind: CaseIterable {
        /// A sound: a sample, loop, recording or stem.
        case audio
        /// A Standard MIDI File.
        case midi
        /// A song (.dawbreaker, or its JSON).
        case project
        /// A plug-in preset, channel patch, track stack or rack chain.
        case preset
    }

    /// A refusal thrown by a path that reports through errors (a song picked in Files).
    struct Refused: LocalizedError {
        let reason: String
        var errorDescription: String? { reason }
    }

    static let mebibyte: Int64 = 1_048_576

    /// The largest file of each kind. Audio: about 1 h 50 min of 48 kHz 24-bit stereo, beyond the
    /// 4 GB a plain WAV can hold. MIDI: a dense full-song file is well under 1 MB. Songs: the
    /// project file holds notes and settings only (audio lives beside it).
    static func maxBytes(_ kind: Kind) -> Int64 {
        switch kind {
        case .audio: return 2_048 * mebibyte
        case .midi: return 16 * mebibyte
        case .project: return 128 * mebibyte
        case .preset: return 32 * mebibyte
        }
    }

    /// Sounds the arrangement, the Library and Sample Folders take (`SampleFolders.audioExtensions`).
    static let audioExtensions: Set<String> = ["wav", "aif", "aiff", "caf", "m4a", "mp3", "flac", "aac"]
    /// MIDI files by name (`MIDIFile.extensions`); one with no extension is read by its first bytes.
    static let midiExtensions: Set<String> = ["mid", "midi", "smf", "kar", "rmi", "midi2"]

    /// Extensions each kind accepts (lower case).
    static func extensions(_ kind: Kind) -> Set<String> {
        switch kind {
        case .audio: return audioExtensions
        case .midi: return midiExtensions
        case .project: return ["dawbreaker", "json"]
        case .preset: return ["dbpreset", "dbpatch", "dbstack", "dbchain"]
        }
    }

    /// Why a file of `bytes` bytes named `name` can't come in as `kind`, or nil when it can.
    /// `bytes` nil: the size isn't known yet (a cloud file not brought down); only the kind is
    /// checked, and the caller asks again once it is local. Pure: no file access.
    static func refusal(name: String, bytes: Int64?, kind: Kind, checkExtension: Bool = true) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        let shown = name.uppercased()
        if checkExtension, !extensions(kind).contains(ext) {
            return "\(shown) ISN'T \(article(kind)) \(noun(kind)) FILE"
        }
        if let bytes {
            if bytes <= 0 { return "\(shown) IS EMPTY" }
            if bytes > maxBytes(kind) { return "\(shown) IS TOO BIG (\(sizeText(bytes)), \(noun(kind)) LIMIT \(sizeText(maxBytes(kind))))" }
        }
        return nil
    }

    static func sizeText(_ bytes: Int64) -> String {
        let mb = Double(bytes) / Double(mebibyte)
        if mb >= 1_024 { return String(format: "%.1f GB", mb / 1_024) }
        if mb >= 10 { return "\(Int(mb.rounded())) MB" }
        return String(format: "%.1f MB", mb)
    }

    private static func noun(_ kind: Kind) -> String {
        switch kind {
        case .audio: return "AUDIO"
        case .midi: return "MIDI"
        case .project: return "SONG"
        case .preset: return "PRESET"
        }
    }

    private static func article(_ kind: Kind) -> String { kind == .audio ? "AN" : "A" }
}

// The file on disk. Cloud download state exists only on Apple systems; the Linux checks build
// the pure rule above.
#if canImport(Darwin)
extension ImportLimits {
    /// The same for a file on disk: a folder or anything else that isn't a plain file is refused.
    /// A cloud file not brought down yet, or one whose values can't be read, is judged by its name
    /// only (its reader still has to open it). Any thread; the caller holds its security scope.
    static func refusal(_ url: URL, kind: Kind, checkExtension: Bool = true) -> String? {
        let name = url.lastPathComponent
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isUbiquitousItemKey,
                                                             .ubiquitousItemDownloadingStatusKey]) else {
            return refusal(name: name, bytes: nil, kind: kind, checkExtension: checkExtension)
        }
        let inCloudOnly = values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus == .notDownloaded
        if !inCloudOnly, values.isRegularFile == false { return "\(name.uppercased()) ISN'T A FILE" }
        let bytes = inCloudOnly ? nil : values.fileSize.map(Int64.init)
        return refusal(name: name, bytes: bytes, kind: kind, checkExtension: checkExtension)
    }
}
#endif
