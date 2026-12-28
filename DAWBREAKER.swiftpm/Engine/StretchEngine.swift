// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

// MARK: - Time-stretch engine (pitch kept)
//
// Re-synthesises audio to a new timing without changing its pitch. The timing is a
// `StretchTimeline`: a piecewise-straight map from output frames to source frames, so one
// render handles a plain tempo ratio (two anchors) and warp markers that move each slice
// (Quantize Slices to Grid) alike. Four algorithms (`StretchMode`, picked per region):
//
//   Slice (Rhythmic)     cuts at the transients and plays each slice from its own attack at its
//                        new place, untouched. Slower: the gap after a slice is time-filled with a
//                        crossfaded loop of the slice's tail, fading down into the next hit.
//                        Faster: each slice is cut short with a short fade. Drums, percussive loops.
//   Monophonic (Tones)   TD-PSOLA: the pitch is tracked (YIN on a decimated copy), pitch marks are
//                        put on each period's peak, and two-period grains are laid down one period
//                        apart in the output, repeated or skipped to follow the timing; unvoiced
//                        parts use short grains at the mapped place. Basslines, vocals, leads.
//   Polyphonic (Complex) phase vocoder with identity phase locking (Laroche-Dolson: every bin
//                        turns with its spectral peak, so partials stay coherent instead of
//                        smearing) and phase reset at transients (attacks stay sharp). Stereo is one
//                        complex FFT per frame (L real, R imaginary) with the same rotation applied to
//                        both channels, so the stereo image holds. Chords, pads, full mixes.
//   Speed (Varispeed)    plain resampling: pitch follows the speed, like tape.
//
// `StretchMode.auto` is resolved per clip by `StretchEngine.classify` (strongly periodic →
// Monophonic, sharp hits carrying most of the energy → Slice, else Polyphonic).
//
// Offline only: the engine renders whole clips on a background queue into a cache
// (Engine/FlexCache.swift) and the audio thread plays the result like any other clip.
// Pure Swift (Accelerate's FFT on the iPad, a Swift FFT elsewhere); tools/flex/check.sh runs it.

enum StretchMode: String, Codable, CaseIterable, Identifiable {
    case auto, slice, monophonic, polyphonic, varispeed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Auto"
        case .slice: return "Slice (Rhythmic)"
        case .monophonic: return "Monophonic (Tones)"
        case .polyphonic: return "Polyphonic (Complex)"
        case .varispeed: return "Speed (Varispeed)"
        }
    }
    var short: String {
        switch self {
        case .auto: return "AUTO"
        case .slice: return "SLICE"
        case .monophonic: return "MONO"
        case .polyphonic: return "POLY"
        case .varispeed: return "SPEED"
        }
    }
    var detail: String {
        switch self {
        case .auto: return "Picks Slice, Monophonic or Polyphonic from the audio"
        case .slice: return "Drums and percussive loops: slices at the transients"
        case .monophonic: return "One note at a time: bass, vocals, leads"
        case .polyphonic: return "Chords, pads and full mixes (phase vocoder)"
        case .varispeed: return "Tape-style: pitch follows the speed"
        }
    }
    var symbol: String {
        switch self {
        case .auto: return "wand.and.stars"
        case .slice: return "square.split.diagonal"
        case .monophonic: return "waveform.path"
        case .polyphonic: return "waveform"
        case .varispeed: return "speedometer"
        }
    }
}

/// One fixed point of a stretch: output frame `target` plays source frame `source`.
struct StretchAnchor: Hashable {
    var source: Double
    var target: Double
}

/// Output frames → source frames, straight between anchors. Always starts at (0, 0) and
/// covers the whole source; anchors must rise in both coordinates (bad ones are dropped).
struct StretchTimeline: Equatable {
    let anchors: [StretchAnchor]
    let sourceLength: Int
    let targetLength: Int

