// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Follow Tempo's render cache
//
// A region that follows the tempo plays its clip stretched (Engine/StretchEngine.swift). The
// stretch is rendered once per (clip, mode, tempo ratio, warp markers, slice markers, sample
// rate) on one background queue into an ordinary ClipBuffer, and the audio thread plays that
// buffer exactly like any other clip: the 100-track mixer path (vector runs, no per-sample
// stretching) is unchanged, and Follow Tempo costs nothing while playing.
//
// The engine asks for each region's buffer while it builds a snapshot (`beginApply` … `endApply`).
// A buffer still rendering is started (or kept going) and the region plays its clip unstretched
// until `onReady` fires; the session then re-applies the project (one rebuild, no undo step).
// Renders nobody asked for in the last apply are cancelled (a tempo drag never queues dozens),
// and buffers nobody uses are dropped (freed with the last snapshot holding them).

struct FlexKey: Hashable {
    let clipID: UUID
    let mode: StretchMode
    let sampleRate: Double
    let projectTempo: Double
    let sourceTempo: Double
    let markers: [WarpMarker]
    let transients: [Double]?
    /// The note edits the stretched audio was rendered with (TUNE's NOTES page), nil = the clip as recorded.
    var tune: NoteTuneDoc? = nil
    /// The region's absolute pitch before this warp render (independent of Master Pitch).
    var regionTranspose: Int = 0
    /// Set by the cache from the real immutable input (relink, undo, refinement, transpose).
    var sourceIdentity: ObjectIdentifier? = nil
}

final class FlexCache {
    private final class Job {
        private let lock = NSLock()
        private var _cancelled = false
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
        func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    }

    // Retain the input while a keyed render is ready: an allocator cannot reuse its identity.
    private var ready: [FlexKey: (source: ClipBuffer, render: ClipBuffer)] = [:]
    private var jobs: [FlexKey: Job] = [:]
    private var used = Set<FlexKey>()
    private let queue = DispatchQueue(label: "DAWBREAKER.flex", qos: .userInitiated)
    /// Auto's choice per clip (found on the first render, kept for the menu's "Auto (Slice)").
    private(set) var autoModes: [UUID: StretchMode] = [:]
    private final class AutoSource { weak var buffer: ClipBuffer?; init(_ buffer: ClipBuffer) { self.buffer = buffer } }
    private var autoSources: [UUID: AutoSource] = [:]

    /// Main thread: a stretch finished; re-apply the project so regions play it.
    var onReady: (() -> Void)?
    /// Main thread: how far the renders for a clip are (nil = none running).
    var onProgress: ((UUID, Double?) -> Void)?

    var isRendering: Bool { !jobs.isEmpty }

    func beginApply() { used.removeAll(keepingCapacity: true) }

    /// Main thread. The stretched buffer for `key`, or nil while it renders (started here).
    func buffer(for key: FlexKey, source: ClipBuffer, timeline: StretchTimeline, transientFrames: [Int]) -> ClipBuffer? {
        var key = key
        key.sourceIdentity = ObjectIdentifier(source)
        used.insert(key)
        if let b = ready[key], b.source === source { return b.render }
        if autoSources[key.clipID]?.buffer !== source { autoModes[key.clipID] = nil; autoSources[key.clipID] = nil }
        if jobs[key] == nil { start(key, source: source, timeline: timeline, transientFrames: transientFrames) }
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
        for id in autoSources.keys where autoSources[id]?.buffer == nil { autoSources[id] = nil; autoModes[id] = nil }
    }

    /// Everything goes (sample-rate change, project closed).
    func removeAll() {
        for (_, j) in jobs { j.cancel() }
        for k in jobs.keys { onProgress?(k.clipID, nil) }
        jobs.removeAll()
        ready.removeAll()
        autoModes.removeAll()
        autoSources.removeAll()
    }

    private func start(_ key: FlexKey, source: ClipBuffer, timeline: StretchTimeline, transientFrames: [Int]) {
        let job = Job()
        jobs[key] = job
        onProgress?(key.clipID, 0)
        let knownAuto = autoModes[key.clipID]
        let rate = key.sampleRate
        queue.async { [weak self] in
            guard !job.cancelled else { return }
            // Slice markers: the clip's own, else found now (Slice and Polyphonic use them).
            var marks = transientFrames
            if marks.isEmpty {
                marks = TransientDetector.detect(left: source.left, right: source.right, frames: source.frames, sampleRate: rate,
                                                 cancelled: { job.cancelled })
            }
            var mode = key.mode
            var resolvedAuto: StretchMode? = nil
            if mode == .auto {
                mode = knownAuto ?? StretchEngine.classify(left: source.left, right: source.right, frames: source.frames,
                                                           sampleRate: rate, transients: marks)
                resolvedAuto = mode
            }
            let n = timeline.targetLength
            let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
            let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
            var lastPercent = -1
            let ok = StretchEngine.render(left: source.left, right: source.right, frames: source.frames, sampleRate: rate,
                                          timeline: timeline, mode: mode, transients: marks, outLeft: l, outRight: r,
                                          progress: { f in
                                              let p = Int(f * 100)
                                              guard p != lastPercent else { return }
                                              lastPercent = p
                                              DispatchQueue.main.async { [weak self] in
                                                  guard let self, self.jobs[key] === job else { return }
                                                  self.onProgress?(key.clipID, f)
                                              }
                                          },
                                          cancelled: { job.cancelled })
            guard ok, !job.cancelled else { l.deallocate(); r.deallocate(); return }
            let buffer = ClipBuffer.keeping(frames: n, left: l, right: r)   // into a clip file (Engine/ClipMemory.swift) with its waveform cache, off the main thread
            let chosen = resolvedAuto
            DispatchQueue.main.async { [weak self] in
                guard let self, self.jobs[key] === job else { return }   // cancelled meanwhile: dropped
                if let chosen { self.autoModes[key.clipID] = chosen; self.autoSources[key.clipID] = AutoSource(source) }
                self.jobs[key] = nil
                self.ready[key] = (source, buffer)
                if !self.jobs.keys.contains(where: { $0.clipID == key.clipID }) { self.onProgress?(key.clipID, nil) }
                self.onReady?()
            }
        }
    }
}
