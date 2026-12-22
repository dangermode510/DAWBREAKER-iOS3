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
//   driftIn  the same at the note's start only (the scoop into it): 0 tames it, 2 exaggerates it
//   driftOut the same at the note's end (the fall or slide out of it)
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
    /// The movement at the note's start and end (scoops and falls), as a factor on what the
    /// other edits leave: 1 as sung, 0 straight, 2 twice as wide. Eased in over `TunedNote.edgeSeconds`.
    var driftIn: Double = 1
    var driftOut: Double = 1
    var vibrato: Double = 1
    var formant: Double = 0
    var gain: Double = 0
    var move: Double = 0
    var stretch: Double = 1

    static let driftRange = 0.0...1.5
    static let driftEdgeRange = 0.0...2.0
    /// How far into (out of) a note its start (end) drift reaches: 120 ms, at most a third of it.
    static let edgeSeconds = 0.12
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
            || abs(driftIn - 1) > 1e-6 || abs(driftOut - 1) > 1e-6
    }
    var timeEdited: Bool { abs(move) > 1e-6 || abs(stretch - 1) > 1e-6 }

    mutating func resetEdits() {
        pitchShift = 0; drift = 1; driftIn = 1; driftOut = 1; vibrato = 1; formant = 0; gain = 0; move = 0; stretch = 1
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
            return edited(raw: Double(cents[i]) / 100, slow: s, at: Double(i) * hop)
        }
    }

    /// A performed pitch `at` seconds into the note after the edits: the centre moved by the
    /// shift, the drift and the vibrato scaled round it, and at the note's start and end the
    /// whole movement off the centre scaled by the edge's amount (a scoop is quick: part of it
    /// reads as fast movement, so the edge takes both).
    @inline(__always) func edited(raw: Double, slow: Double, at u: Double) -> Double {
        pitch + pitchShift + edgeAmount(at: u) * (drift * (slow - pitch) + vibrato * (raw - slow))
    }

    /// How much of the movement off the centre is kept `u` seconds into the note: `driftIn` at
    /// the very start and `driftOut` at the very end, each eased back to 1 over the note's edge
    /// (`edgeSeconds`, at most a third of the note); 1 in between.
    func edgeAmount(at u: Double) -> Double {
        let edge = min(TunedNote.edgeSeconds, duration / 3)
        guard edge > 1e-6, driftIn != 1 || driftOut != 1 else { return 1 }
        var k = 1.0
        if u < edge { k *= TunedNote.ease(driftIn, 1, u / edge) }
        let fromEnd = duration - u
        if fromEnd < edge { k *= TunedNote.ease(driftOut, 1, fromEnd / edge) }
        return k
    }

    /// `a` at f = 0 to `b` at f = 1 on a smooth (raised-cosine) curve.
    @inline(__always) static func ease(_ a: Double, _ b: Double, _ f: Double) -> Double {
        let x = min(max(f, 0), 1)
        let w = 0.5 - 0.5 * cos(Double.pi * x)
        return a + (b - a) * w
    }

    /// How sharp (+) or flat (−) the edited centre sits inside its semitone, in cents.
    var fineCents: Double { (targetPitch - targetPitch.rounded()) * 100 }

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
        // The scoop stays on the first half, the fall on the second.
        a.driftOut = 1; b.driftIn = 1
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
        j.driftOut = run.last!.driftOut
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

    /// ↑ / ↓ and the HUD's ▲ ▼: each note's centre one step up (`steps` > 0) or down. With `snap`
    /// a step lands on the next semitone (the next note of `mask`'s scale when it has one), so a
    /// note sung off pitch lands on a note; without, the note moves exactly a semitone, cents kept.
    mutating func nudgePitch(_ ids: Set<UUID>, steps: Int, snap: Bool, mask: UInt16 = 0) {
        guard steps != 0 else { return }
        update(ids) { n in
            var p = n.targetPitch
            for _ in 0..<abs(steps) { p = snap ? NoteTuneDoc.step(from: p, up: steps > 0, mask: mask) : p + (steps > 0 ? 1 : -1) }
            n.pitchShift = p - n.pitch
        }
    }

    /// The next whole note above (below) `p`, in `mask`'s scale when it has notes.
    static func step(from p: Double, up: Bool, mask: UInt16) -> Double {
        var q = up ? Int((p + 0.005).rounded(.down)) + 1 : Int((p - 0.005).rounded(.up)) - 1
        guard mask != 0 else { return Double(q) }
        for _ in 0..<12 where mask & (1 << UInt16(((q % 12) + 12) % 12)) == 0 { q += up ? 1 : -1 }
        return Double(q)
    }

    /// Note names for the roll ("C4" = 60).
    static func name(_ midi: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return names[((midi % 12) + 12) % 12] + String(midi / 12 - 1)
    }
}