    /// `anchors` inside the source; after the last one the line runs at `tailSlope` source frames
    /// per output frame (the clip's own tempo against the project's).
    init(anchors given: [StretchAnchor], sourceLength: Int, tailSlope: Double = 1) {
        var a: [StretchAnchor] = [StretchAnchor(source: 0, target: 0)]
        for p in given.sorted(by: { $0.source < $1.source }) where p.source > 0 && p.source < Double(sourceLength) {
            guard let last = a.last, p.target > last.target + 1e-6, p.source > last.source + 1e-6 else { continue }
            a.append(p)
        }
        let slope = max(tailSlope, 1e-6)
        let last = a[a.count - 1]
        let endTarget = last.target + (Double(sourceLength) - last.source) / max(slope, 1e-9)
        if Double(sourceLength) > last.source { a.append(StretchAnchor(source: Double(sourceLength), target: endTarget)) }
        anchors = a
        self.sourceLength = sourceLength
        targetLength = max(1, Int(endTarget.rounded()))
    }

    /// A constant stretch: the output is `factor` times as long as the source.
    static func uniform(sourceLength: Int, factor: Double) -> StretchTimeline {
        StretchTimeline(anchors: [], sourceLength: sourceLength, tailSlope: 1 / max(factor, 1e-6))
    }

    /// The source frame output frame `t` plays.
    func source(atTarget t: Double) -> Double {
        if t <= 0 { return t * slope(0) }
        var lo = 0, hi = anchors.count - 1
        if t >= anchors[hi].target {
            let p = anchors[hi], q = anchors[max(0, hi - 1)]
            let s = p.target > q.target ? (p.source - q.source) / (p.target - q.target) : 1
            return p.source + (t - p.target) * s
        }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if anchors[mid].target <= t { lo = mid } else { hi = mid }
        }
        let a = anchors[lo], b = anchors[hi]
        return a.source + (t - a.target) * (b.source - a.source) / (b.target - a.target)
    }

    /// The output frame source frame `s` lands on.
    func target(atSource s: Double) -> Double {
        if s <= 0 { return s / max(slope(0), 1e-9) }
        var lo = 0, hi = anchors.count - 1
        if s >= anchors[hi].source {
            let p = anchors[hi], q = anchors[max(0, hi - 1)]
            let k = p.source > q.source ? (p.target - q.target) / (p.source - q.source) : 1
            return p.target + (s - p.source) * k
        }
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if anchors[mid].source <= s { lo = mid } else { hi = mid }
        }
        let a = anchors[lo], b = anchors[hi]
        return a.target + (s - a.source) * (b.target - a.target) / (b.source - a.source)
    }

    /// Source frames per output frame in segment `i` (0 = the first).
    func slope(_ i: Int) -> Double {
        guard anchors.count >= 2 else { return 1 }
        let k = min(max(i, 0), anchors.count - 2)
        let a = anchors[k], b = anchors[k + 1]
        return (b.source - a.source) / max(b.target - a.target, 1e-9)
    }

    /// True when the output is the source unchanged (same length, no warps).
    var isIdentity: Bool {
        anchors.allSatisfy { abs($0.source - $0.target) < 0.5 }
    }
}

enum StretchEngine {

    /// Renders `frames` source frames into `outLeft` / `outRight` (each `timeline.targetLength`
    /// long, written in full). `transients` are source frames (slices / phase resets); empty =
    /// found here. Returns false if cancelled. `mode` must not be `.auto` (see `classify`).
    @discardableResult
    static func render(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                       timeline: StretchTimeline, mode: StretchMode, transients: [Int],
                       outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>,
                       progress: (Double) -> Void = { _ in }, cancelled: () -> Bool = { false }) -> Bool {
        let n = timeline.targetLength
        outLeft.initialize(repeating: 0, count: n)
        outRight.initialize(repeating: 0, count: n)
        guard frames > 0 else { return true }
        if timeline.isIdentity && mode != .varispeed {
            let c = min(n, frames)
            outLeft.update(from: left, count: c)
            outRight.update(from: right, count: c)
            progress(1)
            return true
        }
        var marks = transients.filter { $0 > 0 && $0 < frames }.sorted()
        if marks.isEmpty && (mode == .slice || mode == .polyphonic) {
            marks = TransientDetector.detect(left: left, right: right, frames: frames, sampleRate: sampleRate, cancelled: cancelled)
                .filter { $0 > 0 }
        }
        switch mode {
        case .varispeed, .auto:
            return varispeed(left: left, right: right, frames: frames, timeline: timeline, outLeft: outLeft, outRight: outRight,
                             progress: progress, cancelled: cancelled)
        case .slice:
            return slice(left: left, right: right, frames: frames, sampleRate: sampleRate, timeline: timeline, cuts: marks,
                         outLeft: outLeft, outRight: outRight, progress: progress, cancelled: cancelled)
        case .monophonic:
            return psola(left: left, right: right, frames: frames, sampleRate: sampleRate, timeline: timeline,
                         outLeft: outLeft, outRight: outRight, progress: progress, cancelled: cancelled)
        case .polyphonic:
            return phaseVocoder(left: left, right: right, frames: frames, sampleRate: sampleRate, timeline: timeline, resets: marks,
                                outLeft: outLeft, outRight: outRight, progress: progress, cancelled: cancelled)
        }
    }

