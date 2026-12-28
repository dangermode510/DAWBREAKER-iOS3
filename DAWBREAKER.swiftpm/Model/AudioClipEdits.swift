// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Audio clip menu: the pure rules
//
// The audio clip menu (UI/TracksMenus.swift › AudioClipMenuItems, the same in the Tracks area and
// the audio editor) works on every audio clip alike: recorded, imported from Files or dragged in
// from the Library. These are its rules, kept free of the app's types so tools/clipmenu/check.sh
// can run them on Linux (R CLIP MENU):
//
//   Trim to Cycle   the clip keeps only the part inside the cycle locators
//   Reverse         the samples backwards; the region shows the same span, mirrored
//   Transpose       pitch moved by semitones, length kept (stretch, then resample)
//   Gain / Fades    the menu's steps and how they clamp
//   Export Clip /   the region as it plays: its span (looped regions wrap), gain and fades,
//   Add to Library  written as a stereo file
//
// Session's side (undo, files, background work) is Model/Session+AudioClipMenu.swift.

enum AudioClipEdits {

    // MARK: Trim to Cycle

    /// The region trimmed to `start…end` (the cycle), or nil when it lies outside. The start
    /// edge moves the content offset with it (the audio stays where it was); fades are kept
    /// inside the new length.
    static func trimmed(_ r: Region, toStart start: Double, end: Double) -> Region? {
        let lo = max(r.startBeats, start), hi = min(r.endBeats, end)
        guard hi - lo >= Region.minimumPieceBeats else { return nil }
        var x = r
        let d = lo - r.startBeats
        x.startBeats = lo
        if x.kind == .midi, x.looped, x.loopLengthBeats > 0 {
            x.offsetBeats = r.offsetBeats + d.truncatingRemainder(dividingBy: x.loopLengthBeats)
        } else {
            x.advanceContentOffset(by: d)
            if !x.looped { x.offsetBeats = max(0, x.offsetBeats) }
        }
        x.lengthBeats = hi - lo
        x.fadeInBeats = min(x.fadeInBeats, x.lengthBeats)
        x.fadeOutBeats = min(x.fadeOutBeats, x.lengthBeats - x.fadeInBeats)
        return x
    }

    // MARK: Reverse

    /// The samples back to front, in place.
    static func reverse(_ s: inout [Float]) { s.reverse() }

    /// Where a region starts inside the reversed file so it covers the same audio, mirrored:
    /// the part that ended the span now begins it. `contentBeats` is the whole file in the
    /// region's beats.
    static func reversedOffset(_ r: Region, contentBeats: Double) -> Double {
        if r.kind == .audio, r.looped {
            let anchor = contentBeats - r.audioLoopAnchor - r.audioLoopPeriod
            let endPhase = r.audioSourceBeat(local: r.lengthBeats) - r.audioLoopAnchor
            let phase = (r.audioLoopPeriod - endPhase).truncatingRemainder(dividingBy: r.audioLoopPeriod)
            return anchor + phase
        }
        let span = r.lengthBeats
        return max(0, contentBeats - r.offsetBeats - min(span, contentBeats))
    }

    /// The reversed copy's name: "Loop REV"; a clip already marked REV loses the mark.
    static func reversedName(_ name: String) -> String {
        name.hasSuffix(" REV") ? String(name.dropLast(4)) : "\(name) REV"
    }

    /// Slice markers (seconds) of the reversed file.
    static func reversedMarks(_ marks: [Double]?, seconds: Double) -> [Double]? {
        marks.map { $0.map { max(0, seconds - $0) }.sorted() }
    }

    // MARK: Transpose

    /// The menu's steps, high to low.
    static let transposeSteps = [12, 7, 5, 2, 1, -1, -2, -5, -7, -12]

    static func transposeLabel(_ semitones: Int) -> String {
        let s = semitones > 0 ? "+\(semitones)" : "\(semitones)"
        switch abs(semitones) {
        case 12: return "\(s) (Octave \(semitones > 0 ? "Up" : "Down"))"
        case 1: return "\(s) Semitone"
        default: return "\(s) Semitones"
        }
    }

    /// The transposed clip's name: "Loop +2"; a clip already moved keeps one tag ("Loop +2" +3 → "Loop +5").
    static func transposedName(_ name: String, by semitones: Int) -> String {
        var base = name, total = semitones
        if let r = name.range(of: #" [+-]\d+$"#, options: .regularExpression), let n = Int(name[r].dropFirst()) {
            base = String(name[..<r.lowerBound]); total += n
        }
        return total == 0 ? base : "\(base) \(total > 0 ? "+" : "")\(total)"
    }

    /// A detected key moved by `semitones` (its scale and mode kept).
    static func transposed(_ key: MusicalKey, by semitones: Int) -> MusicalKey {
        var k = key
        k.root = ((key.root + semitones) % 12 + 12) % 12
        return k
    }

