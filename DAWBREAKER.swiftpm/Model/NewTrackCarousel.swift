// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Create New Track: the instrument carousel's rules (UI/NewTrackCarouselView.swift draws it)
//
// One card per developer, Danger Audio first, then every AUv3 developer in the order the plug-in
// registry lists them (A to Z, Other last). A developer with one instrument is that instrument's
// own card; a developer with several is one folder card that splits into one card per app when
// tapped (one developer open at a time; ✕ or tapping it again folds it back). The A to Z row
// jumps to the first developer starting with that letter (★ = Danger Audio).
// A plug-in without an icon gets a lettered tile: its first letter on a colour picked from its
// name, so the same plug-in always gets the same tile.
// The search field narrows the row to the apps whose name or developer matches what was typed.
// Pure and Foundation-only, so tools/newtrack/check.sh runs it on Linux (R NEW TRACK).

enum NewTrackCarousel {
    /// One developer and its instruments (App = whatever the panel needs to make a track).
    struct Developer<App> {
        let name: String
        let apps: [App]
    }

    /// One card in the row.
    enum Card: Equatable, Hashable {
        /// A developer with several apps, folded: developer index.
        case folder(Int)
        /// One app: developer index, app index.
        case app(Int, Int)

        var developer: Int {
            switch self {
            case .folder(let d), .app(let d, _): return d
            }
        }
    }

    /// The developer name Danger Audio's own instruments are listed under (always first).
    static let ownDeveloper = "Danger Audio"

    /// Danger Audio first (when it has any), then the others as given, empty ones left out.
    static func developers<App>(own: [App], others: [Developer<App>]) -> [Developer<App>] {
        var list: [Developer<App>] = []
        if !own.isEmpty { list.append(Developer(name: ownDeveloper, apps: own)) }
        list += others.filter { !$0.apps.isEmpty && $0.name.caseInsensitiveCompare(ownDeveloper) != .orderedSame }
        return list
    }

    /// The row: a folder per several-app developer, its apps instead when it is `open`.
    static func cards(appCounts: [Int], open: Int?) -> [Card] {
        var out: [Card] = []
        out.reserveCapacity(appCounts.reduce(0, +))
        for (d, n) in appCounts.enumerated() where n > 0 {
            if n == 1 || d == open {
                for a in 0..<n { out.append(.app(d, a)) }
            } else {
                out.append(.folder(d))
            }
        }
        return out
    }

    /// Tapping a folder opens it (folding any other); tapping the open developer's ✕ folds it.
    static func toggled(open: Int?, tapped: Int) -> Int? { open == tapped ? nil : tapped }

    /// The developer to open so the picked app shows (nil when it is a lone app or not listed).
    static func developerShowing(app: (d: Int, a: Int)?, appCounts: [Int]) -> Int? {
        guard let app, app.d < appCounts.count, appCounts[app.d] > 1 else { return nil }
        return app.d
    }

    // MARK: A to Z

    /// One key of the jump row and the developer it scrolls to.
    struct Jump: Equatable, Hashable {
        let key: String
        let developer: Int
    }