    // MARK: Auto

    /// Auto: which algorithm suits this audio. Looks at up to the first 30 s.
    static func classify(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                         transients: [Int], cancelled: () -> Bool = { false }) -> StretchMode {
        let n = min(frames, Int(30 * sampleRate))
        guard n > Int(0.2 * sampleRate), !cancelled() else { return .polyphonic }
        var mono = [Float](repeating: 0, count: n)
        for i in 0..<n {
            if i % 16_384 == 0 && cancelled() { return .polyphonic }
            mono[i] = 0.5 * (left[i] + right[i])
        }
        let track = PitchTrack(mono: mono, sampleRate: sampleRate, cancelled: cancelled)
        guard !cancelled() else { return .polyphonic }
        let voiced = track.frames.filter(\.voiced)
        let loud = track.frames.filter { $0.loud }
        if !loud.isEmpty {
            let voicedShare = Double(voiced.count) / Double(loud.count)
            let ap = voiced.map(\.aperiodicity).sorted()
            let medianAp = ap.isEmpty ? 1 : ap[ap.count / 2]
            if voicedShare > 0.6 && medianAp < 0.12 { return .monophonic }
        }
        // Percussive: hits at least once a second, and the 80 ms after each hit carry most of the energy.
        let hits = transients.filter { $0 < n }
        let seconds = Double(n) / sampleRate
        if Double(hits.count) / seconds >= 1 {
            var total = 0.0, near = 0.0
            var inHit = [Bool](repeating: false, count: n)
            let w = Int(0.08 * sampleRate)
            for h in hits { for i in h..<min(n, h + w) { inHit[i] = true } }
            for i in 0..<n {
                if i % 16_384 == 0 && cancelled() { return .polyphonic }
                let e = Double(mono[i] * mono[i])
                total += e
                if inHit[i] { near += e }
            }
            let covered = Double(inHit.filter { $0 }.count) / Double(n)
            if total > 0, near / total > 0.55, near / total > covered + 0.2 { return .slice }
        }
        return .polyphonic
    }

    // MARK: Varispeed

    private static func varispeed(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, timeline: StretchTimeline,
                                  outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>,
                                  progress: (Double) -> Void, cancelled: () -> Bool) -> Bool {
        let n = timeline.targetLength
        @inline(__always) func at(_ p: UnsafePointer<Float>, _ i: Int) -> Float { p[min(max(i, 0), frames - 1)] }
        @inline(__always) func hermite(_ src: UnsafePointer<Float>, _ i: Int, _ f: Float) -> Float {
            let y0 = at(src, i - 1), y1 = at(src, i), y2 = at(src, i + 1), y3 = at(src, i + 2)
            let c1 = 0.5 * (y2 - y0)
            let c2 = y0 - 2.5 * y1 + 2 * y2 - 0.5 * y3
            let c3 = 0.5 * (y3 - y0) + 1.5 * (y1 - y2)
            return ((c3 * f + c2) * f + c1) * f + y1
        }
        var t = 0
        while t < n {
            let end = min(n, t + 8192)
            for k in t..<end {
                let s = timeline.source(atTarget: Double(k))
                guard s >= 0, s < Double(frames) else { continue }
                let i = Int(s), f = Float(s - Double(i))
                // 4-point Hermite.
                outLeft[k] = hermite(left, i, f)
                outRight[k] = hermite(right, i, f)
            }
            t = end
            if cancelled() { return false }
            progress(Double(t) / Double(n))
        }
        return true
    }

    // MARK: Slice (Rhythmic)

