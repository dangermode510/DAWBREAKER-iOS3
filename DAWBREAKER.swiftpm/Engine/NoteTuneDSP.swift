// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TUNE's note editor: finding the notes, and playing them back edited
//
// Detection. The pitch is tracked with YIN every 5 ms (StretchEngine.PitchTrack, the tracker
// Follow Tempo's Monophonic mode uses). Voiced stretches (short drop-outs bridged) are cut into
// notes where the pitch settles on a new level (judged on a 150 ms average, so vibrato never
// cuts a note) and where the loudness dips between two syllables on the same pitch. Scraps
// shorter than 50 ms join the neighbour nearest in pitch; a consonant right before a note goes
// with the note, so moving the note moves its consonant too.
//
// Rendering (TD-PSOLA with formant control). The clip is re-synthesised from two-period grains
// cut on the voice's own pitch marks. Each grain is laid down one OUTPUT period apart: the
// period divided by the note's pitch ratio, so the pitch moves while the grains (and with them
// the voice's formants) stay the shape they were. A formant shift reads the grain faster or
// slower (the formants move, the pitch does not). The timing edits are a StretchTimeline from
// played frames to file frames: grains are taken where the timeline points, so notes move,
// grow and shrink while their pitch stays put. Unvoiced sounds use short grains at the mapped
// place. Controls (pitch ratio, formant, level) are read every 128 frames and smoothed over
// 20 ms, so notes glide into each other instead of stepping. Where nothing is edited the
// original samples play untouched (cross-faded over 10 ms at the edges of edited parts).
//
// Offline only: Engine/NoteTuneCache.swift renders on a background queue and the audio thread
// plays the result like any clip. Pure Swift: tools/notetune/check.sh runs it on Linux.

enum NoteTuneDSP {

    /// The pitch track and pitch marks of a clip (the slow part of rendering, kept per clip).
    final class Analysis {
        let track: StretchEngine.PitchTrack
        let marks: [StretchEngine.PitchMark]
        let mono: [Float]
        init(track: StretchEngine.PitchTrack, marks: [StretchEngine.PitchMark], mono: [Float]) {
            self.track = track; self.marks = marks; self.mono = mono
        }
    }

    static func analyse(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                        cancelled: () -> Bool = { false }) -> Analysis? {
        var mono = [Float](repeating: 0, count: frames)
        for i in 0..<frames { mono[i] = 0.5 * (left[i] + right[i]) }
        let track = StretchEngine.PitchTrack(mono: mono, sampleRate: sampleRate, cancelled: cancelled)
        if cancelled() { return nil }
        let marks = StretchEngine.pitchMarks(mono: mono, track: track, sampleRate: sampleRate)
        return Analysis(track: track, marks: marks, mono: mono)
    }

    // MARK: Detection

    /// The notes of a clip. `analysis` is reused when given (it is the slow part).
    static func detect(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                       analysis known: Analysis? = nil, progress: (Double) -> Void = { _ in },
                       cancelled: () -> Bool = { false }) -> (NoteTuneDoc, Analysis)? {
        guard frames > 0, sampleRate > 0 else { return nil }
        guard let a = known ?? analyse(left: left, right: right, frames: frames, sampleRate: sampleRate, cancelled: cancelled) else { return nil }
        progress(0.8)
        let notes = segment(analysis: a, sampleRate: sampleRate)
        progress(1)
        return (NoteTuneDoc(hop: NoteTuneDoc.standardHop, notes: notes, bypass: false), a)
    }

    /// Hop-by-hop pitch (MIDI, nil = unvoiced) and loudness (dBFS) from an analysis.
    static func contour(_ a: Analysis, sampleRate: Double) -> (midi: [Double?], db: [Double], hopSeconds: Double) {
        let hop = a.track.hop
        let n = a.track.frames.count
        var midi = [Double?](repeating: nil, count: n)
        var db = [Double](repeating: -120, count: n)
        for h in 0..<n {
            let f = a.track.frames[h]
            if f.voiced, f.period > 1 {
                let hz = sampleRate / f.period
                midi[h] = 69 + 12 * log2(hz / 440)
            }
            let s = h * hop, e = min(a.mono.count, s + 2 * hop)
            if e > s {
                var sum: Float = 0
                for i in s..<e { sum += a.mono[i] * a.mono[i] }
                db[h] = 10 * log10(Double(sum / Float(e - s)) + 1e-12)
            }
        }
        return (midi, db, Double(hop) / sampleRate)
    }

