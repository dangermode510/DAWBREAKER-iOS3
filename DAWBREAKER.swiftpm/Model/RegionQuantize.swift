// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Region parameters: quantize and playback (2026-11-13)
//
// A MIDI region's own playback parameters (region menu › Quantize / Transpose / Velocity / …,
// and the Inspector's Region page). Like the track's playback rows (Model/TrackPlayback.swift)
// and the step sequencer's swing, they change how the region PLAYS, never the notes stored in
// it: Quantize Off brings back exactly what was recorded or drawn. Region menu › Apply Quantize
// to Notes writes the played timing into the notes and sets Quantize back to Off.
//
//   Quantize      the grid: Off; 1/1 … 1/64 Note; 1/2 … 1/128 Triplet; 1/16 and 1/8 Swing A–F
//                 (A straight, B–F later and later off-beats); 5-Tuplet/4 (5 per bar of 4/4),
//                 5-Tuplet/8 (5 per half note), 7-Tuplet and 9-Tuplet (7 / 9 per beat)
//   Q-Swing       0 … 100 %, 50 = straight: every second grid line earlier (< 50) or later
//                 (> 50) by up to one grid step; on a Swing grid it adds to the grid's own swing
//   Q-Strength    0 … 100 %: how far each note goes towards its grid line
//   Q-Range       ticks (960 a beat), −1920 … 1920. 0 = every note. Positive: only notes
//                 already within that distance of the grid move (tightens, keeps loose notes).
//                 Negative: only notes farther than that move (keeps the near-grid feel)
//   Q-Flam        ticks, −960 … 960: notes landing on the same grid line spread out, low to
//                 high pitch when positive, high to low when negative
//   Q-Velocity    −100 … 100 %: positive evens the velocities towards the region's average,
//                 negative spreads them away from it
//   Q-Length      0 … 100 %: each note's end moves towards its nearest grid line (at least
//                 one grid step long)
//   Q-Algorithm   Classic (every note to its nearest line) or Smart (notes starting together
//                 move together so a chord's or strum's spread stays, and notes already within
//                 a tenth of a step stay where they were played)
//   Transpose     −96 … +96 semitones (notes leaving 0 … 127 don't play)
//   Velocity      −99 … +99, added after Dynamics; kept in 1 … 127
//   Dynamics      25 … 400 %: the distance of every velocity from 64, scaled
//   Gate Time     10 … 200 %: every note's length, scaled
//   Delay         ticks, −1920 … 1920: the whole region plays later (+) or earlier (−)
//
// Quantize changes timing only, never pitch, so Scale Lock's pitches are untouched. Pure: no
// SwiftUI, no Session. Also run on Linux by tools/regionquantize/check.sh.

/// The Quantize grid's choices, in menu order.
enum QuantizeGrid: String, Codable, CaseIterable {
    case off
    case note1, note2, note4, note8, note16, note32, note64
    case triplet2, triplet4, triplet8, triplet16, triplet32, triplet64, triplet128
    case swing16A, swing16B, swing16C, swing16D, swing16E, swing16F
    case swing8A, swing8B, swing8C, swing8D, swing8E, swing8F
    case tuplet5of4, tuplet5of8, tuplet7, tuplet9

    /// The grid step in beats (quarter notes); nil = Off.
    var stepBeats: Double? {
        switch self {
        case .off: return nil
        case .note1: return 4
        case .note2: return 2
        case .note4: return 1
        case .note8: return 0.5
        case .note16: return 0.25
        case .note32: return 0.125
        case .note64: return 0.0625
        case .triplet2: return 4.0 / 3
        case .triplet4: return 2.0 / 3
        case .triplet8: return 1.0 / 3
        case .triplet16: return 1.0 / 6
        case .triplet32: return 1.0 / 12
        case .triplet64: return 1.0 / 24
        case .triplet128: return 1.0 / 48
        case .swing16A, .swing16B, .swing16C, .swing16D, .swing16E, .swing16F: return 0.25
        case .swing8A, .swing8B, .swing8C, .swing8D, .swing8E, .swing8F: return 0.5
        case .tuplet5of4: return 4.0 / 5
        case .tuplet5of8: return 2.0 / 5
        case .tuplet7: return 1.0 / 7
        case .tuplet9: return 1.0 / 9
        }
    }

    /// A Swing grid's own swing, percent (A straight … F the latest off-beats); 50 elsewhere.
    var baseSwing: Double {
        switch self {
        case .swing16A, .swing8A: return 50
        case .swing16B, .swing8B: return 54
        case .swing16C, .swing8C: return 58
        case .swing16D, .swing8D: return 62
        case .swing16E, .swing8E: return 66
        case .swing16F, .swing8F: return 71
        default: return 50
        }
    }

