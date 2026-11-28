// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - KARATE SAMPLER: the background jobs
//
// Everything heavy runs once, off the main thread, and the audio thread only ever plays buffers:
//   analyse   tempo (onset autocorrelation, loop-corrected) and key (chroma) of the sample, and
//             its onsets for auto-chop (Engine/Kit/ChopSlicer.swift);
//   separate  the four stems: the on-device stem model (Engine/StemSeparatorAI.swift) when it can
//             run, VOCALS / OTHER + GUITAR + PIANO / BASS / DRUMS; else the signal-processing
//             splitter (Engine/StemSeparator.swift), VOCALS / GUITAR + OTHER / BASS / DRUMS. The
//             files sit next to the sample in the Audio folder, named after it
//             (`Chop-<sample>-vocals.wav` …), written under a temporary name and moved into place
//             when whole, so a split is done once per sample and reused by every song using it.
//             Splits run one at a time across every KARATE SAMPLER (`splitQueue`), and a split whose
//             sound was replaced stops at its next segment (`keepGoing`);
//   shift     KEY SHIFT and SYNC: the stretch engine (Engine/StretchEngine.swift, its algorithm
//             picked from the sound) stretches by tempo ratio × pitch factor, then plain
//             resampling by the pitch factor brings the length back, so the key moves and the
//             tempo holds (or follows the song). Renders are cached by sound, ratio and shift;
//             the cache keeps its newest 2 GB (`pruneShiftCache`), so SYNC following a moving
//             song tempo can't fill the iPad.

enum ChopAudio {
    /// The four stems' outputs for the stem model (by its source names) and for the splitter.
    static let modelOutputs: [[String]] = [["VOCALS"], ["OTHER", "GUITAR", "PIANO"], ["BASS"], ["DRUMS"]]
    static let splitterOutputs: [[StemSeparator.Stem]] = [[.vocals], [.guitar, .other], [.bass], [.drums]]

    static var audioFolder: URL { QuickSamplerHost.audioFolder }

    /// Every KARATE SAMPLER's stem splits, one at a time: two songs splitting at once would hold two
    /// models' working memory together.
    static let splitQueue = DispatchQueue(label: "DAWBREAKER.ChopStems", qos: .utility)

    /// The KEY SHIFT / SYNC renders kept at most (bytes).
    static let shiftCacheLimit: Int64 = 2 << 30

