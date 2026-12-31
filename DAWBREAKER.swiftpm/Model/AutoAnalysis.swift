// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Automatic analysis of every audio file that comes in: the rules (pure)
//
// Every sound imported into the Library (Loops, Samples) or put in the arrangement (Files,
// Library drops, Sample Folders) is analysed on its own, in the background
// (Model/AudioAnalysisCenter.swift runs it):
//   1. tempo (BPM), key and scale, every file first, light work;
//   2. stem separation, heavy work, one file at a time: when Stem Separation is picked (the
//      default), or for imported/bounced files in the background if Settings › App › AI Models ›
//      Automatic Stems says so. Recordings, captures, stems and unclassified legacy files do
//      not trigger background splits. Either way the split is kept and reused.
// Results are kept per file CONTENT (a hash of its bytes, `FileFingerprint`), so the same sound
// in the Library, in two songs or imported twice is analysed once: a Library loop dragged into a
// song arrives already analysed, and stems split once are never split again.
// Here: the hash, the cache index (what was found, where its stems are, which stems go first when
// the cache is over its size), the job order (`AnalysisQueue`), when stems may run
// (`AnalysisGate`) and what a new clip does to the song (`NewAudioPlan`). Checked on Linux by
// tools/autoanalysis/check.sh (Tests/AutoAnalysisSelfTest.swift).

/// Settings › App › AI Models › Automatic Stems.
enum AutoStems: String, CaseIterable, Identifiable, Codable {
    /// Stems are split only when Stem Separation is picked (the default); the split is kept, so
    /// asking again for the same sound is instant.
    case onRequest = "Only When Asked"
    /// Imported and bounced files also split after tempo/key, so Stem Separation adds tracks at once.
    case background = "Split in Background"
    var id: String { rawValue }

    static let key = "DAWBREAKER.App.autoStems"
    static var current: AutoStems {
        UserDefaults.standard.string(forKey: key).flatMap(AutoStems.init(rawValue:)) ?? .onRequest
    }
    /// Splits new files without being asked.
    var splitsNewFiles: Bool { self == .background }
}

// MARK: File content hash

/// A file's identity by content: FNV-1a 64 of every byte, plus its length. Read in 1 MB pieces
/// on a background queue (about 1 s for a 1 GB file); `cancelled` is asked between pieces.
enum FileFingerprint {
    static let chunk = 1 << 20

    static func hash(_ url: URL, cancelled: () -> Bool = { false }) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var h: UInt64 = 0xcbf29ce484222325
        var length: UInt64 = 0
        while true {
            if cancelled() { return nil }
            guard let data = try? handle.read(upToCount: chunk), !data.isEmpty else { break }
            data.withUnsafeBytes { raw in mix(raw, into: &h) }
            length += UInt64(data.count)
        }
        return String(format: "%016llx-%llx", h, length)
    }

    @inline(__always) static func mix(_ bytes: UnsafeRawBufferPointer, into h: inout UInt64) {
        for b in bytes {
            h ^= UInt64(b)
            h = h &* 0x100000001b3
        }
    }

    /// A path's size and modification time: when both are unchanged the cached hash is reused
    /// (no re-read).
    static func stamp(_ url: URL) -> FileStamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (a[.size] as? NSNumber)?.int64Value else { return nil }
        let modified = (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return FileStamp(size: size, modified: modified)
    }
}

struct FileStamp: Codable, Equatable {
    var size: Int64
    var modified: Double
}

// MARK: What was found

/// A file's split stems, kept in the cache folder (`AudioAnalysisCenter.stemsFolder/<hash>/`).
struct StemSet: Codable, Equatable {
    /// VOCALS, DRUMS, BASS, GUITAR, PIANO (stem model only), OTHER, then INSTRUMENTAL (all but vocals).
    var names: [String]
    /// File names inside the hash's folder, one per name.
    var files: [String]
    var sampleRate: Double
    var frames: Int64
    /// Made by the stem model (else the signal-processing splitter).
    var byAI: Bool
    var bytes: Int64
    /// The vocal model whose VOCALS and INSTRUMENTAL these are (VocalStemsAI.tag); nil when they
    /// came from the stem splitter. A set made without the current vocal model gets the vocal pass
    /// (its other stems are kept).
    var vocalModel: String? = nil

    /// The file for a stem name, if this set has it.
    func file(_ name: String) -> String? { names.firstIndex(of: name).map { files[$0] } }
}

/// The immutable geometry of a placed stem. Refinement may replace its waveform,
/// not change the clip's timing or channel layout.
struct StemRefinementMedia: Equatable {
    let sampleRate: Double
    let frames: Int64
    let channels: Int
    var valid: Bool { sampleRate.isFinite && sampleRate > 0 && frames > 0 && channels > 0 }
}

/// The source snapshot taken when a refinement starts. Only this private file,
/// unchanged and still present in the song/history, may be repointed.
struct StemRefinementTarget: Equatable {
    let id: UUID
    let fileName: String
    let media: StemRefinementMedia
    let referenced: Bool

