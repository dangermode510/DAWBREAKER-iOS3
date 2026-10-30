// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - What the roll holds
//
// One note model everywhere: the grid draws it, the engine plays it, the MIDI file writer
// exports it and presets restore it. Time is in ticks at 960 per quarter note.

enum Ticks {
    static let ppq = 960
    static let quarter = 960
    static let bar = 960 * 4
}

struct Note: Codable, Hashable, Identifiable {
    var id: UInt32
    var pitch: Int          // MIDI 0...127
    var start: Int          // ticks from the clip start
    var length: Int         // ticks
    var velocity: Int       // 1...127
    var channel: Int = 0    // 0...15 (MIDI channel 1...16)
    var muted: Bool = false
    var mpe: Int = 64       // per-note timbre (CC74), the MPE lane

    var end: Int { start + length }
}

/// A point on a continuous lane (pitch bend, sustain, mod). Values are 0...1; pitch bend's
/// centre is 0.5.
struct LanePoint: Codable, Hashable {
    var tick: Int
    var value: Float
}

enum LaneKind: Int, Codable, CaseIterable, Identifiable {
    case velocity, pitchBend, sustain, mod, mpe
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .velocity: return "Velocity"
        case .pitchBend: return "Pitch Bend"
        case .sustain: return "Sustain"
        case .mod: return "Mod"
        case .mpe: return "MPE"
        }
    }
    /// Per-note lanes draw a lollipop per note; the others draw a curve.
    var perNote: Bool { self == .velocity || self == .mpe }
    /// The MIDI controller a continuous lane goes out on (pitch bend goes out as pitch bend).
    var controller: Int? {
        switch self {
        case .sustain: return 64
        case .mod: return 1
        default: return nil
        }
    }
}

struct Lanes: Codable, Hashable {
    var pitchBend: [LanePoint] = []
    var sustain: [LanePoint] = []
    var mod: [LanePoint] = []

    subscript(kind: LaneKind) -> [LanePoint] {
        get {
            switch kind {
            case .pitchBend: return pitchBend
            case .sustain: return sustain
            case .mod: return mod
            default: return []
            }
        }
        set {
            switch kind {
            case .pitchBend: pitchBend = newValue
            case .sustain: sustain = newValue
            case .mod: mod = newValue
            default: break
            }
        }
    }
}

struct Clip: Codable, Hashable {
    var name: String
    var notes: [Note] = []
    var lanes = Lanes()
    var bars: Int = 4
    var channel: Int = 0      // the MIDI channel this clip plays out on
    var nextNoteID: UInt32 = 1

    func lengthTicks(barTicks: Int) -> Int { bars * barTicks }

    mutating func add(pitch: Int, start: Int, length: Int, velocity: Int, muted: Bool = false, mpe: Int = 64) -> Note {
        let note = Note(id: nextNoteID, pitch: pitch, start: start, length: length, velocity: velocity,
                        channel: channel, muted: muted, mpe: mpe)
        nextNoteID &+= 1
        notes.append(note)
        return note
    }
}