    var label: String {
        switch self {
        case .off: return "Off"
        case .note1: return "1/1 Note"
        case .note2: return "1/2 Note"
        case .note4: return "1/4 Note"
        case .note8: return "1/8 Note"
        case .note16: return "1/16 Note"
        case .note32: return "1/32 Note"
        case .note64: return "1/64 Note"
        case .triplet2: return "1/2 Triplet (1/3)"
        case .triplet4: return "1/4 Triplet (1/6)"
        case .triplet8: return "1/8 Triplet (1/12)"
        case .triplet16: return "1/16 Triplet (1/24)"
        case .triplet32: return "1/32 Triplet (1/48)"
        case .triplet64: return "1/64 Triplet (1/96)"
        case .triplet128: return "1/128 Triplet (1/192)"
        case .swing16A: return "1/16 Swing A"
        case .swing16B: return "1/16 Swing B"
        case .swing16C: return "1/16 Swing C"
        case .swing16D: return "1/16 Swing D"
        case .swing16E: return "1/16 Swing E"
        case .swing16F: return "1/16 Swing F"
        case .swing8A: return "1/8 Swing A"
        case .swing8B: return "1/8 Swing B"
        case .swing8C: return "1/8 Swing C"
        case .swing8D: return "1/8 Swing D"
        case .swing8E: return "1/8 Swing E"
        case .swing8F: return "1/8 Swing F"
        case .tuplet5of4: return "5-Tuplet/4"
        case .tuplet5of8: return "5-Tuplet/8"
        case .tuplet7: return "7-Tuplet"
        case .tuplet9: return "9-Tuplet"
        }
    }

    /// The menu's groups (a divider between each): Off, notes, triplets, 1/16 swing, 1/8 swing, tuplets.
    static let groups: [[QuantizeGrid]] = [
        [.off],
        [.note1, .note2, .note4, .note8, .note16, .note32, .note64],
        [.triplet2, .triplet4, .triplet8, .triplet16, .triplet32, .triplet64, .triplet128],
        [.swing16A, .swing16B, .swing16C, .swing16D, .swing16E, .swing16F],
        [.swing8A, .swing8B, .swing8C, .swing8D, .swing8E, .swing8F],
        [.tuplet5of4, .tuplet5of8, .tuplet7, .tuplet9],
    ]
}

enum QuantizeAlgorithm: String, Codable, CaseIterable {
    case classic, smart
    var label: String { self == .classic ? "Classic Quantize" : "Smart Quantize" }
    var detail: String {
        self == .classic ? "Every note to its nearest grid line"
            : "Chords and strums move together; notes already close to the grid stay as played"
    }
}

/// A MIDI region's quantize and playback parameters (`Region.params`). Every default does nothing.
struct RegionParameters: Codable, Equatable {
    var quantize: QuantizeGrid = .off
    var qSwing = 50
    var qStrength = 100
    var qRange = 0
    var qFlam = 0
    var qVelocity = 0
    var qLength = 0
    var qAlgorithm: QuantizeAlgorithm = .classic
    var transpose = 0
    var velocity = 0
    var dynamics = 100
    var gateTime = 100
    var delayTicks = 0