    private static func slice(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                              timeline: StretchTimeline, cuts given: [Int],
                              outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>,
                              progress: (Double) -> Void, cancelled: () -> Bool) -> Bool {
        let n = timeline.targetLength
        // No transients (a pad): slices every 100 ms so it still follows.
        var cuts = given
        if cuts.isEmpty { cuts = Array(stride(from: Int(0.1 * sampleRate), to: frames, by: max(1, Int(0.1 * sampleRate)))) }
        let edges = [0] + cuts + [frames]
        let fadeShort = max(8, Int(0.003 * sampleRate))
        let declick = max(4, Int(0.001 * sampleRate))
        for i in 0..<(edges.count - 1) {
            let a = edges[i], b = edges[i + 1]
            let srcLen = b - a
            guard srcLen > 0 else { continue }
            let A = min(n, max(0, Int(timeline.target(atSource: Double(a)).rounded())))
            let B = min(n, max(0, Int(timeline.target(atSource: Double(b)).rounded())))
            let outLen = B - A
            guard outLen > 0 else { continue }
            let copy = min(outLen, srcLen)
            // The slice itself, from its attack.
            let fadeOut = copy < srcLen ? min(fadeShort, copy / 2) : 0
            for k in 0..<copy {
                var g: Float = 1
                if i > 0 && k < declick { g = Float(k + 1) / Float(declick + 1) }          // a hair, against clicks
                if fadeOut > 0 && k >= copy - fadeOut { g *= Float(copy - k) / Float(fadeOut + 1) }
                outLeft[A + k] += left[a + k] * g
                outRight[A + k] += right[a + k] * g
            }
            // Slower: time-fill the gap with a crossfaded loop of the slice's tail.
            if outLen > srcLen {
                let fill = outLen - srcLen
                let loop = min(max(srcLen / 3, Int(0.01 * sampleRate)), Int(0.06 * sampleRate))
                let x = min(max(4, Int(0.004 * sampleRate)), loop / 2)
                guard loop + x < srcLen, loop > 2 * x else { continue }
                // The slice's last x samples fade out under the first loop copy.
                for k in 0..<x {
                    let g = Float(x - k) / Float(x + 1)
                    let o = A + srcLen - x + k
                    outLeft[o] -= left[b - x + k] * (1 - g)
                    outRight[o] -= right[b - x + k] * (1 - g)
                }
                var start = A + srcLen - x
                let readFrom = b - loop - x
                while start < B {
                    for k in 0..<(loop + x) {
                        let o = start + k
                        guard o < B else { break }
                        var g: Float = 1
                        if k < x { g = Float(k + 1) / Float(x + 1) }
                        if k >= loop { g = Float(loop + x - k) / Float(x + 1) }
                        // Decays down to a quarter across the fill, then to nothing before the next hit.
                        let into = Float(o - (A + srcLen)) / Float(max(fill, 1))
                        var env: Float = 1 - 0.75 * min(max(into, 0), 1)
                        if B - o <= declick { env *= Float(B - o) / Float(declick + 1) }
                        outLeft[o] += left[readFrom + k] * g * env
                        outRight[o] += right[readFrom + k] * g * env
                    }
                    start += loop
                }
            }
            if i % 32 == 0 {
                if cancelled() { return false }
                progress(Double(i) / Double(edges.count - 1))
            }
        }
        progress(1)
        return true
    }

    // MARK: Monophonic (TD-PSOLA)

    /// YIN pitch track on a decimated copy: one reading every 5 ms.
    struct PitchTrack {
        struct Frame { var period: Double; var voiced: Bool; var aperiodicity: Double; var loud: Bool }
        let hop: Int                // in source frames
        var frames: [Frame]