    static var shiftFolder: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let url = caches.appendingPathComponent("ChopShift", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The stem files of a sample (VOCALS, MELODY, BASS, DRUMS).
    static func stemURLs(_ file: String) -> [URL] {
        let base = (file as NSString).deletingPathExtension
        return Chop.stemKeys.map { audioFolder.appendingPathComponent("Chop-\(base)-\($0).wav") }
    }

    static func stemsExist(_ file: String) -> Bool {
        stemURLs(file).allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: Analysis

    struct Analysis {
        var bpm: Double = 0
        var key: AudioAnalysis.Key? = nil
        var onsets: [ChopOnset] = []
        var overview = ChopSlicer.Overview()
    }

    /// Onsets and the coloured overview of a stem (no tempo or key: the sound's are used).
    static func analyseStem(_ b: ClipBuffer, sampleRate: Double) -> Analysis {
        var a = Analysis()
        a.overview = ChopSlicer.overview(left: b.left, right: b.right, frames: b.frames, sampleRate: sampleRate, columns: ChopZoom.overviewColumns)
        a.onsets = ChopSlicer.stereoOnsets(left: b.left, right: b.right, frames: b.frames, sampleRate: sampleRate,
                                           factor: AudioAnalysis.decimation(for: sampleRate))
        return a
    }

    /// Tempo, key, onsets and the coloured overview of a decoded sample.
    static func analyse(_ b: ClipBuffer, sampleRate: Double) -> Analysis {
        var a = Analysis()
        let seconds = Double(b.frames) / sampleRate
        a.overview = ChopSlicer.overview(left: b.left, right: b.right, frames: b.frames, sampleRate: sampleRate, columns: ChopZoom.overviewColumns)
        let (x, r) = AudioAnalysis.monoDecimated(left: b.left, right: b.right, frames: b.frames, sampleRate: sampleRate, maxSeconds: 180)
        a.onsets = ChopSlicer.stereoOnsets(left: b.left, right: b.right, frames: b.frames, sampleRate: sampleRate,
                                           factor: AudioAnalysis.decimation(for: sampleRate), prefix: x)
        let tempoFrames = Int(r * 90)
        let tempoSamples = x.count <= tempoFrames ? x : Array(x.prefix(tempoFrames))
        if seconds > 1.5, let t = AudioAnalysis.tempo(tempoSamples, sampleRate: r), t.confidence > 0.15 {
            a.bpm = AudioAnalysis.loopCorrected(t.bpm, seconds: seconds, beatsPerBar: 4)
        }
        a.key = AudioAnalysis.key(x, sampleRate: r)
        return a
    }

    // MARK: Stems

    /// Splits `file` into its four stems (nothing when they exist). Returns whether the stems are
    /// there afterwards and whether the stem model made them.
    static func separate(_ file: String, progress: @escaping (Double) -> Void,
                         keepGoing: @escaping () -> Bool = { true }) -> (ok: Bool, model: Bool) {
        if stemsExist(file) { return (true, false) }
        let source = QuickSamplerHost.fileURL(file)
        let finals = stemURLs(file)
        let temps = finals.map { $0.deletingLastPathComponent().appendingPathComponent(".part-" + $0.lastPathComponent) }
        defer { temps.forEach { try? FileManager.default.removeItem(at: $0) } }
        var ok = false, model = false
        if DemucsStems.enabled, DemucsStems.loader.isBundled, let ai = AudioClipStore.decode(source, to: DemucsStems.sampleRate, toFile: true) {
            if let done = DemucsStems.separate(left: ai.left, right: ai.right, count: ai.frames, outputs: modelOutputs, to: temps,
                                               progress: progress, keepGoing: keepGoing) {
                ok = done; model = done
            }
        }
        guard keepGoing() else { return (false, false) }
        if !model {
            let rate = KitHost.sampleRate
            guard let b = AudioClipStore.decode(source, to: rate, toFile: true) else { return (false, false) }
            ok = StemSeparator.separate(left: b.left, right: b.right, count: b.frames, sampleRate: rate,
                                        outputs: splitterOutputs, to: temps, progress: progress, keepGoing: keepGoing)
        }
        guard ok else { return (false, false) }
        for (t, f) in zip(temps, finals) {
            try? FileManager.default.removeItem(at: f)
            do { try FileManager.default.moveItem(at: t, to: f) } catch { return (false, false) }
        }
        return (true, model)
    }

    // MARK: KEY SHIFT and SYNC

    /// `buffer` played `ratio` times as fast with its key moved `semitones`, as a buffer at the
    /// same rate (nil when nothing changes or the render fails). `name` keys the cache.
    static func shifted(_ buffer: ClipBuffer, name: String, sampleRate: Double, ratio: Double, semitones: Int) -> ClipBuffer? {
        let r = min(max(ratio, 0.25), 4)
        guard abs(r - 1) > 0.0005 || semitones != 0, buffer.frames > 1 else { return nil }
        let url = shiftFolder.appendingPathComponent("\(name)-\(Int(sampleRate))-\(Int((r * 100_000).rounded()))-\(semitones).wav")
        if FileManager.default.fileExists(atPath: url.path), let b = AudioClipStore.decode(url, to: sampleRate, toFile: true) { return b }
        // Stretch with the pitch kept, then resample: shared with the audio clip menu's Transpose
        // (Model/AudioClipEdits.swift).
        let out = AudioClipEdits.pitchShifted(left: buffer.left, right: buffer.right, frames: buffer.frames, sampleRate: sampleRate,
                                              ratio: r, semitones: semitones)
        let ok = out.left.withUnsafeBufferPointer { l in out.right.withUnsafeBufferPointer { rr in
            StereoWav.write(left: l.baseAddress!, right: rr.baseAddress!, count: out.left.count, sampleRate: sampleRate, to: url)
        } }
        guard ok, !out.left.isEmpty else { return nil }
        pruneShiftCache(keeping: url)
        return AudioClipStore.decode(url, to: sampleRate, toFile: true)
    }

    /// The shift cache over its limit: the oldest renders go (never `keeping`, the one just made).
    static func pruneShiftCache(keeping: URL) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(at: shiftFolder, includingPropertiesForKeys: keys) else { return }
        var entries: [(url: URL, size: Int64, date: Date)] = files.compactMap { u in
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return nil }
            return (u, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > shiftCacheLimit else { return }
        entries.sort { $0.date < $1.date }
        for e in entries where total > shiftCacheLimit && e.url.lastPathComponent != keeping.lastPathComponent {
            try? fm.removeItem(at: e.url)
            total -= e.size
        }
    }
}
