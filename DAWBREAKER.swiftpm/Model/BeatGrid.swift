// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The Step Sequencer, the pure part (2026-11-09 rebuild)
//
// A step sequencer is a Summing Stack (Model/Session+BeatSequencer.swift): its main (SEQ n) carries
// `BeatSequencer` (length, swing, humanize, kit, pattern, where PIANO ROLL puts clips next); every
// subtrack is one LANE, a Q-Sampler track (one shot, its sound on C3).
//
// The NOTES ARE THE STEPS, kept in the lane itself (`BeatLane.pattern`), not in a clip: the grid
// reads them (`cells`) and every grid edit writes them (`withStep`, `withRepeats`, fills, humanize …).
// The sequencer makes no MIDI clips on its own. A lane that is on plays its pattern on a loop
// (`auditionRegion`: through the cycle when Cycle is on, else from bar 1 to the song's end),
// window open, hidden or closed (`lanePlays`). A lane's track plays from ONE source (`laneSource`):
// Pattern Mode plays the lanes' steps only; Song Mode plays a track's clips unless its lane
// overrides them (`BeatLane.overrides`, back with Back to Arrangement).
// PIANO ROLL turns the pattern into clips (`clip`),
// one per lane with steps, each on its own lane at the cycle's first bar, or after that lane's
// own clips already there (`lanePlaceBeat`); other lanes' clips never move it.
//
//   step i          a note starting within half a step of i × 1/16 (its OFFSET, −49 … +50 %)
//   note repeats    shorter notes starting inside the same step (pull DOWN on a lit step: 2 … 8)
//   swing           not written into the notes: the region's `swing` delays every off 16th when it
//                   plays (`GrooveSwing.warp`), so the piano roll keeps the notes on the grid
//   humanize        written into the notes: small random moves in velocity and timing
//   length          any 1 … 64 steps (the menu lists the 3-, 4-, 5- and 7-step families)
//
// Only Foundation, Region and MidiNote are used here, so tools/beatseq/check.sh compiles it on Linux.

/// The kit sounds a lane can be (the drum kits' pad order; DrumPatterns.json names lanes by key).
enum DrumPad: Int, CaseIterable, Codable {
    case kick, snare, clap, rim, hat, openHat, bass808, perc1, perc2, tomLow, tomHigh, cymbal

    var title: String {
        switch self {
        case .kick: return "KICK"
        case .snare: return "SNARE"
        case .clap: return "CLAP"
        case .rim: return "RIM"
        case .hat: return "HI HATS"
        case .openHat: return "OPEN HAT"
        case .bass808: return "808"
        case .perc1: return "PERC 1"
        case .perc2: return "PERC 2"
        case .tomLow: return "LOW TOM"
        case .tomHigh: return "HIGH TOM"
        case .cymbal: return "CYMBAL"
        }
    }

    /// The pattern file's lane keys.
    static let laneKeys: [String: DrumPad] = ["k": .kick, "s": .snare, "c": .clap, "r": .rim, "h": .hat, "o": .openHat,
                                              "b": .bass808, "p1": .perc1, "p2": .perc2, "lt": .tomLow, "ht": .tomHigh, "cr": .cymbal]

    var laneKey: String? { DrumPad.laneKeys.first { $0.value == self }?.key }
}

/// A pattern from the pattern bank (Resources/DrumKits/DrumPatterns.json): one character a step.
///   X accent · x hit · o soft · g ghost · r / t / q a 2 / 3 / 4 note repeat · . rest
///   808 lane ("b"): 0–9, a, b, c = semitones up, A–L = 1–12 down, "-" holds the note.
struct DrumPattern: Decodable, Equatable {
    let style: String
    let name: String
    let bpm: Double
    /// Swing percent (50 = straight).
    let swing: Double
    let lanes: [String: String]
    var shift: [String: Double]? = nil
    var swingLanes: [String: Double]? = nil
    var ghostChance: [String: Double]? = nil
}

/// A kit (Resources/DrumKits/DrumKits.json): its sounds by pad.
struct DrumKit: Decodable, Equatable, Identifiable {
    struct Sound: Decodable, Equatable {
        let pad: Int
        let file: String
        let name: String
    }
    let id: String
    let name: String
    /// VINTAGE (acoustic drums only), MODERN, TEXTURE or DRUM MACHINE ERA (DrumKitLibrary.Bank).
    var bank: String = "MODERN"
    let tab: String
    let genre: String
    /// Kept only so old projects still name their kit; never listed.
    var hidden: Bool = false
    let sounds: [Sound]

    init(id: String, name: String, bank: String = "MODERN", tab: String, genre: String, hidden: Bool = false, sounds: [Sound]) {
        self.id = id; self.name = name; self.bank = bank; self.tab = tab; self.genre = genre; self.hidden = hidden; self.sounds = sounds
    }

    private enum CodingKeys: String, CodingKey { case id, name, bank, tab, genre, hidden, sounds }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        bank = try c.decodeIfPresent(String.self, forKey: .bank) ?? "MODERN"
        tab = try c.decode(String.self, forKey: .tab)
        genre = try c.decode(String.self, forKey: .genre)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        sounds = try c.decode([Sound].self, forKey: .sounds)
    }
}

/// On a step sequencer's main track (`Track.sequencer`).
struct BeatSequencer: Codable, Equatable {
    /// Pattern length in 1/16 steps: 16, 32 or 64.
    var steps = 32
    /// Songs from before 2026-11-11 kept a lane's steps in a region starting here: such a lane
    /// shows that region's notes until its pattern is first edited (`Session.lanePattern`).
    var patternStartBeat = 0.0
    /// Where earlier builds put the next PIANO ROLL clips. No longer used for placing (each lane
    /// places on its own, `BeatGrid.lanePlaceBeat`); kept so songs open and save unchanged.
    var nextPlaceBeat: Double? = nil
    var placedCycle: [Double]? = nil
    /// SWING: every off 16th plays late by this fraction of a step (0 … 0.5) while on.
    var swing = 0.25
    var swingOn = false
    /// HUMANIZE's amount (0 … 1): how far one press moves velocity and timing.
    var humanize = 0.35
    /// HALF TIME: the pattern plays at half speed: every step lasts an 1/8 instead of a 1/16, so
    /// the pattern spans twice the bars at the same project tempo. The steps never change; the
    /// loop, the playhead and the clips PIANO ROLL / UPDATE make follow it, and SWING moves the
    /// off 1/8s instead of the off 1/16s.
    var halfTime = false
    /// The window's ON / OFF key (2026-11-26): off = no lane plays its steps anywhere (the window
    /// open, closed or in Pattern Mode); every lane's track plays its clips in the arrangement, so
    /// the pattern can change without the arrangement's notes doubling it. The toolbar's PIANO
    /// ROLL turns it off as it hands the steps over. Saved only while off.
    var stepsOff = false
    /// The kit and pattern last loaded (shown on the drop-downs).
    var kitID: String? = nil
    var patternName: String? = nil
    /// The pattern's playback settings (Model/StepSequencerRows.swift). nil = the default
    /// (1/16, Forward); every one saved only when set, so older songs open and save unchanged.
    var rate: StepRate? = nil
    var direction: StepDirection? = nil
    /// SWING on the off 8ths instead of the off 16ths.
    var swingEighths: Bool? = nil
    /// The pattern's key (root 0–11) and scale (Model/Scales.swift id); nil = the project's.
    var keyRoot: Int? = nil
    var scaleID: String? = nil
    /// Follow the project key: melodic and chord rows move with the song's key (on by default).
    var followKey: Bool? = nil
    var noTranspose: Bool? = nil
    var transpose: Int? = nil
    var scaleQuantize: Bool? = nil
    var legato: Bool? = nil
    /// MONO: lighting a step on a pitched row clears the other pitched rows' step there (steps
    /// already stacked stay until you edit them).
    var mono: Bool? = nil
    /// The beat grouping the ruler and keys show: 3, 4, 5 or 7 steps a beat (nil = 4, as 4/4).
    /// Only how the steps are drawn and which lengths the STEPS menu offers first; never the sound.
    var stepGroup: Int? = nil
    /// The MIDI channel every step plays on unless a row or step has its own (1–16).
    var midiChannel: Int? = nil
    /// Where pitched rows read chords: nil / off, the Chord Track, or a track's MIDI chords.
    var chordSource: StepChordSource? = nil
    /// Automation rows: values per step on a lane's controllers or parameters (never notes).
    var autoRows: [BeatAutoRow]? = nil