extension TunedNote {
    /// Notes saved before an edit existed open with that edit neutral.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decode(Double.self, forKey: .end)
        pitch = try c.decode(Double.self, forKey: .pitch)
        cents = try c.decodeIfPresent([Int16].self, forKey: .cents) ?? []
        level = try c.decodeIfPresent(Float.self, forKey: .level) ?? -12
        pitchShift = try c.decodeIfPresent(Double.self, forKey: .pitchShift) ?? 0
        drift = try c.decodeIfPresent(Double.self, forKey: .drift) ?? 1
        driftIn = try c.decodeIfPresent(Double.self, forKey: .driftIn) ?? 1
        driftOut = try c.decodeIfPresent(Double.self, forKey: .driftOut) ?? 1
        vibrato = try c.decodeIfPresent(Double.self, forKey: .vibrato) ?? 1
        formant = try c.decodeIfPresent(Double.self, forKey: .formant) ?? 0
        gain = try c.decodeIfPresent(Double.self, forKey: .gain) ?? 0
        move = try c.decodeIfPresent(Double.self, forKey: .move) ?? 0
        stretch = try c.decodeIfPresent(Double.self, forKey: .stretch) ?? 1
    }

    mutating func clampEdits(maxMove: Double) {
        pitchShift = min(max(pitchShift, TunedNote.shiftRange.lowerBound), TunedNote.shiftRange.upperBound)
        drift = min(max(drift, TunedNote.driftRange.lowerBound), TunedNote.driftRange.upperBound)
        driftIn = min(max(driftIn, TunedNote.driftEdgeRange.lowerBound), TunedNote.driftEdgeRange.upperBound)
        driftOut = min(max(driftOut, TunedNote.driftEdgeRange.lowerBound), TunedNote.driftEdgeRange.upperBound)
        vibrato = min(max(vibrato, TunedNote.vibratoRange.lowerBound), TunedNote.vibratoRange.upperBound)
        formant = min(max(formant, TunedNote.formantRange.lowerBound), TunedNote.formantRange.upperBound)
        gain = min(max(gain, TunedNote.gainRange.lowerBound), TunedNote.gainRange.upperBound)
        stretch = min(max(stretch, TunedNote.stretchRange.lowerBound), TunedNote.stretchRange.upperBound)
        move = min(max(move, -maxMove), maxMove)
    }
}

// MARK: - The note HUD's controls (Editors/NoteHUD.swift)

/// One edit a note carries, in the units the HUD shows. Pitch and time move every selected note
/// by the same amount (a chord stays a chord, a phrase keeps its rhythm); the rest set one value
/// on all of them.
enum NoteParam: String, CaseIterable, Identifiable {
    case pitch = "Pitch", fine = "Fine", drift = "Drift", driftIn = "Drift In", driftOut = "Drift Out", vibrato = "Vibrato",
         level = "Level", formant = "Formant", length = "Length", time = "Time"
    var id: String { rawValue }

    /// The HUD's own rings, and the ones More adds on the right.
    static let main: [NoteParam] = [.pitch, .fine, .drift, .vibrato, .level]
    static let more: [NoteParam] = [.driftIn, .driftOut, .formant, .length, .time]

