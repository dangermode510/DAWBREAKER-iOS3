// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Regions on the timeline
//
// Audio and MIDI clips on the Tracks Area are Regions. Time is in beats (quarter notes)
// from the song start, so a tempo change moves nothing on the grid. A MIDI region plays the
// track's piano-roll clip: `offsetBeats` is where in the clip it starts (trim) and the clip
// repeats for the region's length when `looped` (the Loop tool). An audio region plays a
// slice of an imported file the same way.

enum RegionKind: String, Codable { case midi, audio }

/// The Tracks Area's tool matrix (local toolbar above the lanes).
/// The editing tools. A tool picked in the ⌥ tool pie (⌥ held or tapped) is the
/// one used while ⌘ is held; one picked in the two-finger touch-and-hold pie becomes that window's pointer: the trackpad / mouse pointer takes its shape
/// (UI/ToolCursor.swift) and every click or touch uses it until Pointer is picked again. Holding
/// ⌘ flips to the alternate for one click: the last picked tool while the Pointer is on, the
/// Pointer while another tool is on (⌘-click tool).
enum EditTool: String, CaseIterable {
    case pointer = "POINTER", marquee = "MARQUEE", pencil = "PENCIL", scissors = "SCISSORS", fade = "FADE"
    /// Paint: a brush. Drag to paint a note (piano roll) or a region (Tracks area) on every snap
    /// step the finger passes; a tap paints one (Model/PaintStroke.swift).
    case paint = "PAINT"
    case eraser = "ERASER"
    /// Tracks area and audio editor: Clip Gain. Drag up / down on an audio clip to raise or lower its gain
    /// (Model/ClipGain.swift).
    case gain = "CLIP GAIN"
    /// Piano roll only: Stamp Chord puts the chord picked in the roll's chord menu where you tap.
    case stamp = "STAMP"
    /// Audio editor only: Loop, Stretch and Copy (its own tool row's tools).
    case loop = "LOOP", stretch = "STRETCH", copy = "COPY"
    var symbol: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .marquee: return "rectangle.dashed"
        case .pencil: return "pencil"
        case .paint: return "paintbrush.pointed"
        case .eraser: return "eraser"
        case .scissors: return "scissors"
        case .fade: return "chart.line.downtrend.xyaxis"
        case .gain: return "slider.vertical.3"
        case .stamp: return "music.quarternote.3"
        case .loop: return "arrow.triangle.2.circlepath"
        case .stretch: return "arrow.left.and.right.square"
        case .copy: return "doc.on.doc"
        }
    }
}

/// Which window a tool choice belongs to (each remembers its own).
enum ToolWindow { case tracks, pianoRoll, audioEditor
    /// The tools that window's pie offers after the Pointer (Fade and Clip Gain are for audio
    /// clips, so not in the piano roll; Clip Gain sits where the Tracks area's Paint was; Pencil
    /// and Paint draw MIDI, so not in the audio editor; Stamp Chord writes notes, so the piano
    /// roll only). The arrangement has its own Marquee slot; the Pointer continues to
    /// box-select whole regions. The piano roll and audio editor retain their existing tools.
    var cmdTools: [EditTool] {
        switch self {
        case .tracks: return [.pencil, .gain, .scissors, .fade, .eraser]
        case .pianoRoll: return [.pencil, .paint, .scissors, .eraser, .stamp]
        case .audioEditor: return [.scissors, .fade, .gain, .loop, .stretch, .copy, .eraser]
        }
    }
    /// Direct (touch/right-click) pie keeps Pointer available for returning to normal editing.
    var pieTools: [EditTool] { self == .tracks ? [.pointer, .marquee] + cmdTools : [.pointer] + cmdTools }

    /// Option's secondary arrangement pie replaces its Pointer slot with the Marquee.
    /// Other editors retain their original choices; the primary Pointer is never replaced.
    var secondaryPieTools: [EditTool] { self == .tracks ? [.marquee] + cmdTools : pieTools }
    func secondaryChoice(_ tool: EditTool) -> EditTool { self == .tracks && tool == .pointer ? .marquee : tool }
}

/// A Marquee selection: a time range on one or more tracks (Tracks area), or a time range in
/// the piano roll (song beats; `tracks` empty).
struct MarqueeRange: Equatable {
    var tracks: [UUID]
    var start: Double
    var end: Double

    var isValid: Bool { start.isFinite && end.isFinite && end > start }
    /// Half-open interval. A touching region belongs to the next selection, not this one.
    func intersects(_ region: Region) -> Bool {
        isValid && region.endBeats > start && region.startBeats < end
    }