    /// The pattern length menu: the 3-, 4-, 5- and 7-step families (any 1 … 64 can be typed).
    static let lengthFamilies: [(title: String, steps: [Int])] = [
        ("3", [3, 6, 12, 24, 48]), ("4", [4, 8, 16, 32, 64]), ("5", [5, 10, 20, 40]), ("7", [7, 14, 28, 56])
    ]
    static let maxSteps = 64
    static let stepsPerBar = 16
    static let stepBeats = 0.25
    static let maxLanes = 32

    init(steps: Int = 32, patternStartBeat: Double = 0) {
        self.steps = BeatSequencer.fitSteps(steps)
        self.patternStartBeat = max(0, patternStartBeat)
    }

    private enum CodingKeys: String, CodingKey {
        case steps, patternStartBeat, swing, swingOn, humanize, halfTime, stepsOff, kitID, patternName, nextPlaceBeat, placedCycle
        case rate, direction, swingEighths, keyRoot, scaleID, followKey, noTranspose, transpose, scaleQuantize, legato, mono, midiChannel
        case chordSource, autoRows, stepGroup
    }
    /// Projects from before the 2026-11-09 rebuild saved a length in bars (1, 2 or 4).
    private enum LegacyKeys: String, CodingKey { case bars }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        if let s = try? c.decodeIfPresent(Int.self, forKey: .steps) {
            steps = BeatSequencer.fitSteps(s)
        } else {
            steps = BeatSequencer.fitSteps(((try? legacy.decodeIfPresent(Int.self, forKey: .bars)) ?? 2) * BeatSequencer.stepsPerBar)
        }
        patternStartBeat = max(0, (try? c.decodeIfPresent(Double.self, forKey: .patternStartBeat)) ?? 0)
        swing = min(0.5, max(0, (try? c.decodeIfPresent(Double.self, forKey: .swing)) ?? 0.25))
        // Before the rebuild swing was written into the notes, so an old stack starts with SWING
        // off (its notes already swing; on would swing them twice).
        let rebuilt = c.contains(.steps)
        swingOn = rebuilt ? ((try? c.decodeIfPresent(Bool.self, forKey: .swingOn)) ?? false) : false
        humanize = min(1, max(0, (try? c.decodeIfPresent(Double.self, forKey: .humanize)) ?? 0.35))
        halfTime = (try? c.decodeIfPresent(Bool.self, forKey: .halfTime)) ?? false
        stepsOff = (try? c.decodeIfPresent(Bool.self, forKey: .stepsOff)) ?? false
        kitID = (try? c.decodeIfPresent(String.self, forKey: .kitID)) ?? nil
        patternName = (try? c.decodeIfPresent(String.self, forKey: .patternName)) ?? nil
        nextPlaceBeat = (try? c.decodeIfPresent(Double.self, forKey: .nextPlaceBeat)) ?? nil
        placedCycle = (try? c.decodeIfPresent([Double].self, forKey: .placedCycle)) ?? nil
        rate = (try? c.decodeIfPresent(StepRate.self, forKey: .rate)) ?? nil
        direction = (try? c.decodeIfPresent(StepDirection.self, forKey: .direction)) ?? nil
        swingEighths = (try? c.decodeIfPresent(Bool.self, forKey: .swingEighths)) ?? nil
        keyRoot = (try? c.decodeIfPresent(Int.self, forKey: .keyRoot)) ?? nil
        scaleID = (try? c.decodeIfPresent(String.self, forKey: .scaleID)) ?? nil
        followKey = (try? c.decodeIfPresent(Bool.self, forKey: .followKey)) ?? nil
        noTranspose = (try? c.decodeIfPresent(Bool.self, forKey: .noTranspose)) ?? nil
        transpose = (try? c.decodeIfPresent(Int.self, forKey: .transpose)) ?? nil
        scaleQuantize = (try? c.decodeIfPresent(Bool.self, forKey: .scaleQuantize)) ?? nil
        legato = (try? c.decodeIfPresent(Bool.self, forKey: .legato)) ?? nil
        mono = (try? c.decodeIfPresent(Bool.self, forKey: .mono)) ?? nil
        stepGroup = (try? c.decodeIfPresent(Int.self, forKey: .stepGroup)) ?? nil
        midiChannel = (try? c.decodeIfPresent(Int.self, forKey: .midiChannel)) ?? nil
        chordSource = (try? c.decodeIfPresent(StepChordSource.self, forKey: .chordSource)) ?? nil
        autoRows = (try? c.decodeIfPresent([BeatAutoRow].self, forKey: .autoRows)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(steps, forKey: .steps)
        try c.encode(patternStartBeat, forKey: .patternStartBeat)
        try c.encode(swing, forKey: .swing)
        try c.encode(swingOn, forKey: .swingOn)
        try c.encode(humanize, forKey: .humanize)
        if halfTime { try c.encode(halfTime, forKey: .halfTime) }
        if stepsOff { try c.encode(stepsOff, forKey: .stepsOff) }
        try c.encodeIfPresent(kitID, forKey: .kitID)
        try c.encodeIfPresent(patternName, forKey: .patternName)
        try c.encodeIfPresent(nextPlaceBeat, forKey: .nextPlaceBeat)
        try c.encodeIfPresent(placedCycle, forKey: .placedCycle)
        try c.encodeIfPresent(rate, forKey: .rate)
        try c.encodeIfPresent(direction, forKey: .direction)
        try c.encodeIfPresent(swingEighths, forKey: .swingEighths)
        try c.encodeIfPresent(keyRoot, forKey: .keyRoot)
        try c.encodeIfPresent(scaleID, forKey: .scaleID)
        try c.encodeIfPresent(followKey, forKey: .followKey)
        try c.encodeIfPresent(noTranspose, forKey: .noTranspose)
        try c.encodeIfPresent(transpose, forKey: .transpose)
        try c.encodeIfPresent(scaleQuantize, forKey: .scaleQuantize)
        try c.encodeIfPresent(legato, forKey: .legato)
        try c.encodeIfPresent(mono, forKey: .mono)
        try c.encodeIfPresent(stepGroup, forKey: .stepGroup)
        try c.encodeIfPresent(midiChannel, forKey: .midiChannel)
        try c.encodeIfPresent(chordSource, forKey: .chordSource)
        if let a = autoRows, !a.isEmpty { try c.encode(a, forKey: .autoRows) }
    }

    /// Any length from 1 to 64 steps.
    static func fitSteps(_ s: Int) -> Int { min(maxSteps, max(1, s)) }
    /// 16, 32 or 64: the length lighting a step past the end grows the pattern to.
    static func grownSteps(_ s: Int) -> Int { s > 32 ? 64 : (s > 16 ? 32 : 16) }

    /// Whole bars the pattern spans, at least 1 (a 12-step pattern spans 1).
    var bars: Int { max(1, Int((Double(steps) / Double(BeatSequencer.stepsPerBar)).rounded(.up))) }
    /// The pattern's step rate (1/16 unless set; 1/8 in HALF TIME).
    var stepRate: StepRate { rate ?? (halfTime ? .eighth : .sixteenth) }
    /// Whether anything beyond the plain looping pattern is in use (rates, directions, rows'
    /// own settings, conditions…): the lanes then play through `StepRender`.
    var usesAdvancedPlayback: Bool {
        (rate != nil && rate != .sixteenth) || (direction ?? .forward) != .forward || swingEighths == true || legato == true
            || (transpose ?? 0) != 0 || scaleQuantize == true || chordSource.map { $0 != .off } == true || midiChannel != nil
            || !(autoRows ?? []).isEmpty
    }
    /// The bars the pattern fills as it plays (twice `bars` in HALF TIME).
    var playedBars: Int { max(1, Int((patternLengthBeats / 4 - 1e-9).rounded(.up))) }
    /// How long one step plays, in beats: the pattern's rate (a 1/16, or a 1/8 in HALF TIME).
    var playedStepBeats: Double { stepRate.beats }
    /// How long the pattern plays before it loops, in beats (twice the steps' length in HALF TIME).
    var patternLengthBeats: Double { Double(steps) * playedStepBeats }
    /// The swing in force (0 while SWING is off): what the lanes' regions play with.
    var activeSwing: Double { swingOn ? swing : 0 }
}

