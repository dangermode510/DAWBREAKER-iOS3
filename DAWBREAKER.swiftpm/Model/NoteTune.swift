// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TUNE's note editor: a recording's notes and the hand edits made to them
//
// TUNE's NOTES page (Editors/TuneNoteEditorView.swift) shows the audio on the track it sits on
// as notes on a piano roll. Detection (Engine/NoteTuneDSP.swift) finds every note the voice or
// instrument sang or played (one at a time: vocals, leads, bass, horns): where it starts and
// ends, the pitch it centres on and the pitch line it actually followed (scoops, drift and
// vibrato included). Each note then carries its own edits:
//
//   pitch    semitones added to the note (the whole pitch line moves with it)
//   drift    how much of the slow wander round the centre is kept (1 as sung, 0 dead straight)
//   vibrato  how deep the fast wobble is (1 as sung, 0 none, 2 twice as deep)
//   formant  the voice's character moved up or down without moving the pitch (semitones)
//   level    the note's own gain (dB)
//   move     the note slid earlier or later (seconds of the file)
//   length   the note made longer or shorter (a factor; its neighbours give or take the time)
//
// The edits belong to the recording (the AudioClip), so every region playing that file plays
// them. The engine renders the clip with them (Engine/NoteTuneCache.swift) in the background and
// plays the result like any other clip; an unedited clip plays untouched. Pure (Foundation
// only): tools/notetune/check.sh runs it on Linux with the detector and the renderer.

/// One detected note and its edits. Times are seconds of the file.
struct TunedNote: Codable, Equatable, Hashable, Identifiable {
    var id: UUID = UUID()
    /// Where the note is in the file (seconds).
    var start: Double
    var end: Double
    /// The pitch the note centres on (MIDI note number, with cents as the fraction).
    var pitch: Double
    /// The pitch line as performed, one value every `NoteTuneDoc.hop` from `start`: MIDI × 100
    /// (cents). 0 = no pitch there (a consonant, a breath).
    var cents: [Int16]
    /// The note's loudest moment (dBFS), for drawing.
    var level: Float = -12

    // Edits (all neutral as detected)
    var pitchShift: Double = 0
    var drift: Double = 1
    var vibrato: Double = 1
    var formant: Double = 0
    var gain: Double = 0
    var move: Double = 0
    var stretch: Double = 1

    static let driftRange = 0.0...1.5
    static let vibratoRange = 0.0...2.0
    static let formantRange = -12.0...12.0
    static let gainRange = -30.0...12.0
    static let stretchRange = 0.25...4.0
    static let shiftRange = -24.0...24.0
    /// Shortest note a split or a length edit leaves.
    static let minimumSeconds = 0.03

    var duration: Double { end - start }
    var targetStart: Double { start + move }
    var targetEnd: Double { targetStart + duration * stretch }
    var targetPitch: Double { pitch + pitchShift }

    /// Anything changes the sound (pitch, drift, vibrato, formant, level, time).
    var isEdited: Bool { soundEdited || timeEdited || abs(gain) > 1e-6 }
    /// Pitch, drift, vibrato or formant edited: the note is re-synthesised.
    var soundEdited: Bool {
        abs(pitchShift) > 1e-6 || abs(drift - 1) > 1e-6 || abs(vibrato - 1) > 1e-6 || abs(formant) > 1e-6
    }
    var timeEdited: Bool { abs(move) > 1e-6 || abs(stretch - 1) > 1e-6 }

    mutating func resetEdits() {
        pitchShift = 0; drift = 1; vibrato = 1; formant = 0; gain = 0; move = 0; stretch = 1
    }