        init(mono: [Float], sampleRate: Double, cancelled: () -> Bool = { false }) {
            let dec = max(1, Int(sampleRate / 11025))
            let rate = sampleRate / Double(dec)
            var x = [Float](repeating: 0, count: mono.count / dec)
            for i in 0..<x.count {
                var s: Float = 0
                for k in 0..<dec { s += mono[i * dec + k] }
                x[i] = s / Float(dec)
            }
            let hopD = max(1, Int(0.005 * rate))
            hop = hopD * dec
            let w = Int(0.025 * rate)
            let tauMax = Int(rate / 60), tauMin = max(2, Int(rate / 1000))
            var out: [Frame] = []
            var peak: Float = 0
            for v in x { peak = max(peak, abs(v)) }
            let floor = Double(peak * peak) * 1e-4 * Double(w)
            var d = [Double](repeating: 0, count: tauMax + 1)
            var j = 0
            x.withUnsafeBufferPointer { xp in
                while j + w + tauMax < x.count {
                    var energy = 0.0
                    for i in 0..<w { energy += Double(xp[j + i] * xp[j + i]) }
                    let loud = energy > floor
                    var best = 1.0, bestTau = 0
                    if loud {
                        var running = 0.0
                        d[0] = 1
                        var found = 0
                        for tau in 1...tauMax {
                            var s: Float = 0
                            let a = xp.baseAddress! + j, b = a + tau
                            for i in 0..<w { let q = a[i] - b[i]; s += q * q }
                            running += Double(s)
                            d[tau] = running > 0 ? Double(s) * Double(tau) / running : 1
                        }
                        for tau in tauMin..<tauMax where d[tau] < 0.15 {
                            var t = tau
                            while t + 1 < tauMax && d[t + 1] < d[t] { t += 1 }
                            found = t; break
                        }
                        if found == 0 {
                            for tau in tauMin..<tauMax where d[tau] < best { best = d[tau]; bestTau = tau }
                        } else { bestTau = found; best = d[found] }
                    }
                    var period = Double(bestTau)
                    if bestTau > tauMin && bestTau < tauMax {
                        let a = d[bestTau - 1], b = d[bestTau], c = d[bestTau + 1]
                        let den = a - 2 * b + c
                        if abs(den) > 1e-12 { period += 0.5 * (a - c) / den }
                    }
                    out.append(Frame(period: period * Double(dec), voiced: loud && bestTau > 0 && best < 0.25,
                                     aperiodicity: loud ? best : 1, loud: loud))
                    j += hopD
                    if out.count % 256 == 0 && cancelled() { break }
                }
            }
            // Median of five against single-frame octave jumps.
            var smoothed = out
            if out.count >= 5 {
                for i in 2..<(out.count - 2) where out[i].voiced {
                    let ps = (i - 2...i + 2).filter { out[$0].voiced }.map { out[$0].period }.sorted()
                    if ps.count >= 3 { smoothed[i].period = ps[ps.count / 2] }
                }
            }
            frames = smoothed
        }

        func at(_ frame: Int) -> Frame? {
            guard !frames.isEmpty else { return nil }
            return frames[min(max(frame / hop, 0), frames.count - 1)]
        }
    }

    struct PitchMark { var position: Int; var period: Int; var voiced: Bool }

    /// Pitch marks: on each period's peak where voiced; every `unvoicedStep` frames elsewhere.
    static func pitchMarks(mono: [Float], track: PitchTrack, sampleRate: Double) -> [PitchMark] {
        let n = mono.count
        let step = max(16, Int(0.006 * sampleRate))
        var marks: [PitchMark] = []
        var t = 0
        var last: PitchMark? = nil
        while t < n {
            if let f = track.at(t), f.voiced, f.period >= 8 {
                let p = Int(f.period.rounded())
                let lo: Int, hi: Int
                if let l = last, l.voiced, t - l.position < 2 * p {
                    lo = max(l.position + p - p / 4, l.position + 1); hi = min(n, l.position + p + p / 4 + 1)
                } else {
                    lo = t; hi = min(n, t + p)
                }
                guard hi > lo else { t += p; continue }
                var best = lo, v = -Float.greatestFiniteMagnitude
                for i in lo..<hi where mono[i] > v { v = mono[i]; best = i }
                let m = PitchMark(position: best, period: p, voiced: true)
                marks.append(m); last = m
                t = best + max(1, p - p / 4)
            } else {
                let m = PitchMark(position: t, period: step, voiced: false)
                marks.append(m); last = m
                t += step
            }
        }
        return marks
    }