/// On a lane's track (`Track.seqLane`): the kit pad it is (a kit swaps its sound; a pattern fills
/// it), its sound's name and its steps as notes (pattern beats from step 1). nil pad = a sound of
/// your own; nil pattern = a lane from before 2026-11-11 (its steps are in a region).
///
/// The steps and the clips PIANO ROLL makes of them are separate things (2026-11-13), and a
/// lane's track plays from ONE source at a time (2026-11-14, `BeatGrid.laneSource`):
///   soundOff   the lane's green lamp, the sequencer's own on / off. It never mutes or turns off
///              the track in the arrangement. nil = a lane from before 2026-11-13
///              (`Project.migrateLanePatterns` decides).
///   overrides  Song Mode, a lane whose track has clips in the arrangement: false / nil = the
///              arrangement has the track (its clips play, the lane is bypassed and drawn dimmed);
///              true = the lane's pattern plays over it (every clip on the track held quiet) until
///              Back to Arrangement. PIANO ROLL / UPDATE and any new clip on the track hand it back
///              to the arrangement. nil on a lane from before 2026-11-14 (migrated on open).
///   clipIDs    the clips PIANO ROLL / NEW made from this lane, oldest first: independent copies
///              of the steps (editing the steps never changes them), except UPDATE (which
///              rewrites the newest from the steps).
struct BeatLane: Codable, Equatable {
    var pad: DrumPad? = nil
    var sound: String? = nil
    var pattern: [MidiNote]? = nil
    var soundOff: Bool? = nil
    var clipIDs: [UUID]? = nil
    var overrides: Bool? = nil
    /// The note new steps and pattern parts sit on, when it isn't the sampler's root: the 808 lane
    /// starts on the project key's root in octave 3 (`BeatGrid.bassHome`). Only a default: the
    /// notes are free to move afterwards (piano roll, steps). nil = the sampler's root (C3).
    var home: Int? = nil
    /// What the steps hold beyond their notes (skip, rate, condition, channel, octave, repeat
    /// shape), by step (Model/StepSequencerRows.swift).
    var meta: [Int: BeatStepMeta]? = nil
    /// The row's own length, loop, rate, direction, kind and transposition.
    var row: BeatRowSettings? = nil
    /// The edit-mode subrows shown under the lane (opened with its disclosure arrow).
    var subrows: [StepEditMode]? = nil
    /// The lane's subrows show (its disclosure arrow).
    var expanded: Bool? = nil

    /// The lamp: the lane's sound plays in the sequencer.
    var isOn: Bool { !(soundOff ?? false) }

    /// Song Mode: the lane plays its steps (lamp on, and its track has no clips or it overrides them).
    func playsSteps(hasClips: Bool) -> Bool { isOn && (!hasClips || overrides == true) }

    /// The newest clip this lane made that is still on its track.
    func newestClip(in regions: [Region]) -> Region? {
        for id in (clipIDs ?? []).reversed() {
            if let r = regions.first(where: { $0.id == id && $0.kind == .midi }) { return r }
        }
        return nil
    }

    /// The lane's keys: ROLL alone, or UPDATE + NEW while its steps play with a clip out
    /// (overriding the arrangement, or Pattern Mode with the lamp on).
    func keys(regions: [Region], mode: PlaybackMode = .song) -> BeatLaneRollKeys {
        guard newestClip(in: regions) != nil else { return .roll }
        let source = BeatGrid.laneSource(self, hasClips: true, mode: mode)
        return source == .pattern || source == .override ? .updateOrNew : .roll
    }
}

/// What a lane's PIANO ROLL place shows.
enum BeatLaneRollKeys: Equatable { case roll, updateOrNew }

/// The transport's two playback states (saved with the song, `Project.playbackMode`).
///   song     the arrangement plays; each sequencer lane's track plays from one source: its clips
///            (the arrangement has it) or its steps (no clips yet, or it overrides them).
///   pattern  only the step sequencers sound: every lane with its lamp on plays its steps, every
///            clip in the arrangement is held quiet (live inputs still sound).
enum PlaybackMode: String, Codable, CaseIterable {
    case song, pattern

    var title: String { self == .song ? "Song" : "Pattern" }
    /// The control bar key's short label.
    var short: String { self == .song ? "SONG" : "PAT" }
}

/// Where a sequencer lane's track plays from right now (one source, never both).
enum LaneSource: Equatable {
    /// The lane's steps (no clips in the arrangement, or Pattern Mode).
    case pattern
    /// The lane's steps over its clips in the arrangement (held quiet until Back to Arrangement).
    case override
    /// The arrangement has the track: its clips play and the lane is bypassed (drawn dimmed).
    case arrangement
    /// The lamp is off: no steps (Song Mode with no clips, or Pattern Mode).
    case off

    /// The lane's steps play (its lit keys hop as the playhead plays them).
    var playsSteps: Bool { self == .pattern || self == .override }

    /// The short reason the lane shows in its name bar (nil = nothing to explain).
    var reason: String? {
        switch self {
        case .arrangement: return "ARRANGEMENT PLAYS · TAP LAMP TO PLAY PATTERN"
        case .override: return "PATTERN OVER ARRANGEMENT"
        case .pattern, .off: return nil
        }
    }
}

/// What the grid shows for one step, read from the lane's notes.
struct BeatStep: Equatable {
    var on = false
    var velocity = 100
    /// How many times the step plays (its notes' distinct starts).
    var repeats = 1
    var chance = 1.0
}

/// One step and the notes that make it.
struct BeatCell: Equatable {
    var step = BeatStep()
    var noteIDs: [UUID] = []
    /// The first note's start, content beats.
    var start = 0.0
}

/// The window's view of the steps: it shows 2 bars (32 steps) and,
/// once the window is stretched wide enough for 64 keys of `fourBarKeyWidth`, all 4 bars. The keys
/// stretch to fill the width shown. While 2 bars show, two fingers (or a trackpad / mouse scroll)
/// move to bars 3–4.
struct BeatViewport: Equatable {
    /// A key's width when the window opens (2 bars).
    static let openKeyWidth: CGFloat = 22
    /// The narrowest key: 2 bars never get smaller keys; 4 bars show once 64 keys fit at this width.
    static let fourBarKeyWidth: CGFloat = 13
    /// 2 bars at their narrowest and at the opening size; 4 bars at their narrowest.
    static let twoBarMinimum = CGFloat(2 * BeatSequencer.stepsPerBar) * fourBarKeyWidth
    static let twoBarOpening = CGFloat(2 * BeatSequencer.stepsPerBar) * openKeyWidth
    static let fourBarMinimum = CGFloat(BeatSequencer.maxSteps) * fourBarKeyWidth

    /// The grid's width on screen.
    let width: CGFloat
    /// How far the view is scrolled from step 1 (points).
    let scroll: CGFloat
    /// 2 or 4.
    let barsShown: Int
    /// One key's width (every key the same).
    let keyWidth: CGFloat

    init(available: CGFloat, scroll: CGFloat) {
        let a = max(0, available)
        barsShown = a >= BeatViewport.fourBarMinimum - 0.5 ? 4 : 2
        keyWidth = max(BeatViewport.fourBarKeyWidth, a / CGFloat(barsShown * BeatSequencer.stepsPerBar))
        width = a
        let content = CGFloat(BeatSequencer.maxSteps) * keyWidth
        self.scroll = min(max(0, scroll), max(0, content - a))
    }

