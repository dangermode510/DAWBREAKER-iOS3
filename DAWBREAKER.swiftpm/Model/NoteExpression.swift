// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Note expression: strum, flam, humanize, swing (the piano roll's ⌘S window)
//
// Pure rules, no UI, so they also run on Linux (tools/expression/check.sh). The window
// (Editors/NoteExpressionWindow.swift) always applies the settings to the notes as they were when
// it opened, so every knob move is a fresh preview and Accept lands as one undo step.
//
// Chords are notes whose starts fall within `chordWindow` of the chord's first note. In a chord
// the notes are taken lowest to highest (a downstroke); Alternate Direction turns every second
// chord into an upstroke. For a note at place x (0 = first struck, 1 = last) in its chord:
//
//   START  Time      strength × 1 beat of spread, shaped by tension: the note starts
//                    curve(x) × spread later. Trigger Ahead moves the whole strum earlier so the
//                    LAST note lands on the beat. Preserve End keeps each note's end where it
//                    was (the note gets shorter) instead of moving the whole note.
//          Velocity  later notes get softer: velocity × (1 − 0.8 × strength × curve(x)).
//   END    Time      the notes let go one after the other: the end comes curve(x) × strength ×
//                    1 beat earlier, so the first-struck note rings longest.
//   Chop Chords      a chord's notes end no later than where the next chord starts.
//   Humanize (ms)    each note's start moves randomly by up to ± that many ms (and its velocity by
//                    a little); the same note always gets the same nudge, so previews stay still.
//   Strum (ms)       more strum spread, in milliseconds (adds to START Time).
//   Flam (ms)        in a chord, every note after the first lands that many ms behind it. A note
//                    on its own gets a flam stroke: a softer grace note of the same pitch that many
//                    ms before it (velocity × Flam Velocity), so drum hits and single-note lines
//                    flam too. Grace notes take an ID made from their note's ID, so a preview never
//                    churns IDs, and they are the only notes the window ever adds.
//   Swing (%)        50 % is straight; above, every second snap step is pushed late (66 % ≈ triplet).
//
// curve(x) = x ^ (3 ^ tension): tension 0 is a straight ramp, + bunches the notes early,
// − bunches them late.

struct NoteExpressionSettings: Equatable, Codable {
    var startOn = true
    var startTimeStrength = 0.0       // 0…1
    var startTimeTension = 0.0        // −1…1
    var velocityStrength = 0.0        // 0…1
    var velocityTension = 0.0         // −1…1
    var endOn = false
    var endTimeStrength = 0.0         // 0…1
    var endTimeTension = 0.0          // −1…1
    var preserveEnd = false
    var triggerAhead = false
    var chopChords = false
    var alternateDirection = false
    var humanizeMs = 0.0
    var strumMs = 0.0
    var flamMs = 0.0
    var flamVelocity = 0.6            // a lone note's grace note, × its velocity (0.1…1)
    var swingPercent = 50.0

    static let neutral = NoteExpressionSettings()

    static let humanizeRange = 0.0...50.0
    static let strumRange = 0.0...200.0
    static let flamRange = 0.0...60.0
    static let flamVelocityRange = 0.1...1.0
    static let swingRange = 50.0...75.0

    /// Nothing would change a note.
    var isNeutral: Bool {
        let startTime = startOn && startTimeStrength > 0
        let vel = startOn && velocityStrength > 0
        let end = endOn && endTimeStrength > 0
        return !startTime && !vel && !end && !chopChords && humanizeMs <= 0 && strumMs <= 0 && flamMs <= 0 && swingPercent <= 50
    }
}

enum NoteExpression {
    /// Notes starting this close to a chord's first note belong to that chord (beats).
    static let chordWindow = 1.0 / 32
    /// START / END Time at full strength spreads a chord over this many beats.
    static let maxSpreadBeats = 1.0
    /// The shortest note the window leaves behind (beats).
    static let minimumLength = 1.0 / 64

    /// The ramp every strength runs along.
    static func curve(_ x: Double, tension: Double) -> Double {
        let x = min(max(x, 0), 1)
        return pow(x, pow(3, min(max(tension, -1), 1)))
    }

