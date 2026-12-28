// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TUNE's note edits: the render cache
//
// A clip whose notes were edited in TUNE's NOTES page (Model/NoteTune.swift) plays a render of
// itself with the edits (Engine/NoteTuneDSP.swift). The render is made once per (clip, sample
// rate, notes) on one background queue into an ordinary ClipBuffer, and the audio thread plays
// that buffer exactly like a clip: editing notes costs nothing while playing. Follow Tempo
// stretches the edited buffer when the region also follows the tempo.
//
// Same rules as Follow Tempo's cache (Engine/FlexCache.swift): asked for while the engine builds
// a snapshot (`beginApply` … `endApply`); a render still running is started (or kept going) and
// the region plays the last finished render of that clip (or the clip itself) until `onReady`
// fires and the session re-applies the project. Renders nobody asked for in the last apply are
// cancelled, so a run of quick edits never queues a pile of renders. The pitch track and pitch
// marks (the slow part) are kept per clip and sample rate, so only the first render pays for them.

struct NoteTuneKey: Hashable {
    let clipID: UUID
    let sampleRate: Double
    let doc: NoteTuneDoc
    /// The immutable source, attached by the cache when it receives the request.
    var sourceIdentity: ObjectIdentifier? = nil
}

final class NoteTuneCache {
    private final class Job {
        private let lock = NSLock()
        private var _cancelled = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
        func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    }

    private var ready: [NoteTuneKey: (source: ClipBuffer, render: ClipBuffer)] = [:]
    private var jobs: [NoteTuneKey: Job] = [:]
    private var used = Set<NoteTuneKey>()
    /// The newest finished render of each clip: played while a newer edit renders, so an edit
    /// never drops the sound back to the unedited clip for a moment.
    private var latest: [UUID: (key: NoteTuneKey, source: ClipBuffer, buffer: ClipBuffer)] = [:]
    private var usedLatest = Set<UUID>()
    private let queue = DispatchQueue(label: "DAWBREAKER.notetune", qos: .userInitiated)

    private let analysisLock = NSLock()
    // Weak source avoids retaining a large file just to retain its pitch analysis; identity
    // reuse cannot validate a stale entry. The generation protects reset/forget during analysis.
    private final class AnalysisEntry {
        weak var source: ClipBuffer?
        let rate: Double
        let analysis: NoteTuneDSP.Analysis
        init(source: ClipBuffer, rate: Double, analysis: NoteTuneDSP.Analysis) {
            self.source = source; self.rate = rate; self.analysis = analysis
        }
    }
    private var analyses: [UUID: AnalysisEntry] = [:]
    private var analysisGeneration: UInt = 0

    /// Main thread: a render finished; re-apply the project so regions play it.
    var onReady: (() -> Void)?
    /// Main thread: how far the renders for a clip are (nil = none running).
    var onProgress: ((UUID, Double?) -> Void)?

    var isRendering: Bool { !jobs.isEmpty }

    func beginApply() { used.removeAll(keepingCapacity: true); usedLatest.removeAll(keepingCapacity: true) }

    /// Main thread. The edited buffer for `key`; while it renders, the clip's last finished
    /// render (if the clip has one), else nil (play the clip). Comes with the notes it was
    /// rendered with (Follow Tempo keys its stretch by them).
    func buffer(for key: NoteTuneKey, source: ClipBuffer) -> (buffer: ClipBuffer, doc: NoteTuneDoc)? {
        var key = key
        key.sourceIdentity = ObjectIdentifier(source)
        used.insert(key)
        if let b = ready[key], b.source === source { return (b.render, key.doc) }
        if jobs[key] == nil { start(key, source: source) }
        if let l = latest[key.clipID], l.key.sampleRate == key.sampleRate, l.source === source {
            usedLatest.insert(key.clipID)
            return (l.buffer, l.key.doc)
        }
        return nil
    }

    /// Main thread, after a snapshot is built: cancel and drop what it no longer uses.
    func endApply() {
        for (k, job) in jobs where !used.contains(k) {
            job.cancel()
            jobs[k] = nil
            if !jobs.keys.contains(where: { $0.clipID == k.clipID }) { onProgress?(k.clipID, nil) }
        }
        for k in ready.keys where !used.contains(k) { ready[k] = nil }
        for (id, l) in latest where !used.contains(l.key) && !usedLatest.contains(id) { latest[id] = nil }
    }

    /// Everything goes (sample-rate change, project closed).
    func removeAll() {
        for (_, j) in jobs { j.cancel() }
        for k in jobs.keys { onProgress?(k.clipID, nil) }
        jobs.removeAll()
        ready.removeAll()
        latest.removeAll()
        analysisLock.lock(); analysisGeneration &+= 1; analyses.removeAll(); analysisLock.unlock()
    }

    /// Any thread. The clip's pitch track and marks, made once per clip and sample rate.
    func analysis(clipID: UUID, source: ClipBuffer, sampleRate: Double, cancelled: () -> Bool = { false }) -> NoteTuneDSP.Analysis? {
        analysisLock.lock()
        if let a = analyses[clipID], a.rate == sampleRate, a.source === source { analysisLock.unlock(); return a.analysis }
        let generation = analysisGeneration
        analysisLock.unlock()
        guard let a = NoteTuneDSP.analyse(left: source.left, right: source.right, frames: source.frames,
                                          sampleRate: sampleRate, cancelled: cancelled), !cancelled() else { return nil }
        analysisLock.lock()
        if generation == analysisGeneration {
            analyses[clipID] = AnalysisEntry(source: source, rate: sampleRate, analysis: a)
            for id in analyses.keys where analyses[id]?.source == nil { analyses[id] = nil }
        }
        analysisLock.unlock()
        return a
    }

    /// Any thread: forget a clip's analysis (it was replaced).
    func forget(clipID: UUID) {
        analysisLock.lock(); analysisGeneration &+= 1; analyses[clipID] = nil; analysisLock.unlock()
    }

    private func start(_ key: NoteTuneKey, source: ClipBuffer) {
        let job = Job()
        jobs[key] = job
        onProgress?(key.clipID, 0)
        queue.async { [weak self] in
            guard let self, !job.cancelled else { return }
            let report: (Double) -> Void = { [weak self] f in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.jobs[key] === job else { return }
                    self.onProgress?(key.clipID, f)
                }
            }
            guard let a = self.analysis(clipID: key.clipID, source: source, sampleRate: key.sampleRate,
                                        cancelled: { job.cancelled }) else { return }
            report(0.3)
            let n = source.frames
            let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
            let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
            var lastPercent = -1
            let ok = NoteTuneDSP.render(left: source.left, right: source.right, frames: n, sampleRate: key.sampleRate,
                                        doc: key.doc, analysis: a, outLeft: l, outRight: r,
                                        progress: { f in
                                            let p = Int(f * 100)
                                            guard p != lastPercent else { return }
                                            lastPercent = p
                                            report(0.3 + 0.7 * f)
                                        },
                                        cancelled: { job.cancelled })
            guard ok, !job.cancelled else { l.deallocate(); r.deallocate(); return }
            let buffer = ClipBuffer.keeping(frames: n, left: l, right: r)   // into a clip file (Engine/ClipMemory.swift) with its waveform cache, off the main thread
            DispatchQueue.main.async { [weak self] in
                guard let self, self.jobs[key] === job else { return }
                self.jobs[key] = nil
                self.ready[key] = (source, buffer)
                self.latest[key.clipID] = (key, source, buffer)
                if !self.jobs.keys.contains(where: { $0.clipID == key.clipID }) { self.onProgress?(key.clipID, nil) }
                self.onReady?()
            }
        }
    }
}