    /// All 64 keys at this key width.
    var contentWidth: CGFloat { CGFloat(BeatSequencer.maxSteps) * keyWidth }

    /// Two fingers moved `dx` sideways: the keys follow the fingers.
    func scrolled(by dx: CGFloat) -> BeatViewport { BeatViewport(available: width, scroll: scroll - dx) }

    func x(ofStep i: Int) -> CGFloat { CGFloat(i) * keyWidth - scroll }

    func step(at x: CGFloat) -> Int? {
        guard x >= 0, x < width, keyWidth > 0 else { return nil }
        let k = Int(((x + scroll) / keyWidth).rounded(.down))
        return k >= 0 && k < BeatSequencer.maxSteps ? k : nil
    }

    var visibleSteps: Range<Int> {
        guard keyWidth > 0 else { return 0..<0 }
        let lo = max(0, Int((scroll / keyWidth).rounded(.down)))
        let hi = min(BeatSequencer.maxSteps, Int(((scroll + width) / keyWidth - 1e-6).rounded(.up)))
        return lo..<max(lo, hi)
    }

    var barsText: String {
        let r = visibleSteps
        guard !r.isEmpty else { return "" }
        let a = r.lowerBound / BeatSequencer.stepsPerBar + 1, b = (r.upperBound - 1) / BeatSequencer.stepsPerBar + 1
        return a == b ? "BAR \(a)" : "BARS \(a)–\(b)"
    }
}

/// Swing at playback: inside every 8th, the first 16th is stretched and the second squeezed so
/// the off 16th starts `amount` × 1/16 late. Notes between keep their order. Song beats in, song
/// beats out; `amount` 0 changes nothing.
enum GrooveSwing {
    /// `step`: the swung note value in beats (a 1/16; a 1/8 for a HALF TIME sequencer's regions).
    /// Self-contained: the engine checks lift this enum alone.
    static func warp(_ beat: Double, amount: Double, step: Double = 0.25) -> Double {
        guard amount > 0, step > 0 else { return beat }
        let late = min(0.5, amount) * step
        let pair = 2 * step
        let base = (beat / pair + 1e-12).rounded(.down) * pair
        let t = beat - base
        if t <= 1e-12 { return beat }
        let w = t < step ? t * (step + late) / step : (step + late) + (t - step) * (step - late) / step
        return base + w
    }
}

/// The hop a lit step gives in the sequencer window when the playhead plays it: the key lifts
/// out of its well fast and settles back (Editors/BeatSequencerView.swift › BeatLaneHops). Pure
/// timing, read from the song position each frame, so it lands with the sound (swing included)
/// and stops dead when the transport stops. Self-contained (tools/beatseq checks it on Linux).
enum BeatHop {
    /// One hop, in seconds: up in the first `rise` of it, eased back down in the rest.
    static let duration = 0.26
    static let rise = 0.3
    /// The highest a key lifts, in points (never past its well's edge).
    static let maxLift = 5.0

    /// How far up a key is (0…1) `t` seconds after its step played: 0 before and after the hop.
    static func lift(_ t: Double) -> Double {
        guard t >= 0, t < duration else { return 0 }
        let p = t / duration
        if p < rise {
            let u = 1 - p / rise
            return 1 - u * u
        }
        let u = (p - rise) / (1 - rise)
        return 1 - u * u * (3 - 2 * u)
    }

    /// Actual note starts, indexed by the original step, in fractions of the grid note.
    /// Chord notes at a shared onset become one hit. Chance is decided by MidiTrackPlayer;
    /// without a played-note readback, never depict a probabilistic note as a confirmed hit.
    struct Starts {
        let byStep: [[Double]]
        let earliest: Double
        let latest: Double

        init(notes: [MidiNote], count: Int) {
            let cells = BeatGrid.cells(notes, count: count)
            let byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            byStep = cells.enumerated().map { i, c in
                Array(Set(c.noteIDs.compactMap { id -> Double? in
                    guard let n = byID[id], !n.isMuted, (n.chance ?? 1) >= 1, n.velocity > 0 else { return nil }
                    return (n.startBeats - Double(i) * BeatGrid.step) / BeatGrid.step
                })).sorted()
            }
            let offsets = byStep.flatMap { $0 }
            earliest = min(0, offsets.min() ?? 0)
            latest = max(0, offsets.max() ?? 0)
        }
    }

    /// The plain looping region's real onsets, including offset, repeats, half time and swing.
    /// One step can have several onsets; display its strongest current hop, never a second
    /// overlaid key, so fast rolls overlap gracefully. No UI frame scans the whole pattern.
    static func scheduled(at beat: Double, steps: Int, stepBeats: Double, swing: Double, tempo: Double,
                          spanStart: Double = 0, starts: Starts) -> [(step: Int, ago: Double)] {
        guard beat >= 0, steps > 0, stepBeats > 0, tempo > 0, starts.byStep.count >= steps else { return [] }
        let reach = duration * tempo / 60
        let pattern = Double(steps) * stepBeats
        let first = max(0, Int(floor((beat - reach) / stepBeats - starts.latest - 0.5)) - 1)
        let last = max(first, Int(ceil(beat / stepBeats - starts.earliest)) + 1)
        var strongest: [Int: Double] = [:]
        for raw in first...last {
            let i = raw % steps, loop = raw / steps
            for offset in starts.byStep[i] {
                let local = (Double(i) + offset) * stepBeats
                guard local >= 0, local < pattern else { continue }
                let songBeat = spanStart + Double(loop) * pattern + local
                let on = GrooveSwing.warp(songBeat, amount: swing, step: stepBeats) - spanStart
                remember(i, age: beat - on, tempo: tempo, in: &strongest)
            }
        }
        return ordered(strongest)
    }

    private static let longestTick = StepRate.all.map(\.beats).max() ?? 6

    /// The advanced renderer's real onsets: use the same ordered row ticks and conditions,
    /// scale offsets/repeats to each tick's rate, then apply the same swing law. Binary search
    /// confines each display frame to the recent window rather than the whole song.
    static func scheduled(at beat: Double, length: Double, ticks: [StepRender.Tick], meta: [Int: BeatStepMeta],
                          pattern: StepPatternSettings, tempo: Double, starts: Starts) -> [(step: Int, ago: Double)] {
        guard beat >= 0, beat < length, tempo > 0, let final = ticks.last else { return [] }
        let reach = duration * tempo / 60
        let back = reach + starts.latest * longestTick + max(0, pattern.swingStep) * 0.5
        let ahead = -starts.earliest * longestTick
        let passes = final.pass + 1
        var lo = 0, hi = ticks.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ticks[mid].beat < beat - back { lo = mid + 1 } else { hi = mid }
        }
        var strongest: [Int: Double] = [:]
        for tk in ticks[lo...] {
            if tk.beat > beat + ahead { break }
            guard starts.byStep.indices.contains(tk.step), meta[tk.step]?.skip != true else { continue }
            if let condition = meta[tk.step]?.condition, !condition.plays(pass: tk.pass, passes: passes) { continue }
            for offset in starts.byStep[tk.step] {
                let raw = tk.beat + offset * tk.length
                guard raw >= -1e-9, raw < length - 1e-9 else { continue }
                let on = GrooveSwing.warp(max(0, raw), amount: pattern.swing, step: pattern.swingStep)
                remember(tk.step, age: beat - on, tempo: tempo, in: &strongest)
            }
        }
        return ordered(strongest)
    }

    private static func remember(_ i: Int, age: Double, tempo: Double, in strongest: inout [Int: Double]) {
        let ago = age * 60 / tempo
        guard ago >= 0, ago < duration else { return }
        if strongest[i].map({ lift($0) > lift(ago) }) == true { return }
        strongest[i] = ago
    }

    private static func ordered(_ strongest: [Int: Double]) -> [(step: Int, ago: Double)] {
        strongest.map { (step: $0.key, ago: $0.value) }.sorted { $0.ago < $1.ago }
    }

    /// The steps hopping now, and how long ago each played (seconds). `at`: where the song is
    /// in the looping pattern, in steps (BeatGrid.position); `sinceStart`: beats since the loop
    /// began, so a step from before the playhead got there never hops; `swing`: the played swing.
    static func hops(at: Double, sinceStart: Double, steps: Int, stepBeats: Double, swing: Double,
                     tempo: Double, lit: (Int) -> Bool) -> [(step: Int, ago: Double)] {
        guard steps > 0, stepBeats > 0, tempo > 0, at >= 0 else { return [] }
        let secondsPerBeat = 60 / tempo
        let reach = duration / secondsPerBeat
        let now = at * stepBeats
        let pattern = Double(steps) * stepBeats
        let back = min(steps, Int((reach / stepBeats).rounded(.up)) + 1)
        let here = Int(at.rounded(.down))
        var out: [(step: Int, ago: Double)] = []
        for raw in stride(from: here, to: here - back, by: -1) {
            let k = ((raw % steps) + steps) % steps
            guard lit(k) else { continue }
            let loops = Double((raw - k) / steps)
            let ago = now - (GrooveSwing.warp(Double(k) * stepBeats, amount: swing, step: stepBeats) + loops * pattern)
            guard ago >= 0, ago < reach, ago <= sinceStart + 1e-9 else { continue }
            out.append((k, ago * secondsPerBeat))
        }
        return out
    }
}

