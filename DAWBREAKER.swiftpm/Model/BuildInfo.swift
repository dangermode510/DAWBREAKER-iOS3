// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// This build's version, build number and what's new in it (Settings › General › This Build).
///
/// Codemagic writes the real numbers into Info.plist (the build number is one above every build in
/// App Store Connect; the version carries it in the middle, build 68 = 0.68.0) and bundles
/// `WhatsNew.txt`: the docs/STATUS.md entries added since the last build
/// (`codemagic/scripts/whats_new.py`). A Swift Playgrounds run has Package.swift's numbers
/// ("0.1.0", build 1) and no WhatsNew.txt.
enum BuildInfo {
    static var version: String { info("CFBundleShortVersionString") ?? "?" }
    static var build: String { info("CFBundleVersion") ?? "?" }
    /// The Git revision bundled by Codemagic; absent in a Swift Playgrounds build.
    static var sourceCommit: String? { info("DAWBREAKERSourceCommit") }
    /// "Version 0.68.0 (build 68)".
    static var label: String { "Version \(version) (build \(build))" }

    /// True when this copy came from Codemagic (TestFlight / App Store), not Swift Playgrounds.
    static var isShipped: Bool { whatsNewURL != nil }

    struct Entry: Hashable {
        let title: String
        let lines: [String]
    }

    /// The changelog entries in this build, newest first. Empty in a Swift Playgrounds run.
    static let whatsNew: [Entry] = {
        guard let url = whatsNewURL, let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }()

    /// "## Title" starts an entry; the lines under it (bullets) belong to it.
    static func parse(_ text: String) -> [Entry] {
        var entries: [Entry] = []
        var title: String? = nil
        var lines: [String] = []
        func flush() {
            if let t = title { entries.append(Entry(title: t, lines: lines)) }
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                flush()
                title = String(line.dropFirst(3)); lines = []
            } else if !line.isEmpty, title != nil {
                lines.append(line.hasPrefix("- ") ? "• " + line.dropFirst(2) : line)
            }
        }
        flush()
        return entries
    }

    private static var whatsNewURL: URL? {
        for bundle in [Bundle.main] + Bundle.allBundles {
            if let u = bundle.url(forResource: "WhatsNew", withExtension: "txt") { return u }
        }
        return nil
    }

    private static func info(_ key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 }
    }
}