/// FL Studio's snap list. A step is a 16th (four per beat); Line follows the zoom, Cell drops a
/// note to the start of the grid cell it lands in, None is free.
enum SnapValue: Int, Codable, CaseIterable, Identifiable {
    case line, cell, none
    case bar, beat, halfBeat, thirdBeat, quarterBeat, sixthBeat
    case step, halfStep, thirdStep, quarterStep, sixthStep

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .line: return "Line"
        case .cell: return "Cell"
        case .none: return "None"
        case .bar: return "Bar"
        case .beat: return "Beat"
        case .halfBeat: return "1/2 beat"
        case .thirdBeat: return "1/3 beat"
        case .quarterBeat: return "1/4 beat"
        case .sixthBeat: return "1/6 beat"
        case .step: return "Step"
        case .halfStep: return "1/2 step"
        case .thirdStep: return "1/3 step"
        case .quarterStep: return "1/4 step"
        case .sixthStep: return "1/6 step"
        }
    }

    /// Ticks per division for the fixed values (0 for Line, Cell and None, which need the zoom).
    var fixedTicks: Int {
        let q = Ticks.quarter
        switch self {
        case .line, .cell, .none: return 0
        case .bar: return Ticks.bar
        case .beat: return q
        case .halfBeat: return q / 2
        case .thirdBeat: return q / 3
        case .quarterBeat: return q / 4
        case .sixthBeat: return q / 6
        case .step: return q / 4
        case .halfStep: return q / 8
        case .thirdStep: return q / 12
        case .quarterStep: return q / 16
        case .sixthStep: return q / 24
        }
    }

    /// The finest grid line the roll draws at this zoom: what Line and Cell snap to.
    static func lineTicks(barsVisible: Double, barTicks: Int) -> Int {
        let pxPerBar = 1042.0 / max(0.25, barsVisible)
        let q = Ticks.quarter
        for division in [q / 16, q / 8, q / 4, q / 2, q, barTicks] where pxPerBar / Double(barTicks) * Double(division) >= 14 {
            return division
        }
        return barTicks
    }

    /// Ticks per division at the current zoom (0 = free).
    func ticks(barsVisible: Double, barTicks: Int) -> Int {
        switch self {
        case .none: return 0
        case .line, .cell: return Self.lineTicks(barsVisible: barsVisible, barTicks: barTicks)
        default: return fixedTicks
        }
    }

    /// Where a tick lands: Cell goes to the start of its cell, the others to the nearest division.
    func snapped(_ tick: Int, barsVisible: Double, barTicks: Int) -> Int {
        let step = ticks(barsVisible: barsVisible, barTicks: barTicks)
        guard step > 0 else { return tick }
        if self == .cell { return (tick / step) * step }
        return Int((Double(tick) / Double(step)).rounded()) * step
    }

    /// The start of the division a tick is in (where a drawn note begins).
    func floor(_ tick: Int, barsVisible: Double, barTicks: Int) -> Int {
        let step = ticks(barsVisible: barsVisible, barTicks: barTicks)
        guard step > 0 else { return tick }
        return (tick / step) * step
    }

    /// The Length menu: the fixed values only; Line / Cell / None mean a step.
    static var lengths: [SnapValue] { allCases.filter { $0.fixedTicks > 0 } }
    var noteLength: Int { fixedTicks > 0 ? fixedTicks : Ticks.quarter / 4 }

    /// Old presets saved the previous list; anything unknown becomes Step.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(Int.self)
        self = SnapValue(rawValue: raw) ?? .step
    }
}

enum Tool: Int, Codable, CaseIterable, Identifiable {
    case select, draw, paint, erase, slice, join, mute
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .select: return "Select"
        case .draw: return "Draw"
        case .paint: return "Paint"
        case .erase: return "Erase"
        case .slice: return "Slice"
        case .join: return "Join"
        case .mute: return "Mute"
        }
    }
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .draw: return "pencil"
        case .paint: return "paintbrush.fill"
        case .erase: return "eraser.fill"
        case .slice: return "scissors"
        case .join: return "link"
        case .mute: return "speaker.slash.fill"
        }
    }
}

enum ColorMode: Int, Codable, CaseIterable, Identifiable {
    case velocity, channel, pitchClass, clip
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .velocity: return "Velocity"
        case .channel: return "Channel"
        case .pitchClass: return "Pitch"
        case .clip: return "Clip"
        }
    }
}

enum ChordType: Int, Codable, CaseIterable, Identifiable {
    case triad, seventh, ninth, sus
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .triad: return "Triad"
        case .seventh: return "7th"
        case .ninth: return "9th"
        case .sus: return "Sus"
        }
    }
}

enum Voicing: Int, Codable, CaseIterable, Identifiable {
    case close, open, drop2, spread
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .close: return "Close"
        case .open: return "Open"
        case .drop2: return "Drop 2"
        case .spread: return "Spread"
        }
    }
}

