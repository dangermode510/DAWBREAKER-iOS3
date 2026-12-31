// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: automatic analysis of incoming audio (the rules)
//
// Model/AutoAnalysis.swift and Engine/ScaleDetect.swift, with known answers: the content hash
// (same bytes = same hash wherever the file lives, one byte changed = new hash), the cache index
// (unchanged path reuses its hash, changed file does not, stems dropped oldest-used first and
// never the one in use), the job order (every tempo / key job before any split, the user's ask
// first), when splits may run (playing, recording, hot, Low Power Mode), what a new clip does (never the
// song itself), scale detection from pitch-class weights, and the Library readout. Pure Foundation,
// so tools/autoanalysis/check.sh runs exactly these lines on Linux.

enum AutoAnalysisSelfTest {

    static func run(_ check: (Bool, String) -> Void) {
        hash(check)
        index(check)
        order(check)
        backgroundEligibility(check)
        stemRefinement(check)
        gate(check)
        livePerformance(check)
        plan(check)
        scales(check)
        labels(check)
    }

    static func stemRefinement(_ check: (Bool, String) -> Void) {
        let id = UUID()
        let media = StemRefinementMedia(sampleRate: 44100, frames: 44100 * 16, channels: 2)
        let original = StemRefinementTarget(id: id, fileName: "old.wav", media: media, referenced: false)
        check(original.accepts(original), "R STEM REFINE: the still-live source may be replaced")
        check(original.acceptsMedia(media), "R STEM REFINE: the aligned replacement is accepted")
        check(original.acceptsDecode(frames: 768000, at: 48000, previousFrames: 768000),
              "R STEM REFINE: the prepared waveform keeps the existing playback length")
        check(!original.acceptsDecode(frames: 1000, at: 48000, previousFrames: nil),
              "R STEM REFINE: a partial audio decode is never published")
        check(!original.acceptsDecode(frames: 767999, at: 48000, previousFrames: 768000),
              "R STEM REFINE: a different active buffer length is not swapped mid-playback")
        check(original.acceptsDecode(frames: 768001, at: 48000, previousFrames: nil),
              "R STEM REFINE: a converter's fractional rounding is allowed for an unloaded clip")
        check(!original.accepts(.init(id: UUID(), fileName: "old.wav", media: media, referenced: false)),
              "R STEM REFINE: another clip cannot receive a late result")
        check(!original.accepts(.init(id: id, fileName: "relinked.wav", media: media, referenced: false)),
              "R STEM REFINE: a relink or earlier refinement rejects a stale result")
        check(!original.accepts(.init(id: id, fileName: "old.wav", media: media, referenced: true)),
              "R STEM REFINE: no reference is overwritten")
        for changed in [StemRefinementMedia(sampleRate: 48000, frames: media.frames, channels: 2),
                        .init(sampleRate: 44100, frames: media.frames - 1, channels: 2),
                        .init(sampleRate: 44100, frames: media.frames, channels: 1),
                        .init(sampleRate: .nan, frames: media.frames, channels: 2),
                        .init(sampleRate: 44100, frames: 0, channels: 2)] {
            check(!original.acceptsMedia(changed), "R STEM REFINE: changing the media geometry is refused")
            check(!original.accepts(.init(id: id, fileName: "old.wav", media: changed, referenced: false)),
                  "R STEM REFINE: geometry changed during preparation; do not touch the new edit")
        }
    }