    private static func psola(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                              timeline: StretchTimeline,
                              outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>,
                              progress: (Double) -> Void, cancelled: () -> Bool) -> Bool {
        let n = timeline.targetLength
        var mono = [Float](repeating: 0, count: frames)
        for i in 0..<frames { mono[i] = 0.5 * (left[i] + right[i]) }
        let track = PitchTrack(mono: mono, sampleRate: sampleRate, cancelled: cancelled)
        if cancelled() { return false }
        progress(0.2)
        let marks = pitchMarks(mono: mono, track: track, sampleRate: sampleRate)
        guard !marks.isEmpty else { return true }
        var norm = [Float](repeating: 0, count: n)
        let unvoiced = max(16, Int(0.006 * sampleRate))
        var windows: [Int: [Float]] = [:]
        func hann(_ half: Int) -> [Float] {
            if let w = windows[half] { return w }
            let len = 2 * half + 1
            let w = (0..<len).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0 + 1) / Double(len + 1))) }
            windows[half] = w
            return w
        }
        var to = 0
        var steps = 0
        var mi = 0
        while to < n {
            let s = timeline.source(atTarget: Double(to))
            // Nearest mark to the mapped place (marks rise, and so does s: walk forward).
            while mi + 1 < marks.count && Double(marks[mi + 1].position) <= s { mi += 1 }
            var m = marks[mi]
            if mi + 1 < marks.count && abs(Double(marks[mi + 1].position) - s) < abs(Double(m.position) - s) { m = marks[mi + 1] }
            let center: Int, half: Int
            if m.voiced && abs(Double(m.position) - s) <= Double(m.period) {
                center = m.position; half = m.period
            } else {
                center = Int(s.rounded()); half = unvoiced
            }
            let w = hann(half)
            for k in -half...half {
                let src = center + k, dst = to + k
                guard src >= 0, src < frames, dst >= 0, dst < n else { continue }
                let g = w[k + half]
                outLeft[dst] += left[src] * g
                outRight[dst] += right[src] * g
                norm[dst] += g
            }
            to += max(1, half)
            steps += 1
            if steps % 2048 == 0 {
                if cancelled() { return false }
                progress(0.2 + 0.8 * Double(to) / Double(n))
            }
        }
        for i in 0..<n where norm[i] > 1e-3 {
            let g = 1 / max(norm[i], 0.5)
            outLeft[i] *= g; outRight[i] *= g
        }
        progress(1)
        return true
    }

    // MARK: Polyphonic (phase vocoder, identity phase locking, transient phase reset)

    private static func phaseVocoder(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                                     timeline: StretchTimeline, resets: [Int],
                                     outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>,
                                     progress: (Double) -> Void, cancelled: () -> Bool) -> Bool {
        let n = timeline.targetLength
        let size = sampleRate > 60000 ? 8192 : 4096
        let half = size / 2
        let hs = size / 4
        let fft = StretchFFT(size: size)
        let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        var re = [Float](repeating: 0, count: size), im = [Float](repeating: 0, count: size)
        let bins = half + 1
        var lr = [Float](repeating: 0, count: bins), li = [Float](repeating: 0, count: bins)
        var rr = [Float](repeating: 0, count: bins), ri = [Float](repeating: 0, count: bins)
        var mag = [Float](repeating: 0, count: bins), phase = [Double](repeating: 0, count: bins)
        var prevPhase = [Double](repeating: 0, count: bins), synth = [Double](repeating: 0, count: bins)
        var rot = [Double](repeating: 0, count: bins)
        var isPeak = [Bool](repeating: false, count: bins)
        var norm = [Float](repeating: 0, count: n)
        var prevSource = 0
        var first = true
        var resetIndex = 0
        let frameCount = (n + half) / hs + 1
        let twoPi = 2 * Double.pi
        for k in 0..<frameCount {
            let outCenter = k * hs
            let sCenter = Int(timeline.source(atTarget: Double(outCenter)).rounded())
            // Analysis frame (zero outside the clip), L in real and R in imaginary.
            for i in 0..<size {
                let src = sCenter - half + i
                if src >= 0 && src < frames {
                    re[i] = left[src] * window[i]; im[i] = right[src] * window[i]
                } else { re[i] = 0; im[i] = 0 }
            }
            fft.forward(&re, &im)
            for b in 0..<bins {
                let c = b == 0 ? 0 : size - b
                let a = re[b], bb = im[b], cc = re[c], d = im[c]
                lr[b] = 0.5 * (a + cc); li[b] = 0.5 * (bb - d)
                rr[b] = 0.5 * (bb + d); ri[b] = 0.5 * (cc - a)
                let mr = lr[b] + rr[b], mi = li[b] + ri[b]
                mag[b] = (mr * mr + mi * mi).squareRoot()
                phase[b] = atan2(Double(mi), Double(mr))
            }
            // Phase reset where an attack passes the frame centre (keeps hits sharp).
            let ha = sCenter - prevSource
            var reset = first
            while resetIndex < resets.count && resets[resetIndex] <= sCenter {
                if resets[resetIndex] > prevSource - hs { reset = true }
                resetIndex += 1
            }
            if ha < 0 { reset = true }
            if reset {
                for b in 0..<bins { rot[b] = 0; synth[b] = phase[b] }
            } else {
                // Peaks of the mid spectrum.
                var top: Float = 0
                for b in 0..<bins { top = max(top, mag[b]) }
                let floor = top * 1e-4
                var peaks: [Int] = []
                for b in 0..<bins {
                    let m = mag[b]
                    var p = m > floor
                    if p {
                        if b >= 1 && mag[b - 1] > m { p = false }
                        else if b + 1 < bins && mag[b + 1] >= m { p = false }
                    }
                    isPeak[b] = p
                    if p { peaks.append(b) }
                }
                func lowestBetween(_ p0: Int, _ p1: Int) -> Int {
                    var lowest = p0, lv = mag[p0]
                    for q in p0...p1 where mag[q] < lv { lv = mag[q]; lowest = q }
                    return lowest
                }
                let haD = Double(max(ha, 0))
                func advance(_ b: Int) -> Double {
                    let omega = twoPi * Double(b) / Double(size)
                    guard haD > 0 else { return synth[b] + omega * Double(hs) }
                    var dphi = phase[b] - prevPhase[b] - omega * haD
                    dphi -= twoPi * (dphi / twoPi).rounded()
                    let inst = omega + dphi / haD
                    return synth[b] + inst * Double(hs)
                }
                if peaks.isEmpty {
                    for b in 0..<bins { let s = advance(b); rot[b] = s - phase[b] }
                } else {
                    var newRot = [Double](repeating: 0, count: peaks.count)
                    for (j, p) in peaks.enumerated() { newRot[j] = advance(p) - phase[p] }
                    // Every bin turns with the peak whose region it is in (boundary: the lowest bin between).
                    var j = 0
                    var bound = peaks.count > 1 ? lowestBetween(peaks[0], peaks[1]) : bins
                    for b in 0..<bins {
                        while j + 1 < peaks.count && b > bound {
                            j += 1
                            bound = j + 1 < peaks.count ? lowestBetween(peaks[j], peaks[j + 1]) : bins
                        }
                        rot[b] = newRot[j]
                    }
                }
                for b in 0..<bins {
                    var s = phase[b] + rot[b]
                    s -= twoPi * (s / twoPi).rounded()
                    synth[b] = s
                }
            }
            rot[0] = 0; rot[half] = 0
            prevPhase = phase
            prevSource = sCenter
            first = false
            // Rotate both channels, pack back (L real, R imaginary), inverse.
            for b in 0..<bins {
                let cr = Float(cos(rot[b])), sr = Float(sin(rot[b]))
                let yLr = lr[b] * cr - li[b] * sr, yLi = lr[b] * sr + li[b] * cr
                let yRr = rr[b] * cr - ri[b] * sr, yRi = rr[b] * sr + ri[b] * cr
                if b == 0 || b == half {
                    re[b] = yLr; im[b] = yRr
                } else {
                    re[b] = yLr - yRi; im[b] = yLi + yRr
                    re[size - b] = yLr + yRi; im[size - b] = -yLi + yRr
                }
            }
            fft.inverse(&re, &im)
            let scale = 1 / Float(size)
            for i in 0..<size {
                let o = outCenter - half + i
                guard o >= 0 && o < n else { continue }
                let w = window[i]
                outLeft[o] += re[i] * scale * w
                outRight[o] += im[i] * scale * w
                norm[o] += w * w
            }
            if k % 64 == 0 {
                if cancelled() { return false }
                progress(Double(k) / Double(frameCount))
            }
        }
        for i in 0..<n where norm[i] > 1e-4 {
            let g = 1 / max(norm[i], 0.25)
            outLeft[i] *= g; outRight[i] *= g
        }
        restoreAttacks(left: left, right: right, frames: frames, sampleRate: sampleRate,
                       timeline: timeline, marks: resets, outLeft: outLeft, outRight: outRight)
        progress(1)
        return true
    }

    /// A long FFT window spreads a sharp attack across neighbouring output frames even after
    /// phase reset. Restore a brief original-speed onset at each mapped transient, with the
    /// same crossfade for both channels. This is offline only and never edits source audio.
    private static func restoreAttacks(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int,
                                       sampleRate: Double, timeline: StretchTimeline, marks: [Int],
                                       outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>) {
        guard !marks.isEmpty else { return }
        let pre = max(1, Int((sampleRate * 0.003).rounded()))
        let attack = max(1, Int((sampleRate * 0.006).rounded()))
        let maxTail = max(1, Int((sampleRate * 0.018).rounded()))
        var previousTarget = -pre - attack
        for (index, mark) in marks.enumerated() {
            let target = Int(timeline.target(atSource: Double(mark)).rounded())
            guard target - previousTarget >= pre + attack else { continue }
            let next = index + 1 < marks.count
                ? Int(timeline.target(atSource: Double(marks[index + 1])).rounded()) : timeline.targetLength
            guard next - target > attack + 2 else { continue }
            let tail = min(maxTail, next - target - attack - 1)
            for relative in -pre..<(attack + tail) {
                let output = target + relative, source = mark + relative
                guard output >= 0, output < timeline.targetLength, source >= 0, source < frames else { continue }
                let weight: Float
                if relative < 0 {
                    weight = Float(0.5 - 0.5 * cos(Double.pi * Double(relative + pre) / Double(pre)))
                } else if relative < attack {
                    weight = 1
                } else {
                    weight = Float(0.5 + 0.5 * cos(Double.pi * Double(relative - attack) / Double(tail)))
                }
                outLeft[output] += (left[source] - outLeft[output]) * weight
                outRight[output] += (right[source] - outRight[output]) * weight
            }
            previousTarget = target
        }
    }
}