    /// The performed pitch at file second `t` (nil outside the note or where it has none).
    func performed(at t: Double, hop: Double) -> Double? {
        guard t >= start, t <= end, !cents.isEmpty else { return nil }
        let x = (t - start) / hop
        let i = Int(x)
        guard i >= 0, i < cents.count else { return nil }
        let a = cents[i]
        guard a != 0 else { return nil }
        if i + 1 < cents.count, cents[i + 1] != 0 {
            let f = x - Double(i)
            return (Double(a) * (1 - f) + Double(cents[i + 1]) * f) / 100
        }
        return Double(a) / 100
    }

    /// The slow part of the pitch line (a 150 ms average of the voiced values): the drift. The
    /// pitch line minus this is the vibrato. nil where the note has no pitch.
    func slowLine(hop: Double) -> [Double?] {
        let n = cents.count
        guard n > 0 else { return [] }
        let half = max(1, Int((0.075 / hop).rounded()))
        var sum = 0.0, count = 0
        var out = [Double?](repeating: nil, count: n)
        // Running window [i - half, i + half] over voiced values.
        func add(_ j: Int, _ sign: Int) {
            guard j >= 0, j < n, cents[j] != 0 else { return }
            sum += Double(sign) * Double(cents[j]) / 100; count += sign
        }
        for j in 0...min(half, n - 1) { add(j, 1) }
        for i in 0..<n {
            if i > 0 { add(i + half, 1); add(i - half - 1, -1) }
            if cents[i] != 0, count > 0 { out[i] = sum / Double(count) }
        }
        return out
    }

    /// The pitch line after the edits, one value per hop (nil where the note has no pitch).
    func editedLine(hop: Double) -> [Double?] {
        let slow = slowLine(hop: hop)
        return cents.indices.map { i in
            guard cents[i] != 0, let s = slow[i] else { return nil }
            return edited(raw: Double(cents[i]) / 100, slow: s)
        }
    }

    /// A performed pitch after the edits: the centre moved by the shift, the drift and the
    /// vibrato scaled round it.
    @inline(__always) func edited(raw: Double, slow: Double) -> Double {
        pitch + pitchShift + drift * (slow - pitch) + vibrato * (raw - slow)
    }

    /// The centre a pitch line sings: the median of its middle 60 % (scoops at the ends left out).
    static func centre(of cents: [Int16]) -> Double? {
        let voiced = cents.filter { $0 != 0 }
        guard !voiced.isEmpty else { return nil }
        let lo = voiced.count * 2 / 10, hi = max(lo + 1, voiced.count - voiced.count * 2 / 10)
        let mid = Array(voiced[lo..<min(hi, voiced.count)]).sorted()
        return Double(mid[mid.count / 2]) / 100
    }
}

/// A recording's notes (sorted by start, never overlapping in the file) and whether they play.
struct NoteTuneDoc: Codable, Equatable, Hashable {
    /// Seconds between pitch line values.
    static let standardHop = 0.01
    var hop: Double = NoteTuneDoc.standardHop
    var notes: [TunedNote] = []
    /// A / B: hear the recording as it was (the edits are kept).
    var bypass = false

    var hasEdits: Bool { notes.contains { $0.isEdited } }
    /// The engine renders the clip with the edits.
    var audible: Bool { !bypass && hasEdits }

    func index(of id: UUID) -> Int? { notes.firstIndex { $0.id == id } }

    // MARK: Timing