    /// The ring's travel: semitones, 0 … 1.5 / 2 of the movement as sung, dB, semitones, octaves of
    /// length (0 = as sung), seconds.
    var range: ClosedRange<Double> {
        switch self {
        case .pitch: return -12...12
        case .fine: return -49...49
        case .drift: return TunedNote.driftRange
        case .driftIn, .driftOut: return TunedNote.driftEdgeRange
        case .vibrato: return TunedNote.vibratoRange
        case .level: return TunedNote.gainRange
        case .formant: return TunedNote.formantRange
        case .length: return -2...2
        case .time: return -0.5...0.5
        }
    }

    /// The value as detected (a double tap on the ring puts it back; Fine: dead on the semitone).
    var neutral: Double {
        switch self {
        case .drift, .driftIn, .driftOut, .vibrato: return 1
        default: return 0
        }
    }

    var relative: Bool { self == .pitch || self == .time }

    func value(_ n: TunedNote) -> Double {
        switch self {
        case .pitch: return n.pitchShift
        case .fine: return n.fineCents
        case .drift: return n.drift
        case .driftIn: return n.driftIn
        case .driftOut: return n.driftOut
        case .vibrato: return n.vibrato
        case .level: return n.gain
        case .formant: return n.formant
        case .length: return log2(max(n.stretch, 1e-6))
        case .time: return n.move
        }
    }

    /// `v` written onto note `n` (whose values were `s` when the turn began); a relative control
    /// moves it by as much as the shown note `p` moves.
    func apply(_ v: Double, from s: TunedNote, primary p: TunedNote, to n: inout TunedNote) {
        switch self {
        case .pitch: n.pitchShift = s.pitchShift + (v - p.pitchShift)
        case .time: n.move = s.move + (v - p.move)
        case .fine: n.pitchShift = s.targetPitch.rounded() + min(max(v, -49), 49) / 100 - n.pitch
        case .drift: n.drift = v
        case .driftIn: n.driftIn = v
        case .driftOut: n.driftOut = v
        case .vibrato: n.vibrato = v
        case .level: n.gain = v
        case .formant: n.formant = v
        case .length: n.stretch = pow(2, v)
        }
        n.clampEdits(maxMove: 30)
    }

    /// What the ring writes inside itself: the number and its unit.
    func text(_ v: Double) -> (value: String, unit: String) {
        switch self {
        case .pitch: return (String(format: "%+.2f", v), "st")
        case .fine: return (String(format: "%+.0f", v), "¢")
        case .drift, .driftIn, .driftOut, .vibrato: return ("\(Int((v * 100).rounded()))", "%")
        case .level: return (String(format: "%+.1f", v), "dB")
        case .formant: return (String(format: "%+.1f", v), "st")
        case .length: return ("\(Int((pow(2, v) * 100).rounded()))", "%")
        case .time: return (String(format: "%+.0f", v * 1000), "ms")
        }
    }
}

/// Where the note HUD goes (Editors/TuneNoteEditorView.swift): just under the picked notes, from
/// the first one's start; with no room under them, beside them (right, else left) as low as the
/// area goes. It never covers a picked note while the area has room anywhere under or beside.
enum NoteHUDPlace {
    static let gap: CGFloat = 8
    static let margin: CGFloat = 6

    /// The HUD's top-left corner for notes drawn at `notes` in an area `area` big (nil when none
    /// of them is on screen).
    static func origin(notes: [CGRect], hud: CGSize, area: CGSize) -> CGPoint? {
        let visible = notes.filter { $0.intersects(CGRect(origin: .zero, size: area)) }
        guard let first = visible.min(by: { $0.minX < $1.minX }) else { return nil }
        let box = visible.dropFirst().reduce(visible[0]) { $0.union($1) }
        let maxX = max(margin, area.width - hud.width - margin)
        let maxY = max(margin, area.height - hud.height - margin)
        let x = min(max(first.minX, margin), maxX)
        if box.maxY + gap <= maxY { return CGPoint(x: x, y: box.maxY + gap) }
        let right = box.maxX + gap, left = box.minX - gap - hud.width
        if right <= maxX { return CGPoint(x: right, y: maxY) }
        if left >= margin { return CGPoint(x: left, y: maxY) }
        return CGPoint(x: x, y: maxY)
    }
}
