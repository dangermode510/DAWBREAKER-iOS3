// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Same time-domain/pitch-domain stretch algorithms as Arrangement and Q-Sampler. Fixed frame
/// count is essential: slice indices, trim offsets, warp positions and BPM never move.
enum MasterPitchRender {
    /// Work in bounded sections for very long recordings. Use full-file processing for normal
    /// samples/loops, then overlap at section boundaries instead of a hard cut.
    static let sectionFrames = 1_048_576
    static let overlapFrames = 8192
    /// The existing region inspector used the same two passes but Arrangement's original
    /// Auto classifier, not Master Pitch's extra harmonic / stereo-reference heuristics.
    enum Style: Equatable { case masterPitch, regionTranspose }

    static func render(source: ClipBuffer, semitones: Int, sampleRate: Double,
                       cancelled: () -> Bool = { false }, style: Style = .masterPitch) -> ClipBuffer? {
        guard !cancelled(), source.frames > 0, sampleRate.isFinite, sampleRate > 0 else { return nil }
        guard semitones != 0 else { return source }
        // Difference from a previously printed file can span two octaves.
        let factor = pow(2, Double(max(-24, min(24, semitones))) / 12)
        let n = source.frames
        let layout = ClipBuffer.fileLayout(capacity: n)
        let file: ClipFile? = ClipBuffer.sampleBytes(frames: n) >= ClipFile.minimumBytes ? ClipFile(bytes: layout.total) : nil
        // Large clips must use the mapped scratch file. If storage is unavailable, fail visibly
        // rather than allocating a project-length stereo buffer and risking an out-of-memory kill.
        if file == nil && n > sectionFrames { return nil }
        let heapL: UnsafeMutablePointer<Float>? = file == nil ? .allocate(capacity: n) : nil
        let heapR: UnsafeMutablePointer<Float>? = file == nil ? .allocate(capacity: n) : nil
        var kept = false
        defer {
            if !kept { heapL?.deallocate(); heapR?.deallocate() }
        }
        func write(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, at: Int, count: Int) -> Bool {
            if count == 0 { return true }
            if let file {
                return file.write(left, count: count * 4, at: at * 4)
                    && file.write(right, count: count * 4, at: layout.right + at * 4)
            }
            guard let l = heapL, let r = heapR else { return false }
            (l + at).initialize(from: left, count: count)
            (r + at).initialize(from: right, count: count)
            return true
        }
        let section = sectionFrames
        let overlap = min(overlapFrames, section / 8)
        var start = 0
        var tailL = [Float](), tailR = [Float]()
        while start < n {
            guard !cancelled() else { return nil }
            let end = min(n, start + section)
            let count = end - start
            let left = UnsafePointer(source.left + start)
            let originalRight = UnsafePointer(source.right + start)
            // Arrangement's pitched analysis uses mid. If the actual stereo source is
            // overwhelmingly side, invert the reference channel only during processing;
            // restore its polarity afterward. This avoids losing F0 in antiphase recordings.
            var mid = 0.0, side = 0.0
            for i in stride(from: 0, to: count, by: 16) {
                let m = Double(left[i] + originalRight[i]), s = Double(left[i] - originalRight[i])
                mid += m * m; side += s * s
            }
            let flipped = style == .masterPitch && side > 4 * max(mid, 1e-12)
            let referenceRight: UnsafeMutablePointer<Float>? = flipped ? .allocate(capacity: count) : nil
            if let referenceRight {
                for i in 0..<count { (referenceRight + i).initialize(to: -originalRight[i]) }
            }
            defer { referenceRight?.deallocate() }
            let right = referenceRight.map { UnsafePointer($0) } ?? originalRight
            let marks = TransientDetector.detect(left: left, right: right, frames: count, sampleRate: sampleRate, cancelled: cancelled)
            guard !cancelled() else { return nil }
            let mode = style == .regionTranspose
                ? StretchEngine.classify(left: left, right: right, frames: count, sampleRate: sampleRate, transients: marks, cancelled: cancelled)
                : pitchStretchMode(left: left, right: right, frames: count, rate: sampleRate,
                                   transients: marks, cancelled: cancelled)
            guard !cancelled() else { return nil }
            let stretch = StretchTimeline.uniform(sourceLength: count, factor: factor)
            let m = stretch.targetLength
            let aL = UnsafeMutablePointer<Float>.allocate(capacity: m), aR = UnsafeMutablePointer<Float>.allocate(capacity: m)
            let bL = UnsafeMutablePointer<Float>.allocate(capacity: count), bR = UnsafeMutablePointer<Float>.allocate(capacity: count)
            defer { aL.deallocate(); aR.deallocate(); bL.deallocate(); bR.deallocate() }
            guard StretchEngine.render(left: left, right: right, frames: count, sampleRate: sampleRate, timeline: stretch,
                                       mode: mode, transients: marks, outLeft: aL, outRight: aR, cancelled: cancelled) else { return nil }
            // Exact source duration, even when the first pass rounded a fractional frame.
            let speed = StretchTimeline.uniform(sourceLength: m, factor: Double(count) / Double(m))
            guard speed.targetLength == count,
                  StretchEngine.render(left: aL, right: aR, frames: m, sampleRate: sampleRate, timeline: speed,
                                       mode: .varispeed, transients: [], outLeft: bL, outRight: bR, cancelled: cancelled),
                  !cancelled() else { return nil }
            if flipped { for i in 0..<count { bR[i] = -bR[i] } }
            // Long-file windows represent the same song positions. Align a strongly
            // correlated periodic seam over a tiny bounded lag before complementary
            // overlap; taper the lag back to zero in the next few samples of music.
            // Never move the output frame indices or the whole next section.
            if !tailL.isEmpty {
                blendSeam(tailL: tailL, tailR: tailR, left: bL, right: bR, count: count, rate: sampleRate)
            }
            let carry = end < n ? overlap : 0
            let written = count - carry
            guard write(UnsafePointer(bL), UnsafePointer(bR), at: start, count: written) else { return nil }
            if carry > 0 {
                tailL = Array(UnsafeBufferPointer(start: bL + written, count: carry))
                tailR = Array(UnsafeBufferPointer(start: bR + written, count: carry))
            }
            start += written
        }
        guard !cancelled() else { return nil }
        if let file { return ClipBuffer.finishFile(file, frames: n, layout: layout) }
        guard let l = heapL, let r = heapR else { return nil }
        kept = true
        return ClipBuffer(frames: n, left: l, right: r)
    }