    static func hash(_ check: (Bool, String) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("autoanalysis-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Over one read piece, so the streaming join is covered.
        var bytes = [UInt8](repeating: 0, count: FileFingerprint.chunk + 12345)
        for i in bytes.indices { bytes[i] = UInt8(truncatingIfNeeded: i &* 31 &+ 7) }
        let a = dir.appendingPathComponent("Loop 96 BPM.wav"), b = dir.appendingPathComponent("copy.wav"), c = dir.appendingPathComponent("changed.wav")
        try? Data(bytes).write(to: a)
        try? Data(bytes).write(to: b)
        bytes[FileFingerprint.chunk + 5] ^= 1
        try? Data(bytes).write(to: c)
        let ha = FileFingerprint.hash(a), hb = FileFingerprint.hash(b), hc = FileFingerprint.hash(c)
        check(ha != nil && ha == hb, "R AUTO ANALYSIS: the same sound in two places (Library loop, song copy) must have one hash")
        check(hc != nil && hc != ha, "R AUTO ANALYSIS: one byte changed must give a new hash (analysed again)")
        check(FileFingerprint.hash(a, cancelled: { true }) == nil, "R AUTO ANALYSIS: a cancelled hash must stop")
        check(FileFingerprint.hash(dir.appendingPathComponent("missing.wav")) == nil, "R AUTO ANALYSIS: a missing file has no hash")
        // FNV-1a 64 of "a" is af63dc4c8601ec8c (the published test vector).
        var h: UInt64 = 0xcbf29ce484222325
        [UInt8(ascii: "a")].withUnsafeBytes { FileFingerprint.mix($0, into: &h) }
        check(h == 0xaf63dc4c8601ec8c, "R AUTO ANALYSIS: the hash must be FNV-1a 64")
        let st = FileFingerprint.stamp(a)
        check(st?.size == Int64(bytes.count), "R AUTO ANALYSIS: a file's stamp carries its size")
    }

    static func index(_ check: (Bool, String) -> Void) {
        var idx = AnalysisIndex()
        let stamp = FileStamp(size: 100, modified: 5)
        var a = FileAnalysis(); a.tempo = 96; a.keyRoot = 5; a.minor = true
        idx.files["h1"] = a
        idx.paths["/Loops/a.wav"] = .init(stamp: stamp, hash: "h1")
        check(idx.analysis(forPath: "/Loops/a.wav", stamp: stamp)?.tempo == 96, "R AUTO ANALYSIS: an unchanged file reuses its result (no re-read)")
        check(idx.analysis(forPath: "/Loops/a.wav", stamp: FileStamp(size: 100, modified: 6)) == nil,
              "R AUTO ANALYSIS: a file changed since must be analysed again")
        var old = a; old.version = FileAnalysis.currentVersion - 1
        idx.files["h0"] = old
        idx.paths["/Loops/old.wav"] = .init(stamp: stamp, hash: "h0")
        check(idx.analysis(forPath: "/Loops/old.wav", stamp: stamp) == nil, "R AUTO ANALYSIS: results from older detectors are found again")

        func stems(_ bytes: Int64) -> StemSet {
            StemSet(names: ["VOCALS", "INSTRUMENTAL"], files: ["VOCALS.wav", "INSTRUMENTAL.wav"], sampleRate: 44100, frames: 10, byAI: true, bytes: bytes)
        }
        var cache = AnalysisIndex()
        for (h, used) in [("old", 1.0), ("mid", 2.0), ("new", 3.0)] {
            var x = FileAnalysis(); x.stems = stems(100); x.lastUsed = used; cache.files[h] = x
        }
        check(cache.stemBytes == 300, "R AUTO ANALYSIS: the stem cache's size adds up")
        check(cache.stemsToDrop(cap: 300).isEmpty, "R AUTO ANALYSIS: stems under the cap are kept")
        check(cache.stemsToDrop(cap: 150) == ["old", "mid"], "R AUTO ANALYSIS: over the cap, the oldest used stems go first")
        check(cache.stemsToDrop(cap: 150, keep: ["old"]) == ["mid", "new"], "R AUTO ANALYSIS: stems in use are never dropped")
        check(stems(1).file("VOCALS") == "VOCALS.wav" && stems(1).file("PIANO") == nil, "R AUTO ANALYSIS: a stem set finds its files by name")
        cache.paths = ["/gone.wav": .init(stamp: stamp, hash: "old"), "/here.wav": .init(stamp: stamp, hash: "new")]
        cache.forgetPaths { $0 == "/gone.wav" }
        check(cache.paths.keys.sorted() == ["/here.wav"], "R AUTO ANALYSIS: deleted files are forgotten")

        let round = (try? JSONEncoder().encode(idx)).flatMap { try? JSONDecoder().decode(AnalysisIndex.self, from: $0) }
        check(round == idx, "R AUTO ANALYSIS: the cache index saves and loads")
    }

    static func order(_ check: (Bool, String) -> Void) {
        var q = AnalysisQueue()
        q.add("a", .detect); q.add("a", .stems); q.add("b", .detect); q.add("c", .stems); q.add("b", .detect)
        check(q.jobs.count == 4, "R AUTO ANALYSIS: one job per file and kind of work")
        let open: (Bool) -> Bool = { _ in true }
        check(q.next(stemsMayRun: open)?.path == "a" && q.next(stemsMayRun: open)?.work == .detect, "R AUTO ANALYSIS: first come first served")
        q.add("z", .detect, urgent: true)
        check(q.next(stemsMayRun: open)?.path == "z", "R AUTO ANALYSIS: a detector the user asked for goes first")
        q.remove(AnalysisQueue.Job(path: "z", work: .detect, urgent: true))
        q.remove(AnalysisQueue.Job(path: "a", work: .detect, urgent: false))
        check(q.next(stemsMayRun: open)?.path == "b", "R AUTO ANALYSIS: every tempo / key job runs before any split")
        q.remove(AnalysisQueue.Job(path: "b", work: .detect, urgent: false))
        check(q.next(stemsMayRun: open)?.path == "a" && q.next(stemsMayRun: open)?.work == .stems, "R AUTO ANALYSIS: then splits, in order")
        q.add("c", .stems, urgent: true)
        check(q.next(stemsMayRun: open)?.path == "c", "R AUTO ANALYSIS: Stem Separation on a waiting file moves its split to the front")
        check(q.next(stemsMayRun: { $0 })?.path == "c" && q.next(stemsMayRun: { _ in false }) == nil,
              "R AUTO ANALYSIS: a shut gate holds background splits, an asked split still runs when allowed")
        var asked = AnalysisQueue()
        asked.add("lib1", .detect); asked.add("lib2", .detect); asked.add("song", .stems, urgent: true)
        check(asked.next(stemsMayRun: open)?.path == "song" && asked.urgentSplitWaiting,
              "R AUTO ANALYSIS: an asked split goes before background tempo / key jobs")
        asked.remove(AnalysisQueue.Job(path: "song", work: .stems, urgent: true))
        asked.add("song", .vocals, urgent: true); asked.add("old", .vocals)
        check(asked.next(stemsMayRun: open)?.path == "song" && asked.next(stemsMayRun: open)?.work == .vocals && !asked.urgentSplitWaiting,
              "R AUTO ANALYSIS: the vocal pass on an asked split goes next")
        asked.remove(AnalysisQueue.Job(path: "song", work: .vocals, urgent: true))
        check(asked.next(stemsMayRun: open)?.path == "lib1", "R AUTO ANALYSIS: then background tempo / key")
        asked.cancel("lib1"); asked.cancel("lib2")
        check(asked.next(stemsMayRun: open)?.path == "old" && asked.next(stemsMayRun: { $0 }) == nil,
              "R AUTO ANALYSIS: background vocal passes last, and only when the gate is open")
        var bg = AnalysisQueue(); bg.add("x", .stems)
        check(bg.next(stemsMayRun: { $0 }) == nil, "R AUTO ANALYSIS: background splits wait while the gate is shut")
        q.cancel("a")
        check(!q.contains("a", .stems) && q.contains("c", .stems), "R AUTO ANALYSIS: cancelling drops only that file's work")
    }

    static func backgroundEligibility(_ check: (Bool, String) -> Void) {
        var queue = AnalysisQueue()
        queue.add("take", .detect, urgent: true)
        check(!queue.addBackgroundStems("take", mode: .background, eligible: false, cached: false, running: nil)
              && queue.next(stemsMayRun: { _ in true })?.work == .detect,
              "R AUTO ANALYSIS: detecting a recording never queues a background split")
        queue.remove(AnalysisQueue.Job(path: "take", work: .detect, urgent: true))
        check(!queue.addBackgroundStems("capture", mode: .background, eligible: false, cached: false, running: nil)
              && !queue.addBackgroundStems("generated stem", mode: .background, eligible: false, cached: false, running: nil)
              && !queue.addBackgroundStems("legacy unknown", mode: .background, eligible: false, cached: false, running: nil)
              && queue.isEmpty, "R AUTO ANALYSIS: captures, generated stems and unknown origins are not split automatically")
        check(!queue.addBackgroundStems("import", mode: .onRequest, eligible: true, cached: false, running: nil),
              "R AUTO ANALYSIS: eligible imports still respect Only When Asked")
        check(queue.addBackgroundStems("import", mode: .background, eligible: true, cached: false, running: nil)
              && queue.addBackgroundStems("bounce", mode: .background, eligible: true, cached: false, running: nil),
              "R AUTO ANALYSIS: imported and bounced files are eligible")
        check(!queue.addBackgroundStems("import", mode: .background, eligible: true, cached: false, running: nil)
              && !queue.addBackgroundStems("cached", mode: .background, eligible: true, cached: true, running: nil)
              && queue.jobs.count == 2, "R AUTO ANALYSIS: waiting and cached splits are not queued twice")
        let running = AnalysisQueue.Job(path: "running", work: .stems, urgent: false)
        let vocalPass = AnalysisQueue.Job(path: "refining", work: .vocals, urgent: true)
        check(!queue.addBackgroundStems("running", mode: .background, eligible: true, cached: false, running: running)
              && !queue.addBackgroundStems("refining", mode: .background, eligible: true, cached: false, running: vocalPass),
              "R AUTO ANALYSIS: already running separation/refinement is not queued again")
        var g = AnalysisGate(); g.playing = true
        check(queue.next(stemsMayRun: { g.stemsMayRun(urgent: $0) }) == nil,
              "R AUTO ANALYSIS: eligible new audio still waits for stopped transport")
        g.playing = false; g.recording = true
        check(queue.next(stemsMayRun: { g.stemsMayRun(urgent: $0) }) == nil,
              "R AUTO ANALYSIS: eligible new audio still waits for recording to finish")
        g.recording = false
        check(queue.next(stemsMayRun: { g.stemsMayRun(urgent: $0) })?.path == "import",
              "R AUTO ANALYSIS: background jobs resume in order, one at a time")
        queue.add("take", .stems, urgent: true)
        check(queue.next(stemsMayRun: { _ in true })?.path == "take" && queue.urgentSplitWaiting,
              "R AUTO ANALYSIS: manual Stem Separation still works on recordings")
    }

    /// Drive the real HeldKeys entry point with a deterministic monotonic clock.
    static func livePerformance(_ check: (Bool, String) -> Void) {
        let keys = HeldKeys()
        keys.deliver = { $0() }
        check(!keys.performanceStatus(at: 0).active, "R LIVE PERFORMANCE: no input means no delay")
        keys.note(status: 0x90, data1: 60, data2: 100, now: 1)
        check(keys.performanceStatus(at: 100).active && keys.performanceStatus(at: 100).resumeAfter == nil,
              "R LIVE PERFORMANCE: held notes keep background work off even when the transport is stopped")
        keys.note(status: 0x90, data1: 64, data2: 100, now: 100)
        keys.note(status: 0x80, data1: 60, data2: 0, now: 101)
        check(keys.performanceStatus(at: 104).active, "R LIVE PERFORMANCE: partial chord release stays protected")
        keys.note(status: 0x90, data1: 64, data2: 0, now: 105)
        check(keys.performanceStatus(at: 106).resumeAfter == 1, "R LIVE PERFORMANCE: grace follows the final release")
        check(!keys.performanceStatus(at: 107).active, "R LIVE PERFORMANCE: background work can resume")
        keys.note(status: 0xB0, data1: 1, data2: 50, now: 108)
        check(!keys.performanceStatus(at: 108).active, "R LIVE PERFORMANCE: ordinary controller traffic does not delay work")
        keys.note(status: 0x90, data1: 67, data2: 100, now: 110)
        keys.note(status: 0x90, data1: 67, data2: 100, now: 111)
        keys.note(status: 0x80, data1: 67, data2: 0, now: 112)
        check(keys.performanceStatus(at: 114).active, "R LIVE PERFORMANCE: overlapping identical pitches remain held")
        keys.note(status: 0xB0, data1: 123, data2: 0, now: 115)
        check(keys.performanceStatus(at: 116).active && !keys.performanceStatus(at: 117).active,
              "R LIVE PERFORMANCE: panic clears notes with a bounded release tail")
    }

    static func gate(_ check: (Bool, String) -> Void) {
        var g = AnalysisGate()
        check(g.stemsMayRun(urgent: false) && g.detectMayRun, "R AUTO ANALYSIS: stopped and cool, everything may run")
        g.playing = true
        check(!g.stemsMayRun(urgent: false) && g.stemsMayRun(urgent: true) && g.detectMayRun,
              "R AUTO ANALYSIS: while playing, background splits wait; asked splits and tempo / key run")
        g.playing = false; g.recording = true
        check(!g.stemsMayRun(urgent: true) && !g.detectMayRun, "R AUTO ANALYSIS: nothing runs while recording")
        g.recording = false; g.performing = true
        check(!g.detectMayRun && !g.stemsMayRun(urgent: true) && !g.stemsMayRun(urgent: false),
              "R AUTO ANALYSIS: stopped live keyboard performance holds every analysis job")
        g.performing = false
        check(g.detectMayRun && g.stemsMayRun(urgent: false),
              "R AUTO ANALYSIS: background work resumes after the last live note release")
        g.thermal = 2
        check(!g.stemsMayRun(urgent: false) && g.stemsMayRun(urgent: true), "R AUTO ANALYSIS: a hot iPad holds background splits")
        g.thermal = 3
        check(!g.stemsMayRun(urgent: true), "R AUTO ANALYSIS: a critically hot iPad holds every split")
        g.thermal = 0; g.lowPower = true
        check(!g.stemsMayRun(urgent: false) && g.stemsMayRun(urgent: true), "R AUTO ANALYSIS: Low Power Mode holds background splits")
        check(AutoStems.onRequest.rawValue == "Only When Asked" && !AutoStems.onRequest.splitsNewFiles && AutoStems.background.splitsNewFiles,
              "R AUTO ANALYSIS: Automatic Stems: Only When Asked never splits by itself")
    }

    static func plan(_ check: (Bool, String) -> Void) {
        var loop = FileAnalysis(); loop.seconds = 8; loop.tempo = 92; loop.keyRoot = 9; loop.minor = true
        check(NewAudioPlan.plan(loop, smartTempo: false) == .labelOnly,
              "R AUTO ANALYSIS: new audio never changes the song: Smart Tempo Off only labels")
        check(NewAudioPlan.plan(loop, smartTempo: true) == .follow(tempo: 92),
              "R AUTO ANALYSIS: with Smart Tempo on, a loop follows the song tempo (the song stays)")
        var shot = loop; shot.seconds = 0.6
        check(NewAudioPlan.plan(shot, smartTempo: true) == .labelOnly, "R AUTO ANALYSIS: a one-shot never follows the tempo")
        var pad = loop; pad.tempo = nil
        check(NewAudioPlan.plan(pad, smartTempo: true) == .labelOnly, "R AUTO ANALYSIS: audio without a clear tempo stays as it is")
    }

    /// Pitch-class weights for notes `strong` (1.0) and `weak` (0.5) from `root`.
    static func chroma(root: Int, strong: [Int], weak: [Int] = []) -> [Double] {
        var c = [Double](repeating: 0.02, count: 12)
        for d in strong { c[(root + d) % 12] = 1 }
        for d in weak { c[(root + d) % 12] = 0.5 }
        return c
    }

    static func scales(_ check: (Bool, String) -> Void) {
        let natMinor = chroma(root: 9, strong: [0, 3, 7], weak: [2, 5, 8, 10])
        check(ScaleDetect.scaleID(chroma: natMinor, root: 9, minor: true) == nil, "R SCALE DETECT: natural minor stays plain MIN")
        let major = chroma(root: 0, strong: [0, 4, 7], weak: [2, 5, 9, 11])
        check(ScaleDetect.scaleID(chroma: major, root: 0, minor: false) == nil, "R SCALE DETECT: major stays plain MAJ")
        check(ScaleDetect.scaleID(chroma: chroma(root: 2, strong: [0, 3, 7], weak: [2, 5, 9, 10]), root: 2, minor: true) == "dorian",
              "R SCALE DETECT: minor with a major 6th reads Dorian")
        check(ScaleDetect.scaleID(chroma: chroma(root: 4, strong: [0, 3, 7], weak: [1, 5, 8, 10]), root: 4, minor: true) == "phrygian",
              "R SCALE DETECT: minor with a flat 2nd reads Phrygian")
        check(ScaleDetect.scaleID(chroma: chroma(root: 9, strong: [0, 3, 7], weak: [2, 5, 8, 11]), root: 9, minor: true) == "harmonic-minor",
              "R SCALE DETECT: minor with a major 7th reads Harmonic Minor")
        check(ScaleDetect.scaleID(chroma: chroma(root: 9, strong: [0, 3, 7], weak: [2, 5, 9, 11]), root: 9, minor: true) == "melodic-minor",
              "R SCALE DETECT: minor with major 6th and 7th reads Melodic Minor")
        check(ScaleDetect.scaleID(chroma: chroma(root: 7, strong: [0, 4, 7], weak: [2, 5, 9, 10]), root: 7, minor: false) == "mixolydian",
              "R SCALE DETECT: major with a flat 7th reads Mixolydian")
        check(ScaleDetect.scaleID(chroma: chroma(root: 5, strong: [0, 4, 7], weak: [2, 6, 9, 11]), root: 5, minor: false) == "lydian",
              "R SCALE DETECT: major with a sharp 4th reads Lydian")
        check(ScaleDetect.scaleID(chroma: chroma(root: 9, strong: [0, 3, 7], weak: [5, 10]), root: 9, minor: true) == "minor-pentatonic",
              "R SCALE DETECT: five minor notes and nothing between read Minor Pentatonic")
        check(ScaleDetect.scaleID(chroma: chroma(root: 9, strong: [0, 3, 7], weak: [5, 6, 10]), root: 9, minor: true) == "blues",
              "R SCALE DETECT: minor pentatonic plus the flat 5th reads Blues")
        check(ScaleDetect.scaleID(chroma: chroma(root: 0, strong: [0, 4, 7], weak: [2, 9]), root: 0, minor: false) == "major-pentatonic",
              "R SCALE DETECT: five major notes and nothing between read Major Pentatonic")
        // A faint passing note is not a mode.
        var faint = chroma(root: 2, strong: [0, 3, 7], weak: [2, 5, 8, 10]); faint[(2 + 9) % 12] = 0.1
        check(ScaleDetect.scaleID(chroma: faint, root: 2, minor: true) == nil, "R SCALE DETECT: a faint passing note never picks a mode")
        check(ScaleDetect.scaleID(chroma: [Double](repeating: 0, count: 12), root: 0, minor: false) == nil, "R SCALE DETECT: silence has no scale")
    }

    static func labels(_ check: (Bool, String) -> Void) {
        var a = FileAnalysis(); a.tempo = 124; a.keyRoot = 5; a.minor = true; a.scaleID = "dorian"
        check(a.label == "F DOR · 124 BPM", "R AUTO ANALYSIS: the readout reads key and scale, then tempo (got \(a.label))")
        a.scaleID = nil; a.tempo = 128.5
        check(a.label == "F MIN · 128.5 BPM", "R AUTO ANALYSIS: plain minor reads MIN (got \(a.label))")
        a.keyRoot = nil
        check(a.label == "128.5 BPM", "R AUTO ANALYSIS: a drum loop shows its tempo only")
        check(FileAnalysis().label.isEmpty, "R AUTO ANALYSIS: nothing found, no readout")
        let k = MusicalKey(root: 2, minor: true, scaleID: "dorian")
        check(k.label == "D DOR", "R AUTO ANALYSIS: the region tag matches the Library readout (got \(k.label))")
    }
}
