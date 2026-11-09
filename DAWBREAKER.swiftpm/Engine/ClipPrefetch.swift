// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Reading clip files ahead of the playhead
//
// Clips live in mapped clip files (Engine/ClipMemory.swift): iPadOS may drop their pages from
// memory when it needs room. `ClipPrefetcher` reads the next seconds of every playing region
// (and of the cycle start) back in on a background queue, so the audio thread finds them in
// memory. The main thread hands it each new snapshot's regions (AudioEngine.applyInternal) and
// the playhead with every telemetry fetch (AudioEngine.fetchTelemetry).

extension RegionPlay {
    /// The clip frames this region reads for song frames `from ..< to`, as runs (start, end),
    /// exactly as `ChannelNode.mixRegion` walks them (loops wrap at the content length).
    func sourceRuns(from: Int64, to: Int64) -> [(Int, Int)] {
        guard let buffer else { return [] }
        let bufferFrames = Int64(buffer.frames)
        let looping = looped && contentFrames > 0
        var out: [(Int, Int)] = []
        var f = max(from, startFrames)
        let end = min(to, endFrames)
        var guardCount = 0
        while f < end && guardCount < 64 {
            guardCount += 1
            let raw = offsetFrames + (f - startFrames)
            if raw < 0 { f += min(end - f, -raw); continue }
            var source = raw
            var runEnd = end
            if looping {
                source = raw % contentFrames
                runEnd = min(runEnd, f + (contentFrames - source))
            }
            if source >= bufferFrames { f = runEnd; continue }
            runEnd = min(runEnd, f + (bufferFrames - source))
            out.append((Int(source), Int(source + (runEnd - f))))
            f = runEnd
        }
        return out
    }
}

/// Keeps the next seconds of every playing clip in memory (see the top of this file). The main
/// thread hands it the regions of each new snapshot and follows the playhead; the reading happens
/// on its own background queue, at most one pass at a time.
final class ClipPrefetcher {
    /// Seconds ahead of the playhead (and from the cycle start) kept in memory.
    static let aheadSeconds = 6.0
    /// A pass runs when the playhead has moved this far since the last one (or jumped).
    static let stepSeconds = 0.5

    private let lock = NSLock()
    private var regions: [RegionPlay] = []
    private var cycle: (start: Int64, end: Int64)? = nil
    private var sampleRate = 48_000.0
    private var busy = false
    private var lastPass: Int64 = .min
    private var dirty = true
    private let queue = DispatchQueue(label: "dawbreaker.clip-prefetch", qos: .utility)
    /// Pages looked at by the last pass (memory check).
    private(set) var lastPages = 0

    /// Main thread: the regions of the snapshot that is about to play (only file-backed clips are kept).
    func setRegions(_ all: [RegionPlay], cycle: (start: Int64, end: Int64)?, sampleRate: Double) {
        let kept = all.filter { $0.buffer?.isFileBacked == true }
        lock.lock()
        regions = kept
        self.cycle = cycle
        self.sampleRate = sampleRate
        dirty = true
        lock.unlock()
    }

    /// Main thread, every screen frame or so: where the playhead is (song frames).
    func follow(position: Int64) {
        lock.lock()
        let step = Int64(sampleRate * ClipPrefetcher.stepSeconds)
        let due = dirty || lastPass == .min || position < lastPass || position - lastPass >= step
        guard due, !busy, !regions.isEmpty else { lock.unlock(); return }
        busy = true
        dirty = false
        lastPass = position
        lock.unlock()
        queue.async { [weak self] in self?.pass(position: position) }
    }

    /// Runs one pass now on the caller's thread (memory check; the app uses `follow`).
    @discardableResult
    func passNow(position: Int64) -> Int { pass(position: position); return lastPages }

    private func pass(position: Int64) {
        lock.lock()
        let regions = self.regions, cycle = self.cycle, rate = sampleRate
        lock.unlock()
        let ahead = Int64(rate * ClipPrefetcher.aheadSeconds)
        var windows = [(position, position + ahead)]
        if let c = cycle, c.end > c.start { windows.append((c.start, min(c.end, c.start + ahead))) }
        var pages = 0
        for r in regions {
            guard let b = r.buffer else { continue }
            for w in windows where w.0 < r.endFrames && w.1 > r.startFrames {
                for run in r.sourceRuns(from: w.0, to: w.1) { pages += b.prefetch(from: run.0, to: run.1) }
            }
        }
        lock.lock()
        lastPages = pages
        busy = false
        lock.unlock()
    }
}