    /// The letter a developer files under: its first letter A–Z (accents folded), else "#".
    static func letter(_ name: String) -> String {
        for ch in name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).uppercased() {
            if ch >= "A" && ch <= "Z" { return String(ch) }
            if ch.isNumber { return "#" }
        }
        return "#"
    }

    /// The jump row: ★ for Danger Audio, then each letter that has a developer, in row order,
    /// with the index of its first developer. Letters repeat only if the list is out of order;
    /// the first one wins.
    static func jumps(_ names: [String]) -> [Jump] {
        var out: [Jump] = []
        var seen = Set<String>()
        for (i, n) in names.enumerated() {
            let k = (i == 0 && n == ownDeveloper) ? "★" : letter(n)
            if seen.insert(k).inserted { out.append(Jump(key: k, developer: i)) }
        }
        return out
    }

    // MARK: Search

    /// What the search field shows: every app whose name or developer's name holds every typed
    /// word (case, accents and file-name separators ignored, as the Library's search), each as
    /// its own card, folders opened. Best match first (whole name, then name starting with it,
    /// then a word of the name, then the developer's name only); ties keep the row's order, so
    /// Danger Audio stays first among equals. nil when nothing but spaces is typed (the row
    /// shows as usual).
    static func search(_ query: String, developers: [String], apps: [[String]]) -> [Card]? {
        search(query, in: SearchNames(developers: developers, apps: apps))
    }

    static func search(_ query: String, in names: SearchNames) -> [Card]? {
        let terms = LibrarySearchRank.terms(query).map { Array($0.utf8) }
        guard !terms.isEmpty else { return nil }
        let whole = Array(terms.joined(separator: [0x20]))
        var hits: [(card: Card, score: Int, order: Int)] = []
        var order = 0
        for (d, maker) in names.developers.enumerated() {
            for (a, name) in names.apps[d].enumerated() {
                let keywords = names.keywords[d][a].isEmpty ? maker : names.keywords[d][a]
                if let s = score(title: name, keywords: keywords, terms: terms, whole: whole) {
                    hits.append((.app(d, a), s, order))
                }
                order += 1
            }
        }
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        return hits.map(\.card)
    }

    /// LibrarySearchRank.score's weights on the folded names' UTF-8 bytes: the row is searched
    /// on every keystroke, and byte compares keep 2,000 instruments inside a tenth of a frame.
    static func score(title: [UInt8], keywords: [UInt8], terms: [[UInt8]], whole: [UInt8]) -> Int? {
        var total = 0
        for term in terms {
            if title == term { total += 120 }
            else if title.starts(with: term) { total += 70 }
            else if find(term, in: title, wordStart: true) { total += 50 }
            else if find(term, in: title, wordStart: false) { total += 25 }
            else if keywords.starts(with: term) || find(term, in: keywords, wordStart: true) { total += 12 }
            else if find(term, in: keywords, wordStart: false) { total += 6 }
            else { return nil }
        }
        if terms.count > 1 {
            if title == whole { total += 200 }
            else if title.starts(with: whole) { total += 90 }
            else if find(whole, in: title, wordStart: false) { total += 40 }
        }
        return total
    }

    /// `needle` in `hay`; `wordStart`: only right after a space (as LibrarySearchRank.startsAWord).
    private static func find(_ needle: [UInt8], in hay: [UInt8], wordStart: Bool) -> Bool {
        let n = needle.count
        guard n > 0, hay.count >= n else { return n == 0 }
        var i = wordStart ? 1 : 0
        while i + n <= hay.count {
            if (!wordStart || hay[i - 1] == 0x20) && hay[i] == needle[0] {
                var k = 1
                while k < n && hay[i + k] == needle[k] { k += 1 }
                if k == n { return true }
            }
            i += 1
        }
        return false
    }

    /// The row's names folded for search (LibrarySearchRank.fold) as UTF-8 bytes, done once
    /// per list rather than once per keystroke.
    struct SearchNames {
        let developers: [[UInt8]]
        let apps: [[[UInt8]]]
        let keywords: [[[UInt8]]]
        init(developers: [String] = [], apps: [[String]] = [], keywords: [[String]] = []) {
            self.developers = developers.map { Array(LibrarySearchRank.fold($0).utf8) }
            self.apps = developers.indices.map { $0 < apps.count ? apps[$0].map { Array(LibrarySearchRank.fold($0).utf8) } : [] }
            self.keywords = developers.indices.map { d in
                let count = d < apps.count ? apps[d].count : 0
                return (0..<count).map { a in
                    guard d < keywords.count, a < keywords[d].count, !keywords[d][a].isEmpty else { return [] }
                    return Array(LibrarySearchRank.fold(developers[d] + " " + keywords[d][a]).utf8)
                }
            }
        }
    }

    /// Keeps the folded names of the last list it saw; folds again only when the list changes.
    final class SearchCache {
        private var key: (developers: [String], apps: [[String]], keywords: [[String]]) = ([], [], [])
        private var names = SearchNames()
        func names(developers: [String], apps: [[String]], keywords: [[String]] = []) -> SearchNames {
            if developers != key.developers || apps != key.apps || keywords != key.keywords {
                key = (developers, apps, keywords)
                names = SearchNames(developers: developers, apps: apps, keywords: keywords)
            }
            return names
        }
    }

    // MARK: Lettered tile (a plug-in without an icon)

    /// The tile's letter: the plug-in name's first letter or digit, upper case ("?" if none).
    static func initial(_ name: String) -> String {
        for ch in name where ch.isLetter || ch.isNumber { return String(ch).uppercased() }
        return "?"
    }

    /// The tile's hue (0 ..< 1), stable for a name (FNV-1a over its UTF-8, case folded).
    static func hue(_ name: String) -> Double {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in name.lowercased().utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        return Double(h % 3600) / 3600
    }
}