enum BeatGrid {
    static let step = BeatSequencer.stepBeats
    private static let eps = 1e-9

    // MARK: Notes → steps

    /// The steps of a lane, read from its pattern region's notes (content beats from `offset`).
    /// A note lights the step it starts nearest (up to half a step early or late: its offset);
    /// shorter notes starting inside that step, and notes starting with it, are the step's
    /// repeats / chord. Steps past `count` are empty.
    static func cells(_ notes: [MidiNote], offset: Double = 0, count: Int = BeatSequencer.maxSteps) -> [BeatCell] {
        var out = Array(repeating: BeatCell(), count: max(0, count))
        var last: Int? = nil
        var starts: [Int: [Double]] = [:]
        for n in notes.sorted(by: { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }) {
            let c = n.startBeats - offset
            guard c >= -eps else { continue }
            if let l = last, c < out[l].start + step - eps, abs(c - out[l].start) < eps || n.lengthBeats < step * 0.95 {
                out[l].noteIDs.append(n.id)
                if !(starts[l] ?? []).contains(where: { abs($0 - c) < eps }) { starts[l, default: []].append(c) }
                continue
            }
            let i = Int((c / step + 0.5 - 1e-6).rounded(.down))
            guard i >= 0, i < out.count else { last = nil; continue }
            if out[i].step.on {
                out[i].noteIDs.append(n.id)
                continue
            }
            out[i] = BeatCell(step: BeatStep(on: true, velocity: n.velocity, repeats: 1, chance: n.chance ?? 1),
                              noteIDs: [n.id], start: c)
            starts[i] = [c]
            last = i
        }
        for (i, s) in starts { out[i].step.repeats = max(1, s.count) }
        return out
    }

    /// The pitch new steps get: the lane's most used pitch (it follows a lane moved in the piano
    /// roll), else `home` (the note its sampler plays the sound at its own pitch).
    static func lanePitch(_ notes: [MidiNote], home: Int) -> Int {
        guard !notes.isEmpty else { return home }
        var count: [Int: Int] = [:]
        for n in notes { count[n.pitch, default: 0] += 1 }
        return count.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key ?? home
    }

    // MARK: Step edits (notes in, notes out)

    /// Lights (a note of one step at `velocity` on `pitch`) or clears (every note of the step) step `i`.
    static func withStep(_ notes: [MidiNote], _ i: Int, on: Bool, velocity: Int, pitch: Int, count: Int) -> [MidiNote] {
        guard i >= 0, i < count else { return notes }
        let cell = cells(notes, count: count)[i]
        if on {
            guard !cell.step.on else { return notes }
            return notes + [MidiNote(pitch: min(127, max(0, pitch)), startBeats: Double(i) * step, lengthBeats: step,
                                     velocity: min(127, max(1, velocity)))]
        }
        guard cell.step.on else { return notes }
        let gone = Set(cell.noteIDs)
        return notes.filter { !gone.contains($0.id) }
    }

    /// Step Input: step `i` takes a note at `pitch` and `velocity`, one step long. A new press
    /// replaces whatever the step held; a key joining a held chord (`adding`) goes in beside it
    /// (never the same pitch twice). Returns the notes and the new note's id (nil = nothing added).
    static func withEnteredStep(_ notes: [MidiNote], _ i: Int, pitch: Int, velocity: Int, adding: Bool,
                                count: Int) -> (notes: [MidiNote], id: UUID?) {
        guard i >= 0, i < count else { return (notes, nil) }
        let cell = cells(notes, count: count)[i]
        let p = min(127, max(0, pitch))
        var out = notes
        if adding {
            let inStep = Set(cell.noteIDs)
            if notes.contains(where: { inStep.contains($0.id) && $0.pitch == p }) { return (notes, nil) }
        } else if cell.step.on {
            let gone = Set(cell.noteIDs)
            out.removeAll { gone.contains($0.id) }
        }
        let n = MidiNote(pitch: p, startBeats: Double(i) * step, lengthBeats: step, velocity: min(127, max(1, velocity)))
        out.append(n)
        return (out, n.id)
    }

    /// Note repeats: the lit step `i` plays `n` times through the step, from where its first note
    /// starts, with that note's pitch(es) and chance. `shape` (the step's meta): the last repeat's
    /// velocity as a fraction of the first with a curve between (a roll that swells or dies away),
    /// and the timing (positive: the hits come faster and faster; negative: slower). No shape:
    /// even hits at one velocity.
    static func withRepeats(_ notes: [MidiNote], _ i: Int, repeats n: Int, count: Int, shape: BeatStepMeta? = nil) -> [MidiNote] {
        guard i >= 0, i < count else { return notes }
        let cell = cells(notes, count: count)[i]
        guard cell.step.on else { return notes }
        let reps = min(maxRepeats, max(1, n))
        let shaped = shape.map { $0.repeatEnd != nil || $0.repeatCurve != nil || $0.repeatTiming != nil } ?? false
        guard reps != cell.step.repeats || shaped else { return notes }
        let ids = Set(cell.noteIDs)
        let firsts = notes.filter { ids.contains($0.id) && abs($0.startBeats - cell.start) < eps }
        let endLevel = min(2, max(0, shape?.repeatEnd ?? 1))
        let curve = pow(2, min(1, max(-1, shape?.repeatCurve ?? 0)) * 2)
        let timing = pow(2, -min(1, max(-1, shape?.repeatTiming ?? 0)))
        func at(_ k: Int) -> Double { step * pow(Double(k) / Double(reps), timing) }
        var out = notes.filter { !ids.contains($0.id) }
        for k in 0..<reps {
            let t = reps > 1 ? Double(k) / Double(reps - 1) : 0
            let level = 1 + (endLevel - 1) * pow(t, curve)
            for f in firsts {
                let len = reps == 1 ? max(f.lengthBeats, step) : max(MidiNote.minimumLengthBeats / 4, at(k + 1) - at(k))
                var m = f
                m.id = UUID()
                m.startBeats = cell.start + at(k); m.lengthBeats = len
                m.velocity = min(127, max(1, Int((Double(f.velocity) * level).rounded())))
                m.chance = f.chance
                out.append(m)
            }
        }
        return out
    }

    static let maxRepeats = 16

    /// Layout of the note-repeat divisions on a cell (used by the touch-edit Canvas).
    /// At many repeats or small lane heights, shrink the gaps instead of hiding the roll.
    static func repeatSlices(height: CGFloat, count: Int) -> (height: CGFloat, gap: CGFloat) {
        let n = CGFloat(min(max(count, 1), maxRepeats))
        let h = max(0, height)
        let gap = min(2, h / (2 * n))
        return ((h - gap * (n - 1)) / n, gap)
    }

