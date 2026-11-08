// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: TUNE's note editor (detection, the edits, the render)
//
// A synthetic voice (a buzzy tone through two formant resonances) sings known notes: detection
// must find them on the right pitches, a held note with a loudness dip between two syllables
// must come out as two notes, and vibrato must never cut a note. The render must leave an
// unedited clip untouched, move a note's pitch to exactly the asked interval, flatten vibrato,
// move the formants without moving the pitch, change a note's level and move a note in time
// while the clip keeps its length. The edit maths (split, join, snap, correct, quantize, the
// time map) are checked on their own. Pure Foundation: tools/notetune/check.sh runs these lines
// on Linux, and the app's self-test runs them too.

enum NoteTuneSelfTest {
    static let rate = 44100.0

    /// One sung note: `hz` from `start` for `length` s, with vibrato (`vibHz`, `vibCents`) and a
    /// level envelope (10 ms attack and release).
    struct Sung { var start: Double; var length: Double; var hz: Double; var vibHz = 0.0; var vibCents = 0.0; var amp = 0.3 }

    /// A buzzy source (16 harmonics) through formant peaks at 700 and 1200 Hz (an "ah").
    static func voice(_ notes: [Sung], seconds: Double, dips: [Double] = []) -> [Float] {
        let n = Int(seconds * rate)
        var x = [Float](repeating: 0, count: n)
        for s in notes {
            var phase = 0.0
            let a = Int(s.start * rate), b = min(n, Int((s.start + s.length) * rate))
            guard b > a else { continue }
            for i in a..<b {
                let t = Double(i - a) / rate
                let f = s.hz * pow(2, s.vibCents / 1200 * sin(2 * .pi * s.vibHz * t))
                phase += 2 * .pi * f / rate
                var v = 0.0
                for h in 1...16 {
                    let fh = f * Double(h)
                    let g = 1 / (1 + pow((fh - 700) / 150, 2)) + 0.6 / (1 + pow((fh - 1200) / 200, 2)) + 0.05
                    v += g * cos(Double(h) * phase) / Double(h).squareRoot()   // glottal-pulse-like: harmonics line up once a period
                }
                let env = min(1, t / 0.01, (s.length - t) / 0.01)
                var dip = 1.0
                for d in dips { let k = abs(Double(i) / rate - d); if k < 0.04 { dip = min(dip, 0.08 + 0.92 * k / 0.04) } }
                x[i] += Float(s.amp * v * env * dip * 0.25)
            }
        }
        return x
    }

    /// Fundamental (Hz) of `x[from ..< to]` by autocorrelation (parabolic peak), between 70 and 900 Hz.
    static func pitch(_ x: [Float], from: Int, to: Int) -> Double {
        let w = min(to - from, 4096)
        guard w > 400 else { return 0 }
        let start = from + (to - from - w) / 2
        let minLag = Int(rate / 900), maxLag = min(Int(rate / 70), w / 2)
        var r = [Double](repeating: 0, count: maxLag + 2)
        var r0 = 0.0
        for i in 0..<(w - maxLag - 1) { r0 += Double(x[start + i] * x[start + i]) }
        for l in max(1, minLag - 1)...(maxLag + 1) {
            var s = 0.0
            for i in 0..<(w - maxLag - 1) { s += Double(x[start + i] * x[start + i + l]) }
            r[l] = s
        }
        // First strong peak (avoid octave errors): the first lag over 85 % of the best.
        var best = -Double.greatestFiniteMagnitude
        for l in minLag...maxLag where r[l] > best { best = r[l] }
        var lag = minLag
        for l in (minLag + 1)..<maxLag where r[l] > 0.85 * best && r[l] >= r[l - 1] && r[l] >= r[l + 1] { lag = l; break }
        let a = r[lag - 1], b = r[lag], c = r[lag + 1]
        let den = a - 2 * b + c
        let shift = abs(den) > 1e-12 ? 0.5 * (a - c) / den : 0
        _ = r0
        return rate / (Double(lag) + shift)
    }