    static func segment(analysis a: Analysis, sampleRate: Double) -> [TunedNote] {
        let c = contour(a, sampleRate: sampleRate)
        var midi = c.midi
        let db = c.db, hopS = c.hopSeconds
        let n = midi.count
        guard n > 2 else { return [] }
        let loudest = db.max() ?? -120
        let quiet = loudest - 45
        // Very quiet frames are not notes; short drop-outs (≤ 15 ms) inside a note are bridged.
        for h in 0..<n where db[h] < quiet { midi[h] = nil }
        let bridge = max(1, Int(0.015 / hopS))
        var h = 0
        while h < n {
            guard midi[h] == nil else { h += 1; continue }
            var e = h
            while e < n && midi[e] == nil { e += 1 }
            if h > 0, e < n, e - h <= bridge, let p = midi[h - 1], let q = midi[e], abs(p - q) < 1.5 {
                for k in h..<e { midi[k] = p + (q - p) * Double(k - h + 1) / Double(e - h + 1) }
            }
            h = e
        }
        // Voiced runs.
        var runs: [(Int, Int)] = []
        h = 0
        while h < n {
            guard midi[h] != nil else { h += 1; continue }
            var e = h
            while e < n && midi[e] != nil { e += 1 }
            runs.append((h, e))
            h = e
        }
        let minHops = max(2, Int(0.05 / hopS))
        var segments: [(Int, Int)] = []
        for (a0, b0) in runs where b0 - a0 >= max(2, Int(0.035 / hopS)) {
            segments += split(run: a0..<b0, midi: midi, db: db, hopSeconds: hopS, minHops: minHops)
        }
        // Notes.
        let hop = NoteTuneDoc.standardHop
        var notes: [TunedNote] = []
        var lastEnd = 0.0
        for (s0, e0) in segments {
            // A consonant right before the note (loud, unpitched, up to 80 ms) goes with it.
            var s = s0
            let reach = Int(0.08 / hopS)
            while s > 0, s0 - s < reach, midi[s - 1] == nil, db[s - 1] > loudest - 30,
                  Double(s - 1) * hopS > lastEnd + 0.001 { s -= 1 }
            let start = max(Double(s) * hopS, lastEnd)
            let end = Double(e0) * hopS
            guard end - start >= TunedNote.minimumSeconds else { continue }
            var cents: [Int16] = []
            var t = start
            while t < end - 1e-9 {
                let x = t / hopS
                let i = Int(x), f = x - Double(i)
                var v: Double? = nil
                if i >= s0, i < e0, let p = midi[i] {
                    if i + 1 < e0, let q = midi[i + 1] { v = p + (q - p) * f } else { v = p }
                }
                cents.append(v.map { Int16(max(1, min(12_700, ($0 * 100).rounded()))) } ?? 0)
                t += hop
            }
            guard let centre = TunedNote.centre(of: cents) else { continue }
            var level = -120.0
            for k in s0..<e0 { level = max(level, db[k]) }
            notes.append(TunedNote(start: start, end: end, pitch: centre, cents: cents, level: Float(level)))
            lastEnd = end
        }
        return notes
    }