    /// The number of repeats a pull of `pull` points down on a step gives (up takes them away).
    static func repeats(startingAt start: Int, pull: Double, pointsPerRepeat: Double = 14) -> Int {
        let r = start + Int((pull / max(pointsPerRepeat, 1)).rounded(.towardZero))
        return min(maxRepeats, max(1, r))
    }

    // MARK: Velocity (the velocity lane)

    /// A velocity from how high up the velocity lane a finger is (0 = bottom, 1 = top): 1 … 127.
    static func velocity(fraction: Double) -> Int {
        min(127, max(1, Int((min(1, max(0, fraction)) * 127).rounded())))
    }

    /// Lit steps take new velocities (step → velocity); every note of a step (its repeats, a chord)
    /// takes its step's. Unlit steps have nothing to set.
    static func withVelocities(_ notes: [MidiNote], _ values: [Int: Int], count: Int) -> [MidiNote] {
        guard !values.isEmpty else { return notes }
        let grid = cells(notes, count: count)
        var set: [UUID: Int] = [:]
        let byID = Dictionary(notes.map { ($0.id, $0.velocity) }, uniquingKeysWith: { a, _ in a })
        for (i, v) in values where grid.indices.contains(i) && grid[i].step.on {
            // A step's repeats keep their ramp: each note moves by the same ratio as the first.
            let first = Double(max(1, grid[i].step.velocity))
            for id in grid[i].noteIDs {
                let ratio = Double(byID[id] ?? grid[i].step.velocity) / first
                set[id] = min(127, max(1, Int((Double(v) * ratio).rounded())))
            }
        }
        guard !set.isEmpty else { return notes }
        return notes.map { n in
            guard let v = set[n.id] else { return n }
            var m = n
            m.velocity = v
            return m
        }
    }

    /// The velocity lane's RANDOMIZE: every lit step a new velocity in `range`. Seeded, so the
    /// self-test can reproduce a press.
    static func randomVelocities(_ notes: [MidiNote], count: Int, seed: UInt64, range: ClosedRange<Int> = randomVelocityRange) -> [MidiNote] {
        var rng = BeatRandom(seed: seed)
        var values: [Int: Int] = [:]
        for (i, cell) in cells(notes, count: count).enumerated() where cell.step.on {
            values[i] = range.lowerBound + min(range.count - 1, Int(rng.unit() * Double(range.count)))
        }
        return withVelocities(notes, values, count: count)
    }

    /// RANDOMIZE keeps every hit audible.
    static let randomVelocityRange = 40...127

    /// The lane menu's fill: every `n`th step lit, every other step cleared. Lit steps keep their notes.
    static func filled(_ notes: [MidiNote], every n: Int, count: Int, velocity: Int, pitch: Int) -> [MidiNote] {
        var out = notes
        let every = max(1, n)
        for i in 0..<count {
            out = withStep(out, i, on: i % every == 0, velocity: velocity, pitch: pitch, count: count)
        }
        return out
    }

    /// HUMANIZE: every lit step's notes move together by a small random time (up to `amount` ×
    /// 0.2 of a step, never before the pattern start) and each note's velocity by up to `amount` × 28.
    /// Seeded, so the self-test can reproduce a press.
    static func humanized(_ notes: [MidiNote], amount: Double, count: Int, seed: UInt64) -> [MidiNote] {
        var rng = BeatRandom(seed: seed)
        let a = min(1, max(0, amount))
        guard a > 0 else { return notes }
        var shift: [UUID: Double] = [:]
        for cell in cells(notes, count: count) where cell.step.on {
            let d = rng.signed() * 0.2 * step * a
            let moved = max(-cell.start, d)
            for id in cell.noteIDs { shift[id] = moved }
        }
        return notes.map { n in
            guard let d = shift[n.id] else { return n }
            var m = n
            m.startBeats = max(0, n.startBeats + d)
            m.velocity = min(127, max(1, n.velocity + Int((rng.signed() * 28 * a).rounded())))
            return m
        }
    }

    /// QUANTIZE: every lit step's notes moved together so the step starts back on its 16th.
    static func quantized(_ notes: [MidiNote], count: Int) -> [MidiNote] {
        var shift: [UUID: Double] = [:]
        for (i, cell) in cells(notes, count: count).enumerated() where cell.step.on {
            let d = Double(i) * step - cell.start
            guard abs(d) > eps else { continue }
            for id in cell.noteIDs { shift[id] = d }
        }
        return notes.map { n in
            guard let d = shift[n.id] else { return n }
            var m = n
            m.startBeats = max(0, n.startBeats + d)
            return m
        }
    }

    /// The notes that still play in a pattern of `count` steps (a shorter length drops the rest).
    static func trimmed(_ notes: [MidiNote], count: Int) -> [MidiNote] {
        let end = Double(count) * step
        return notes.filter { $0.startBeats < end - eps }
    }

    /// COPY 1–2 → 3–4: what plays in bars 1–2 also plays in bars 3–4 (a 1-bar pattern's bar fills
    /// bars 2, 3 and 4). The pattern is then 64 steps.
    static func copiedForward(_ notes: [MidiNote], patternSteps: Int) -> [MidiNote] {
        let bar = Double(BeatSequencer.stepsPerBar) * step
        let span = patternSteps <= BeatSequencer.stepsPerBar ? bar : 2 * bar
        let source = notes.filter { $0.startBeats >= -eps && $0.startBeats < span - eps }
        var out = source
        var at = span
        while at < Double(BeatSequencer.maxSteps) * step - eps {
            for n in source {
                var m = n
                m.id = UUID()
                m.startBeats = n.startBeats + at
                out.append(m)
            }
            at += span
        }
        return out
    }

    // MARK: Patterns

    /// Swing percent → this sequencer's swing (fraction of a step the off 16ths play late).
    static func swingFraction(mpcPercent p: Double) -> Double {
        min(0.5, max(0, (p - 50) / 50))
    }

    /// One pattern lane as notes on `pitch`: tiled to `count` steps (a 16-step part plays four
    /// times in 64), with the lane's push / pull, its own swing over the pattern's, ghost notes'
    /// chance and repeats. The pattern's own swing is the sequencer's SWING, not in the notes.
    static func notes(fromPattern text: String, key: String, pattern p: DrumPattern, count: Int, pitch: Int) -> [MidiNote] {
        let chars = Array(text)
        guard !chars.isEmpty else { return [] }
        let n = min(count, BeatSequencer.maxSteps)
        let shiftSteps = min(0.5, max(-0.5, (p.shift?[key] ?? 0) / 24))          // the bank's ticks: 24 a step
        let ghost = p.ghostChance?[key]
        let globalSwing = swingFraction(mpcPercent: p.swing)
        let laneSwing = p.swingLanes?[key].map { min(0.5, max(0, $0 * 22 / 50)) }
        var out: [MidiNote] = []
        func add(_ i: Int, velocity: Int, repeats: Int = 1, semis: Int = 0, chance: Double? = nil, length: Double = step) {
            var off = shiftSteps
            if let ls = laneSwing, i % 2 == 1 { off += ls - globalSwing }
            let base = max(0, (Double(i) + min(0.5, max(-0.5, off))) * step)
            let sub = step / Double(repeats)
            for r in 0..<repeats {
                var m = MidiNote(pitch: min(127, max(0, pitch + semis)), startBeats: base + Double(r) * sub,
                                 lengthBeats: repeats == 1 ? length : sub, velocity: velocity)
                m.chance = chance.flatMap { $0 < 1 ? $0 : nil }
                out.append(m)
            }
        }
        if key == "b" {
            // The 808: a note per number, held through its "-" steps.
            for i in 0..<n {
                let c = chars[i % chars.count]
                guard let semis = semitones(c) else { continue }
                var held = 1
                while i + held < n && chars[(i + held) % chars.count] == "-" { held += 1 }
                add(i, velocity: 115, semis: semis, length: Double(held) * step)
            }
            return out
        }
        for i in 0..<n {
            switch chars[i % chars.count] {
            case "X": add(i, velocity: 127)
            case "x": add(i, velocity: 104)
            case "o": add(i, velocity: 79)
            case "g": add(i, velocity: 48, chance: ghost)
            case "r": add(i, velocity: 100, repeats: 2)
            case "t": add(i, velocity: 100, repeats: 3)
            case "q": add(i, velocity: 90, repeats: 4)
            default: break
            }
        }
        return out
    }