    /// Slice a placed audio region in song beats. Keep its original content ID, all playback
    /// parameters and source offset; no file is rewritten, and later regions never move.
    /// Existing outer-edge fades remain on their respective pieces, as with Scissors.
    func partition(_ region: Region) -> (before: Region?, middle: Region, after: Region?)? {
        guard region.kind == .audio, intersects(region) else { return nil }
        let a = max(start, region.startBeats), b = min(end, region.endBeats)
        var usedOriginalID = false
        func piece(_ lo: Double, _ hi: Double) -> Region? {
            guard hi > lo else { return nil }
            var r = region
            if usedOriginalID { r.id = UUID() } else { usedOriginalID = true }
            r.startBeats = lo
            r.advanceContentOffset(by: lo - region.startBeats)
            r.lengthBeats = hi - lo
            r.fadeInBeats = lo == region.startBeats ? min(region.fadeInBeats, r.lengthBeats) : 0
            r.fadeOutBeats = hi == region.endBeats ? min(region.fadeOutBeats, r.lengthBeats) : 0
            return r
        }
        let before = piece(region.startBeats, a)
        guard let middle = piece(a, b) else { return nil }
        let after = piece(b, region.endBeats)
        return (before, middle, after)
    }
}

enum TrackTool: String, CaseIterable {
    // No Text tool: clips and tracks are renamed from their right-click menu (Rename…).
    case pointer = "POINTER", loop = "LOOP", split = "SPLIT", stretch = "STRETCH"
    var symbol: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .loop: return "arrow.triangle.2.circlepath"
        case .split: return "scissors"
        case .stretch: return "arrow.left.and.right.square"
        }
    }
}

