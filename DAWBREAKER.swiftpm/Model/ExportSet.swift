// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Export set: stems, mix versions and extra formats in one export (pure rules)
//
// Export Mix can write more than the one mix: a stem per track, a mix per saved mix snapshot,
// and each of those in more than one format. Every render is the whole song (bar 1 to the Song
// End marker) through the real graph; what differs is the project each one renders:
// - Stem: the track alone, through its own plug-ins, fader, pan, sends and the master (the
//   other tracks muted; auxes, stack mains and the master as they are; solos cleared, so a stem
//   sounds the same whatever was soloed).
// - Mix version: the project with that snapshot recalled (Model/MixGroups.swift).
// Files go into one folder, Documents/Bounces/<song> <time stamp>/, named "<song> - <part>.<ext>".
// Model/Session+ExportSet.swift runs the renders one after another.

/// What Export Mix writes besides the main mix (kept on this iPad: AppSettings.exportSet).
struct ExportSetOptions: Codable, Equatable {
    /// One file per track that plays something.
    var stems = false
    /// One file per mix snapshot.
    var mixVersions = false
    /// Formats written besides the main one (each render in every format).
    var extraFormats: [DubFormat] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        stems = (try? c.decodeIfPresent(Bool.self, forKey: .stems)) ?? false
        mixVersions = (try? c.decodeIfPresent(Bool.self, forKey: .mixVersions)) ?? false
        extraFormats = (try? c.decodeIfPresent([DubFormat].self, forKey: .extraFormats)) ?? []
    }

    /// Anything beyond the single main-mix file.
    var isSet: Bool { stems || mixVersions || !extraFormats.isEmpty }

    /// The formats every render is written in: the main one first, then the extras (no repeats).
    func formats(main: DubFormat) -> [DubFormat] {
        var out = [main]
        for f in extraFormats where !out.contains(f) { out.append(f) }
        return out
    }
}

/// One render of an export set: its part name ("Mix", a track's name, a snapshot's name) and
/// the project it renders.
struct ExportRender: Equatable {
    let part: String
    let project: Project
}

enum ExportSet {
    /// The tracks that get a stem: tracks with regions (or a frozen render), not muted, not a
    /// stack main or an aux, in the Tracks area's order.
    static func stemTracks(_ p: Project) -> [Track] {
        p.tracks.filter { t in
            t.kind != .bus && t.stackKind == nil && !t.mute && (!t.regions.isEmpty || t.frozenClipID != nil)
        }
    }

    /// The project a stem renders: every other track that plays something muted, every solo
    /// cleared. Auxes, stack mains and the master stay as they are, so the stem keeps its sends
    /// and its route.
    static func stemProject(_ p: Project, keeping id: UUID) -> Project {
        var q = p
        for i in q.tracks.indices {
            q.tracks[i].solo = false
            let plays = q.tracks[i].kind != .bus && q.tracks[i].stackKind == nil
            if plays && q.tracks[i].id != id { q.tracks[i].mute = true }
        }
        for i in q.buses.indices { q.buses[i].solo = false }
        q.master.solo = false
        return q
    }

    /// Every render of the set, the main mix first, then the mix versions, then the stems.
    static func renders(_ p: Project, _ options: ExportSetOptions) -> [ExportRender] {
        var out = [ExportRender(part: "Mix", project: p)]
        if options.mixVersions {
            for s in p.mixSnapshots {
                var q = p
                q.recall(s)
                out.append(ExportRender(part: s.name, project: q))
            }
        }
        if options.stems {
            for t in stemTracks(p) { out.append(ExportRender(part: t.name, project: stemProject(p, keeping: t.id))) }
        }
        return uniqueParts(out)
    }

    /// Two parts with one name ("Vocal", "Vocal") become "Vocal", "Vocal 2", so no file is
    /// written over another.
    static func uniqueParts(_ renders: [ExportRender]) -> [ExportRender] {
        var seen: [String: Int] = [:]
        return renders.map { r in
            let base = cleanName(r.part)
            let key = base.lowercased()
            let n = (seen[key] ?? 0) + 1
            seen[key] = n
            return ExportRender(part: n == 1 ? base : "\(base) \(n)", project: r.project)
        }
    }

