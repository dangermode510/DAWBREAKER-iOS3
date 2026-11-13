// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - DANGER CHOP: the background jobs
//
// Everything heavy runs once, off the main thread, and the audio thread only ever plays buffers:
//   analyse   tempo (onset autocorrelation, loop-corrected) and key (chroma) of the sample, and
//             its onsets for auto-chop (Engine/Kit/ChopSlicer.swift);
//   separate  the four stems: the on-device stem model (Engine/StemSeparatorAI.swift) when it can
//             run, VOCALS / OTHER + GUITAR + PIANO / BASS / DRUMS; else the signal-processing
//             splitter (Engine/StemSeparator.swift), VOCALS / GUITAR + OTHER / BASS / DRUMS. The
//             files sit next to the sample in the Audio folder, named after it
//             (`Chop-<sample>-vocals.wav` …), written under a temporary name and moved into place
//             when whole, so a split is done once per sample and reused by every song using it;
//   shift     KEY SHIFT and SYNC: the stretch engine (Engine/StretchEngine.swift, its algorithm
//             picked from the sound) stretches by tempo ratio × pitch factor, then plain
//             resampling by the pitch factor brings the length back, so the key moves and the
//             tempo holds (or follows the song). Renders are cached by sound, ratio and shift.

enum ChopAudio {
    /// The four stems' outputs for the stem model (by its source names) and for the splitter.
    static let modelOutputs: [[String]] = [["VOCALS"], ["OTHER", "GUITAR", "PIANO"], ["BASS"], ["DRUMS"]]
    static let splitterOutputs: [[StemSeparator.Stem]] = [[.vocals], [.guitar, .other], [.bass], [.drums]]

    static var audioFolder: URL { QuickSamplerHost.audioFolder }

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

    /// Tempo, key, onsets and the coloured overview of a decoded sample.
    static func analyse(_ b: ClipBuffer, sampleRate: Double) -> Analysis {
        var a = Analysis()
        let seconds = Double(b.frames) / sampleRate
        a.overview = ChopSlicer.overview(left: b.left, right: b.right, frames: b.frames, sampleRate: sampleRate, columns: 1600)
        let (x, r) = AudioAnalysis.monoDecimated(left: b.left, right: b.right, frames: b.frames, sampleRate: sampleRate, maxSeconds: 600)
        a.onsets = ChopSlicer.onsets(x, sampleRate: r).map { ChopOnset(frame: Int(Double($0.frame) * sampleRate / r), strength: $0.strength) }
        if seconds > 1.5, let t = AudioAnalysis.tempo(Array(x.prefix(Int(r * 90))), sampleRate: r), t.confidence > 0.15 {
            a.bpm = AudioAnalysis.loopCorrected(t.bpm, seconds: seconds, beatsPerBar: 4)
        }
        a.key = AudioAnalysis.key(Array(x.prefix(Int(r * 180))), sampleRate: r)
        return a
    }

    // MARK: Stems

    /// Splits `file` into its four stems (nothing when they exist). Returns whether the stems are
    /// there afterwards and whether the stem model made them.
    static func separate(_ file: String, progress: @escaping (Double) -> Void) -> (ok: Bool, model: Bool) {
        if stemsExist(file) { return (true, false) }
        let source = audioFolder.appendingPathComponent(file)
        let finals = stemURLs(file)
        let temps = finals.map { $0.deletingLastPathComponent().appendingPathComponent(".part-" + $0.lastPathComponent) }
        defer { temps.forEach { try? FileManager.default.removeItem(at: $0) } }
        var ok = false, model = false
        if NeuralNotes.enabled, DemucsStems.loader.isBundled, let ai = AudioClipStore.decode(source, to: DemucsStems.sampleRate, toFile: true) {
            if let done = DemucsStems.separate(left: ai.left, right: ai.right, count: ai.frames, outputs: modelOutputs, to: temps, progress: progress) {
                ok = done; model = done
            }
        }
        if !model {
            let rate = KitHost.sampleRate
            guard let b = AudioClipStore.decode(source, to: rate, toFile: true) else { return (false, false) }
            ok = StemSeparator.separate(left: b.left, right: b.right, count: b.frames, sampleRate: rate,
                                        outputs: splitterOutputs, to: temps, progress: progress)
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
        return AudioClipStore.decode(url, to: sampleRate, toFile: true)
    }
}