    func accepts(_ live: StemRefinementTarget) -> Bool {
        !referenced && media.valid && self == live
    }

    func acceptsMedia(_ replacement: StemRefinementMedia) -> Bool {
        media.valid && media == replacement
    }

    /// AVAudioConverter may round a fractional resampling length (and emit a short
    /// tail). Never publish a partial decode after a failed file read. A previously
    /// loaded buffer, when available, is the exact playback-length reference.
    func acceptsDecode(frames: Int, at rate: Double, previousFrames: Int?) -> Bool {
        guard media.valid, rate.isFinite, rate > 0, frames > 0 else { return false }
        let expected = Double(media.frames) * rate / media.sampleRate
        guard expected.isFinite, abs(Double(frames) - expected) <= 64 else { return false }
        if let previousFrames { return frames == previousFrames }
        return true
    }
}

/// Everything automatic analysis found in one file.
struct FileAnalysis: Codable, Equatable {
    /// Bumped when the detectors change, so old results are found again.
    static let currentVersion = 1

    var version = FileAnalysis.currentVersion
    var seconds: Double = 0
    /// Nil when there is no clear tempo (a one-shot, a pad, speech).
    var tempo: Double? = nil
    var tempoConfidence: Double = 0
    /// Nil when there is no clear key (drums, noise).
    var keyRoot: Int? = nil
    var minor = false
    /// Model/Scales.swift id; nil = plain Major / Natural Minor.
    var scaleID: String? = nil
    var keyCorrelation: Double = 0
    var stems: StemSet? = nil
    /// How it sounds (Model/SoundFilters.swift › SoundTimbre), for Find Similar; nil when measured
    /// before timbre was (AudioAnalysisCenter.analyseTimbre measures it then).
    var timbre: [Double]? = nil
    /// Last time anything used this entry (the stem cache drops the oldest first).
    var lastUsed: Double = 0

    /// "F DOR · 124 BPM" (key first, as region tags read), "" when nothing was found.
    var label: String {
        var parts: [String] = []
        if let root = keyRoot {
            let name = MusicalKey.noteNames[max(0, min(11, root))]
            parts.append("\(name) \(scaleID.map { MusicScale.named($0).shortName } ?? (minor ? "MIN" : "MAJ"))")
        }
        if let tempo { parts.append(FileAnalysis.tempoText(tempo)) }
        return parts.joined(separator: " · ")
    }

    static func tempoText(_ t: Double) -> String {
        (t.rounded() == t ? String(format: "%.0f", t) : String(format: "%.1f", t)) + " BPM"
    }

    // The detectors' thresholds for automatic use (stricter than the region menu's, which the
    // user asked for on purpose).
    /// Shorter than this is a one-shot: no tempo, so it never sets or follows the song tempo.
    static let minimumTempoSeconds = 1.5
    static let minimumTempoConfidence = 0.15
    static let minimumKeyCorrelation = 0.3
    /// Tempo is read from the first 90 s, key and scale from the first 180 s.
    static let tempoSeconds = 90.0
    static let keySeconds = 180.0
}

// MARK: The cache index

/// What is cached: results by content hash, and which hash each known path has (with the stamp
/// it had). Saved as one small JSON file; the stems are WAV files beside it.
struct AnalysisIndex: Codable, Equatable {
    struct PathEntry: Codable, Equatable {
        var stamp: FileStamp
        var hash: String
    }
    var files: [String: FileAnalysis] = [:]
    var paths: [String: PathEntry] = [:]

    /// The hash recorded for `path` while the file still has `stamp`.
    func hash(forPath path: String, stamp: FileStamp) -> String? {
        guard let e = paths[path], e.stamp == stamp else { return nil }
        return e.hash
    }

    /// The result for `path` if its file is unchanged and analysed with the current detectors.
    func analysis(forPath path: String, stamp: FileStamp) -> FileAnalysis? {
        guard let h = hash(forPath: path, stamp: stamp), let a = files[h], a.version == FileAnalysis.currentVersion else { return nil }
        return a
    }

    var stemBytes: Int64 { files.values.reduce(0) { $0 + ($1.stems?.bytes ?? 0) } }

    /// Which hashes' stems to delete so the stems fit in `cap` bytes: least recently used first,
    /// never the ones in `keep` (being placed or split now). Tempo and key stay either way.
    func stemsToDrop(cap: Int64, keep: Set<String> = []) -> [String] {
        var total = stemBytes
        guard total > cap else { return [] }
        let candidates = files.filter { $0.value.stems != nil && !keep.contains($0.key) }
            .sorted { $0.value.lastUsed == $1.value.lastUsed ? $0.key < $1.key : $0.value.lastUsed < $1.value.lastUsed }
        var drop: [String] = []
        for (hash, a) in candidates where total > cap {
            drop.append(hash)
            total -= a.stems?.bytes ?? 0
        }
        return drop
    }