    /// One voiced run cut into notes: where the slow pitch settles on a new level, and at
    /// loudness dips (a new syllable on the same pitch).
    static func split(run: Range<Int>, midi: [Double?], db: [Double], hopSeconds hopS: Double, minHops: Int) -> [(Int, Int)] {
        let a = run.lowerBound, b = run.upperBound
        let len = b - a
        // 150 ms average: vibrato and wobble never cut a note.
        let half = max(1, Int(0.075 / hopS))
        var slow = [Double](repeating: 0, count: len)
        for i in 0..<len {
            var sum = 0.0, cnt = 0
            for k in max(0, i - half)...min(len - 1, i + half) { if let p = midi[a + k] { sum += p; cnt += 1 } }
            slow[i] = cnt > 0 ? sum / Double(cnt) : (midi[a + i] ?? 0)
        }
        var cuts: [Int] = []
        // Pitch steps: the average moves more than 0.7 semitone from the note's level and stays
        // there 50 ms; the cut goes where it crossed half way.
        let hold = max(2, Int(0.05 / hopS))
        var segStart = 0
        func level(from s: Int) -> Double {
            let e = min(len, s + max(4, Int(0.06 / hopS)))
            let v = Array(slow[s..<e]).sorted()
            return v[v.count / 2]
        }
        var ref = level(from: 0)
        var i = 0
        while i < len {
            if abs(slow[i] - ref) > 0.7 {
                var k = i
                while k < len && abs(slow[k] - ref) > 0.7 { k += 1 }
                if k - i >= hold {
                    // Settled: where did it cross half way to the new level?
                    let target = slow[min(len - 1, i + hold)]
                    let mid = (ref + target) / 2
                    var cut = i
                    while cut > segStart + 1 && (slow[cut - 1] - mid) * (target - mid) > 0 { cut -= 1 }
                    if cut - segStart >= minHops && len - cut >= minHops {
                        cuts.append(cut); segStart = cut
                        ref = level(from: cut)
                        i = cut + 1
                        continue
                    }
                }
                i = k
                continue
            }
            i += 1
        }
        // Loudness dips of 6 dB or more on both sides (within 80 ms).
        let w = max(2, Int(0.08 / hopS))
        var k = w
        while k < len - w {
            let e = db[a + k]
            var isMin = true
            for j in (k - 2)...(k + 2) where j != k && db[a + j] < e { isMin = false; break }
            if isMin {
                var before = -200.0, after = -200.0
                for j in (k - w)..<k { before = max(before, db[a + j]) }
                for j in (k + 1)...(k + w) { after = max(after, db[a + j]) }
                if before - e >= 6, after - e >= 6,
                   !cuts.contains(where: { abs($0 - k) < minHops }), k >= minHops, len - k >= minHops {
                    cuts.append(k)
                    k += w
                    continue
                }
            }
            k += 1
        }
        cuts.sort()
        var out: [(Int, Int)] = []
        var s = 0
        for c in cuts where c > s { out.append((a + s, a + c)); s = c }
        out.append((a + s, b))
        // Scraps shorter than `minHops` join their neighbour (the nearer in pitch).
        func centre(_ r: (Int, Int)) -> Double {
            let v = (r.0..<r.1).compactMap { midi[$0] }.sorted()
            return v.isEmpty ? 0 : v[v.count / 2]
        }
        var merged = true
        while merged && out.count > 1 {
            merged = false
            for j in out.indices where out[j].1 - out[j].0 < minHops {
                let c = centre(out[j])
                let left = j > 0 ? abs(centre(out[j - 1]) - c) : .infinity
                let right = j + 1 < out.count ? abs(centre(out[j + 1]) - c) : .infinity
                if left <= right { out[j - 1].1 = out[j].1 } else { out[j + 1].0 = out[j].0 }
                out.remove(at: j)
                merged = true
                break
            }
        }
        return out
    }

    // MARK: Rendering

    /// Control readings every this many frames.
    static let controlHop = 128

    /// Per control hop of the FILE: pitch shift (semitones), formant (semitones), gain (dB), and
    /// whether that moment is re-synthesised (pitch, drift, vibrato or formant edited).
    struct Controls {
        var semis: [Float]
        var formant: [Float]
        var gain: [Float]
        var active: [Float]
    }

    static func controls(doc: NoteTuneDoc, frames: Int, sampleRate: Double) -> Controls {
        let H = controlHop
        let n = frames / H + 2
        var c = Controls(semis: .init(repeating: 0, count: n), formant: .init(repeating: 0, count: n),
                         gain: .init(repeating: 0, count: n), active: .init(repeating: 0, count: n))
        for note in doc.notes where note.isEdited {
            let slow = note.slowLine(hop: doc.hop)
            let h0 = max(0, Int(note.start * sampleRate) / H), h1 = min(n - 1, Int(note.end * sampleRate) / H)
            guard h1 >= h0 else { continue }
            for h in h0...h1 {
                let t = Double(h * H) / sampleRate
                var semis = note.pitchShift
                let x = (t - note.start) / doc.hop
                let i = min(max(Int(x.rounded()), 0), max(note.cents.count - 1, 0))
                if !note.cents.isEmpty, let raw = note.performed(at: t, hop: doc.hop), let s = slow[i] {
                    semis = note.edited(raw: raw, slow: s, at: t - note.start) - raw
                }
                c.semis[h] = Float(semis)
                c.formant[h] = Float(note.formant)
                c.gain[h] = Float(note.gain)
                c.active[h] = note.soundEdited ? 1 : 0
            }
        }
        // 20 ms smoothing: glides between notes instead of steps.
        let r = max(1, Int(0.01 * sampleRate) / H)
        c.semis = boxSmooth(c.semis, radius: r)
        c.formant = boxSmooth(c.formant, radius: r)
        c.gain = boxSmooth(c.gain, radius: r)
        // Re-synthesis spreads 20 ms past an edited note, then fades back to the original.
        c.active = boxSmooth(dilate(c.active, radius: 2 * r), radius: r)
        return c
    }

