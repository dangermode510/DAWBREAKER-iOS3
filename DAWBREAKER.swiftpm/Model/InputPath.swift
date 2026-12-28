// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Paths from saved model/foreign files are data, not filesystem authority. Resolve only beneath
/// the already-selected folder. Do not reinterpret percent escapes, shell punctuation or Unicode.
enum InputPath {
    static let mediaExtensions: Set<String> = ["wav","wave","bwf","rf64","w64","aif","aiff","aifc","caf","mp3","mp2","mpga","m4a","m4b","m4r","aac","adts","ac3","ec3","flac","alac","ogg","oga","opus","amr","au","snd","sd2"]
    static func leaf(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && value.utf8.count <= 255 &&
        !value.contains("/") && !value.contains("\\") &&
        !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
    static func mediaLeaf(_ value: String) -> Bool {
        guard leaf(value), !value.hasPrefix(".") else { return false }
        let ext = (value as NSString).pathExtension.lowercased()
        if mediaExtensions.contains(ext) { return true }
        #if canImport(UniformTypeIdentifiers)
        return UTType(filenameExtension: ext)?.conforms(to: .audio) == true
        #else
        return false
        #endif
    }
    static func parts(_ relative: String) -> [String]? {
        guard relative.utf8.count <= 4096 else { return nil }
        let parts = relative.components(separatedBy: "/")
        return !parts.isEmpty && parts.count <= 64 && parts.allSatisfy(leaf) ? parts : nil
    }
    static func inside(_ root: URL, _ relative: String, nested: Bool = false,
                       media: Bool = false, existing: Bool = true) -> URL? {
        guard root.isFileURL, let parts = parts(relative), nested || parts.count == 1,
              !media || mediaLeaf(parts.last!) else { return nil }
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey,.isRegularFileKey,.isDirectoryKey]
        let rootValues = try? root.resourceValues(forKeys: keys)
        guard rootValues?.isSymbolicLink != true, rootValues?.isDirectory == true else { return nil }
        let canonical = root.resolvingSymlinksInPath().standardizedFileURL.path
        var url = root
        for (i, part) in parts.enumerated() {
            url.appendPathComponent(part, isDirectory: i < parts.count - 1)
            let value = try? url.resourceValues(forKeys: keys)
            guard value?.isSymbolicLink != true, (try? fm.destinationOfSymbolicLink(atPath: url.path)) == nil else { return nil }
            if i < parts.count - 1 { guard value?.isDirectory == true else { return nil } }
            else if existing || fm.fileExists(atPath: url.path) {
                guard value?.isRegularFile == true else { return nil }
            } else if value?.isRegularFile == true || value?.isDirectory == true { return nil }
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolved.hasPrefix(canonical.hasSuffix("/") ? canonical : canonical + "/"), resolved != canonical else { return nil }
        return url
    }
    /// Existing referenced bookmarks are resolved only by OS scope APIs; fallback has no
    /// caller-controlled path and cannot refer to another app-managed sound.
    static func missingFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("DAWBREAKER-Offline-" + UUID().uuidString)
    }
}
