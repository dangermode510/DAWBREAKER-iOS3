// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Diagnostic breadcrumbs (Settings › Engineering Diagnostics)
//
// Full Diagnostics writes one small file before each stage starts and deletes it when the run
// finishes. If the app stops part-way (a crash, the system ending it for memory), the file is
// still there at the next launch and names the stage that was running, its place in the run
// and the build. Nothing is written unless a run is started: no work at all when unused.
// Main thread only; never touched by the audio thread.

enum DiagnosticTrail {
    struct Mark: Codable, Equatable {
        var stage: String
        var index: Int
        var count: Int
        var build: String
        var started: Date
        var stageStarted: Date
    }

    /// Where the breadcrumb lives. Tests point it at a scratch folder.
    nonisolated(unsafe) static var fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Diagnostics", isDirectory: true).appendingPathComponent("trail.json")
    }()

    /// What the last unfinished run left behind, read once at launch (before a new run
    /// overwrites it), so Settings can show it until the next run finishes.
    nonisolated(unsafe) static var interruptedRun: Mark? = read()

    nonisolated(unsafe) private static var current: Mark?

    static func begin(stages: Int, build: String, now: Date = Date()) {
        _ = interruptedRun   // read what an earlier run left before this one overwrites it
        current = Mark(stage: "starting", index: 0, count: stages, build: build, started: now, stageStarted: now)
        write()
    }

    static func mark(stage: String, index: Int, of count: Int, now: Date = Date()) {
        guard var m = current else { return }
        m.stage = stage; m.index = index; m.count = count; m.stageStarted = now
        current = m
        write()
    }

    /// The run reached its end: the breadcrumb goes, and so does the old interrupted one.
    static func finish() {
        current = nil
        interruptedRun = nil
        try? FileManager.default.removeItem(at: fileURL)
    }

    static func read() -> Mark? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Mark.self, from: data)
    }

    /// One line for Settings and the diagnostic report.
    static func describe(_ m: Mark) -> String {
        let f = ISO8601DateFormatter()
        return "The last Full Diagnostics run stopped during stage \(m.index + 1) of \(m.count), “\(m.stage)” (\(m.build), started \(f.string(from: m.started)))."
    }

    private static func write() {
        guard let m = current else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(m) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Atomic: a crash mid-write leaves the previous stage's breadcrumb, never a torn file.
        try? data.write(to: fileURL, options: .atomic)
    }
}