    /// The 808 lane's semitone characters.
    static func semitones(_ c: Character) -> Int? {
        if c.isASCII, let d = c.wholeNumberValue { return d }
        switch c {
        case "a": return 10
        case "b": return 11
        case "c": return 12
        default:
            if let i = Array("ABCDEFGHIJKL").firstIndex(of: c) { return -(i + 1) }
            return nil
        }
    }

    /// A sparse random part (the lane's dice when the lane is a sound of your own).
    static func randomPart(count: Int, pitch: Int, seed: UInt64) -> [MidiNote] {
        var rng = BeatRandom(seed: seed)
        var out: [MidiNote] = []
        for i in 0..<count where rng.unit() < (i % 4 == 0 ? 0.45 : 0.15) {
            out.append(MidiNote(pitch: pitch, startBeats: Double(i) * step, lengthBeats: step, velocity: 60 + Int(rng.unit() * 67)))
        }
        return out
    }

    // MARK: Regions and the song position

    /// A lane's pattern region: its MIDI region that holds the pattern start (one starting there first).
    static func patternRegion(in regions: [Region], at beat: Double) -> Region? {
        let holding = regions.filter { $0.kind == .midi && $0.startBeats <= beat + eps && beat < $0.endBeats - eps }
        return holding.first { abs($0.startBeats - beat) < eps } ?? holding.first
    }

    /// The live pattern while the window is open: looping from `start` to `end` (song beats), at
    /// the sequencer's swing. Never saved: the engine plays it in place of the lane's clips.
    /// `id` stays the same from one edit to the next (the lane's), so the engine keeps its place.
    static func auditionRegion(id: UUID, name: String, notes: [MidiNote], settings s: BeatSequencer, start: Double, end: Double) -> Region {
        let pattern = max(s.patternLengthBeats, 1.0 / 64)
        var r = Region(id: id, kind: .midi, name: name, startBeats: max(0, start), lengthBeats: max(end - start, pattern),
                       looped: true, loopLengthBeats: pattern)
        played(notes, settings: s, into: &r)
        return r
    }

    /// A lane's steps as the sequencer plays them, into a region (the live loop, a PIANO ROLL
    /// clip, UPDATE): the notes past the pattern's end dropped, in HALF TIME every start and length
    /// doubled (steps of 1/8), and the swing on the played step (off 1/16s, or off 1/8s).
    static func played(_ notes: [MidiNote], settings s: BeatSequencer, into r: inout Region) {
        let kept = trimmed(notes, count: s.steps)
        let scale = s.playedStepBeats / step
        r.notes = scale == 1 ? kept : kept.map { n in
            var m = n
            m.startBeats *= scale
            m.lengthBeats *= scale
            return m
        }
        r.swing = s.activeSwing
        r.swingStep = s.playedStepBeats
    }

    /// Where a lane's track plays from (`LaneSource`): Pattern Mode, the lamp alone; Song Mode, a
    /// track with clips plays them unless the lane overrides (lamp on), else the lamp decides.
    static func laneSource(_ lane: BeatLane?, hasClips: Bool, mode: PlaybackMode) -> LaneSource {
        let on = lane?.isOn ?? true
        if mode == .pattern { return on ? .pattern : .off }
        if hasClips { return on && lane?.overrides == true ? .override : .arrangement }
        return on ? .pattern : .off
    }

    /// The lane as it plays (`BeatSequencer.stepsOff`): with the sequencer's ON / OFF key off, a
    /// lane plays as if its lamp were off and it never overrides, so its track plays its clips in
    /// Song Mode and nothing in Pattern Mode. The saved lane never changes.
    static func playingLane(_ lane: BeatLane?, sequencerOn: Bool) -> BeatLane? {
        guard !sequencerOn else { return lane }
        var l = lane ?? BeatLane()
        l.soundOff = true
        l.overrides = false
        return l
    }

    /// Whether a lane's steps play right now (its own pattern, or over the arrangement).
    static func lanePlaysSteps(_ lane: BeatLane?, regions: [Region], mode: PlaybackMode) -> Bool {
        let source = laneSource(lane, hasClips: hasClips(regions), mode: mode)
        return source == .pattern || source == .override
    }

    /// Whether a lane's track has clips in the arrangement (any MIDI clip, muted or not).
    static func hasClips(_ regions: [Region]) -> Bool { regions.contains { $0.kind == .midi } }

    /// C3, the octave the 808 lane's default note sits in.
    static let bassOctaveC = 48
    /// The 808 lane's default note: the project key's root in octave 3 (key of F → F3 = 53).
    static func bassHome(keyRoot: Int) -> Int { bassOctaveC + ((keyRoot % 12) + 12) % 12 }

    /// KIT: does a lane stay in the sequencer when a kit with sounds on `kitPads` loads? Only a
    /// lane on one of the kit's pads: the lanes are exactly the kit's sounds (a kit of 5 sounds is
    /// 5 lanes, never an empty one). Any other lane leaves (with clips: as a plain track that keeps
    /// them, Session.loadDrumKit). More lanes only when you add them.
    ///
    /// With a pattern loaded (`patternPads`: the pads it plays), a lane shows only for a sound
    /// the pattern plays, so no lane sits there with no steps; a lane you have put steps in
    /// (`hasSteps`) stays. The kit's other sounds are added as lanes when you want them
    /// (Session.addKitLane).
    static func laneStaysForKit(_ lane: BeatLane?, kitPads: Set<DrumPad>, patternPads: Set<DrumPad>? = nil, hasSteps: Bool = false) -> Bool {
        guard let pad = lane?.pad, kitPads.contains(pad) else { return false }
        return patternPads.map { $0.contains(pad) } ?? true || hasSteps
    }

    /// The pads a kit gets lanes for: the kit's sounds the loaded pattern plays, or all of them
    /// with no pattern loaded.
    static func lanePads(kitPads: Set<DrumPad>, patternPads: Set<DrumPad>?) -> Set<DrumPad> {
        patternPads.map { kitPads.intersection($0) } ?? kitPads
    }

    /// The pads a pattern plays: a part with at least one hit (a part of rests plays nothing).
    static func patternPads(_ p: DrumPattern) -> Set<DrumPad> {
        Set(p.lanes.compactMap { key, text in
            guard let pad = DrumPad.laneKeys[key], text.contains(where: { $0 != "." && $0 != " " }) else { return nil }
            return pad
        })
    }

    /// What a lane's track plays, whether its window is open, hidden or closed (the window is only
    /// a view): ONE source (`laneSource`). Its steps (`audition`) with every clip on the track
    /// held quiet (copies marked muted; the saved clips never change), so nothing ever sounds
    /// twice; or its clips and no steps.
    static func lanePlays(regions: [Region], lane: BeatLane?, mode: PlaybackMode = .song, audition: () -> Region) -> [Region] {
        switch laneSource(lane, hasClips: hasClips(regions), mode: mode) {
        case .arrangement: return regions
        case .pattern, .override: return quieted(regions) + [audition()]
        case .off: return mode == .pattern ? quieted(regions) : regions
        }
    }

    /// Every MIDI clip held quiet (Pattern Mode, or a lane playing its steps over them).
    static func quieted(_ regions: [Region]) -> [Region] {
        regions.map { r -> Region in
            guard r.kind == .midi, !r.muted else { return r }
            var m = r
            m.muted = true
            return m
        }
    }

    /// Whether a lane's clip is held quiet right now (the arrangement draws it dimmed).
    static func heldQuiet(_ regionID: UUID, lane: BeatLane?, regions: [Region], mode: PlaybackMode = .song) -> Bool {
        guard regions.contains(where: { $0.id == regionID && $0.kind == .midi }) else { return false }
        return laneSource(lane, hasClips: true, mode: mode) != .arrangement
    }