struct Region: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var kind: RegionKind
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    /// Trim: how far into the content the region begins.
    var offsetBeats: Double = 0
    /// Loop tool: the content repeats to fill the region.
    var looped = false
    /// The length of one repeat when looped (set by the Loop tool; 0 = the region's length).
    var loopLengthBeats: Double = 0
    /// Audio repeat's source start. Older projects and freshly looped clips start at the offset.
    /// Keep this anchor when a looped clip's start is moved, so its repeated audio stays in place.
    var audioLoopAnchorBeats: Double? = nil

    /// Audio regions: which imported file.
    var audioClipID: UUID? = nil
    /// MIDI regions own their notes (times relative to the region's content start, in beats).
    var notes: [MidiNote] = []
    /// MIDI regions: recorded controller data (sustain pedal, mod wheel, pitch bend, any CC,
    /// channel pressure), content beats like notes, in time order (Model/MidiControls.swift).
    var controls: [MidiControl] = []
    var muted = false
    var gainDecibels: Double = 0
    /// Audio regions: fade-in / fade-out lengths in beats (Fade tool), 0 = none.
    var fadeInBeats: Double = 0
    var fadeOutBeats: Double = 0
    /// Region menu › Color: the region's own color (nil = the track's).
    var color: TrackColor? = nil
    /// Audio take folder (Takes and Folders, Model/AudioEditing.swift): every take, the active one
    /// mirrored in audioClipID / offsetBeats / gainDecibels. Empty = a plain region.
    var takes: [AudioTake] = []
    var activeTake: Int = 0
    /// MIDI take folder (Model/MIDITakeFolders.swift): every take's notes; the active one is
    /// mirrored in `notes` / `controls`. Empty = a plain region.
    var midiTakes: [MidiRegionTake] = []
    /// Chords › Detect Chords: chord names found in the audio, in content beats (like notes).
    var chords: [ChordMark] = []
    /// Follow Tempo (audio, Model/FlexTime.swift): the region's beats are beats of the audio's own
    /// tempo `sourceTempo`, and the engine stretches it so they stay on the grid at any BPM.
    var followTempo = false
    /// The audio's own tempo while Follow Tempo is on (0 = not set).
    var sourceTempo: Double = 0
    /// How the audio is stretched (pitch kept unless Speed): Auto, Slice, Monophonic, Polyphonic, Speed.
    var stretchMode: StretchMode = .auto
    /// Quantize Slices to Grid: moments of the file pinned to content beats (Follow Tempo only).
    var warpMarkers: [WarpMarker] = []
    /// Persisted audio slice quantization settings (0...100 percent, swing 50...75 percent).
    var audioQuantizeStrength = 100
    var audioQuantizeSwing = 50
    var audioQuantizeGrid: Double = 0.25
    /// Playback-only audio offset in milliseconds; the region stays at its arrangement position.
    var audioDelayMilliseconds = 0
    /// Audio regions: absolute, non-destructive pitch offset from the original source.
    /// 0 is identity. This is deliberately independent of Fine Tune, Flex, tempo and playback speed.
    var audioTransposeSemitones = 0
    /// MIDI regions: swing at playback, the fraction of a 1/16 every off 16th plays late (0 … 0.5;
    /// 0 = straight). The notes stay on the grid (the piano roll shows them there); the step
    /// sequencer's SWING sets it on its lanes' regions (Model/BeatGrid.swift, GrooveSwing).
    var swing: Double = 0
    /// MIDI regions: the swung note value in beats (a 1/16; a 1/8 on a HALF TIME sequencer's
    /// lanes, whose steps play as 1/8s).
    var swingStep: Double = 0.25
    /// MIDI regions: Quantize and the playback rows (Transpose, Velocity, Dynamics, Gate Time,
    /// Delay), applied as the region plays; the notes stay as recorded (Model/RegionQuantize.swift).
    var params = RegionParameters()

    var endBeats: Double { startBeats + lengthBeats }

    var audioLoopPeriod: Double { max(loopLengthBeats > 0 ? loopLengthBeats : lengthBeats, Self.minimumPieceBeats) }
    var audioLoopAnchor: Double { audioLoopAnchorBeats ?? offsetBeats }

    func audioSourceBeat(local: Double) -> Double {
        guard kind == .audio, looped else { return offsetBeats + local }
        let d = (offsetBeats + local - audioLoopAnchor).truncatingRemainder(dividingBy: audioLoopPeriod)
        return audioLoopAnchor + (d < 0 ? d + audioLoopPeriod : d)
    }

    /// Move the first heard sample without redefining an existing repeat.
    mutating func advanceContentOffset(by delta: Double) {
        if kind == .audio, looped {
            let anchor = audioLoopAnchor
            let period = audioLoopPeriod
            offsetBeats = audioSourceBeat(local: delta)
            audioLoopAnchorBeats = anchor
            loopLengthBeats = period
        } else { offsetBeats += delta }
    }

    mutating func setLooping(_ on: Bool) {
        if on && !looped {
            loopLengthBeats = lengthBeats
            audioLoopAnchorBeats = nil
        } else if !on && looped {
            if kind == .audio { offsetBeats = audioSourceBeat(local: 0) }
            audioLoopAnchorBeats = nil
        }
        looped = on
    }

    /// The notes exactly as playback hears them (loops unrolled, trimmed), in song beats —
    /// the same rule as `MidiPlan.build`. Join uses it so a joined clip sounds the same.
    func playedNotes() -> [MidiNote] {
        guard kind == .midi else { return [] }
        var out: [MidiNote] = []
        let period = looped ? max(loopLengthBeats > 0 ? loopLengthBeats : lengthBeats, Region.minimumLengthBeats) : .infinity
        var repeatStart = 0.0
        let played = MidiNote.performed(playbackNotes), delay = params.delayBeats
        while repeatStart < lengthBeats {
            let windowEnd = min(period, lengthBeats - repeatStart)
            for n in played {
                let s = n.startBeats - offsetBeats
                guard s >= 0, s < windowEnd else { continue }
                let e = min(n.endBeats - offsetBeats, windowEnd)
                guard e > s else { continue }
                let on = max(0, GrooveSwing.warp(startBeats + repeatStart + s, amount: swing, step: swingStep) + delay)
                let off = max(0, GrooveSwing.warp(startBeats + repeatStart + e, amount: swing, step: swingStep) + delay)
                var m = n
                m.id = UUID()
                m.startBeats = on; m.lengthBeats = max(off - on, MidiNote.minimumLengthBeats / 4)
                m.ratchetBeats = nil; m.ratchetEndLevel = nil
                m.repeatEvery = n.repeatEvery
                m.repeatPass = n.repeatPass
                m.chance = n.chance
                m.channel = n.channel
                m.muted = n.muted            // a muted note stays muted (and silent) in the joined clip
                out.append(m)
            }
            if period == .infinity { break }
            repeatStart += period
        }
        return out
    }

    static let minimumLengthBeats = 0.25
    /// Scissors may cut a piece as short as the finest grid line (1/128 beat), so a cut lands
    /// exactly where the snap puts it, even right next to an edge.
    static let minimumPieceBeats = 1.0 / 128

    /// ⌥-drag of a MIDI clip's edge: the clip takes `newStart`…`newEnd` and its notes (and loop)
    /// stretch or squeeze to fit, keeping their places relative to the clip.
    func stretched(toStart newStart: Double, end newEnd: Double) -> Region {
        var r = self
        let newLength = max(Region.minimumLengthBeats, newEnd - newStart)
        guard lengthBeats > 0 else { return r }
        let f = newLength / lengthBeats
        r.startBeats = newStart
        r.lengthBeats = newLength
        r.offsetBeats = offsetBeats * f
        r.audioLoopAnchorBeats = audioLoopAnchorBeats.map { $0 * f }
        if loopLengthBeats > 0 { r.loopLengthBeats = loopLengthBeats * f }
        r.notes = notes.map { n in
            var m = n
            m.startBeats = n.startBeats * f
            m.lengthBeats = max(MidiNote.minimumLengthBeats, n.lengthBeats * f)
            return m
        }
        r.controls = controls.map { c in var m = c; m.beat = c.beat * f; return m }
        // A MIDI take folder: every take stretches the same way.
        r.midiTakes = midiTakes.map { t in
            var x = t
            x.notes = t.notes.map { n in
                var m = n
                m.startBeats = n.startBeats * f
                m.lengthBeats = max(MidiNote.minimumLengthBeats, n.lengthBeats * f)
                return m
            }
            x.controls = t.controls.map { c in var m = c; m.beat = c.beat * f; return m }
            return x
        }
        return r
    }

    /// One delta for every explicitly selected MIDI clip. Hold the entire group back when
    /// its first start would cross bar 1 or its shortest clip would cross the trim minimum,
    /// rather than clipping each independently and losing their spacing. An imported or
    /// exact sliced piece may already be shorter than the interactive minimum; never reverse
    /// the drag or jump further than the finger to enlarge such a piece.
    static func midiGroupTrimDelta(_ requested: Double, originals: [Region], atStart: Bool) -> Double {
        guard requested.isFinite, requested != 0, !originals.isEmpty,
              originals.allSatisfy({ $0.kind == .midi && $0.startBeats.isFinite
                  && $0.startBeats >= 0 && $0.lengthBeats.isFinite && $0.lengthBeats > 0
                  && $0.endBeats.isFinite }) else { return 0 }
        let room = originals.map { $0.lengthBeats - minimumLengthBeats }.min() ?? 0
        let earliest = originals.map(\.startBeats).min() ?? 0
        let lower = atStart ? -earliest : -room
        let upper = atStart ? room : Double.infinity
        guard lower <= upper else { return 0 }
        let d = min(upper, max(lower, requested))
        guard (requested > 0 ? d > 0 && d <= requested : d < 0 && d >= requested),
              originals.allSatisfy({ ((atStart ? $0.startBeats : $0.endBeats) + d).isFinite }) else { return 0 }
        return d
    }

    /// Trim of the start edge (left grabber, Start to Playhead, group trims): the clip begins at
    /// `newStart`, never past bar 1 or its own end, and everything in it keeps its song beat.
    /// Opening a MIDI clip earlier than its content start moves its notes, controls and takes
    /// later by the difference (the clip gains empty room in front); an audio clip stops at its
    /// file's start. Pure; checked by tools/cliptrim/check.sh (R CLIP TRIM).
    func trimmingStart(to newStart: Double) -> Region {
        var r = self
        var start = min(max(0, newStart), endBeats - Region.minimumLengthBeats)
        if kind == .audio && !looped { start = max(start, startBeats - offsetBeats) }
        let delta = start - startBeats
        r.startBeats = start
        r.lengthBeats = lengthBeats - delta
        if looped && kind == .midi {
            // A looped clip's start, either way: the loop carries on earlier (or begins later),
            // the repeat keeps its length and its content turns round by the move, so every
            // repeat plays on the beats it did. The offset stays (it cuts the front of each repeat).
            let period = max(loopLengthBeats > 0 ? loopLengthBeats : lengthBeats, Region.minimumLengthBeats)
            r.loopLengthBeats = period
            var turn = (-delta).truncatingRemainder(dividingBy: period)
            if turn < 0 { turn += period }
            r.shiftContent(by: turn, wrap: period)
            return r
        }
        if kind == .audio && looped {
            r.loopLengthBeats = audioLoopPeriod
            r.advanceContentOffset(by: delta)
            return r
        }
        let offset = offsetBeats + delta
        // Opened earlier than its content: a MIDI clip's content moves later by the difference.
        if offset < 0, kind == .midi { r.shiftContent(by: -offset, wrap: nil) }
        r.offsetBeats = max(0, offset)
        return r
    }

    /// The exact visible MIDI slice used by an explicit sequencer Replace Range. It preserves
    /// source notes, controls, parameters and take folders; the edit history retains the
    /// untouched original. Unlike interactive trim, a remainder smaller than a quarter beat
    /// must not grow back across the replacement boundary.
    func sequencerSlice(from start: Double, to end: Double) -> Region? {
        guard kind == .midi, start.isFinite, end.isFinite else { return nil }
        let lo = max(startBeats, start), hi = min(endBeats, end)
        guard hi > lo else { return nil }
        var r = self
        let delta = lo - startBeats
        r.startBeats = lo
        r.lengthBeats = hi - lo
        // Preserve the compact loop when rotation alone is equivalent. Conditional
        // passes, controller chases/resets, and held/retriggered notes at a cut need
        // actual original repeat windows: rotating their start times loses phase.
        let period = looped ? max(loopLengthBeats > 0 ? loopLengthBeats : lengthBeats, Region.minimumLengthBeats) : lengthBeats
        let phase = delta.truncatingRemainder(dividingBy: period)
        func needsWindows(_ source: [MidiNote], _ controls: [MidiControl]) -> Bool {
            if delta <= 0 { return false }
            if !controls.isEmpty || (looped && source.contains(where: { ($0.repeatEvery ?? 1) > 1 })) { return true }
            return MidiNote.performed(source).contains {
                let start = $0.startBeats - offsetBeats
                let end = min(period, $0.endBeats - offsetBeats)
                return start >= 0 && start < phase && end > phase
                    || (looped && phase != 0 && start >= phase && start < period && $0.endBeats - offsetBeats > period)
            }
        }
        if needsWindows(notes, controls) || midiTakes.contains(where: { needsWindows($0.notes, $0.controls) }) {
            // Bound the potentially expanded clip before writing anything to the project.
            let count = ceil((hi - lo) / period) + 1
            func capacity(_ notes: [MidiNote], _ controls: [MidiControl]) -> Int {
                let noteCount = notes.reduce(0) { $0 + ($1.ratchetBeats == nil ? 1 : 128) }
                return noteCount + 2 * controls.count
            }
            let sourceCount = ([capacity(notes, controls)] + midiTakes.map { capacity($0.notes, $0.controls) }).reduce(0, +)
            guard count.isFinite, count * Double(sourceCount) <= 250_000 else { return nil }
            let firstRepeat = looped ? Int((delta / period).rounded(.down)) : 0
            func expand(_ notes: [MidiNote], _ controls: [MidiControl]) -> ([MidiNote], [MidiControl]) {
                let performed = MidiNote.performed(notes)
                var result: [MidiNote] = [], cc: [MidiControl] = []
                var used = Set<UUID>()
                var repetition = firstRepeat
                while true {
                    let repeatStart = Double(repetition) * period
                    let window = min(period, lengthBeats - repeatStart)
                    let a = max(delta, repeatStart), b = min(hi - startBeats, repeatStart + window)
                    if b <= a || window <= 0 { break }
                    for original in performed {
                        let start = original.startBeats - offsetBeats
                        guard start >= 0, start < window else { continue }
                        let end = min(original.endBeats - offsetBeats, window)
                        let onset = max(a, repeatStart + start), release = min(b, repeatStart + end)
                        guard release > onset else { continue }
                        var n = original
                        if !used.insert(n.id).inserted { n.id = UUID() }
                        n.startBeats = onset - delta
                        n.lengthBeats = release - onset
                        if let every = n.repeatEvery, every > 1 {
                            let originalPhase = min(Int(every), max(1, Int(n.repeatPass ?? 1))) - 1
                            n.repeatPass = UInt8((originalPhase + Int(every) - repetition % Int(every)) % Int(every) + 1)
                        }
                        result.append(n)
                    }
                    // Emit the original window (including internal reset messages).
                    // For a partial first window, chase its last earlier held value.
                    var chase: [Int: MidiControl] = [:]
                    if repetition == firstRepeat && repetition > 0 {
                        MidiControls.window(controls, offset: offsetBeats, windowEnd: period, base: repeatStart - period) { _, c in
                            if c.canChase && c.voice?.isNoteAddressed != true { chase[c.addressKey] = c }
                        }
                    }
                    var windowControls: [MidiControl] = []
                    MidiControls.window(controls, offset: offsetBeats, windowEnd: window, base: repeatStart) { beat, original in
                        var c = original
                        if beat < a {
                            if c.canChase && c.voice?.isNoteAddressed != true { chase[c.addressKey] = c }
                        } else if beat < b {
                            if beat == a { chase.removeValue(forKey: c.addressKey) }
                            c.beat = beat - delta
                            windowControls.append(c)
                        } else if beat == b && b < hi - startBeats {
                            c.beat = beat - delta
                            windowControls.append(c)
                        }
                    }
                    for (_, original) in chase.sorted(by: { $0.key < $1.key }) {
                        var c = original; c.beat = a - delta; cc.append(c)
                    }
                    cc += windowControls
                    if !looped || b >= hi - startBeats { break }
                    repetition += 1
                }
                return (result, cc)
            }
            let baked = expand(notes, controls)
            r.notes = baked.0
            r.controls = baked.1
            for i in r.midiTakes.indices {
                let take = r.midiTakes[i]
                let baked = expand(take.notes, take.controls)
                r.midiTakes[i].notes = baked.0
                r.midiTakes[i].controls = baked.1
            }
            guard r.notes.count + r.controls.count + r.midiTakes.reduce(0, { $0 + $1.notes.count + $1.controls.count }) <= 250_000 else { return nil }
            r.offsetBeats = 0
            r.looped = false
            r.loopLengthBeats = 0
            return r
        }
        if looped {
            let period = max(loopLengthBeats > 0 ? loopLengthBeats : lengthBeats, Region.minimumLengthBeats)
            r.loopLengthBeats = period
            if delta > 0 {
                var turn = (-delta).truncatingRemainder(dividingBy: period)
                if turn < 0 { turn += period }
                r.shiftContent(by: turn, wrap: period, loopOrigin: offsetBeats)
            }
        } else {
            r.offsetBeats += delta
        }
        return r
    }

    /// Keep only content outside the replaced span; unaffected regions keep their identity.
    /// When both pieces survive, the left keeps the original identity and the right is new.
    func outsideSequencerRecordSpan(from start: Double, to end: Double) -> [Region] {
        guard kind == .midi, start.isFinite, end.isFinite, end > start, endBeats > start, startBeats < end else { return [self] }
        let before = sequencerSlice(from: startBeats, to: start)
        var after = sequencerSlice(from: end, to: endBeats)
        // A bounded expansion refused a real remainder. Leave the source intact;
        // the Record transaction checks for overlap before it edits any track.
        if (start > startBeats && before == nil) || (end < endBeats && after == nil) { return [self] }
        if before != nil, after != nil { after?.id = UUID() }
        return [before, after].compactMap { $0 }
    }

    /// Trim of the end edge: the clip ends at `newEnd`, at least the minimum length; content stays.
    func trimmingEnd(to newEnd: Double) -> Region {
        var r = self
        if kind == .audio && looped { r.loopLengthBeats = audioLoopPeriod }
        r.lengthBeats = max(Region.minimumLengthBeats, newEnd - startBeats)
        return r
    }

    /// Moves a MIDI clip's content (notes, controls, every take) later inside the clip; with
    /// `wrap` (a looped clip's repeat length) what passes the repeat's end comes round to its
    /// start, and content already past the repeat (never heard) stays where it is.
    private mutating func shiftContent(by d: Double, wrap: Double?, loopOrigin: Double? = nil) {
        func moved(_ x: Double) -> Double {
            guard let p = wrap else { return x + d }
            let origin = loopOrigin ?? 0
            guard (loopOrigin == nil || x >= origin), x < origin + p else { return x }
            let y = x + d
            return y >= origin + p ? y - p : y
        }
        for i in notes.indices { notes[i].startBeats = moved(notes[i].startBeats) }
        for i in controls.indices { controls[i].beat = moved(controls[i].beat) }
        if wrap != nil { controls.sort { $0.beat < $1.beat } }      // controls stay in time order
        for t in midiTakes.indices {
            for i in midiTakes[t].notes.indices { midiTakes[t].notes[i].startBeats = moved(midiTakes[t].notes[i].startBeats) }
            for i in midiTakes[t].controls.indices { midiTakes[t].controls[i].beat = moved(midiTakes[t].controls[i].beat) }
            if wrap != nil { midiTakes[t].controls.sort { $0.beat < $1.beat } }
        }
    }
}

