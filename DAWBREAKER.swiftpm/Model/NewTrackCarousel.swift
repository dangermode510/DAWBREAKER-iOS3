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