    /// Swing: the song beat `song` moved inside its pair of `grid` steps. 50 % is straight.
    static func swing(_ song: Double, grid: Double, percent: Double) -> Double {
        guard grid > 0, percent > 50 else { return song }
        let s = min(max(percent, 50), 75) / 100
        let period = 2 * grid, base = (song / period).rounded(.down) * period
        let p = song - base, split = period * s
        let q = p <= grid ? p * split / grid : split + (p - grid) * (period - split) / grid
        return base + q
    }

    /// The notes in chords, in time order (each chord in strum order before Alternate Direction).
    static func chords(_ notes: [MidiNote]) -> [[MidiNote]] {
        let sorted = notes.sorted { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }
        var out: [[MidiNote]] = []
        for n in sorted {
            if let first = out.last?.first, n.startBeats - first.startBeats <= chordWindow + 1e-9 { out[out.count - 1].append(n) }
            else { out.append([n]) }
        }
        return out.map { $0.sorted { $0.pitch != $1.pitch ? $0.pitch < $1.pitch : $0.startBeats < $1.startBeats } }
    }

    /// A note's own random number in −1…1 (from its ID, so it never changes between previews).
    static func jitter(_ id: UUID, salt: UInt64) -> Double {
        let u = id.uuid
        var h: UInt64 = 0xcbf29ce484222325 ^ salt
        for b in [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15] {
            h = (h ^ UInt64(b)) &* 0x100000001b3
        }
        // SplitMix finaliser for an even spread.
        h = (h ^ (h >> 30)) &* 0xbf58476d1ce4e5b9
        h = (h ^ (h >> 27)) &* 0x94d049bb133111eb
        h ^= h >> 31
        return Double(h >> 11) / Double(1 << 53) * 2 - 1
    }

    /// `notes` with the settings applied to the ones in `targets` (the rest are returned as they
    /// are, in the same order). `beatsPerSecond` turns ms into beats (tempo / 60), `swingGrid` is
    /// the roll's snap in beats, `songOffset` turns region-content beats into song beats (so swing
    /// follows the song's grid, not the region's).
    static func apply(_ settings: NoteExpressionSettings, to notes: [MidiNote], targets: Set<UUID>,
                      beatsPerSecond: Double, swingGrid: Double, songOffset: Double) -> [MidiNote] {
        guard !settings.isNeutral else { return notes }
        let chosen = notes.filter { targets.contains($0.id) }
        guard !chosen.isEmpty else { return notes }
        let ms = max(beatsPerSecond, 0.0001) / 1000
        let startSpread = (settings.startOn ? settings.startTimeStrength * maxSpreadBeats : 0) + settings.strumMs * ms
        let endSpread = settings.endOn ? settings.endTimeStrength * maxSpreadBeats : 0
        let flam = settings.flamMs * ms
        let humanize = settings.humanizeMs * ms
        let velHumanize = settings.humanizeMs / NoteExpressionSettings.humanizeRange.upperBound * 12

        var groups = chords(chosen)
        var result: [UUID: MidiNote] = [:]
        var graces: [UUID: MidiNote] = [:]        // a lone note's flam stroke, keyed by that note
        var placed: [[MidiNote]] = []
        for k in groups.indices {
            if settings.alternateDirection && k % 2 == 1 { groups[k].reverse() }
            let chord = groups[k]
            let n = chord.count
            let first = chord.map(\.startBeats).min() ?? 0
            let shift = swing(first + songOffset, grid: swingGrid, percent: settings.swingPercent) - (first + songOffset)
            var offsets = chord.indices.map { i -> Double in
                guard n > 1 else { return 0 }
                let x = Double(i) / Double(n - 1)
                return curve(x, tension: settings.startTimeTension) * startSpread + (i > 0 ? flam : 0)
            }
            if settings.triggerAhead, let last = offsets.max() { offsets = offsets.map { $0 - last } }
            var out: [MidiNote] = []
            for (i, note) in chord.enumerated() {
                var m = note
                let x = n > 1 ? Double(i) / Double(n - 1) : 0
                let h = humanize > 0 ? jitter(note.id, salt: 1) * humanize : 0
                let start = max(0, note.startBeats + shift + offsets[i] + h)
                var end = settings.preserveEnd ? note.endBeats + shift : start + note.lengthBeats
                if n > 1 && endSpread > 0 { end -= curve(x, tension: settings.endTimeTension) * endSpread }
                m.startBeats = start
                m.lengthBeats = max(minimumLength, end - start)
                var v = Double(note.velocity)
                if n > 1 && settings.startOn && settings.velocityStrength > 0 {
                    v *= 1 - 0.8 * settings.velocityStrength * curve(x, tension: settings.velocityTension)
                }
                if velHumanize > 0 { v += jitter(note.id, salt: 2) * velHumanize }
                m.velocity = max(1, min(127, Int(v.rounded())))
                out.append(m)
                if n == 1 && flam > 0 { graces[m.id] = flamStroke(for: m, flam: flam, velocity: settings.flamVelocity) }
            }
            placed.append(out)
        }
        if settings.chopChords {
            for k in placed.indices.dropLast() {
                guard let cut = placed[k + 1].map(\.startBeats).min() else { continue }
                for i in placed[k].indices where placed[k][i].endBeats > cut && placed[k][i].startBeats < cut {
                    placed[k][i].lengthBeats = max(minimumLength, cut - placed[k][i].startBeats)
                }
            }
        }
        for chord in placed { for m in chord { result[m.id] = m } }
        var out: [MidiNote] = []
        out.reserveCapacity(notes.count + graces.count)
        for note in notes {
            if let g = graces[note.id] { out.append(g) }
            out.append(result[note.id] ?? note)
        }
        return out
    }