/// The start / end grabbers every clip has (Pointer tool): a strip on each edge, never more
/// than a quarter of the clip so a short clip can still be moved from its middle.
enum RegionEdge {
    case start, end, middle
    /// Points from each edge that trim instead of move (a quarter of a short clip). 24: a grab
    /// just right of the grip line trims; at 16 it moved the clip (screen recording 2026-11-13).
    static let grabWidth: Double = 24
    static func zone(width w: Double) -> Double { min(grabWidth, w / 4) }
    static func hit(x: Double, width w: Double) -> RegionEdge {
        let z = zone(width: w)
        if x <= z { return .start }
        if x >= w - z { return .end }
        return .middle
    }

    /// The order a lane draws (and hit-tests) its clips: by start, the later clip on top; clips
    /// starting together keep their order. Pure; checked by the self-test (R TRACKS TRIM).
    static func layered(_ regions: [Region]) -> [Region] {
        regions.enumerated().sorted { a, b in
            a.element.startBeats != b.element.startBeats ? a.element.startBeats < b.element.startBeats : a.offset < b.offset
        }.map(\.element)
    }
}

/// One note in a MIDI region. `startBeats` is from the region's content start (offsetBeats
/// trims the front, like audio), so moving a region moves its notes with it.
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100
    /// Exact recorded MIDI 2.0 note-on/off words; old notes omit these. The roll's
    /// legacy velocity/pitch view remains editable; playback reconciles any edits.
    var midi2OnWord0: UInt32? = nil
    var midi2OnWord1: UInt32? = nil
    var midi2OffWord0: UInt32? = nil
    var midi2OffWord1: UInt32? = nil
    /// How often the note plays, 0 … 1 (nil = always): the step sequencer's CHANCE lane. The
    /// engine rolls it each time the note comes round (MidiTrackPlayer).
    var chance: Double? = nil
    /// Optional retrigger period in quarter-note beats and last hit velocity as a fraction
    /// of the first. Old songs omit both fields. The source remains a single editable note.
    var ratchetBeats: Double? = nil
    var ratchetEndLevel: Double? = nil
    /// Trigger on one pass of a cycle (1-based). Nil plays every pass.
    var repeatEvery: UInt8? = nil
    var repeatPass: UInt8? = nil

    /// Build the performed hits off the render thread. Ordinary clips reuse their note array.
    static func performed(_ notes: [MidiNote]) -> [MidiNote] {
        guard notes.contains(where: { $0.ratchetBeats != nil }) else { return notes }
        var hits: [MidiNote] = []
        for note in notes {
            guard let step = note.ratchetBeats, step.isFinite, step >= 1.0 / 48,
                  note.lengthBeats.isFinite, note.lengthBeats > step else { hits.append(note); continue }
            let count = Int(min(128, ceil(note.lengthBeats / step - 1e-9)))
            let endLevel = min(2, max(0, note.ratchetEndLevel ?? 1))
            for index in 0..<count {
                var hit = note
                let elapsed = Double(index) * step
                hit.startBeats += elapsed
                hit.lengthBeats = min(step, note.lengthBeats - elapsed)
                let phase = Double(index) / Double(max(1, count - 1))
                hit.velocity = Int(min(127, max(1, (Double(note.velocity) * (1 + (endLevel - 1) * phase)).rounded())))
                hit.ratchetBeats = nil
                hit.ratchetEndLevel = nil
                hits.append(hit)
            }
        }
        return hits
    }

    /// Muted in the piano roll (Ctrl-M, Model/RollNoteKeys.swift): drawn dimmed, never played.
    /// nil = plays (old songs decode without it, and an unmuted note saves nothing extra).
    var muted: Bool? = nil
    /// MIDI channel 1–16 the note plays on (nil = 1): the step sequencer's channel per step /
    /// row / pattern. Old songs decode without it and plain notes save nothing extra.
    var channel: UInt8? = nil

    var endBeats: Double { startBeats + lengthBeats }
    var isMuted: Bool { muted == true }
    static let minimumLengthBeats = 1.0 / 16
}