    static func boxSmooth(_ x: [Float], radius r: Int) -> [Float] {
        guard r > 0, x.count > 1 else { return x }
        var out = x
        var sum: Float = 0
        let n = x.count
        for k in 0...min(r, n - 1) { sum += x[k] }
        for i in 0..<n {
            let lo = max(0, i - r), hi = min(n - 1, i + r)
            out[i] = sum / Float(hi - lo + 1)
            if i + r + 1 < n { sum += x[i + r + 1] }
            if i - r >= 0 { sum -= x[i - r] }
        }
        return out
    }

    static func dilate(_ x: [Float], radius r: Int) -> [Float] {
        var out = x
        for i in x.indices where x[i] > 0 {
            for k in max(0, i - r)...min(x.count - 1, i + r) { out[k] = max(out[k], x[i]) }
        }
        return out
    }

    /// Renders the clip with the edits into `outLeft` / `outRight` (`frames` long, zeroed here).
    static func render(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, sampleRate: Double,
                       doc: NoteTuneDoc, analysis: Analysis,
                       outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>,
                       progress: (Double) -> Void = { _ in }, cancelled: () -> Bool = { false }) -> Bool {
        let n = frames
        guard n > 0 else { return true }
        outLeft.initialize(repeating: 0, count: n)
        outRight.initialize(repeating: 0, count: n)
        let timeline = doc.timeline(frames: n, sampleRate: sampleRate)
        let timed = !timeline.isIdentity
        let ctl = controls(doc: doc, frames: n, sampleRate: sampleRate)
        let H = controlHop
        @inline(__always) func at(_ v: [Float], _ s: Double) -> Float {
            let x = s / Double(H)
            let i = min(max(Int(x), 0), v.count - 1)
            let j = min(i + 1, v.count - 1)
            let f = Float(min(max(x - Double(i), 0), 1))
            return v[i] + (v[j] - v[i]) * f
        }
        // Where the output must be re-synthesised: an edited sound, or moved timing.
        let outHops = n / H + 2
        var wet = [Float](repeating: 0, count: outHops)
        for h in 0..<outHops {
            let t = Double(h * H)
            let s = timeline.source(atTarget: t)
            var w = at(ctl.active, s)
            if timed && abs(s - t) > 0.5 { w = 1 }
            if timed, h > 0 {
                let ds = s - timeline.source(atTarget: t - Double(H))
                if abs(ds - Double(H)) > 0.01 { w = 1 }
            }
            wet[h] = w
        }
        let r = max(1, Int(0.005 * sampleRate) / H)
        let need = dilate(wet.map { $0 > 0.001 ? 1 : 0 }, radius: 4 * r)
        wet = boxSmooth(dilate(wet, radius: r), radius: r)

        // PSOLA into the wet buffers (only where needed).
        var wl = [Float](repeating: 0, count: n), wr = [Float](repeating: 0, count: n)
        var norm = [Float](repeating: 0, count: n)
        let marks = analysis.marks
        let unvoiced = max(16, Int(0.006 * sampleRate))
        @inline(__always) func sample(_ p: UnsafePointer<Float>, _ x: Double) -> Float {
            let i = Int(x.rounded(.down))
            guard i >= 0, i + 1 < frames else { return i >= 0 && i < frames ? p[i] : 0 }
            let f = Float(x - Double(i))
            return p[i] + (p[i + 1] - p[i]) * f
        }
        if !marks.isEmpty && need.contains(where: { $0 > 0 }) {
            // The output grain centre, in fractional frames: the spacing between grains is the
            // exact period over the ratio, so a pitch edit lands on the cent (whole-frame spacing
            // would move it in steps of 1/period, about 9 cents at 220 Hz).
            var place = 0.0
            var mi = 0
            var steps = 0
            while place < Double(n) {
                let to = Int(place)
                let hop = min(outHops - 1, to / H)
                if need[hop] == 0 { place = Double((hop + 1) * H); continue }
                let s = timeline.source(atTarget: place)
                while mi + 1 < marks.count && Double(marks[mi + 1].position) <= s { mi += 1 }
                var m = marks[mi]
                if mi + 1 < marks.count && abs(Double(marks[mi + 1].position) - s) < abs(Double(m.position) - s) { m = marks[mi + 1] }
                let semis = at(ctl.semis, s)
                let phi = Double(powf(2, at(ctl.formant, s) / 12))
                let center: Double, srcHalf: Int, step: Double
                if m.voiced && abs(Double(m.position) - s) <= Double(m.period) {
                    let ratio = Double(powf(2, semis / 12))
                    center = Double(m.position); srcHalf = m.period
                    step = max(1, Double(m.period) / ratio)
                } else {
                    center = s; srcHalf = unvoiced; step = Double(unvoiced)
                }
                // The grain in the output: two source periods read at `phi` (formant). Lowered
                // notes leave thin gaps between grains (as TD-PSOLA does); the level match below
                // makes up their loudness.
                let half = max(Int((Double(srcHalf) / phi).rounded()), 8)
                // A Hann window round the fractional centre; source frames per output frame
                // inside the grain: the formant shift alone.
                let width = Double.pi / Double(half + 1)
                for dst in (Int(place.rounded(.up)) - half)...(Int(place) + half) {
                    guard dst >= 0, dst < n else { continue }
                    let k = Double(dst) - place
                    let src = center + k * phi
                    guard src >= 0, src < Double(frames - 1) else { continue }
                    let g = Float(0.5 + 0.5 * cos(k * width))
                    wl[dst] += sample(left, src) * g
                    wr[dst] += sample(right, src) * g
                    norm[dst] += g
                }
                place += step
                steps += 1
                if steps % 4096 == 0 {
                    if cancelled() { return false }
                    progress(0.9 * place / Double(n))
                }
            }
        }
        if cancelled() { return false }
        // Level match: the re-synthesis keeps the loudness of what it was made from. Grains
        // regrouped at a new spacing sample the voice's spectrum between its old harmonics, so
        // a shifted note can come out a few dB quieter or louder; each 23 ms is matched to the
        // audio it came from (at most ±8 dB, smoothed over 70 ms).
        let lw = 1024
        let lCount = n / lw + 1
        var match = [Float](repeating: 1, count: lCount)
        for b in 0..<lCount {
            let a0 = b * lw, a1 = min(n, a0 + lw)
            guard a1 > a0, need[min(outHops - 1, a0 / H)] > 0 || need[min(outHops - 1, (a1 - 1) / H)] > 0 else { continue }
            var we: Float = 0, de: Float = 0
            var i = a0
            while i < a1 {
                if norm[i] > 1e-3 {
                    let g = 1 / max(norm[i], 0.5)
                    let wl1 = wl[i] * g, wr1 = wr[i] * g
                    we += wl1 * wl1 + wr1 * wr1
                }
                let s = timed ? timeline.source(atTarget: Double(i)) : Double(i)
                let dl = sample(left, s), dr = sample(right, s)
                de += dl * dl + dr * dr
                i += 2
            }
            if we > 1e-9 && de > 1e-9 { match[b] = min(max(sqrtf(de / we), 0.4), 2.5) }
        }
        match = boxSmooth(match, radius: 1)
        if cancelled() { return false }
        // Mix: the re-synthesis where edited, the untouched original elsewhere; then each note's level.
        for i in 0..<n {
            let x = Double(i) / Double(H)
            let h = min(Int(x), outHops - 1)
            let h2 = min(h + 1, outHops - 1)
            let f = Float(x - Double(h))
            let ww = wet[h] + (wet[h2] - wet[h]) * f
            let s = timed ? timeline.source(atTarget: Double(i)) : Double(i)
            var l: Float = 0, rr: Float = 0
            if ww < 0.999 {
                let dl = timed ? sample(left, s) : left[i]
                let dr = timed ? sample(right, s) : right[i]
                l = dl * (1 - ww); rr = dr * (1 - ww)
            }
            if ww > 0.001 && norm[i] > 1e-3 {
                let xb = Double(i) / Double(lw) - 0.5
                let b0 = min(max(Int(xb.rounded(.down)), 0), lCount - 1), b1 = min(b0 + 1, lCount - 1)
                let fb = Float(min(max(xb - Double(b0), 0), 1))
                let g = (match[b0] + (match[b1] - match[b0]) * fb) / max(norm[i], 0.5)
                l += wl[i] * g * ww; rr += wr[i] * g * ww
            }
            let gdb = at(ctl.gain, s)
            let g = gdb == 0 ? 1 : powf(10, gdb / 20)
            outLeft[i] = l * g
            outRight[i] = rr * g
        }
        progress(1)
        return true
    }
}