    /// A part or song name made safe for a file name: no slashes or colons, no leading dot,
    /// trimmed, at most 60 characters, never empty.
    static func cleanName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        var out = String(s.unicodeScalars.map { bad.contains($0) ? "-" : Character($0) })
        out = out.trimmingCharacters(in: .whitespaces)
        while out.hasPrefix(".") { out.removeFirst() }
        out = String(out.prefix(60)).trimmingCharacters(in: .whitespaces)
        return out.isEmpty ? "Untitled" : out
    }

    /// "<song> - <part><suffix>", e.g. "Night Drive - Kick.wav".
    static func fileName(song: String, part: String, suffix: String) -> String {
        "\(cleanName(song)) - \(cleanName(part))\(suffix)"
    }
}

// MARK: - Self-test (R EXPORT SET)

enum ExportSetSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        var p = Project()
        p.name = "Night/Drive"
        func track(_ name: String, regions: Bool, mute: Bool = false, solo: Bool = false) -> Track {
            var t = Track(name: name, kind: .audio)
            if regions { t.regions = [Region(kind: .midi, name: name, startBeats: 0, lengthBeats: 4)] }
            t.mute = mute; t.solo = solo
            return t
        }
        p.tracks = [track("Kick", regions: true, solo: true), track("Vocal", regions: true), track("Empty", regions: false),
                    track("Muted", regions: true, mute: true), track("Vocal", regions: true)]
        var main = Track(name: "SUM 1", kind: .bus); main.stackKind = .summing
        p.tracks.append(main)
        let stems = ExportSet.stemTracks(p).map(\.name)
        if stems != ["Kick", "Vocal", "Vocal"] { f.append("stems are the tracks that play, unmuted, no stack main (\(stems))") }

        let kick = p.tracks[0].id
        let q = ExportSet.stemProject(p, keeping: kick)
        if q.tracks[0].mute || q.tracks.contains(where: \.solo) { f.append("a stem keeps its track and clears every solo") }
        if !q.tracks[1].mute || !q.tracks[4].mute { f.append("a stem mutes the other tracks that play") }
        if q.tracks[5].mute { f.append("a stem leaves stack mains as they are (its route)") }

        var o = ExportSetOptions()
        if o.isSet || ExportSet.renders(p, o).map(\.part) != ["Mix"] { f.append("nothing ticked = the one mix") }
        o.stems = true
        let parts = ExportSet.renders(p, o).map(\.part)
        if parts != ["Mix", "Kick", "Vocal", "Vocal 2"] { f.append("stems follow the mix, repeated names numbered (\(parts))") }

        var s = p.mixSnapshot(named: "Quiet")
        s.channels = s.channels.mapValues { c in var c = c; c.faderDecibels = -12; return c }
        p.mixSnapshots = [s]
        o = ExportSetOptions(); o.mixVersions = true
        let versions = ExportSet.renders(p, o)
        if versions.map(\.part) != ["Mix", "Quiet"] { f.append("one render per snapshot after the mix (\(versions.map(\.part)))") }
        if versions.count == 2, versions[1].project.tracks[0].faderDecibels != -12 || versions[0].project.tracks[0].faderDecibels != 0 {
            f.append("a mix version renders its snapshot recalled; the main mix stays as it is")
        }

        o.extraFormats = [.mp3, .wav, .flac]
        if o.formats(main: .wav) != [.wav, .mp3, .flac] { f.append("formats: the main one first, extras after, no repeats") }

        if ExportSet.fileName(song: "Night/Drive", part: ".Vocal: Lead", suffix: ".wav") != "Night-Drive - Vocal- Lead.wav" {
            f.append("file names lose slashes, colons and leading dots (\(ExportSet.fileName(song: "Night/Drive", part: ".Vocal: Lead", suffix: ".wav")))")
        }
        if ExportSet.cleanName("   ") != "Untitled" { f.append("an empty name is Untitled") }

        if let back = try? JSONDecoder().decode(ExportSetOptions.self, from: Data("{}".utf8)), back != ExportSetOptions() {
            f.append("saved choices from before decode to nothing ticked")
        }
        return f
    }
}