    /// The time map the edits make: anchors from file frames to played frames. A moved or
    /// lengthened note pins its own start and end; the audio between notes stretches or squeezes
    /// to fit. Two notes that touch share their boundary (lengthening the first shortens the
    /// second). The clip keeps its length. Empty = no timing edits.
    func timeAnchors(frames: Int, sampleRate: Double) -> [StretchAnchor] {
        guard notes.contains(where: { $0.timeEdited }), frames > 4 else { return [] }
        let total = Double(frames) / sampleRate
        let gap = 0.004
        var pts: [(s: Double, t: Double)] = []
        for (i, n) in notes.enumerated() {
            let s0 = max(n.start, 0), s1 = min(n.end, total)
            guard s1 > s0 else { continue }
            if let last = pts.last, abs(s0 - last.s) < 0.0005, i > 0 {
                let prev = notes[i - 1]
                let b = abs(n.move) > 1e-9 || !prev.timeEdited ? n.targetStart : last.t
                pts[pts.count - 1].t = b
            } else {
                pts.append((s0, n.targetStart))
            }
            pts.append((s1, n.targetEnd))
        }
        // Rising, inside the clip, at least `gap` apart wherever the file has room.
        for i in pts.indices {
            let lo = i == 0 ? gap : pts[i - 1].t + gap
            pts[i].t = max(pts[i].t, lo)
        }
        for i in pts.indices.reversed() {
            let hi = i == pts.count - 1 ? total - gap : pts[i + 1].t - gap
            pts[i].t = min(pts[i].t, hi)
        }
        var out: [StretchAnchor] = []
        var lastS = 0.0, lastT = 0.0
        for p in pts where p.s > lastS + 1e-5 && p.t > lastT + 1e-5 && p.s < total && p.t < total {
            out.append(StretchAnchor(source: p.s * sampleRate, target: p.t * sampleRate))
            lastS = p.s; lastT = p.t
        }
        if !out.isEmpty {
            out.append(StretchAnchor(source: Double(frames - 1), target: Double(frames - 1)))
        }
        return out
    }

    /// Played second → file second for the timing edits (identity without any).
    func timeline(frames: Int, sampleRate: Double) -> StretchTimeline {
        StretchTimeline(anchors: timeAnchors(frames: frames, sampleRate: sampleRate), sourceLength: frames, tailSlope: 1)
    }

    // MARK: Edits (pure; the session wraps each in one undo step)

    /// Cuts a note in two at file second `t`. Each half keeps the edits and finds its own centre.
    mutating func split(_ id: UUID, at t: Double) -> UUID? {
        guard let i = index(of: id) else { return nil }
        let n = notes[i]
        guard t > n.start + TunedNote.minimumSeconds, t < n.end - TunedNote.minimumSeconds else { return nil }
        let cut = min(max(Int(((t - n.start) / hop).rounded()), 1), max(n.cents.count - 1, 1))
        var a = n, b = n
        b.id = UUID()
        a.end = t; b.start = t
        a.cents = Array(n.cents.prefix(cut))
        b.cents = Array(n.cents.dropFirst(cut))
        a.pitch = TunedNote.centre(of: a.cents) ?? n.pitch
        b.pitch = TunedNote.centre(of: b.cents) ?? n.pitch
        // An unedited note splits into two unedited halves (the sound doesn't change); an edited
        // one keeps its target pitch on both halves.
        a.pitchShift = n.pitchShift == 0 ? 0 : n.targetPitch - a.pitch
        b.pitchShift = n.pitchShift == 0 ? 0 : n.targetPitch - b.pitch
        // Timing: the halves keep their place in the stretched note.
        b.move = n.move + (t - n.start) * (n.stretch - 1)
        notes[i] = a
        notes.insert(b, at: i + 1)
        return b.id
    }

    /// Joins notes that follow each other into one (gaps between them become unpitched). The
    /// first note's edits stay; the pitch is re-centred (unedited notes keep their sound).
    mutating func join(_ ids: Set<UUID>) -> UUID? {
        let idx = notes.indices.filter { ids.contains(notes[$0].id) }
        guard idx.count >= 2, let first = idx.first, let last = idx.last else { return nil }
        let run = notes[first...last]
        var j = run.first!
        let target = j.targetPitch
        var cents: [Int16] = []
        for n in run {
            let at = Int(((n.start - j.start) / hop).rounded())
            if cents.count < at { cents += [Int16](repeating: 0, count: at - cents.count) }
            cents = Array(cents.prefix(at)) + n.cents
        }
        j.end = run.last!.end
        j.cents = cents
        j.pitch = TunedNote.centre(of: cents) ?? j.pitch
        // Notes without a pitch edit join as sung (the sound doesn't change); otherwise the
        // joined note takes the first one's target pitch.
        j.pitchShift = run.allSatisfy { $0.pitchShift == 0 } ? 0 : target - j.pitch
        notes.replaceSubrange(first...last, with: [j])
        return j.id
    }

