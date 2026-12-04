// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Step Input (Step Recording): notes entered one step at a time, transport stopped
//
// Turned on from the Capture key's menu (two-finger tap, right-click or Ctrl-click): Step
// Recording. While the transport is stopped, every key pressed on any MIDI keyboard, or on the
// computer keyboard with Musical Typing on, enters a note into the open piano roll, or a step into
// the showing Step Sequencer's selected lane, and the entry cursor moves on one step:
//   • piano roll      the cursor is the playhead (it moves with every note); the note is one step
//                     long at the played velocity, Scale Lock fits it like a drawn note; a clip
//                     grows to hold notes written past its end, and one is made where there is none.
//   • Step Sequencer  the cursor is a step of the pattern (shown on the lanes and the ruler); the
//                     step takes the played pitch and velocity and the cursor wraps at the end.
//   • chords          keys pressed while another entered key is still held go into the same step.
//   • step size       1/1 … 1/32 and triplets (the bar's STEP menu, or the Capture key's menu);
//                     the sequencer moves whole steps of its grid.
//   • skipping        REST / → / the sustain pedal skip a step, BACK / ← go back one, Delete takes
//                     the last entered step away again and puts the cursor back on it.
// While playing or recording, keys play as usual and nothing is entered.
//
// Pure (Foundation only): tools/stepinput/check.sh runs these rules on Linux.

/// How far the cursor moves after each entry (and how long a piano roll note is).
enum StepSize: String, CaseIterable, Codable {
    case whole = "1/1", half = "1/2", quarter = "1/4", eighth = "1/8", sixteenth = "1/16", thirtySecond = "1/32"
    case quarterTriplet = "1/4T", eighthTriplet = "1/8T", sixteenthTriplet = "1/16T"

    /// In beats (a beat is a quarter note).
    var beats: Double {
        switch self {
        case .whole: return 4
        case .half: return 2
        case .quarter: return 1
        case .eighth: return 0.5
        case .sixteenth: return 0.25
        case .thirtySecond: return 0.125
        case .quarterTriplet: return 2.0 / 3.0
        case .eighthTriplet: return 1.0 / 3.0
        case .sixteenthTriplet: return 1.0 / 6.0
        }
    }

    var label: String { rawValue }

    /// The Step Sequencer moves whole steps of its grid (`stepBeats`: 1/16, or 1/8 in HALF TIME):
    /// the nearest whole number of them, never less than one.
    func sequencerSteps(stepBeats: Double) -> Int {
        guard stepBeats > 0 else { return 1 }
        return max(1, Int((beats / stepBeats).rounded()))
    }

    static let storageKey = "DAWBREAKER.StepInputSize"
    static let standard = StepSize.sixteenth
}

/// Where entered notes go.
enum StepTarget: Equatable {
    /// The open piano roll's track (cursor = song beats).
    case roll(trackID: UUID)
    /// A Step Sequencer's lane (cursor = step index).
    case sequencer(mainID: UUID, rowID: UUID)

    /// The cursor carries over between two targets: the same roll track, or the same sequencer
    /// (another lane of it keeps the step, so a beat is built lane by lane).
    func sharesCursor(with other: StepTarget?) -> Bool {
        switch (self, other) {
        case (.roll(let a), .roll(let b)?): return a == b
        case (.sequencer(let a, _), .sequencer(let b, _)?): return a == b
        default: return false
        }
    }
}

/// The entry cursor and the chord being held.
struct StepCursor: Equatable {
    var position: Double = 0
    /// Where the keys held now went in (nil = no entered key is held).
    var chordAt: Double? = nil
    var held: Set<Int> = []

    /// A key went down: the position its note goes in. The first key of a chord moves the cursor on;
    /// keys pressed while it is held join it.
    mutating func press(_ pitch: Int, advance: Double, wrap: Double?) -> Double {
        if let at = chordAt, !held.isEmpty {
            held.insert(pitch)
            return at
        }
        let at = position
        chordAt = at
        held = [pitch]
        position = StepInput.moved(position, by: advance, wrap: wrap)
        return at
    }

    /// The key came up; the chord ends with its last key.
    mutating func release(_ pitch: Int) {
        held.remove(pitch)
        if held.isEmpty { chordAt = nil }
    }

    /// REST / BACK (→ / ←, the pedal): moves the cursor and ends any chord.
    mutating func move(by amount: Double, wrap: Double?) {
        chordAt = nil
        held = []
        position = StepInput.moved(position, by: amount, wrap: wrap)
    }

    mutating func jump(to p: Double) {
        chordAt = nil
        held = []
        position = max(0, p)
    }

    /// The key pressed last joined a chord already held.
    var inChord: Bool { held.count > 1 }
}

/// One entry, kept so Delete can take it back (newest last).
struct StepEntry: Equatable {
    var target: StepTarget
    var at: Double
    var noteIDs: [UUID]
}

/// The region a piano roll entry lands in.
enum StepRegionPick: Equatable {
    /// The clip under the cursor.
    case existing(UUID)
    /// The clip that ends less than a bar before the cursor: it grows to hold the note.
    case grow(UUID)
    /// No clip near: a new one starting at the cursor's bar.
    case new(start: Double)
}