/// An imported audio file. The samples live in Documents/Audio/<id>.<ext>; the engine
/// loads them into memory at the engine's sample rate when the project is applied.
/// Region menu › Pitch Detection: the note a clip mostly sits on (YIN over the whole clip)
/// and its tuning against equal temperament.
struct DetectedPitch: Codable, Equatable {
    var midi: Int
    /// -50 … +50 from that note.
    var cents: Double
    var hz: Double
    /// "A2 +12¢" (cents left out when within ±1).
    var label: String {
        let c = Int(cents.rounded())
        return AudioAnalysis.noteName(midi) + (abs(c) <= 1 ? "" : (c > 0 ? " +\(c)¢" : " \(c)¢"))
    }
}

/// Where a referenced clip's sound lives (Model/SampleReference.swift): the user's own file in
/// Files, on an external drive or in the Library, played from there instead of a copy in the
/// project's Audio folder. Saved with the song; old songs (every clip a copy) decode without it.
struct ClipSource: Codable, Equatable {
    /// The file's security-scoped bookmark (Files, an external drive, iCloud Drive).
    var bookmark: Data? = nil
    /// The Library Sample Folder it came through, and its path inside that folder: the second
    /// way back to it when the file's own bookmark can't be resolved.
    var folderBookmark: Data? = nil
    var folderPath: String? = nil
    /// A sound already in the app's Library (Documents/…): its path there, no bookmark needed.
    var libraryPath: String? = nil
    /// Where it was last found (shown when it is offline, used to find it again).
    var path: String = ""
    /// The drive's name when it isn't the iPad's own storage ("connect <volume>").
    var volume: String? = nil
}