/// Complex FFT, in place, unscaled both ways (forward e^-i, inverse e^+i). Accelerate on the
/// iPad, a radix-2 Swift FFT elsewhere (Linux checks).
final class StretchFFT {
    let size: Int
    #if canImport(Accelerate)
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    init(size: Int) {
        self.size = size
        log2n = vDSP_Length(log2(Double(size)).rounded())
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
    }
    deinit { vDSP_destroy_fftsetup(setup) }
    func forward(_ re: inout [Float], _ im: inout [Float]) { run(&re, &im, FFTDirection(FFT_FORWARD)) }
    func inverse(_ re: inout [Float], _ im: inout [Float]) { run(&re, &im, FFTDirection(FFT_INVERSE)) }
    private func run(_ re: inout [Float], _ im: inout [Float], _ dir: FFTDirection) {
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                vDSP_fft_zip(setup, &split, 1, log2n, dir)
            }
        }
    }
    #else
    private let cosT: [Float], sinT: [Float]
    private let rev: [Int]
    init(size: Int) {
        self.size = size
        cosT = (0..<(size / 2)).map { Float(cos(2 * Double.pi * Double($0) / Double(size))) }
        sinT = (0..<(size / 2)).map { Float(sin(2 * Double.pi * Double($0) / Double(size))) }
        let bits = Int(log2(Double(size)).rounded())
        rev = (0..<size).map { i in
            var r = 0, x = i
            for _ in 0..<bits { r = (r << 1) | (x & 1); x >>= 1 }
            return r
        }
    }
    func forward(_ re: inout [Float], _ im: inout [Float]) { run(&re, &im, -1) }
    func inverse(_ re: inout [Float], _ im: inout [Float]) { run(&re, &im, 1) }
    private func run(_ re: inout [Float], _ im: inout [Float], _ sign: Float) {
        let n = size
        for i in 0..<n where rev[i] > i { re.swapAt(i, rev[i]); im.swapAt(i, rev[i]) }
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { m in
                var len = 2
                while len <= n {
                    let halfLen = len / 2, step = n / len
                    var start = 0
                    while start < n {
                        for k in 0..<halfLen {
                            let wr = cosT[k * step], wi = sign * sinT[k * step]
                            let a = start + k, b = a + halfLen
                            let xr = r[b] * wr - m[b] * wi, xi = r[b] * wi + m[b] * wr
                            r[b] = r[a] - xr; m[b] = m[a] - xi
                            r[a] += xr; m[a] += xi
                        }
                        start += len
                    }
                    len <<= 1
                }
            }
        }
    }
    #endif
}