    static func rms(_ x: [Float], from: Int, to: Int) -> Double {
        guard to > from else { return 0 }
        var s = 0.0
        for i in from..<to { s += Double(x[i] * x[i]) }
        return (s / Double(to - from)).squareRoot()
    }

    /// Spectral centroid (Hz) of `x[from ..< from + 4096]`, by a plain DFT up to 4 kHz.
    static func centroid(_ x: [Float], from: Int) -> Double {
        let w = 4096
        var num = 0.0, den = 0.0
        var k = 1
        while Double(k) * rate / Double(w) < 4000 {
            var re = 0.0, im = 0.0
            for i in 0..<w {
                let win = 0.5 - 0.5 * cos(2 * .pi * Double(i) / Double(w))
                let v = Double(x[from + i]) * win
                let ph = 2 * .pi * Double(k) * Double(i) / Double(w)
                re += v * cos(ph); im -= v * sin(ph)
            }
            let m = (re * re + im * im).squareRoot()
            num += m * Double(k) * rate / Double(w); den += m
            k += 2
        }
        return den > 0 ? num / den : 0
    }

    /// Renders `x` (mono → both channels) with `doc`; returns the left channel.
    static func render(_ x: [Float], _ doc: NoteTuneDoc, _ a: NoteTuneDSP.Analysis) -> [Float] {
        let n = x.count
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let ol = UnsafeMutablePointer<Float>.allocate(capacity: n), or = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate(); ol.deallocate(); or.deallocate() }
        l.update(from: x, count: n); r.update(from: x, count: n)
        _ = NoteTuneDSP.render(left: l, right: r, frames: n, sampleRate: rate, doc: doc, analysis: a, outLeft: ol, outRight: or)
        return Array(UnsafeBufferPointer(start: ol, count: n))
    }

    static func detect(_ x: [Float]) -> (NoteTuneDoc, NoteTuneDSP.Analysis)? {
        let n = x.count
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n), r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        l.update(from: x, count: n); r.update(from: x, count: n)
        return NoteTuneDSP.detect(left: l, right: r, frames: n, sampleRate: rate)
    }

    static func midi(_ hz: Double) -> Double { 69 + 12 * log2(hz / 440) }

    static func run(_ check: (Bool, String) -> Void) {
        // A3, B3 (legato), then C4 with a wide vibrato after a rest.
        let sung = [Sung(start: 0.10, length: 0.45, hz: 220), Sung(start: 0.55, length: 0.45, hz: 246.94),
                    Sung(start: 1.20, length: 0.70, hz: 261.63, vibHz: 5.5, vibCents: 60)]
        let x = voice(sung, seconds: 2.1)
        guard let (doc, analysis) = detect(x) else { check(false, "R NOTE TUNE: detection must run"); return }
        let found = doc.notes.map { $0.pitch }
        check(doc.notes.count == 3, "R NOTE TUNE DETECT: three sung notes must be three notes (found \(doc.notes.count): \(found.map { String(format: "%.2f", $0) }))")
        if doc.notes.count == 3 {
            check(abs(found[0] - 57) < 0.15 && abs(found[1] - 59) < 0.15 && abs(found[2] - 60) < 0.15,
                  "R NOTE TUNE DETECT: notes must sit on A3 B3 C4 (found \(found))")
            check(abs(doc.notes[0].start - 0.10) < 0.04 && abs(doc.notes[1].start - 0.55) < 0.05 && abs(doc.notes[2].start - 1.20) < 0.04,
                  "R NOTE TUNE DETECT: notes must start where they were sung (\(doc.notes.map(\.start)))")
            check(abs(doc.notes[2].end - 1.90) < 0.05, "R NOTE TUNE DETECT: the vibrato note must not be cut (ends \(doc.notes[2].end))")
            check(doc.notes.allSatisfy { !$0.isEdited }, "R NOTE TUNE DETECT: detected notes carry no edits")
        }

        // Two syllables on one pitch: the loudness dip cuts them.
        let held = voice([Sung(start: 0.1, length: 0.9, hz: 196)], seconds: 1.1, dips: [0.55])
        if let (d2, _) = detect(held) {
            check(d2.notes.count == 2, "R NOTE TUNE DETECT: a held pitch with a dip between syllables must be two notes (found \(d2.notes.count))")
        } else { check(false, "R NOTE TUNE DETECT: held note detection must run") }

        // Unedited: the clip comes back untouched.
        let same = render(x, doc, analysis)
        var maxDiff: Float = 0
        for i in x.indices { maxDiff = max(maxDiff, abs(same[i] - x[i])) }
        check(maxDiff < 1e-6, "R NOTE TUNE RENDER: unedited notes must play the original samples (max diff \(maxDiff))")
        check(!doc.audible, "R NOTE TUNE RENDER: an unedited clip is not rendered at all")

        guard doc.notes.count == 3 else { return }
        let i0 = Int(0.2 * rate), i1 = Int(0.45 * rate)
        let j0 = Int(0.65 * rate), j1 = Int(0.95 * rate)

        // Pitch: +2 semitones on the first note only.
        var up = doc
        up.update([doc.notes[0].id]) { $0.pitchShift = 2 }
        check(up.audible, "R NOTE TUNE RENDER: an edited clip must be rendered")
        let y = render(x, up, analysis)
        let f0 = pitch(y, from: i0, to: i1), f1 = pitch(y, from: j0, to: j1)
        check(abs(midi(f0) - 59) < 0.12, "R NOTE TUNE PITCH: A3 + 2 semitones must sound B3 (got \(String(format: "%.1f", f0)) Hz)")
        check(abs(midi(f1) - 59) < 0.12, "R NOTE TUNE PITCH: the next note must keep its pitch (got \(String(format: "%.1f", f1)) Hz)")
        check(abs(rms(y, from: i0, to: i1) / rms(x, from: i0, to: i1) - 1) < 0.25, "R NOTE TUNE PITCH: the shifted note must keep its level (\(rms(y, from: i0, to: i1) / rms(x, from: i0, to: i1)))")
        var tail: Float = 0
        for i in Int(1.1 * rate)..<Int(1.18 * rate) { tail = max(tail, abs(y[i] - x[i])) }
        check(tail < 1e-6, "R NOTE TUNE PITCH: audio away from the edited note must stay bit-exact")
        // A semitone down an octave leaves no gaps (grains wider than the step).
        var down = doc
        down.update([doc.notes[0].id]) { $0.pitchShift = -12 }
        let yd = render(x, down, analysis)
        let fd = pitch(yd, from: i0, to: i1)
        check(abs(midi(fd) - 45) < 0.2, "R NOTE TUNE PITCH: an octave down must sound A2 (got \(String(format: "%.1f", fd)) Hz)")
        check(rms(yd, from: i0, to: i1) > 0.5 * rms(x, from: i0, to: i1), "R NOTE TUNE PITCH: an octave down must not thin out")

        // Vibrato off: the wobble goes, the centre stays.
        var flat = doc
        flat.update([doc.notes[2].id]) { $0.vibrato = 0; $0.drift = 0 }
        let z = render(x, flat, analysis)
        func wobble(_ s: [Float]) -> Double {
            var ps: [Double] = []
            var k = Int(1.3 * rate)
            while k + 2048 < Int(1.8 * rate) { ps.append(midi(pitch(s, from: k, to: k + 2048))); k += 600 }
            let m = ps.reduce(0, +) / Double(ps.count)
            return (ps.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(ps.count)).squareRoot()
        }
        let wBefore = wobble(x), wAfter = wobble(z)
        check(wAfter < wBefore * 0.45, "R NOTE TUNE VIBRATO: vibrato 0 must flatten the wobble (\(String(format: "%.3f", wBefore)) → \(String(format: "%.3f", wAfter)) st)")
        let zc = midi(pitch(z, from: Int(1.3 * rate), to: Int(1.8 * rate)))
        check(abs(zc - 60) < 0.2, "R NOTE TUNE VIBRATO: the flattened note must stay on C4 (got \(zc))")
        var deep = doc
        deep.update([doc.notes[2].id]) { $0.vibrato = 2 }
        check(wobble(render(x, deep, analysis)) > wBefore * 1.4, "R NOTE TUNE VIBRATO: vibrato 2 must deepen the wobble")

        // Formant +4 semitones: brighter, same pitch.
        var bright = doc
        bright.update([doc.notes[0].id]) { $0.formant = 4 }
        let b = render(x, bright, analysis)
        let fb = pitch(b, from: i0, to: i1)
        check(abs(midi(fb) - 57) < 0.15, "R NOTE TUNE FORMANT: moving the formants must not move the pitch (got \(String(format: "%.1f", fb)) Hz)")
        let c0 = centroid(x, from: i0), c1 = centroid(b, from: i0)
        check(c1 > c0 * 1.12, "R NOTE TUNE FORMANT: +4 must brighten the voice (centroid \(Int(c0)) → \(Int(c1)) Hz)")

        // Level: −6 dB on the second note.
        var quiet = doc
        quiet.update([doc.notes[1].id]) { $0.gain = -6 }
        let q = render(x, quiet, analysis)
        let ratio = rms(q, from: j0, to: j1) / rms(x, from: j0, to: j1)
        check(abs(ratio - 0.501) < 0.03, "R NOTE TUNE LEVEL: −6 dB must halve the note (ratio \(ratio))")

        // Time: the vibrato note 0.1 s later; the clip keeps its length, the note's onset moves.
        var late = doc
        late.update([doc.notes[2].id]) { $0.move = 0.1 }
        let tl = late.timeline(frames: x.count, sampleRate: rate)
        check(tl.targetLength == x.count, "R NOTE TUNE TIME: moving a note keeps the clip's length")
        let m = render(x, late, analysis)
        check(rms(m, from: Int(1.22 * rate), to: Int(1.28 * rate)) < 0.2 * rms(x, from: Int(1.22 * rate), to: Int(1.28 * rate)),
              "R NOTE TUNE TIME: the moved note must no longer sound where it was")
        check(rms(m, from: Int(1.32 * rate), to: Int(1.6 * rate)) > 0.6 * rms(x, from: Int(1.32 * rate), to: Int(1.6 * rate)),
              "R NOTE TUNE TIME: the moved note must sound 0.1 s later")
        let movedHz = pitch(m, from: Int(1.4 * rate), to: Int(1.8 * rate)), wasHz = pitch(x, from: Int(1.3 * rate), to: Int(1.7 * rate))
        check(abs(midi(movedHz) - midi(wasHz)) < 0.1, "R NOTE TUNE TIME: a moved note keeps its pitch (\(movedHz) Hz, was \(wasHz) Hz)")
        // Length: the first note twice as long pushes into the second (legato neighbours share the edge).
        var long = doc
        long.update([doc.notes[0].id]) { $0.stretch = 1.5 }
        let anchors = long.timeAnchors(frames: x.count, sampleRate: rate)
        check(zip(anchors, anchors.dropFirst()).allSatisfy { $1.source > $0.source && $1.target > $0.target },
              "R NOTE TUNE TIME: the time map must always rise")
        let lr = render(x, long, analysis)
        check(abs(midi(pitch(lr, from: Int(0.58 * rate), to: Int(0.7 * rate))) - 57) < 0.25,
              "R NOTE TUNE LENGTH: the lengthened note must still sound past its old end")

        // The edit maths.
        var e = doc
        let first = e.notes[0]
        let half = e.split(first.id, at: first.start + first.duration / 2)
        check(half != nil && e.notes.count == 4 && abs(e.notes[0].end - e.notes[1].start) < 1e-9,
              "R NOTE TUNE SPLIT: a split makes two touching notes")
        check(abs(e.notes[0].pitch - 57) < 0.15 && abs(e.notes[1].pitch - 57) < 0.15, "R NOTE TUNE SPLIT: both halves keep the pitch")
        let joined = e.join([e.notes[0].id, e.notes[1].id])
        check(joined != nil && e.notes.count == 3 && abs(e.notes[0].end - first.end) < 1e-9
              && abs(e.notes[0].cents.count - first.cents.count) <= 1, "R NOTE TUNE JOIN: joining the halves gives the note back")
        var sharp = doc
        sharp.update([doc.notes[1].id]) { $0.pitchShift = 0.4 }
        sharp.snapPitch([doc.notes[1].id])
        check(abs(sharp.notes[1].targetPitch - 59) < 1e-9, "R NOTE TUNE SNAP: snap puts the note on the nearest semitone")
        let cMajor: UInt16 = 0b1010_1011_0101   // C D E F G A B
        sharp.update([doc.notes[1].id]) { $0.pitchShift = -1 }  // A#3: not in C major
        sharp.snapPitch([doc.notes[1].id], mask: cMajor)
        check([57.0, 59.0].contains(sharp.notes[1].targetPitch.rounded()) && abs(sharp.notes[1].targetPitch - sharp.notes[1].targetPitch.rounded()) < 1e-9,
              "R NOTE TUNE SNAP: in C major A#3 snaps to A3 or B3 (got \(sharp.notes[1].targetPitch))")
        var off = doc
        off.notes[0].pitch = 57.3
        off.correct([off.notes[0].id], centre: 0.5, straighten: 1)
        check(abs(off.notes[0].pitchShift + 0.15) < 1e-9 && off.notes[0].drift == 0,
              "R NOTE TUNE CORRECT: 50 % correction goes half way, full straighten zeroes the drift")
        var qz = doc
        qz.quantize([qz.notes[1].id], strength: 1, grid: { ($0 / 0.25).rounded() * 0.25 })
        check(abs(qz.notes[1].targetStart - 0.5) < 0.0001 || abs(qz.notes[1].targetStart - 0.75) < 0.0001,
              "R NOTE TUNE QUANTIZE: the note's start lands on the grid (\(qz.notes[1].targetStart))")
        var clamp = doc
        clamp.update([doc.notes[0].id]) { $0.pitchShift = 99; $0.stretch = 0; $0.formant = -40 }
        check(clamp.notes[0].pitchShift == 24 && clamp.notes[0].stretch == 0.25 && clamp.notes[0].formant == -12,
              "R NOTE TUNE RANGES: edits stay inside their ranges")
        var reset = up
        reset.reset([doc.notes[0].id])
        check(!reset.hasEdits, "R NOTE TUNE RESET: reset takes every edit off")
        var ab = up
        ab.bypass = true
        check(!ab.audible && ab.hasEdits, "R NOTE TUNE A/B: bypass plays the original and keeps the edits")
        if let data = try? JSONEncoder().encode(up), let back = try? JSONDecoder().decode(NoteTuneDoc.self, from: data) {
            check(back == up, "R NOTE TUNE SAVE: the notes and edits round-trip through the project file")
        } else { check(false, "R NOTE TUNE SAVE: the notes must encode") }
        let line = doc.notes[2].editedLine(hop: doc.hop).compactMap { $0 }
        check(!line.isEmpty && abs(line.reduce(0, +) / Double(line.count) - 60) < 0.2, "R NOTE TUNE LINE: the drawn pitch line follows the note")
        check(NoteTuneDoc.name(60) == "C4" && NoteTuneDoc.name(69) == "A4", "R NOTE TUNE NAMES: C4 is 60")
    }
}