struct AudioClip: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var name: String
    /// The file in the project's Audio folder; for a referenced clip (`source`), just the
    /// original file's name.
    var fileName: String
    var sampleRate: Double
    var frames: Int64
    var channels: Int
    /// Tempo / key found by the region menu's detectors (nil until detected). Older projects
    /// decode without them.
    var detectedTempo: Double? = nil
    var detectedKey: MusicalKey? = nil
    /// Pitch Detection: the clip's main note and how far it sits from it (nil until detected).
    var detectedPitch: DetectedPitch? = nil
    /// Match Track Tempo: the clip this one was time-stretched from.
    var stretchedFrom: UUID? = nil
    /// Detect Transients: the slice markers, in seconds of the file (nil until detected).
    var transients: [Double]? = nil
    /// The Sensitivity they were found with (0 … 1).
    var transientSensitivity: Double? = nil
    /// TUNE's NOTES page (Model/NoteTune.swift): the notes found in the recording and the edits
    /// made to them (nil until the notes are detected). Every region of this clip plays them.
    var noteTune: NoteTuneDoc? = nil
    /// Played from where it lives (Settings › General › Sample Files › Reference in Place); nil =
    /// the project's own copy in its Audio folder.
    var source: ClipSource? = nil
    /// Reverse Audio: the clip this one is the reversed copy of. Reversing a reversed clip points
    /// its region back at this one (no new file), so Reverse Audio toggles.
    var reversedFrom: UUID? = nil
    /// Pitch printed into a freeze/bounce/join file; subtract this from the project's current
    /// offset on playback, so returning a render to the timeline cannot shift it twice.
    var masterPitchBakedSemitones: Int? = nil
    /// Rendered percussion stays percussion, even after its instrument or lane is removed.
    /// Mixed rendered files containing drums cannot be transposed separately.
    var masterPitchDrum: Bool? = nil
    /// Provenance at the audio-file creation boundary, never guessed from its name or track.
    /// Old files without enough metadata remain unknown and can still be split on request.
    enum StemOrigin: String, Codable { case imported, bounced, recorded, stem, unknown }
    var stemOrigin: StemOrigin? = nil

    var effectiveStemOrigin: StemOrigin {
        if let stemOrigin { return stemOrigin }
        // Legacy real reference-in-place imports have a bookmark or a Library path.
        // A path-only placeholder can also be a missing recording in an imported project.
        if let source, source.bookmark != nil || source.folderBookmark != nil || source.libraryPath != nil {
            return .imported
        }
        return .unknown
    }
    var allowsBackgroundStems: Bool { effectiveStemOrigin == .imported || effectiveStemOrigin == .bounced }

    var isReferenced: Bool { source != nil }
    var seconds: Double { Double(frames) / max(sampleRate, 1) }
    func lengthBeats(tempo: Double) -> Double { seconds * tempo / 60 }
}