    /// Lanes that override the arrangement and now got a new clip on their track (dragged, pasted,
    /// recorded, drawn): the arrangement takes the track back. `before` / `after`: each lane's
    /// track id → its MIDI clip ids. Returns the lanes to hand back.
    static func lanesGainingClips(before: [UUID: Set<UUID>], after: [UUID: Set<UUID>]) -> Set<UUID> {
        var out: Set<UUID> = []
        for (id, clips) in after where !clips.isEmpty && !clips.isSubset(of: before[id] ?? []) { out.insert(id) }
        return out
    }

    /// UPDATE: the clip takes the steps again (notes, swing; its start stays). A looped clip keeps
    /// its length and loops the new pattern; otherwise it is one pattern long, but never runs into
    /// the next clip on the lane (`nextStart`), where both would play.
    static func updated(_ clip: Region, notes: [MidiNote], settings s: BeatSequencer, nextStart: Double?) -> Region {
        var r = clip
        let pattern = max(s.patternLengthBeats, 1.0 / 64)
        played(notes, settings: s, into: &r)
        r.offsetBeats = 0
        if r.looped {
            r.loopLengthBeats = pattern
        } else {
            r.lengthBeats = min(pattern, max(1.0 / 64, (nextStart ?? .infinity) - r.startBeats))
        }
        return r
    }

    /// Where the live pattern loops: through the cycle while Cycle is on, else from bar 1 to the song's end.
    static func auditionSpan(cycleOn: Bool, cycleStart: Double, cycleEnd: Double, songEnd: Double) -> (start: Double, end: Double) {
        if cycleOn && cycleEnd > cycleStart + eps { return (max(0, cycleStart), cycleEnd) }
        return (0, max(songEnd, 4))
    }

    /// PIANO ROLL: one lane's pattern as a clip at `beat`, one pattern long, at the sequencer's swing.
    static func clip(name: String, notes: [MidiNote], settings s: BeatSequencer, at beat: Double) -> Region {
        var r = Region(kind: .midi, name: name, startBeats: max(0, beat), lengthBeats: max(s.patternLengthBeats, 1.0 / 64))
        played(notes, settings: s, into: &r)
        return r
    }

    /// Where one lane's PIANO ROLL clip lands: the cycle's first bar, or, when that lane already has
    /// a clip there, the first free bar after its own clips (`freePlaceBeat`). Only the lane's own
    /// MIDI clips count: each lane is its own track and clip lane.
    static func lanePlaceBeat(cycleStart: Double, length: Double, beatsPerBar: Double, laneClips: [Region]) -> Double {
        let taken = laneClips.filter { $0.kind == .midi }.map { (start: $0.startBeats, end: $0.endBeats) }
        return freePlaceBeat(max(0, cycleStart), length: length, beatsPerBar: beatsPerBar, taken: taken)
    }

    /// PIANO ROLL never lays a clip over one already on THAT lane (each lane is its own track and
    /// places on its own: other lanes' clips never move it): both would play and every hit would
    /// sound twice. From `beat`, the clips (`length` beats) move on to the first bar line past the
    /// clips in the way (`taken`: their start and end beats), so they land in the first free place.
    static func freePlaceBeat(_ beat: Double, length: Double, beatsPerBar: Double, taken: [(start: Double, end: Double)]) -> Double {
        let bpb = max(beatsPerBar, 1), len = max(length, 1.0 / 64)
        var at = max(0, beat)
        while let end = taken.filter({ $0.start < at + len - eps && at < $0.end - eps }).map(\.end).max() {
            at = max(at + eps, (end / bpb - eps).rounded(.up) * bpb)
        }
        return at
    }

    // MARK: Record patterns into the arrangement

    /// Half-open, whole take window. Every audible lane shares its start/end; a lane never
    /// drifts ahead of the others when a range overlaps an existing clip.
    struct RecordSpan: Equatable {
        let start: Double
        let end: Double
        var length: Double { end - start }

        func overlaps(start otherStart: Double, end otherEnd: Double) -> Bool {
            otherStart.isFinite && otherEnd.isFinite && otherEnd > otherStart
                && otherEnd > start && otherStart < end
        }
    }

    /// An enabled Cycle is exact. Without one, Record starts at the bar containing the
    /// playhead and prints one pattern. A disabled (old) Cycle never supplies the start.
    static func recordSpan(cycleOn: Bool, cycleStart: Double, cycleEnd: Double,
                           playhead: Double, patternLength: Double, beatsPerBar: Double,
                           limit: Double) -> RecordSpan? {
        guard limit.isFinite, limit > 0, beatsPerBar.isFinite, beatsPerBar > 0 else { return nil }
        let start: Double, end: Double
        if cycleOn {
            start = cycleStart; end = cycleEnd
        } else {
            guard playhead.isFinite, patternLength.isFinite, patternLength > 0 else { return nil }
            start = (max(0, playhead) / beatsPerBar + eps).rounded(.down) * beatsPerBar
            end = start + patternLength
        }
        guard start.isFinite, end.isFinite, start >= 0, end > start, end <= limit else { return nil }
        return RecordSpan(start: start, end: end)
    }

    /// Move the whole take together to the earliest bar-aligned free span, checking all
    /// participating lanes. Sorting once handles overlapping/nested clips without repeatedly
    /// walking the project, and an impossible destination is explicit.
    static func nextRecordSpan(_ span: RecordSpan, beatsPerBar: Double, limit: Double,
                               taken: [(start: Double, end: Double)]) -> RecordSpan? {
        guard beatsPerBar.isFinite, beatsPerBar > 0, limit.isFinite,
              span.start.isFinite, span.end.isFinite, span.start >= 0, span.length > 0 else { return nil }
        var start = (span.start / beatsPerBar - eps).rounded(.up) * beatsPerBar
        if start < span.start { start += beatsPerBar }
        let valid = taken.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start }
            .sorted { $0.start < $1.start }
        for occupied in valid {
            guard start + span.length <= limit else { return nil }
            if occupied.end <= start { continue }
            if occupied.start >= start + span.length { break }
            let roundedEnd = (occupied.end / beatsPerBar - eps).rounded(.up) * beatsPerBar
            // A near-grid but genuinely overlapping clip must still be cleared, not overwritten.
            start = roundedEnd >= occupied.end ? roundedEnd : roundedEnd + beatsPerBar
        }
        guard start + span.length <= limit else { return nil }
        return RecordSpan(start: start, end: start + span.length)
    }

    /// Where the song is in the looping pattern, in steps (fractional), or nil (the ruler's line).
    /// `stepBeats`: how long a step plays (a 1/8 in HALF TIME).
    static func position(songBeat: Double, start: Double, end: Double, steps: Int, stepBeats: Double = step) -> Double? {
        guard songBeat >= start - eps, songBeat < end - eps else { return nil }
        let p = max(Double(steps) * stepBeats, 1.0 / 64)
        return (songBeat - start).truncatingRemainder(dividingBy: p) / stepBeats
    }

    /// The bar line at or before `beat`.
    static func barStart(_ beat: Double, beatsPerBar: Double) -> Double {
        let bpb = max(beatsPerBar, 1)
        return max(0, (beat / bpb + eps).rounded(.down) * bpb)
    }

    /// The length that holds step `i` once it is lit (a step in bar 3 makes the pattern 64 steps).
    static func stepsToFit(step i: Int, current: Int) -> Int {
        max(current, BeatSequencer.grownSteps(max(0, i) + 1))
    }

    /// A note just put down (a lit step; a note drawn, painted or stamped in the piano roll) is
    /// previewed only while the transport is stopped; while playing it sounds when the playhead
    /// reaches it (a preview too would hit twice).
    static func previewsAddedNotes(playing: Bool) -> Bool { !playing }
}

/// A small seeded random source (xorshift) for HUMANIZE and the dice.
struct BeatRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    /// 0 ..< 1
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    /// −1 … 1
    mutating func signed() -> Double { unit() * 2 - 1 }
}
