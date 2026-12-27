// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Library search: how a name matches what was typed (pure, no UI)
//
// The Library's search field (UI/LibrarySearchView.swift) looks through everything the
// Library holds: plug-ins, sounds, folders, kits, patterns, patches, presets. Each item has a
// title (its name) and keywords (its maker, folder, category, tags). What was typed is split
// into words; every word must be found in the title or the keywords, in any order. Case,
// accents and the separators in file names (_ - . /) don't matter, so "kick 808" finds
// "808_Kick-Hard.wav".
//
// Better matches come first: the whole name typed, then names starting with it, then a word
// of the name starting with a typed word, then the word anywhere in the name, then matches in
// the keywords only. Shorter names win a tie (a closer match), then A to Z.

enum LibrarySearchRank {
    /// Lower case, no accents, file-name separators as spaces, runs of spaces as one.
    static func fold(_ text: String) -> String {
        let lowered = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        var out = ""
        out.reserveCapacity(lowered.count)
        var lastSpace = true
        for ch in lowered {
            let isSeparator = ch == "_" || ch == "-" || ch == "." || ch == "/" || ch == "·" || ch.isWhitespace
            if isSeparator {
                if !lastSpace { out.append(" "); lastSpace = true }
            } else {
                out.append(ch)
                lastSpace = false
            }
        }
        if out.hasSuffix(" ") { out.removeLast() }
        return out
    }

    /// The typed words (folded). Empty when nothing but spaces was typed.
    static func terms(_ query: String) -> [String] {
        fold(query).split(separator: " ").map(String.init)
    }

    /// How well one item matches; nil = it doesn't (some typed word is in neither its title
    /// nor its keywords). `title` and `keywords` must already be folded (`fold`).
    static func score(title: String, keywords: String, terms: [String]) -> Int? {
        guard !terms.isEmpty else { return nil }
        var total = 0
        for term in terms {
            if title == term { total += 120 }
            else if title.hasPrefix(term) { total += 70 }
            else if startsAWord(term, in: title) { total += 50 }
            else if title.contains(term) { total += 25 }
            else if startsAWord(term, in: keywords) || keywords.hasPrefix(term) { total += 12 }
            else if keywords.contains(term) { total += 6 }
            else { return nil }
        }
        let whole = terms.joined(separator: " ")
        if terms.count > 1 {
            if title == whole { total += 200 }
            else if title.hasPrefix(whole) { total += 90 }
            else if title.contains(whole) { total += 40 }
        }
        return total
    }

    /// `term` starts one of the words of `text` (after a space).
    static func startsAWord(_ term: String, in text: String) -> Bool {
        text.range(of: " " + term) != nil
    }

    /// Sorts matches best first: score, then shorter title, then A to Z.
    static func better(_ a: (score: Int, title: String), than b: (score: Int, title: String)) -> Bool {
        if a.score != b.score { return a.score > b.score }
        if a.title.count != b.title.count { return a.title.count < b.title.count }
        return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
    }
}

// MARK: - Metadata-only traversal of the app's authorized Library roots

/// Searches all descendants of a selected root, not just the first N entries or open folders.
/// The caller holds its security scope. Never follows symlinks or reads file contents.
enum LibrarySearchFiles {
    static func walk(_ root: URL, cancelled: @escaping () -> Bool, visit: (URL, Bool) -> Void) {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard !cancelled(), let walker = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in !cancelled() }
        ) else { return }
        for case let url as URL in walker {
            guard !cancelled() else { return }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true { walker.skipDescendants(); continue }
            visit(url, values.isDirectory == true)
        }
    }

    /// Stable root-relative path, including the file extension. Never matches a sibling root.
    static func relative(_ url: URL, to root: URL) -> String {
        let path = url.standardizedFileURL.path, base = root.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : url.lastPathComponent
    }
}