/// The three GENERATE buttons. They follow the clip tab: on Melody they are Melody / Arp / Rhythm,
/// on Chords they are Chords / Arp / Pads, on Bass they are Bass / Walk / Rhythm.
enum GenKind: Int, Codable, CaseIterable, Identifiable {
    case melody, arp, rhythm
    var id: Int { rawValue }
    var title: String { title(forClip: 0) }
    func title(forClip clip: Int) -> String {
        switch (clip, self) {
        case (1, .melody): return "Chords"
        case (1, .rhythm): return "Pads"
        case (2, .melody): return "Bass"
        case (2, .arp): return "Walk"
        case (_, .melody): return "Melody"
        case (_, .arp): return "Arp"
        case (_, .rhythm): return "Rhythm"
        }
    }
}

enum LaneTool: Int, Codable { case draw, ramp }

/// Everything a preset restores and the host saves with the project.
struct RollState: Codable, Hashable {
    var clips: [Clip] = [Clip(name: "Melody", channel: 0), Clip(name: "Chords", channel: 1), Clip(name: "Bass", channel: 2)]
    var activeClip: Int = 0

    // Scale
    var scaleRoot: Int = 2                       // D
    var scaleName: String = "Natural Minor"
    var scaleLock: Bool = true
    var chordMode: Bool = false                  // one key = one chord of the key (C3 = I)

    // Chord stamps
    var chordType: ChordType = .triad
    var chordDegree: Int = 1                     // 1...7
    var voicing: Voicing = .close

    // Generate
    var genKind: GenKind = .melody
    var seed: Int = 24
    /// The style per clip (Melody, Chords, Bass); optional so presets from before styles still open.
    var genStyles: [GenStyle]? = [.trapRnb, .trapRnb, .trapRnb]

    func genStyle(forClip clip: Int) -> GenStyle {
        guard let styles = genStyles, styles.indices.contains(clip) else { return .trapRnb }
        return styles[clip]
    }
    mutating func setGenStyle(_ style: GenStyle, forClip clip: Int) {
        var styles = genStyles ?? [.trapRnb, .trapRnb, .trapRnb]
        while styles.count < 3 { styles.append(.trapRnb) }
        if styles.indices.contains(clip) { styles[clip] = style }
        genStyles = styles
    }

    // Expression (the right panel sliders) and playback
    var humanizeMs: Float = 12
    var strumMs: Float = 18
    var flamMs: Float = 6
    var swing: Float = 54                        // 50 = straight ... 75
    var transpose: Int = 0                       // semitones added on playback / export (TRANSPOSE buttons move notes; this is the host parameter)

    // Editing
    var tool: Tool = .draw
    var snap: SnapValue = .step
    var noteLength: SnapValue = .step
    var colorMode: ColorMode = .velocity
    var ghosts: Bool = true
    var timeHandles: Bool = true
    var laneKind: LaneKind = .velocity
    var laneTool: LaneTool = .draw
    var laneController: Int = 1                  // the CC the ▾ next to Ramp picks for the Mod lane

    // Transport
    var tempo: Double = 92
    var timeSigNum: Int = 4
    var timeSigDen: Int = 4
    var hostSync: Bool = true
    var loopStart: Int = 0                       // ticks
    var loopEnd: Int = Ticks.bar * 4

    // View
    var lowNote: Int = 48                        // the bottom row (C3)
    var barsVisible: Double = 4
    var scrollTick: Double = 0

    // Standalone
    var previewSynth: Bool = true
    var metronome: Bool = true
    var countInBars: Int = 1
    var midiOutEnabled: Bool = true
    var playAllClips: Bool = true                // standalone hears Melody + Chords + Bass; a plug-in instance plays its active clip
    var mpeMode: Bool = false                    // notes go out on rotating channels 2...16 with CC74 per note

    var clip: Clip {
        get { clips[min(max(activeClip, 0), clips.count - 1)] }
        set { clips[min(max(activeClip, 0), clips.count - 1)] = newValue }
    }

    var ticksPerBar: Int { Ticks.quarter * 4 * timeSigNum / max(1, timeSigDen) }
}