    static let ticksPerBeat = 960.0
    static let qSwingRange = 0...100
    static let qStrengthRange = 0...100
    static let qRangeRange = -1920...1920
    static let qFlamRange = -960...960
    static let qVelocityRange = -100...100
    static let qLengthRange = 0...100
    static let transposeRange = -96...96
    static let velocityRange = -99...99
    static let dynamicsRange = 25...400
    static let gateTimeRange = 10...200
    static let delayRange = -1920...1920

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func int(_ k: CodingKeys, _ d: Int, _ r: ClosedRange<Int>) -> Int {
            ((try? c.decodeIfPresent(Int.self, forKey: k)) ?? nil).map { max(r.lowerBound, min(r.upperBound, $0)) } ?? d
        }
        quantize = ((try? c.decodeIfPresent(QuantizeGrid.self, forKey: .quantize)) ?? nil) ?? .off
        qSwing = int(.qSwing, 50, RegionParameters.qSwingRange)
        qStrength = int(.qStrength, 100, RegionParameters.qStrengthRange)
        qRange = int(.qRange, 0, RegionParameters.qRangeRange)
        qFlam = int(.qFlam, 0, RegionParameters.qFlamRange)
        qVelocity = int(.qVelocity, 0, RegionParameters.qVelocityRange)
        qLength = int(.qLength, 0, RegionParameters.qLengthRange)
        qAlgorithm = ((try? c.decodeIfPresent(QuantizeAlgorithm.self, forKey: .qAlgorithm)) ?? nil) ?? .classic
        transpose = int(.transpose, 0, RegionParameters.transposeRange)
        velocity = int(.velocity, 0, RegionParameters.velocityRange)
        dynamics = int(.dynamics, 100, RegionParameters.dynamicsRange)
        gateTime = int(.gateTime, 100, RegionParameters.gateTimeRange)
        delayTicks = int(.delayTicks, 0, RegionParameters.delayRange)
    }

    /// Every value where it does nothing (the region plays its notes exactly).
    var isNeutral: Bool { self == RegionParameters() }
    /// Quantize Off: the Q- values wait (they act once a grid is picked).
    var quantizes: Bool { quantize != .off }
    /// Changes pitch, velocity or length (not timing).
    var shapesNotes: Bool { transpose != 0 || velocity != 0 || dynamics != 100 || gateTime != 100 }
    var delayBeats: Double { Double(delayTicks) / RegionParameters.ticksPerBeat }

    /// The quantize values only (Q-…), back to their defaults; the grid and playback rows stay.
    mutating func resetQuantizeDetails() {
        let d = RegionParameters()
        qSwing = d.qSwing; qStrength = d.qStrength; qRange = d.qRange; qFlam = d.qFlam
        qVelocity = d.qVelocity; qLength = d.qLength; qAlgorithm = d.qAlgorithm
    }

    // MARK: Readouts

    static func signed(_ v: Int) -> String { v > 0 ? "+\(v)" : "\(v)" }
    static func percent(_ v: Int) -> String { "\(v) %" }
    static func signedPercent(_ v: Int) -> String { v == 0 ? "0 %" : "\(signed(v)) %" }
    static func ticks(_ v: Int) -> String { v == 0 ? "0" : signed(v) }

    /// The menu's preset values for the playback rows.
    static let transposeSteps = [-24, -12, -7, -5, -1, 1, 5, 7, 12, 24]
    static let velocitySteps = [-40, -20, -10, 10, 20, 40]
    static let dynamicsSteps = [25, 50, 75, 100, 125, 150, 200, 300, 400]
    static let gateTimeSteps = [25, 50, 75, 100, 125, 150, 200]
    /// Delay in ticks: 1/64, 1/32, 1/16 and 1/8 of a beat's 960, early and late.
    static let delaySteps = [-480, -240, -120, -60, 60, 120, 240, 480]
}

/// The quantize maths (pure). Song beats in, song beats out.
enum RegionQuantize {
    /// Swing percent on `grid` with Q-Swing `q` (50 = the grid's own).
    static func swing(_ grid: QuantizeGrid, q: Int) -> Double {
        max(0, min(100, grid.baseSwing + Double(q) - 50))
    }

    /// The grid line nearest `beat`: every `step`, each odd line moved by the swing
    /// ((swing − 50) / 50 of a step). Lines count from the song's start.
    static func nearestLine(_ beat: Double, step: Double, swing: Double) -> Double {
        let shift = (swing - 50) / 50 * step
        let k = (beat / step).rounded(.down)
        var best = beat, bestDistance = Double.infinity
        for i in [k - 1, k, k + 1, k + 2] {
            let odd = Int(i).quotientAndRemainder(dividingBy: 2).remainder != 0
            let line = i * step + (odd ? shift : 0)
            let d = abs(line - beat)
            if d < bestDistance - 1e-12 { best = line; bestDistance = d }
        }
        return best
    }

    /// Where a note starting at `beat` plays: towards its line by Q-Strength, if Q-Range lets it move.
    static func moved(_ beat: Double, line: Double, _ p: RegionParameters) -> Double {
        let d = line - beat
        let ticks = abs(d) * RegionParameters.ticksPerBeat
        if p.qRange > 0, ticks > Double(p.qRange) + 1e-6 { return beat }
        if p.qRange < 0, ticks < Double(-p.qRange) - 1e-6 { return beat }
        return beat + d * Double(p.qStrength) / 100
    }