    /// Paths whose files are gone (deleted loops, deleted songs' audio) are forgotten.
    mutating func forgetPaths(where gone: (String) -> Bool) {
        paths = paths.filter { !gone($0.key) }
    }
}

// MARK: The job order

/// The waiting jobs, one per file and kind of work. Order: every tempo / key job before any stem
/// job (the readouts come first and they are quick), the user's own asks (`urgent`) first in each
/// kind, otherwise first come first served. One job runs at a time.
struct AnalysisQueue: Equatable {
    /// detect: tempo / key / scale; stems: the split; vocals: the vocal model's cleaner VOCALS and
    /// INSTRUMENTAL over a split that is already on the tracks.
    enum Work: String, Equatable { case detect, stems, vocals }
    struct Job: Equatable {
        var path: String
        var work: Work
        var urgent: Bool
    }
    private(set) var jobs: [Job] = []

    var isEmpty: Bool { jobs.isEmpty }
    func contains(_ path: String, _ work: Work) -> Bool { jobs.contains { $0.path == path && $0.work == work } }

    /// Adds a job (once per path and work). An urgent ask for a waiting job makes it urgent.
    mutating func add(_ path: String, _ work: Work, urgent: Bool = false) {
        if let i = jobs.firstIndex(where: { $0.path == path && $0.work == work }) {
            if urgent { jobs[i].urgent = true }
            return
        }
        jobs.append(Job(path: path, work: work, urgent: urgent))
    }

    /// Separate scheduling from detection: only positively eligible import/bounce origins
    /// may queue a background split, never a plain detector call, recording or generated stem.
    /// A currently running split has already left jobs, so check it here as well.
    @discardableResult
    mutating func addBackgroundStems(_ path: String, mode: AutoStems, eligible: Bool,
                                     cached: Bool, running: Job?) -> Bool {
        guard mode.splitsNewFiles, eligible, !cached, !contains(path, .stems),
              !(running?.path == path && (running?.work == .stems || running?.work == .vocals)) else { return false }
        add(path, .stems)
        return true
    }

    /// Drops every job for `path` (the file was deleted, or its import was undone).
    mutating func cancel(_ path: String) { jobs.removeAll { $0.path == path } }

    /// The job to run next. What the user asked for goes first: their detectors, their splits, then
    /// the vocal pass on their split; then background tempo / key (the Library asks for every row it
    /// shows), background splits and vocal passes. Splits and vocal passes run only when
    /// `stemsMayRun` says so for them (urgent or not).
    func next(stemsMayRun: (Bool) -> Bool) -> Job? {
        if let j = jobs.first(where: { $0.work == .detect && $0.urgent }) { return j }
        if stemsMayRun(true) {
            if let j = jobs.first(where: { $0.work == .stems && $0.urgent }) ?? jobs.first(where: { $0.work == .vocals && $0.urgent }) { return j }
        }
        if let j = jobs.first(where: { $0.work == .detect }) { return j }
        if stemsMayRun(false) {
            if let j = jobs.first(where: { $0.work == .stems }) ?? jobs.first(where: { $0.work == .vocals }) { return j }
        }
        return nil
    }

    /// A split the user asked for is waiting (a running vocal pass makes way for it).
    var urgentSplitWaiting: Bool { jobs.contains { $0.work == .stems && $0.urgent } }

    mutating func remove(_ job: Job) { jobs.removeAll { $0.path == job.path && $0.work == job.work } }
}

/// When the heavy work (stem separation) may run. Tempo and key always may, except while
/// recording. Background stems wait while the song plays or records, when the iPad is hot or in
/// Low Power Mode; a running split pauses at its next segment and carries on after. A split the
/// user asked for waits only for recording.
struct AnalysisGate: Equatable {
    var playing = false
    var recording = false
    var performing = false
    /// ProcessInfo.ThermalState raw value: 0 nominal, 1 fair, 2 serious, 3 critical.
    var thermal = 0
    var lowPower = false

    var detectMayRun: Bool { !recording && !performing }
    func stemsMayRun(urgent: Bool) -> Bool {
        if recording || performing { return false }
        if urgent { return thermal < 3 }
        return !playing && thermal < 2 && !lowPower
    }
}

// MARK: What a new clip does to the song

/// What happens once a clip just put in the arrangement is analysed. New audio never changes the
/// song: its tempo, key and scale are only shown. The song takes a clip's tempo only from the
/// clip's menu (Track Match (Project Tempo to Audio), Detect and Match for the key).
///   Smart Tempo On (Settings › Project › Flex, off unless switched on)   a clip with a tempo
///                       follows the song tempo (the clip is stretched, the song stays as it is)
///   otherwise, a one-shot, or no clear tempo                           labels only
enum NewAudioPlan: Equatable {
    case follow(tempo: Double)
    case labelOnly

    static func plan(_ a: FileAnalysis, smartTempo: Bool) -> NewAudioPlan {
        guard smartTempo, let tempo = a.tempo, a.seconds >= FileAnalysis.minimumTempoSeconds else { return .labelOnly }
        return .follow(tempo: tempo)
    }
}