    /// Each note's centre onto the nearest semitone (in `mask`'s scale when it has one).
    mutating func snapPitch(_ ids: Set<UUID>, mask: UInt16 = 0) {
        for i in notes.indices where ids.contains(notes[i].id) {
            let t = NoteTuneDoc.nearest(notes[i].targetPitch, mask: mask)
            notes[i].pitchShift = t - notes[i].pitch
        }
    }

    /// Correct Pitch: `centre` (0 … 1) of the way to the nearest note (of the scale), and the
    /// drift `straighten` (0 … 1) of the way to dead straight. Notes' own vibrato is kept.
    mutating func correct(_ ids: Set<UUID>, centre: Double, straighten: Double, mask: UInt16 = 0) {
        let c = min(max(centre, 0), 1), d = min(max(straighten, 0), 1)
        for i in notes.indices where ids.contains(notes[i].id) {
            let target = NoteTuneDoc.nearest(notes[i].pitch, mask: mask)
            notes[i].pitchShift = (target - notes[i].pitch) * c
            notes[i].drift = 1 - d
        }
    }

    /// Quantize Time: each note's start moved `strength` of the way to the nearest grid moment.
    /// `grid` maps a file second to the nearest grid line's file second.
    mutating func quantize(_ ids: Set<UUID>, strength: Double, grid: (Double) -> Double) {
        let k = min(max(strength, 0), 1)
        for i in notes.indices where ids.contains(notes[i].id) {
            let at = notes[i].targetStart
            notes[i].move += (grid(at) - at) * k
        }
    }

    mutating func reset(_ ids: Set<UUID>) {
        for i in notes.indices where ids.contains(notes[i].id) { notes[i].resetEdits() }
    }

    /// Changes every listed note with `change`, keeping each value in its range.
    mutating func update(_ ids: Set<UUID>, _ change: (inout TunedNote) -> Void) {
        for i in notes.indices where ids.contains(notes[i].id) {
            change(&notes[i])
            notes[i].clampEdits(maxMove: 30)
        }
    }

    /// The nearest note to `p` (MIDI): a whole semitone, in the scale's notes when `mask` has some.
    static func nearest(_ p: Double, mask: UInt16) -> Double {
        let r = Int(p.rounded())
        guard mask != 0 else { return Double(r) }
        var best = r, bestD = Double.greatestFiniteMagnitude
        for q in (r - 6)...(r + 6) where mask & (1 << UInt16(((q % 12) + 12) % 12)) != 0 {
            let d = abs(Double(q) - p)
            if d < bestD { bestD = d; best = q }
        }
        return Double(best)
    }

    /// Note names for the roll ("C4" = 60).
    static func name(_ midi: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return names[((midi % 12) + 12) % 12] + String(midi / 12 - 1)
    }
}

extension TunedNote {
    mutating func clampEdits(maxMove: Double) {
        pitchShift = min(max(pitchShift, TunedNote.shiftRange.lowerBound), TunedNote.shiftRange.upperBound)
        drift = min(max(drift, TunedNote.driftRange.lowerBound), TunedNote.driftRange.upperBound)
        vibrato = min(max(vibrato, TunedNote.vibratoRange.lowerBound), TunedNote.vibratoRange.upperBound)
        formant = min(max(formant, TunedNote.formantRange.lowerBound), TunedNote.formantRange.upperBound)
        gain = min(max(gain, TunedNote.gainRange.lowerBound), TunedNote.gainRange.upperBound)
        stretch = min(max(stretch, TunedNote.stretchRange.lowerBound), TunedNote.stretchRange.upperBound)
        move = min(max(move, -maxMove), maxMove)
    }
}