    /// The Arrangement's time-stretch Auto accepts a low YIN difference as proof of
    /// monophony. A near-rational chord can have a common virtual period with no actual
    /// fundamental at that frequency, so PSOLA then rearranges the composite waveform
    /// destructively. For source pitch shifting, confirm the tracked fundamental is
    /// physically present in several voiced windows; ambiguous sources use the existing
    /// phase vocoder. This leaves Arrangement's independent tempo-warp classifier intact.
    static func pitchStretchMode(left: UnsafePointer<Float>, right: UnsafePointer<Float>,
                                 frames: Int, rate: Double, transients: [Int],
                                 cancelled: () -> Bool = { false }) -> StretchMode {
        let mode = StretchEngine.classify(left: left, right: right, frames: frames, sampleRate: rate, transients: transients, cancelled: cancelled)
        guard mode == .monophonic else { return mode }
        let window = min(frames, max(1024, Int(rate * 0.16)))
        let samples = min(8, max(1, frames / max(1, window)))
        var examined = 0, confirmed = 0
        for index in 0..<samples {
            if cancelled() { return .polyphonic }
            let start = samples == 1 ? (frames - window) / 2 : (frames - window) * index / (samples - 1)
            var mono = [Float](repeating: 0, count: window)
            for i in 0..<window { mono[i] = 0.5 * (left[start+i] + right[start+i]) }
            let track = StretchEngine.PitchTrack(mono: mono, sampleRate: rate, cancelled: cancelled)
            let voiced = track.frames.filter { $0.voiced && $0.period >= 8 }.map(\.period).sorted()
            guard !voiced.isEmpty else { continue }
            let period = voiced[voiced.count / 2]
            let width = min(window, max(32, Int(6 * period)))
            let from = max(0, (window - width) / 2)
            var energy = 0.0, re = 0.0, im = 0.0, sumW = 0.0
            // Windowed complex projection: a virtual fundamental in a two-tone chord
            // has negligible coherent energy, unlike a genuine single pitched voice.
            for j in 0..<width {
                let w = 0.5 - 0.5 * cos(2 * .pi * Double(j) / Double(width))
                let phase = 2 * .pi * Double(j) / period
                let value = Double(mono[from+j])
                energy += w * value * value; sumW += w
                re += w * value * cos(phase); im += w * value * sin(phase)
            }
            guard energy > 1e-9, sumW > 0 else { continue }
            examined += 1
            let coherence = 2 * (re * re + im * im) / (energy * sumW)
            if coherence >= 0.025 { confirmed += 1 }
        }
        return examined > 0 && confirmed * 4 >= examined * 3 ? .monophonic : .polyphonic
    }