    /// The region's notes as they play: quantized (`base` = the song beat of content beat 0),
    /// then transposed, velocity-shaped and gated. Content beats in and out; same order and IDs.
    /// Notes Transpose pushes out of 0 … 127 are left out. Neutral parameters return `notes`.
    static func apply(_ notes: [MidiNote], base: Double, _ p: RegionParameters) -> [MidiNote] {
        guard !p.isNeutral, !notes.isEmpty else { return notes }
        var out = notes
        if let step = p.quantize.stepBeats { quantize(&out, base: base, step: step, p) }
        if p.shapesNotes {
            var kept: [MidiNote] = []
            kept.reserveCapacity(out.count)
            for var n in out {
                let pitch = n.pitch + p.transpose
                guard pitch >= 0 && pitch <= 127 else { continue }
                n.pitch = pitch
                let dyn = 64 + Double(n.velocity - 64) * Double(p.dynamics) / 100
                n.velocity = max(1, min(127, Int(dyn.rounded()) + p.velocity))
                n.lengthBeats = max(MidiNote.minimumLengthBeats / 4, n.lengthBeats * Double(p.gateTime) / 100)
                kept.append(n)
            }
            out = kept
        }
        return out
    }

    private static func quantize(_ notes: inout [MidiNote], base: Double, step: Double, _ p: RegionParameters) {
        let swing = swing(p.quantize, q: p.qSwing)
        var lineOf = [Double](repeating: 0, count: notes.count)
        var newStart = notes.map(\.startBeats)
        switch p.qAlgorithm {
        case .classic:
            // Every note to its own nearest line.
            for idx in notes.indices {
                let own = base + notes[idx].startBeats
                lineOf[idx] = nearestLine(own, step: step, swing: swing)
                newStart[idx] = max(0, moved(own, line: lineOf[idx], p) - base)
            }
        case .smart:
            // Notes starting within a 1/32 beat of a group's first note move with it (a chord or
            // strum keeps its spread); a group already within a tenth of a step stays as played.
            let together = 1.0 / 32
            let order = notes.indices.sorted { notes[$0].startBeats != notes[$1].startBeats ? notes[$0].startBeats < notes[$1].startBeats : notes[$0].pitch < notes[$1].pitch }
            var i = 0
            while i < order.count {
                var j = i + 1
                while j < order.count && notes[order[j]].startBeats - notes[order[i]].startBeats <= together { j += 1 }
                let lead = base + notes[order[i]].startBeats
                let line = nearestLine(lead, step: step, swing: swing)
                let shift = abs(line - lead) <= step * 0.1 ? 0 : moved(lead, line: line, p) - lead
                for k in i..<j {
                    let idx = order[k]
                    lineOf[idx] = line
                    newStart[idx] = max(0, notes[idx].startBeats + shift)
                }
                i = j
            }
        }
        // Flam: notes landing on the same grid line spread out by pitch.
        if p.qFlam != 0 {
            var byLine: [Int: [Int]] = [:]
            for idx in notes.indices where abs(newStart[idx] + base - lineOf[idx]) < 1e-6 {
                byLine[Int((lineOf[idx] * 1e6).rounded()), default: []].append(idx)
            }
            let gap = Double(abs(p.qFlam)) / RegionParameters.ticksPerBeat
            for (_, group) in byLine where group.count > 1 {
                let sorted = group.sorted { p.qFlam > 0 ? notes[$0].pitch < notes[$1].pitch : notes[$0].pitch > notes[$1].pitch }
                for (rank, idx) in sorted.enumerated() { newStart[idx] += Double(rank) * gap }
            }
        }
        // Q-Velocity: towards (or away from) the region's average.
        let average = p.qVelocity == 0 ? 0 : Double(notes.reduce(0) { $0 + $1.velocity }) / Double(notes.count)
        for idx in notes.indices {
            // A note keeps its length as it moves; Q-Length then pulls its end towards the grid.
            notes[idx].startBeats = newStart[idx]
            if p.qLength > 0 {
                let start = base + newStart[idx]
                let end = start + notes[idx].lengthBeats
                let snapped = max(start + step, (end / step).rounded() * step)
                notes[idx].lengthBeats = max(MidiNote.minimumLengthBeats / 4, notes[idx].lengthBeats + (snapped - end) * Double(p.qLength) / 100)
            }
            if p.qVelocity != 0 {
                let v = Double(notes[idx].velocity)
                notes[idx].velocity = max(1, min(127, Int((v + (average - v) * Double(p.qVelocity) / 100).rounded())))
            }
        }
    }
}

extension Region {
    /// The notes as this region plays them, in content beats (its Quantize and playback
    /// parameters applied; `notes` itself is what was recorded or drawn). The piano roll shows
    /// `notes`; playback, the clip's drawing, ghost notes and Join use this.
    var playbackNotes: [MidiNote] {
        guard kind == .midi, !params.isNeutral else { return notes }
        return RegionQuantize.apply(notes, base: startBeats - offsetBeats, params)
    }
}