enum StepInput {
    static let eps = 1e-6
    /// Entries Delete can take back.
    static let historyLimit = 256

    /// The cursor moved `amount`; `wrap` (the pattern's step count) wraps it, else it stops at 0.
    static func moved(_ position: Double, by amount: Double, wrap: Double?) -> Double {
        if let w = wrap, w > 0 {
            let p = (position + amount).truncatingRemainder(dividingBy: w)
            let wrapped = p < -eps ? p + w : p
            return abs(wrapped - w) < eps ? 0 : max(0, wrapped)
        }
        return max(0, position + amount)
    }

    /// A playhead set by hand becomes the cursor on the nearest line of the step grid.
    static func snapped(_ beat: Double, size: StepSize) -> Double {
        let s = size.beats
        guard s > 0 else { return max(0, beat) }
        return max(0, (beat / s).rounded() * s)
    }

    /// The clip a note entered at `beat` goes into (song beats). `preferred` (the clip the roll
    /// shows) wins when it holds the beat too.
    static func regionPick(_ regions: [(id: UUID, start: Double, end: Double)], at beat: Double,
                           beatsPerBar: Double, preferred: UUID?) -> StepRegionPick {
        let holding = regions.filter { $0.start <= beat + eps && beat < $0.end - eps }
        if let p = preferred, holding.contains(where: { $0.id == p }) { return .existing(p) }
        if let r = holding.max(by: { $0.start < $1.start }) { return .existing(r.id) }
        if let before = regions.filter({ $0.end <= beat + eps }).max(by: { $0.end < $1.end }),
           beat - before.end < beatsPerBar - eps {
            return .grow(before.id)
        }
        let bar = max(beatsPerBar, eps)
        return .new(start: max(0, (beat / bar + eps).rounded(.down) * bar))
    }

    /// A song beat as the clip's content beat.
    static func contentBeat(_ songBeat: Double, regionStart: Double, offset: Double) -> Double {
        songBeat - regionStart + offset
    }

    /// The clip's length (and loop length, for a clip looped by the Loop tool) after a note ending
    /// at `noteEnd` (song beats) went in: grown in whole bars from the clip's start, never shrunk.
    static func grown(start: Double, length: Double, offset: Double, loopLength: Double, looped: Bool,
                      noteEnd: Double, beatsPerBar: Double) -> (length: Double, loopLength: Double) {
        let bar = max(beatsPerBar, eps)
        var newLength = length
        if noteEnd > start + length + eps {
            newLength = ((noteEnd - start) / bar - eps).rounded(.up) * bar
        }
        var newLoop = loopLength
        let contentEnd = noteEnd - start + offset
        if looped && loopLength > 0 && contentEnd > loopLength + eps {
            newLoop = (contentEnd / bar - eps).rounded(.up) * bar
        }
        return (newLength, newLoop)
    }

    /// The cursor for the bar: bar.beat.sixteenth, counted from 1.
    static func positionText(_ beat: Double, beatsPerBar: Double) -> String {
        let bpb = max(1, beatsPerBar)
        let b = max(0, beat) + eps
        let bar = Int((b / bpb).rounded(.down))
        let inBar = b - Double(bar) * bpb
        let beatN = Int(inBar.rounded(.down))
        let sixteenth = Int(((inBar - Double(beatN)) * 4).rounded(.down))
        return "\(bar + 1).\(beatN + 1).\(sixteenth + 1)"
    }

    /// The sequencer's readout: STEP 5 / 32.
    static func stepText(_ position: Double, steps: Int) -> String {
        "STEP \(Int((position + eps).rounded(.down)) + 1) / \(steps)"
    }

    // MARK: Events from the MIDI input

    /// What a MIDI message is to Step Input.
    enum Event: Equatable { case noteOn(Int, velocity: Int), noteOff(Int), pedal(down: Bool), other }

    static func event(status: UInt8, data1: UInt8, data2: UInt8) -> Event {
        switch status & 0xF0 {
        case 0x90 where data2 > 0: return .noteOn(Int(data1), velocity: Int(data2))
        case 0x90, 0x80: return .noteOff(Int(data1))
        case 0xB0 where data1 == 64: return .pedal(down: data2 >= 64)
        default: return .other
        }
    }

    /// The sustain pedal is Step Input's rest key: it never reaches the instrument then.
    static func isRestPedal(status: UInt8, data1: UInt8) -> Bool { status & 0xF0 == 0xB0 && data1 == 64 }

    /// Messages Step Input listens to (notes and the pedal).
    static func listens(status: UInt8, data1: UInt8) -> Bool {
        let c = status & 0xF0
        return c == 0x90 || c == 0x80 || isRestPedal(status: status, data1: data1)
    }

    /// Entering happens only while the transport is stopped and no take runs.
    static func entryOpen(playing: Bool, recording: Bool) -> Bool { !playing && !recording }

    /// The playhead was moved by hand since the last entry (a locate this feature made doesn't count,
    /// whether the engine has reached it yet or not).
    static func playheadMovedByHand(now: Double, seen: Double?, located: Double?) -> Bool {
        guard let seen else { return false }
        if abs(now - seen) < eps { return false }
        if let located, abs(now - located) < eps { return false }
        return true
    }
}