    /// The samples with their pitch moved `semitones`, the same length (within a frame): the
    /// stretch engine lengthens by the pitch factor with the pitch kept, then a resample brings
    /// the length back and moves the pitch. Pass `sampleRate` of the samples.
    static func pitchShifted(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames n: Int, sampleRate: Double,
                             ratio: Double = 1, semitones: Int, progress: ((Double) -> Void)? = nil) -> (left: [Float], right: [Float]) {
        let r = min(max(ratio, 0.25), 4)
        let pitch = pow(2, Double(semitones) / 12)
        let marks = TransientDetector.detect(left: left, right: right, frames: n, sampleRate: sampleRate)
        let mode = StretchEngine.classify(left: left, right: right, frames: n, sampleRate: sampleRate, transients: marks)
        progress?(0.1)
        // 1. Stretch (pitch kept) to ratio × pitch factor the length.
        let stretch = StretchTimeline.uniform(sourceLength: n, factor: pitch / r)
        let m = stretch.targetLength
        var aL = [Float](repeating: 0, count: m), aR = [Float](repeating: 0, count: m)
        _ = aL.withUnsafeMutableBufferPointer { l in aR.withUnsafeMutableBufferPointer { rr in
            StretchEngine.render(left: left, right: right, frames: n, sampleRate: sampleRate, timeline: stretch, mode: mode,
                                 transients: marks, outLeft: l.baseAddress!, outRight: rr.baseAddress!,
                                 progress: { progress?(0.1 + 0.75 * $0) })
        } }
        guard semitones != 0 else { progress?(1); return (aL, aR) }
        // 2. Resample by the pitch factor: the key moves, the length comes back.
        let speed = StretchTimeline.uniform(sourceLength: m, factor: 1 / pitch)
        let k = speed.targetLength
        var bL = [Float](repeating: 0, count: k), bR = [Float](repeating: 0, count: k)
        _ = aL.withUnsafeBufferPointer { l in aR.withUnsafeBufferPointer { rr in
            bL.withUnsafeMutableBufferPointer { ol in bR.withUnsafeMutableBufferPointer { or in
                StretchEngine.render(left: l.baseAddress!, right: rr.baseAddress!, frames: m, sampleRate: sampleRate, timeline: speed,
                                     mode: .varispeed, transients: [], outLeft: ol.baseAddress!, outRight: or.baseAddress!)
            } }
        } }
        progress?(1)
        return (bL, bR)
    }

    // MARK: Gain and fades

    /// Gain › steps (dB added to the clip's gain), and the range a clip's gain stays in.
    static let gainSteps: [Double] = [6, 3, 1, -1, -3, -6]
    static let gainRange: ClosedRange<Double> = -48...24   // = ClipGain.range (tools/clipgain/check.sh)

    static func gain(_ current: Double, adding step: Double) -> Double {
        min(max(((current + step) * 10).rounded() / 10, gainRange.lowerBound), gainRange.upperBound)
    }

    struct FadeChoice: Hashable { let name: String; let beats: Double }   // beats < 0: one bar

    /// Fade In › / Fade Out › lengths.
    static let fadeChoices = [FadeChoice(name: "None", beats: 0), FadeChoice(name: "1/16 Note", beats: 0.25),
                              FadeChoice(name: "1/8 Note", beats: 0.5), FadeChoice(name: "1 Beat", beats: 1),
                              FadeChoice(name: "2 Beats", beats: 2), FadeChoice(name: "1 Bar", beats: -1)]

    static func fadeBeats(_ c: FadeChoice, beatsPerBar: Double) -> Double { c.beats < 0 ? beatsPerBar : c.beats }

    /// A fade length that fits: never past the region, never over the other fade.
    static func clampedFade(_ beats: Double, length: Double, otherFade: Double) -> Double {
        min(max(0, beats), max(0, length - otherFade))
    }

    // MARK: Export Clip / Add to Library

    /// The region as it plays, before the track's plug-ins: `count` frames from `offset` in the
    /// source (a looped region repeats `loopFrames`), times the gain, with the same equal-power
    /// (sine) fades in and out the engine plays (RegionPlay.fadeGain), crossfades included.
    /// Frames past the end of an unlooped source are silence.
    static func rendered(left: UnsafePointer<Float>, right: UnsafePointer<Float>, frames: Int, offset: Int, count: Int,
                         loopFrames: Int?, gainDecibels: Double, fadeIn: Int, fadeOut: Int, loopAnchor: Int? = nil) -> (left: [Float], right: [Float]) {
        let n = max(0, count)
        var l = [Float](repeating: 0, count: n), r = [Float](repeating: 0, count: n)
        guard frames > 0, n > 0 else { return (l, r) }
        let g = Float(pow(10, gainDecibels / 20))
        let window = AudioLoopWindow(offset: Int64(offset), anchor: Int64(loopAnchor ?? offset),
                                     period: loopFrames.map { Int64(max(1, $0)) }, frames: Int64(frames))
        var start = 0
        while start < n {
            let run = window.run(at: Int64(start), remaining: Int64(n - start))
            let end = start + Int(run.count)
            if let source = run.source {
                for k in start..<end {
                    let i = Int(source) + k - start
                    var a = g
                    if fadeIn > 0, k < fadeIn { a *= sinf(Float(k) / Float(fadeIn) * .pi / 2) }
                    if fadeOut > 0, k >= n - fadeOut { a *= sinf(Float(n - k) / Float(fadeOut) * .pi / 2) }
                    l[k] = left[i] * a
                    r[k] = right[i] * a
                }
            }
            start = end
        }
        return (l, r)
    }

    /// A file name for an exported clip: its name with characters Files can't hold taken out,
    /// the tempo appended for a loop ("Drum Loop 96 BPM") so the Library's Loops page reads it.
    static func fileName(for name: String, tempo: Double?) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        var base = name.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Clip" }
        if let t = tempo, t > 0, base.range(of: #"\d{2,3}\s*-?\s*bpm"#, options: [.regularExpression, .caseInsensitive]) == nil {
            base += " \(Int(t.rounded())) BPM"
        }
        return base + ".wav"
    }

    /// Add to Library: a clip that follows the tempo or knows its tempo, and runs a bar or more,
    /// is a loop; anything else is a sample.
    static func isLoop(followsTempo: Bool, tempo: Double?, lengthBeats: Double, beatsPerBar: Double) -> Bool {
        (followsTempo || (tempo ?? 0) > 0) && lengthBeats >= beatsPerBar - 1e-6
    }
}