    private static func blendSeam(tailL: [Float], tailR: [Float],
                                  left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                                  count: Int, rate: Double) {
        let n = min(tailL.count, count)
        guard n > 1 else { return }
        let maximumLag = min(n / 8, min(1024, max(1, Int(rate * 0.008))))
        var best = 0, bestScore = -1.0
        // Compare both channels, never force antiphase stereo into a canceled mid.
        let lo = max(maximumLag, n / 4), hi = min(n - maximumLag, n * 3 / 4)
        if hi > lo {
            for lag in -maximumLag...maximumLag {
                var cross = 0.0, a = 0.0, b = 0.0
                for i in stride(from: lo, to: hi, by: 8) {
                    let x = Double(tailL[i]), y = Double(tailR[i])
                    let u = Double(left[i + lag]), v = Double(right[i + lag])
                    cross += x * u + y * v; a += x * x + y * y; b += u * u + v * v
                }
                let score = cross / sqrt(max(a * b, 1e-20)) - 0.00005 * Double(abs(lag))
                if score > bestScore { bestScore = score; best = lag }
            }
        }
        if bestScore < 0.75 { best = 0 }
        let taper = min(maximumLag * 4, max(0, count - n))
        let span = min(count, n + taper + maximumLag + 2)
        let originalL = Array(UnsafeBufferPointer(start: left, count: span))
        let originalR = Array(UnsafeBufferPointer(start: right, count: span))
        for i in 0..<min(count, n + taper) {
            let offset = i < n ? Double(best) : Double(best) * (1 - Double(i - n) / Double(max(taper, 1)))
            let read = min(Double(span - 1), max(0, Double(i) + offset))
            let index = Int(read), next = min(index + 1, span - 1), frac = Float(read - Double(index))
            let l = originalL[index] + (originalL[next] - originalL[index]) * frac
            let r = originalR[index] + (originalR[next] - originalR[index]) * frac
            if i < n {
                let w = Float(0.5 - 0.5 * cos(.pi * Double(i) / Double(n - 1)))
                left[i] = tailL[i] * (1 - w) + l * w
                right[i] = tailR[i] * (1 - w) + r * w
            } else { left[i] = l; right[i] = r }
        }
    }
}

/// Main-thread-owned cache, one shared serial worker for audio clips and sampler sources.
/// Source object identity plus rate and pitch are keys; a strong reference prevents allocator
/// identity reuse. The render callback receives only immutable ClipBuffers, never jobs or locks.
final class MasterPitchCache {
    private struct Key: Hashable {
        var identity: ObjectIdentifier
        var sampleRate: Double
        var pitch: Int
    }
    private final class Job {
        private let lock = NSLock()
        private var stopped = false
        // Pending cancelled closures release their large source immediately instead of
        // keeping every intermediate edit alive behind the serial worker.
        private var pendingSource: ClipBuffer?
        init(source: ClipBuffer) { pendingSource = source }
        func takeSource() -> ClipBuffer? {
            lock.lock(); defer { lock.unlock() }
            guard !stopped else { return nil }
            let source = pendingSource; pendingSource = nil
            return source
        }
        var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
        func cancel() { lock.lock(); stopped = true; pendingSource = nil; lock.unlock() }
    }
    // One worker across region and Master Pitch prints, bounding large temporary DSP buffers.
    private static let queue = DispatchQueue(label: "DAWBREAKER.masterPitch", qos: .userInitiated)
    private let style: MasterPitchRender.Style
    init(style: MasterPitchRender.Style = .masterPitch) { self.style = style }
    private var ready: [Key: (source: ClipBuffer, render: ClipBuffer)] = [:]
    private var failed: [Key: ClipBuffer] = [:]
    private var jobs: [Key: Job] = [:]
    private var wanted: Set<Key> = []
    var onReady: (() -> Void)?
    var isRendering: Bool { !jobs.isEmpty }
    var hasFailure: Bool { !failed.isEmpty }

    func beginApply() { wanted.removeAll(keepingCapacity: true) }

    /// nil while a new print is being prepared (the caller retains its unchanged source).
    func buffer(source: ClipBuffer, semitones: Int, sampleRate: Double) -> ClipBuffer? {
        if semitones == 0 { return source }
        let key = Key(identity: ObjectIdentifier(source), sampleRate: sampleRate, pitch: semitones)
        wanted.insert(key)
        if let entry = ready[key] { return entry.render }
        guard failed[key] == nil, jobs[key] == nil else { return nil }
        let job = Job(source: source)
        jobs[key] = job
        let style = self.style
        Self.queue.async { [weak self] in
            guard let source = job.takeSource(), !job.cancelled else { return }
            let render = MasterPitchRender.render(source: source, semitones: semitones, sampleRate: sampleRate,
                                                 cancelled: { job.cancelled }, style: style)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.jobs[key] === job, !job.cancelled else { return }
                self.jobs[key] = nil
                if let render { self.ready[key] = (source, render) }
                else { self.failed[key] = source }
                self.onReady?()
            }
        }
        return nil
    }

    func endApply() {
        for (k, j) in jobs where !wanted.contains(k) { j.cancel(); jobs[k] = nil }
        for k in ready.keys where !wanted.contains(k) { ready[k] = nil }
        for k in failed.keys where !wanted.contains(k) { failed[k] = nil }
    }

    func removeAll() {
        for j in jobs.values { j.cancel() }
        jobs.removeAll(); ready.removeAll(); failed.removeAll(); wanted.removeAll()
    }

    deinit { for j in jobs.values { j.cancel() } }
}