    /// A lone note's flam: a softer grace note of the same pitch `flam` beats before it, as long
    /// as the gap (never past the note, never before the region). Its ID comes from the note's.
    static func flamStroke(for note: MidiNote, flam: Double, velocity: Double) -> MidiNote {
        let start = max(0, note.startBeats - flam)
        let length = max(minimumLength, min(note.startBeats - start, note.lengthBeats))
        let v = Double(note.velocity) * min(max(velocity, NoteExpressionSettings.flamVelocityRange.lowerBound), NoteExpressionSettings.flamVelocityRange.upperBound)
        return MidiNote(id: graceID(note.id), pitch: note.pitch, startBeats: start, lengthBeats: length,
                        velocity: max(1, min(127, Int(v.rounded()))))
    }

    /// The grace note's ID: the note's own UUID with its bytes mixed, the same on every preview.
    static func graceID(_ id: UUID) -> UUID {
        var u = id.uuid
        u.0 ^= 0x5A; u.5 ^= 0xC3; u.10 ^= 0x3C; u.15 ^= 0xA5
        return UUID(uuid: u)
    }
}

// MARK: - The window's size rules (Editors/NoteExpressionWindow.swift)
//
// The window moves and resizes like every floating window (WindowFrames in
// Model/PluginWindowLayout.swift). Its controls reflow to its width: Start | End | Expression
// side by side (`wide`), Start | End over Expression (`two`), or one column (`one`).

enum ExpressionWindowGeometry {
    static let titleHeight: CGFloat = 44
    /// The side margins (the side handles live in them) and the bottom margin (the bottom handle).
    static let edge: CGFloat = 14
    static let minimumSize = CGSize(width: 300, height: 240)
    static let gap: CGFloat = 10
    /// The narrowest each column gets before the layout drops a column.
    /// Start and End: a knob row is 194 pt plus the panel's padding.
    static let sideColumn: CGFloat = 214
    static let expressionColumn: CGFloat = 300

    /// The layout for a content width (the window less its margins).
    enum Flow: Equatable { case wide, two, one }

    static func flow(for width: CGFloat) -> Flow {
        if width >= 2 * sideColumn + expressionColumn + 2 * gap { return .wide }
        if width >= 2 * sideColumn + gap { return .two }
        return .one
    }

    /// Column widths in the wide layout: the extra width shared 28 / 28 / 44 %.
    static func wideColumns(_ width: CGFloat) -> (side: CGFloat, expression: CGFloat) {
        let extra = max(0, width - (2 * sideColumn + expressionColumn + 2 * gap))
        return (sideColumn + extra * 0.28, expressionColumn + extra * 0.44)
    }

    /// Where the window opens the first time: wide enough for the side-by-side layout (as much as
    /// fits), centred in the workspace.
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = min(2 * sideColumn + expressionColumn + 2 * gap + 2 * edge + 60, bounds.width)
        let h = min(370, bounds.height)
        return clamp(CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h), in: bounds)
    }

    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }

    static func dragged(_ r: CGRect, handle: WindowFrames.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}