extension Track {
    /// Regions sorted by start.
    var sortedRegions: [Region] { regions.sorted { $0.startBeats < $1.startBeats } }

    func region(_ id: UUID) -> Region? { regions.first { $0.id == id } }

    mutating func update(region id: UUID, _ edit: (inout Region) -> Void) {
        if let i = regions.firstIndex(where: { $0.id == id }) { edit(&regions[i]) }
    }

    /// Split at a song position: the region covering `beat` becomes two, both keeping the
    /// content's alignment (the right half's offset moves by the cut).
    mutating func split(at beat: Double) {
        guard let i = regions.firstIndex(where: { $0.startBeats < beat && $0.endBeats > beat }) else { return }
        var left = regions[i]
        var right = regions[i]
        let cut = beat - left.startBeats
        guard cut >= Region.minimumPieceBeats - 1e-9, left.lengthBeats - cut >= Region.minimumPieceBeats - 1e-9 else { return }
        if left.kind == .audio && left.looped {
            left.loopLengthBeats = left.audioLoopPeriod
            right.loopLengthBeats = left.loopLengthBeats
        }
        left.lengthBeats = cut
        left.fadeOutBeats = 0                 // the fade-out stays with the right-hand piece
        right.fadeInBeats = 0                 // the fade-in stays with the left-hand piece
        right.id = UUID()
        right.startBeats = beat
        right.lengthBeats -= cut
        right.advanceContentOffset(by: cut)
        regions[i] = left
        regions.append(right)
    }
}


