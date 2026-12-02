// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Project packages: a song with its sounds, to move it to another iPad
//
// Project menu › Export Project Package… writes a folder "<song> Package <time>" into Bounces:
// "<song>.dawbreaker" and an Audio folder holding every sound the song uses: its clips (those
// played from elsewhere are copied in and the package's song points at the copies) and any file
// of the app's Audio folder a plug-in's settings name (Q-Sampler's sample and the like). The
// share sheet offers the folder. Importing "<song>.dawbreaker" from such a folder (All
// Projects › Import) copies its Audio folder's files into this iPad's Audio folder first, never
// over a file already there. Sounds a sampler references outside the app (Ref-<id> names) are
// not packed: they stay references and show offline on another iPad.
// This file is the pure part (which files, what names), checked by tools/projectpackage/check.sh.

enum ProjectPackage {
    static let audioFolderName = "Audio"

    /// The package folder's name: "<song> Package <stamp>".
    static func folderName(song: String, stamp: String) -> String {
        "\(ExportSet.cleanName(song)) Package \(stamp)"
    }

    /// The Audio-folder files a song uses besides its clips: every file name that appears in its
    /// saved text or in one of its plug-ins' settings (read as text). `available` is the Audio
    /// folder's listing; `texts` the song's JSON and each plug-in state.
    static func namedFiles(available: [String], texts: [String]) -> [String] {
        available.filter { name in texts.contains { $0.contains(name) } }.sorted()
    }

    /// A plug-in state read as text for the search above (binary bytes dropped).
    static func text(_ data: Data) -> String {
        String(decoding: data.filter { $0 >= 0x20 && $0 < 0x7F }, as: UTF8.self)
    }

    /// Import: which of the package's Audio files to copy (those this iPad doesn't have yet).
    static func filesToImport(package: [String], existing: [String]) -> [String] {
        let have = Set(existing)
        return package.filter { !have.contains($0) && !$0.hasPrefix(".") }.sorted()
    }
}

// MARK: - Self-test (R PROJECT PACKAGE)

enum ProjectPackageSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        let available = ["A1.wav", "QuickSampler-77.aif", "Other.wav", "B2.caf"]
        let json = #"{"audioClips":[{"fileName":"A1.wav"}],"name":"Song"}"#
        let sampler = Data([0x62, 0x70, 0x00, 0xFF]) + Data("QuickSampler-77.aif".utf8) + Data([0x01])
        let named = ProjectPackage.namedFiles(available: available, texts: [json, ProjectPackage.text(sampler)])
        if named != ["A1.wav", "QuickSampler-77.aif"] { f.append("a package holds the files the song and its plug-ins name, no others (\(named))") }
        if ProjectPackage.filesToImport(package: ["A1.wav", "New.wav", ".DS"], existing: ["A1.wav"]) != ["New.wav"] {
            f.append("import copies only files this iPad doesn't have, never over one")
        }
        if ProjectPackage.folderName(song: "Night/Drive", stamp: "2026") != "Night-Drive Package 2026" { f.append("package folder name is safe") }
        return f
    }
}