extension Region {
    /// Older projects lack `notes` / `loopLengthBeats`; they decode with defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(RegionKind.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        startBeats = try c.decodeIfPresent(Double.self, forKey: .startBeats) ?? 0
        lengthBeats = try c.decodeIfPresent(Double.self, forKey: .lengthBeats) ?? 4
        offsetBeats = try c.decodeIfPresent(Double.self, forKey: .offsetBeats) ?? 0
        looped = try c.decodeIfPresent(Bool.self, forKey: .looped) ?? false
        loopLengthBeats = try c.decodeIfPresent(Double.self, forKey: .loopLengthBeats) ?? 0
        audioLoopAnchorBeats = try c.decodeIfPresent(Double.self, forKey: .audioLoopAnchorBeats)
        audioClipID = try c.decodeIfPresent(UUID.self, forKey: .audioClipID)
        notes = try c.decodeIfPresent([MidiNote].self, forKey: .notes) ?? []
        controls = (try? c.decodeIfPresent([MidiControl].self, forKey: .controls)) ?? []
        muted = try c.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        gainDecibels = try c.decodeIfPresent(Double.self, forKey: .gainDecibels) ?? 0
        fadeInBeats = try c.decodeIfPresent(Double.self, forKey: .fadeInBeats) ?? 0
        fadeOutBeats = try c.decodeIfPresent(Double.self, forKey: .fadeOutBeats) ?? 0
        color = try c.decodeIfPresent(TrackColor.self, forKey: .color)
        takes = try c.decodeIfPresent([AudioTake].self, forKey: .takes) ?? []
        activeTake = try c.decodeIfPresent(Int.self, forKey: .activeTake) ?? 0
        midiTakes = (try? c.decodeIfPresent([MidiRegionTake].self, forKey: .midiTakes)) ?? []
        chords = try c.decodeIfPresent([ChordMark].self, forKey: .chords) ?? []
        followTempo = try c.decodeIfPresent(Bool.self, forKey: .followTempo) ?? false
        sourceTempo = try c.decodeIfPresent(Double.self, forKey: .sourceTempo) ?? 0
        stretchMode = try c.decodeIfPresent(StretchMode.self, forKey: .stretchMode) ?? .auto
        warpMarkers = try c.decodeIfPresent([WarpMarker].self, forKey: .warpMarkers) ?? []
        audioQuantizeStrength = min(100, max(0, (try? c.decodeIfPresent(Int.self, forKey: .audioQuantizeStrength)) ?? 100))
        audioQuantizeSwing = min(75, max(50, (try? c.decodeIfPresent(Int.self, forKey: .audioQuantizeSwing)) ?? 50))
        audioQuantizeGrid = max(1.0 / 64, (try? c.decodeIfPresent(Double.self, forKey: .audioQuantizeGrid)) ?? 0.25)
        audioDelayMilliseconds = min(500, max(-500, (try? c.decodeIfPresent(Int.self, forKey: .audioDelayMilliseconds)) ?? 0))
        audioTransposeSemitones = min(24, max(-24, (try? c.decodeIfPresent(Int.self, forKey: .audioTransposeSemitones)) ?? 0))
        swing = min(0.5, max(0, (try? c.decodeIfPresent(Double.self, forKey: .swing)) ?? 0))
        swingStep = min(1, max(1.0 / 64, (try? c.decodeIfPresent(Double.self, forKey: .swingStep)) ?? 0.25))
        params = ((try? c.decodeIfPresent(RegionParameters.self, forKey: .params)) ?? nil) ?? RegionParameters()
    }
}
