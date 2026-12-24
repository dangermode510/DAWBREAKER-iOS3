// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native faces: the MIDI FX
//
// ARPEGGIATOR, CHORD and REPEAT draw a piano roll of what they play: the notes held at their
// input (or a chord to show while nothing is held) run through the plug-in's own rules. CONTROL
// draws its LFO as the controller values it sends, VELOCITY its response curve over the straight
// line, GROOVE a straight line of sixteenths above the same line humanized, REMAP its controller
// map from source to destination. Every rule comes from the plug-in through `MidiMaths`; the
// notes going in and out come from the plug-in's activity ring through `MidiFaceFeed`, which the
// host fills each frame (UI/NativeFaceView.swift), so the faces move with what is played.

/// The MIDI FX's own rules, handed in by the app so this file needs none of the engine.
struct MidiMaths {
    /// ARPEGGIATOR: the pitches the first `steps` steps play (nil for RANDOM: no fixed order).
    var arpPattern: (_ mode: Int, _ octaves: Int, _ played: [Int], _ steps: Int) -> [Int]?
    /// CHORD: every pitch one key plays (`inKey`: snapped into the song's key).
    var chord: (_ root: Int, _ type: Int, _ voicing: Int, _ inKey: Bool) -> [Int]
    /// CONTROL: the LFO's shape (−1…1) at `phase` (0…1), and the CC value it sends.
    var lfo: (_ shape: Int, _ phase: Double) -> Double
    var ccValue: (_ lfo: Double, _ center: Double, _ depth: Double) -> Int
    /// REPEAT: the next repeat's velocity.
    var decayed: (_ velocity: Int, _ decay: Double) -> Int
    /// GROOVE: a start's velocity for a random draw `r` (−1…1).
    var humanized: (_ velocity: Int, _ r: Double, _ amount: Double) -> Int
    /// VELOCITY: a played velocity through the curve, scale, offset and limits.
    var velocity: (_ played: Int, _ p: FaceParams) -> Int
    /// REMAP: a source value through Add then Scale.
    var remap: (_ value: Int, _ add: Double, _ scale: Double) -> Int
}

/// What a MIDI FX did lately, read from its activity ring on the main thread.
final class MidiFaceFeed {
    struct Note: Equatable {
        var pitch: Int
        var velocity: Int
        /// Came out of the plug-in (false: went in).
        var out: Bool
        /// Seconds ago.
        var age: Double
    }
    /// Pitches held at the input in the order they were pressed, and held at the output.
    var heldIn: [Int] = []
    var heldOut: [Int] = []
    /// Recent note-ons, newest first.
    var notes: [Note] = []
    /// The last controller value sent and how long ago (CONTROL), nil: none lately.
    var lastCC: (value: Int, age: Double)?
    /// The song plays, where it is (beats) and its tempo.
    var playing = false
    var beat: Double = 0
    var tempo: Double = 120
    /// The plug-in's clock (seconds).
    var seconds: Double = 0
}

protocol MidiFed: AnyObject {
    var feed: MidiFaceFeed { get }
}

enum MidiFaces {
    static let names = ["ARPEGGIATOR", "CHORD", "CONTROL", "REPEAT", "GROOVE", "VELOCITY", "REMAP"]
    /// The mock-ups' green.
    static let green = FaceInk.rgb(8, 230, 142)

    static func make(_ name: String, maths: MidiMaths) -> FaceDesign? {
        switch name {
        case "ARPEGGIATOR": return ArpFace(maths)
        case "CHORD": return ChordFace(maths)
        case "REPEAT": return RepeatFace(maths)
        case "CONTROL": return ControlFace(maths)
        case "VELOCITY": return VelocityFace(maths)
        case "GROOVE": return GrooveFace(maths)
        case "REMAP": return RemapFace(maths)
        default: return nil
        }
    }

    /// "C4" for 60, "F♯3" for 54.
    static func noteName(_ pitch: Int) -> String {
        let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return names[((pitch % 12) + 12) % 12] + "\(pitch / 12 - 1)"
    }

    static func isBlack(_ pitch: Int) -> Bool { [1, 3, 6, 8, 10].contains(((pitch % 12) + 12) % 12) }

    /// A note division in beats (the plug-ins' RATE names: 1/32 … 1/4).
    static let divisions: [Double] = [0.125, 0.25, 1.0 / 6, 0.5, 1.0 / 3, 1]
    static func division(_ index: Double) -> Double { divisions[min(max(Int(index.rounded()), 0), divisions.count - 1)] }

    /// A small fixed random sequence (the same picture every frame for the same seed).
    struct Dice {
        var state: UInt32
        init(_ seed: Int) { state = UInt32(truncatingIfNeeded: seed &* 2_654_435_761 &+ 12_345) | 1 }
        mutating func next() -> Double {
            state ^= state << 13; state ^= state >> 17; state ^= state << 5
            return Double(state) / Double(UInt32.max)
        }
    }
}

// MARK: - The piano roll

/// The roll the note faces share: note names down the left, beats along the top, one row per
/// key, notes as rounded bars with a lighter top edge, the picked one outlined in white.
struct MidiRoll {
    let graph: CGRect
    let k: CGFloat
    /// Pitches top to bottom.
    let rows: [Int]
    let beats: Int
    let grid: CGRect
    var rowHeight: CGFloat { grid.height / CGFloat(max(rows.count, 1)) }

    /// Rows that hold `pitches`: white keys when every pitch is white, every key when not; at
    /// least `minimum` rows, the notes placed `lean` of the way down (0.5: centred).
    static func rows(for pitches: [Int], minimum: Int = 12, lean: Double = 0.5) -> [Int] {
        let lo = pitches.min() ?? 60, hi = pitches.max() ?? 60
        let chromatic = pitches.contains(where: MidiFaces.isBlack)
        let fits: (Int) -> Bool = { chromatic || !MidiFaces.isBlack($0) }
        let span = (lo...hi).filter(fits)
        let extra = max(0, minimum - span.count)
        var above = Int((Double(extra) * lean).rounded()), below = extra - above
        let keysAbove = (min(127, hi + 1)...127).filter(fits).filter { $0 > hi }
        let keysBelow = (0...max(0, lo - 1)).filter(fits).filter { $0 < lo }.reversed().map { $0 }
        // Near either end of the keyboard the rows the one side can't take go to the other.
        if above > keysAbove.count { below += above - keysAbove.count; above = keysAbove.count }
        if below > keysBelow.count { above = min(keysAbove.count, above + below - keysBelow.count); below = keysBelow.count }
        let top = above > 0 ? keysAbove[above - 1] : hi, bottom = below > 0 ? keysBelow[below - 1] : lo
        return (bottom...top).filter(fits).reversed()
    }

    init(graph g: CGRect, k: CGFloat, rows: [Int], beats: Int) {
        graph = g
        self.k = k
        self.rows = rows
        self.beats = max(1, beats)
        grid = CGRect(x: g.minX + 27 * k, y: g.minY, width: g.width - 35 * k, height: g.height)
    }

    func x(beat b: Double) -> CGFloat { grid.minX + grid.width * CGFloat(b / Double(beats)) }
    func beat(atX x: CGFloat) -> Double { Double((x - grid.minX) / grid.width) * Double(beats) }

    func y(_ pitch: Int) -> CGFloat? {
        rows.firstIndex(of: pitch).map { grid.minY + rowHeight * (CGFloat($0) + 0.5) }
    }

    /// The rows, the note names, the beat lines with their numbers above, `cells` lines per beat.
    func draw(_ s: inout FaceScene, cells: Int, label every: Int = 1) {
        s.fill(graph.insetBy(dx: -17 * k, dy: 0), FaceTone.display)
        // Row lines and names.
        var lines: [[CGPoint]] = []
        for i in 0...rows.count {
            let y = grid.minY + rowHeight * CGFloat(i)
            lines.append([CGPoint(x: graph.minX - 17 * k, y: y), CGPoint(x: grid.maxX + 8 * k, y: y)])
        }
        s.lines(lines, max(0.5, 0.7 * k), FaceInk.rgb(52, 58, 58).alpha(0.9))
        let size = min(12 * k, rowHeight * 0.42)
        for (i, pitch) in rows.enumerated() {
            let y = grid.minY + rowHeight * (CGFloat(i) + 0.5) + size * 0.36
            s.text(MidiFaces.noteName(pitch), CGPoint(x: graph.minX + 8.5 * k, y: y), size, .regular, FaceTone.ink2, .center)
        }
        // Cell lines, then beat lines over them.
        let top = grid.minY - 10 * k
        var cellLines: [[CGPoint]] = [], beatLines: [[CGPoint]] = []
        let n = beats * max(cells, 1)
        for i in 0...n {
            let x = grid.minX + grid.width * CGFloat(i) / CGFloat(n)
            if i % max(cells, 1) == 0 { beatLines.append([CGPoint(x: x, y: top), CGPoint(x: x, y: grid.maxY)]) }
            else { cellLines.append([CGPoint(x: x, y: top), CGPoint(x: x, y: grid.maxY)]) }
        }
        s.lines(cellLines, max(0.5, 0.6 * k), FaceInk.rgb(50, 56, 56))
        s.lines(beatLines, max(0.6, 0.75 * k), FaceInk.rgb(92, 98, 98))
        for b in 0..<beats where b % max(every, 1) == 0 {
            s.text("\(b + 1)", CGPoint(x: x(beat: Double(b)) + 4 * k, y: grid.minY - 13.5 * k), 12 * k, .regular, FaceTone.ink2)
        }
    }

    /// A note from `start` for `length` beats on `pitch`'s row; its rectangle (nil: off the roll).
    @discardableResult
    func note(_ s: inout FaceScene, _ pitch: Int, start: Double, length: Double, ink: FaceInk, picked: Bool,
              label: String? = nil, inset: CGFloat = 0) -> CGRect? {
        guard let cy = y(pitch) else { return nil }
        let h = rowHeight * 0.6
        let x0 = x(beat: start) + inset, x1 = max(x0 + 6 * k, x(beat: start + length) - inset)
        let r = CGRect(x: x0, y: cy - h / 2, width: x1 - x0, height: h)
        let radius = min(4 * k, h / 3)
        if picked {
            s.round(r.insetBy(dx: -3.2 * k, dy: -3.2 * k), radius + 3 * k, FaceTone.thumb)
            s.round(r.insetBy(dx: -1.6 * k, dy: -1.6 * k), radius + 1.5 * k, FaceTone.graph)
            s.round(r, radius, ink.mix(FaceInk.rgb(255, 255, 255), 0.06))
        } else {
            s.round(r, radius, ink)
            s.round(CGRect(x: r.minX + radius * 0.6, y: r.minY, width: r.width - radius * 1.2, height: max(1, 1.4 * k)),
                    0.7 * k, ink.mix(FaceInk.rgb(255, 255, 255), 0.25))
        }
        if let label {
            s.text(label, CGPoint(x: r.minX + 8 * k, y: r.midY + 4.6 * k), min(13 * k, h * 0.62), .bold, FaceInk.rgb(14, 38, 28))
        }
        return r
    }

    /// The song's place across the roll (a thin line), when it plays.
    func playhead(_ s: inout FaceScene, beat b: Double, ink: FaceInk) {
        let x = x(beat: b.truncatingRemainder(dividingBy: Double(beats)))
        s.fill(CGRect(x: x - 0.6 * k, y: grid.minY - 10 * k, width: 1.2 * k, height: grid.height + 10 * k), ink.alpha(0.8))
    }
}

/// The note faces' common parts: a roll filling the display, no title or readout.
class MidiRollFace: MidiFed {
    let maths: MidiMaths
    let feed = MidiFaceFeed()
    var accent: FaceInk { MidiFaces.green }
    var titleRoom: CGFloat { 30 }
    var axisRoom: CGFloat { 14 }
    init(_ maths: MidiMaths) { self.maths = maths }
    func titles(_ p: FaceParams) -> (String, String) { ("", "") }

    /// The note's colour: the face's green, darker as the velocity drops (`level` 0…1).
    func ink(_ level: Double = 1, lit: Bool = false) -> FaceInk {
        let base = MidiFaces.green.mix(FaceTone.graph, 0.2)
        return lit ? MidiFaces.green : base.mix(FaceTone.graph, 0.45 * (1 - max(0, min(1, level))))
    }
}

// MARK: ARPEGGIATOR

/// One bar of the arpeggio: the held notes (A minor while none are) through MODE and OCTAVES at
/// RATE, each step's note GATE long. A step's point opens Step NN (RATE, GATE, OCTAVES, LATCH,
/// MODE: the plug-in's settings, which every step shares); a drag on a note sideways sets GATE.
final class ArpFace: MidiRollFace, FaceDesign {
    var name: String { "ARPEGGIATOR" }
    static let demo = [57, 60, 64]

    func steps(_ p: FaceParams) -> Int { max(1, Int((4 / MidiFaces.division(p.value("arp.rate"))).rounded())) }

    func pattern(_ p: FaceParams) -> [Int] {
        let played = feed.heldIn.isEmpty ? Self.demo : feed.heldIn
        let mode = Int(p.value("arp.mode").rounded()), octaves = Int(p.value("arp.octaves").rounded()) + 1
        let n = steps(p)
        if let fixed = maths.arpPattern(mode, octaves, played, n) { return fixed }
        // RANDOM: a fixed draw over the same notes (the plug-in rolls its own as it plays).
        let pool = played.sorted().flatMap { pitch in (0..<octaves).map { pitch + 12 * $0 } }.filter { $0 <= 127 }
        var dice = MidiFaces.Dice(pool.reduce(7, &+) &+ n)
        return (0..<n).map { _ in pool[min(pool.count - 1, Int(dice.next() * Double(pool.count)))] }
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: String(format: "Step %02d", index + 1), chip: "arp.rate",
                controls: [FaceCtl("arp.gate", "Gate", .ring)],
                foot: [.menu("arp.octaves"), .toggle("arp.latch", "Latch"), .menu("arp.mode")])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let notes = pattern(p)
        let n = notes.count
        let roll = MidiRoll(graph: g, k: k, rows: MidiRoll.rows(for: notes), beats: 4)
        let perBeat = Double(n) / 4
        roll.draw(&s, cells: perBeat >= 1 && perBeat == perBeat.rounded() ? Int(perBeat) : 4)
        let step = 4 / Double(n), gate = p.value("arp.gate") / 100
        let now = feed.playing ? Int((feed.beat.truncatingRemainder(dividingBy: 4)) / step) : -1
        var nodes: [FaceNode] = []
        for (i, pitch) in notes.enumerated() {
            let lit = i == now && !feed.heldOut.isEmpty
            guard let r = roll.note(&s, pitch, start: Double(i) * step, length: step * gate, ink: ink(lit: lit),
                                    picked: picked == nodes.count, inset: 2 * k) else { continue }
            nodes.append(FaceNode(at: CGPoint(x: r.midX, y: r.midY), hud: i, dragX: "arp.gate", spanX: 260, drawn: true))
        }
        if feed.playing { roll.playhead(&s, beat: feed.beat, ink: FaceTone.ink2) }
        return nodes
    }

    func tapHUD(at: CGPoint, graph g: CGRect, p: FaceParams) -> Int? {
        let roll = MidiRoll(graph: g, k: 1, rows: [], beats: 4)
        let n = steps(p)
        return min(n - 1, max(0, Int(roll.beat(atX: at.x) / (4 / Double(n)))))
    }
}

// MARK: CHORD

/// The chord one key plays: the keys held at the input (A3 while none are) through CHORD, VOICING
/// and IN KEY, each note named on its bar.
final class ChordFace: MidiRollFace, FaceDesign {
    var name: String { "CHORD" }
    static let demoRoot = 57

    func chords(_ p: FaceParams) -> [[Int]] {
        let type = Int(p.value("chord.type").rounded()), voicing = Int(p.value("chord.voicing").rounded())
        let roots = feed.heldIn.isEmpty ? [Self.demoRoot] : feed.heldIn
        return roots.map { maths.chord($0, type, voicing, p.on("chord.scale")) }
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Chord", chip: "chord.type", foot: [.menu("chord.voicing"), .toggle("chord.scale", "In key")])
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let all = chords(p)
        let pitches = Array(Set(all.flatMap { $0 })).sorted(by: >)
        let roll = MidiRoll(graph: g, k: k, rows: MidiRoll.rows(for: pitches), beats: 4)
        roll.draw(&s, cells: 4)
        // Held keys: the chord as long as the bar; the example: from beat 1½ to 4½.
        let live = !feed.heldIn.isEmpty
        let start = live ? 0.0 : 0.5, length = live ? 4.0 : 3.0
        var nodes: [FaceNode] = []
        for pitch in pitches {
            guard let r = roll.note(&s, pitch, start: start, length: length, ink: ink(lit: live && feed.heldOut.contains(pitch)),
                                    picked: picked == nodes.count, label: MidiFaces.noteName(pitch)) else { continue }
            nodes.append(FaceNode(at: CGPoint(x: r.minX + min(r.width / 2, 120 * k), y: r.midY), hud: 0, drawn: true))
        }
        if feed.playing { roll.playhead(&s, beat: feed.beat, ink: FaceTone.ink2) }
        return nodes
    }
}

// MARK: REPEAT

/// The played note (E4 while none is) and its REPEATS at RATE, each half a step long as the
/// plug-in plays them, darker as DECAY takes their velocity, with the velocities as bars beneath.
final class RepeatFace: MidiRollFace, FaceDesign {
    var name: String { "REPEAT" }
    static let demo = (pitch: 64, velocity: 100)

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Repeat", chip: "repeat.rate",
                controls: [FaceCtl("repeat.count", "Repeats", .ring), FaceCtl("repeat.decay", "Decay", .ring)])
    }

    /// The played note and its velocity: the newest key in, else the example.
    func played() -> (pitch: Int, velocity: Int, age: Double?) {
        if let n = feed.notes.first(where: { !$0.out }) { return (n.pitch, n.velocity, n.age) }
        if let h = feed.heldIn.last { return (h, Self.demo.velocity, nil) }
        return (Self.demo.pitch, Self.demo.velocity, nil)
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let (pitch, v0, age) = played()
        let count = max(1, Int(p.value("repeat.count").rounded()))
        let step = MidiFaces.division(p.value("repeat.rate"))
        // As many whole beats as the note and its repeats take.
        let beats = max(1, Int((Double(count + 1) * step - 1e-9).rounded(.up)))
        let roll = MidiRoll(graph: g, k: k, rows: MidiRoll.rows(for: [pitch], lean: 0.42), beats: beats)
        roll.draw(&s, cells: beats <= 8 ? max(1, min(8, Int((1 / step).rounded()))) : 1, label: beats <= 8 ? 1 : 4)
        // Velocities: the played note, then each repeat after DECAY.
        var vels = [v0]
        for _ in 0..<count { vels.append(maths.decayed(vels.last!, p.value("repeat.decay"))) }
        // Which one sounds now (the newest key's age over the step length at the song's tempo).
        let stepSeconds = step * 60 / max(20, feed.tempo)
        let sounding = age.map { Int($0 / stepSeconds) } ?? -1
        let barTop = roll.grid.minY + roll.grid.height * 0.62, barBottom = roll.grid.maxY - roll.rowHeight * 0.85
        var nodes: [FaceNode] = []
        for (i, v) in vels.enumerated() {
            let level = Double(v) / 127
            let start = Double(i) * step
            // The played note is outlined: it passes through; the repeats are what REPEAT adds.
            let lit = i == sounding
            if i == 0 && picked != nodes.count {
                if let y = roll.y(pitch) {
                    let h = roll.rowHeight * 0.6
                    let r = CGRect(x: roll.x(beat: start) + 2 * k, y: y - h / 2, width: max(6 * k, roll.x(beat: start + step / 2) - roll.x(beat: start) - 4 * k), height: h)
                    s.roundEdge(r, min(4 * k, h / 3), max(1, 1.4 * k), ink(level, lit: lit))
                    nodes.append(FaceNode(at: CGPoint(x: r.midX, y: r.midY), hud: 0, dragX: "repeat.count", dragY: "repeat.decay", spanX: 300, drawn: true))
                }
            } else if let r = roll.note(&s, pitch, start: start, length: step / 2, ink: ink(level, lit: lit), picked: picked == nodes.count, inset: 2 * k) {
                nodes.append(FaceNode(at: CGPoint(x: r.midX, y: r.midY), hud: 0, dragX: "repeat.count", dragY: "repeat.decay", spanX: 300, drawn: true))
            }
            // Its velocity bar.
            let x0 = roll.x(beat: start) + 2 * k, x1 = max(x0 + 4 * k, roll.x(beat: start + step / 2) - 2 * k)
            let h = (barBottom - barTop) * CGFloat(level)
            s.fill(CGRect(x: x0, y: barBottom - h, width: x1 - x0, height: h), ink(level, lit: lit).mix(FaceTone.graph, 0.35))
        }
        return nodes
    }
}

// MARK: CONTROL

/// The controller values CONTROL sends over time: its LFO's SHAPE at RATE, around CENTER by
/// DEPTH, on a 0–127 scale. The peaks drag DEPTH (and RATE sideways), the trough CENTER.
final class ControlFace: FaceDesign, MidiFed {
    let maths: MidiMaths
    let feed = MidiFaceFeed()
    init(_ maths: MidiMaths) { self.maths = maths }
    var name: String { "CONTROL" }
    var accent: FaceInk { MidiFaces.green }

    func titles(_ p: FaceParams) -> (String, String) {
        (String(format: "CC %02d", Int(p.value("control.cc").rounded())), NativeFaceEngine.shown(p.text("control.shape")))
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Controller", chip: "control.shape",
                controls: [FaceCtl("control.cc", "CC", .slider), FaceCtl("control.rate", "Rate", .slider),
                           FaceCtl("control.depth", "Depth", .slider), FaceCtl("control.offset", "Center", .slider)])
    }

    /// The seconds across: the shortest round span that holds one whole cycle.
    static func span(_ rate: Double) -> Double {
        let spans = [0.1, 0.25, 0.5, 1, 2, 5, 10, 20, 40]
        return spans.first { $0 * max(rate, 0.001) >= 0.999 } ?? spans.last!
    }

    /// Where in a cycle the shape is highest and lowest.
    static func extremes(_ shape: Int) -> (high: Double, low: Double) {
        switch shape {
        case 1: return (0.5, 0.0)        // triangle
        case 3: return (0.97, 0.03)      // saw
        default: return (0.25, 0.75)     // sine, square, random
        }
    }

    func value(_ shape: Int, _ phase: Double, _ p: FaceParams, cycle: Int) -> Double {
        let lfo: Double
        if shape == 4 {
            // RANDOM holds a new value each cycle; a fixed draw stands for the plug-in's.
            var dice = MidiFaces.Dice(cycle &* 31 &+ 5)
            lfo = dice.next() * 2 - 1
        } else {
            lfo = maths.lfo(shape, phase)
        }
        return Double(maths.ccValue(lfo, p.value("control.offset"), p.value("control.depth")))
    }

    func draw(_ s: inout FaceScene, graph g0: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let g = CGRect(x: g0.minX + 28 * k, y: g0.minY, width: g0.width - 28 * k, height: g0.height)
        MidiCurve.frame(&s, g, k: k)
        let rate = p.value("control.rate"), shape = Int(p.value("control.shape").rounded())
        let span = Self.span(rate)
        MidiCurve.axes(&s, g, k: k, x: (0...4).map { MidiCurve.seconds(span * Double($0) / 4) })
        let n = 360
        let pts: [CGPoint] = (0...n).map { i in
            let t = span * Double(i) / Double(n), cycles = t * rate
            let v = value(shape, cycles - cycles.rounded(.down), p, cycle: Int(cycles))
            return CGPoint(x: g.minX + g.width * CGFloat(i) / CGFloat(n), y: MidiCurve.y(v, g))
        }
        MidiCurve.curve(&s, pts, g, k: k, ink: accent)
        // The value CONTROL sent last, where the song's clock is across the span.
        if let cc = feed.lastCC, cc.age < 0.5 {
            let x = g.minX + g.width * CGFloat((feed.seconds.truncatingRemainder(dividingBy: span)) / span)
            s.dot(CGPoint(x: x, y: MidiCurve.y(Double(cc.value), g)), 5 * k, accent.alpha(0.35))
            s.dot(CGPoint(x: x, y: MidiCurve.y(Double(cc.value), g)), 3 * k, FaceTone.thumb)
        }
        // A peak, the trough after it and the next peak.
        let (high, low) = Self.extremes(shape)
        let period = 1 / max(rate, 0.001)
        let t1 = high * period, t2 = (low > high ? low : low + 1) * period, t3 = t1 + period
        var nodes: [FaceNode] = []
        for (t, isPeak) in [(t1, true), (t2, false), (t3, true)] where t <= span {
            let i = min(n, max(0, Int((t / span * Double(n)).rounded())))
            nodes.append(FaceNode(at: pts[i], hud: 0, dragX: "control.rate", dragY: isPeak ? "control.depth" : "control.offset", spanX: 500))
        }
        return nodes
    }
}

/// The graph the curve faces share: a 0–127 scale up the left, a grid, labels under it.
enum MidiCurve {
    static func y(_ v: Double, _ g: CGRect) -> CGFloat { g.maxY - g.height * CGFloat(max(0, min(127, v)) / 127) }

    static func frame(_ s: inout FaceScene, _ g: CGRect, k: CGFloat) {
        s.fill(g, FaceTone.graph)
        FaceGrid.draw(&s, g, columns: 16, rows: 4, k: k)
        for (v, label) in [(127.0, "127"), (95, "95"), (64, "64"), (32, "32"), (0, "0")] {
            s.text(label, CGPoint(x: g.minX - 10 * k, y: y(v, g) + 4.5 * k), 12 * k, .regular, FaceTone.ink2, .right)
        }
    }

    static func axes(_ s: inout FaceScene, _ g: CGRect, k: CGFloat, x labels: [String]) {
        for (i, t) in labels.enumerated() {
            let x = g.minX + g.width * CGFloat(i) / CGFloat(max(labels.count - 1, 1))
            let align: FaceAlign = i == 0 ? .left : i == labels.count - 1 ? .right : .center
            s.text(t, CGPoint(x: x, y: g.maxY + 21 * k), 12 * k, .regular, FaceTone.ink2, align)
        }
    }

    /// The curve with its light fading down to the graph's foot.
    static func curve(_ s: inout FaceScene, _ pts: [CGPoint], _ g: CGRect, k: CGFloat, ink: FaceInk) {
        let area = pts.map { DrawStripPoint(x: $0.x, top: $0.y, bottom: g.maxY) }
        s.fadeBand(area, ink, from: 0.3, to: 0.04, y0: g.minY, y1: g.maxY, x0: g.minX, x1: g.maxX, slices: 12)
        s.line(pts, 4.5 * k, ink.alpha(0.16), round: true, clip: g)
        s.line(pts, 2.2 * k, ink, round: true, clip: g)
    }

    /// "0 s", "0.25 s", "1 s", "2.5 s".
    static func seconds(_ t: Double) -> String {
        var v = String(format: "%.2f", t)
        while v.hasSuffix("0") { v.removeLast() }
        if v.hasSuffix(".") { v.removeLast() }
        return v + " s"
    }
}

// MARK: VELOCITY

/// The played velocity across, what comes out up, over the dashed straight line; the notes played
/// lately sit on the curve as dots. The low point drags MIN, the middle CURVE, the high SCALE.
final class VelocityFace: FaceDesign, MidiFed {
    let maths: MidiMaths
    let feed = MidiFaceFeed()
    init(_ maths: MidiMaths) { self.maths = maths }
    var name: String { "VELOCITY" }
    var accent: FaceInk { MidiFaces.green }
    func titles(_ p: FaceParams) -> (String, String) { ("Response", "Velocity") }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "Velocity",
                controls: [FaceCtl("velocity.scale", "Scale", .slider), FaceCtl("velocity.offset", "Offset", .slider),
                           FaceCtl("velocity.curve", "Curve", .slider)],
                more: [FaceCtl("velocity.min", "Min", .slider), FaceCtl("velocity.max", "Max", .slider)])
    }

    func draw(_ s: inout FaceScene, graph g0: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let g = CGRect(x: g0.minX + 28 * k, y: g0.minY, width: g0.width - 28 * k, height: g0.height)
        MidiCurve.frame(&s, g, k: k)
        MidiCurve.axes(&s, g, k: k, x: ["0", "32", "64", "95", "127"])
        let at: (Double) -> CGFloat = { v in g.minX + g.width * CGFloat(v / 127) }
        s.lines(DriveFace.dashes([CGPoint(x: g.minX, y: g.maxY), CGPoint(x: g.maxX, y: g.minY)], k: k), 1.1 * k, FaceTone.ink3.alpha(0.75))
        let out: (Int) -> Double = { v in Double(self.maths.velocity(max(1, v), p)) }
        let pts = (0...127).map { CGPoint(x: at(Double($0)), y: MidiCurve.y(out($0), g)) }
        MidiCurve.curve(&s, pts, g, k: k, ink: accent)
        // Notes played in the last three seconds, fading.
        for n in feed.notes where !n.out && n.age < 3 {
            let c = CGPoint(x: at(Double(n.velocity)), y: MidiCurve.y(out(n.velocity), g))
            let fade = 1 - n.age / 3
            s.dot(c, 6 * k, FaceTone.thumb.alpha(0.25 * fade))
            s.dot(c, 3.2 * k, FaceTone.thumb.alpha(fade))
        }
        return [(20, "velocity.min"), (64, "velocity.curve"), (106, "velocity.scale")].map { v, id in
            FaceNode(at: pts[v], hud: 0, dragY: id)
        }
    }
}

// MARK: GROOVE

/// A straight line of sixteenths (grey) above the same line through GROOVE (green): each start
/// pushed up to TIMING late at the song's tempo, its velocity moved by up to VELOCITY, kept at
/// CHANCE, moved up to PITCH semitones. The draw is fixed while the song stops and rolls again
/// each bar while it plays, as the plug-in's does.
final class GrooveFace: FaceDesign, MidiFed {
    let maths: MidiMaths
    let feed = MidiFaceFeed()
    init(_ maths: MidiMaths) { self.maths = maths }
    var name: String { "GROOVE" }
    var accent: FaceInk { MidiFaces.green }
    var titleRoom: CGFloat { 14 }
    var axisRoom: CGFloat { 26 }
    func titles(_ p: FaceParams) -> (String, String) { ("", "") }
    static let straight = [96, 100, 97, 100, 88, 101, 96, 94, 101, 88, 88, 112, 104, 102, 98, 94]

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: index == 0 ? "Straight" : "Swung",
                controls: [FaceCtl("groove.timing", "Timing", .slider), FaceCtl("groove.velocity", "Velocity", .slider),
                           FaceCtl("groove.chance", "Chance", .slider), FaceCtl("groove.pitch", "Pitch", .slider)])
    }

    /// The Straight lane over the Swung lane.
    func lanes(_ g: CGRect, _ k: CGFloat) -> (CGRect, CGRect) {
        let h = g.height / 2
        return (CGRect(x: g.minX + 9 * k, y: g.minY, width: g.width - 9 * k, height: h),
                CGRect(x: g.minX + 9 * k, y: g.minY + h, width: g.width - 9 * k, height: h))
    }

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let (top, bottom) = lanes(g, k)
        let n = Self.straight.count
        let col = top.width / CGFloat(n)
        // Columns over both lanes, a hairline round each lane, the lanes' middle lines.
        var lines: [[CGPoint]] = []
        for i in 0...n { lines.append([CGPoint(x: top.minX + col * CGFloat(i), y: top.minY + 30 * k), CGPoint(x: top.minX + col * CGFloat(i), y: bottom.maxY)]) }
        s.lines(lines, max(0.5, 0.6 * k), FaceInk.rgb(58, 62, 64).alpha(0.8))
        for lane in [top, bottom] {
            s.lines([[CGPoint(x: lane.minX, y: lane.minY), CGPoint(x: lane.maxX, y: lane.minY)],
                     [CGPoint(x: lane.minX, y: lane.midY), CGPoint(x: lane.maxX, y: lane.midY)]], max(0.5, 0.6 * k), FaceInk.rgb(70, 74, 76).alpha(0.7))
        }
        s.lines([[CGPoint(x: top.minX, y: bottom.maxY), CGPoint(x: top.maxX, y: bottom.maxY)]], max(0.5, 0.6 * k), FaceInk.rgb(70, 74, 76).alpha(0.7))
        s.text("Straight", CGPoint(x: top.minX + 3 * k, y: top.minY + 22 * k), 13.5 * k, .regular, FaceTone.ink)
        s.text("Swung", CGPoint(x: bottom.minX + 3 * k, y: bottom.minY + 22 * k), 13.5 * k, .regular, FaceTone.ink)

        let bar = col * 0.88
        let height: (CGRect, Int) -> CGFloat = { lane, v in lane.height * 0.62 * CGFloat(v) / 127 }
        let base: (CGRect) -> CGFloat = { lane in lane.minY + lane.height * 0.78 }
        for (i, v) in Self.straight.enumerated() {
            let x = top.minX + col * CGFloat(i) + (col - bar) / 2
            s.round(CGRect(x: x, y: base(top) - height(top, v), width: bar, height: height(top, v)), 3 * k, FaceInk.rgb(155, 156, 158))
        }
        // The same line through GROOVE.
        let sixteenth = 60 / max(20, feed.tempo) / 4
        var dice = MidiFaces.Dice(feed.playing ? Int(feed.beat / 4) &+ 101 : 101)
        let timing = p.value("groove.timing") / 1000, chance = p.value("groove.chance"), pitch = Int(p.value("groove.pitch").rounded())
        for (i, v) in Self.straight.enumerated() {
            let keep = dice.next() * 100 < chance
            let push = dice.next() * timing / sixteenth
            let out = maths.humanized(v, dice.next() * 2 - 1, p.value("groove.velocity"))
            let shift = pitch > 0 ? Int((dice.next() * Double(2 * pitch + 1)).rounded(.down)) - pitch : 0
            let x = bottom.minX + col * (CGFloat(i) + CGFloat(push)) + (col - bar) / 2
            let h = height(bottom, out)
            let r = CGRect(x: x, y: base(bottom) - h, width: bar, height: h)
            // Where the start went: a thin line from the foot of the lane.
            s.fill(CGRect(x: x - (col - bar) / 2, y: bottom.minY + 30 * k, width: max(1, 0.9 * k), height: bottom.height - 34 * k), accent.alpha(0.35))
            if keep {
                s.round(r, 3 * k, accent.mix(FaceTone.graph, 0.12))
                if shift != 0 {
                    s.text(shift > 0 ? "+\(shift)" : "−\(-shift)", CGPoint(x: r.midX, y: r.minY - 6 * k), 11 * k, .medium, FaceTone.ink2, .center)
                }
            } else {
                s.roundEdge(r, 3 * k, max(1, 1.2 * k), accent.alpha(0.45))
            }
        }
        return [FaceNode(at: CGPoint(x: top.minX + col * 4, y: top.midY), hud: 0, dragY: "groove.velocity"),
                FaceNode(at: CGPoint(x: top.minX + col * 10, y: bottom.midY), hud: 1, dragX: "groove.timing", dragY: "groove.chance", spanX: 400)]
    }

    func tapHUD(at: CGPoint, graph g: CGRect, p: FaceParams) -> Int? { at.y < g.midY ? 0 : 1 }
}

// MARK: REMAP

/// Sources down the left, destinations down the right, the chosen pair joined by a curve; a tap
/// on a row picks it. The point on the curve drags SCALE (up-down) and ADD (sideways).
final class RemapFace: FaceDesign, MidiFed {
    let maths: MidiMaths
    let feed = MidiFaceFeed()
    init(_ maths: MidiMaths) { self.maths = maths }
    var name: String { "REMAP" }
    var accent: FaceInk { MidiFaces.green }
    var titleRoom: CGFloat { 46 }
    var axisRoom: CGFloat { 0 }
    var readoutInset: CGFloat { 44 }
    func titles(_ p: FaceParams) -> (String, String) { ("Source", "Destination") }

    enum Row: Equatable {
        case cc(Int), aftertouch, bend
        var label: String {
            switch self {
            case .cc(let n): return String(format: "CC %02d", n)
            case .aftertouch: return "Aftertouch"
            case .bend: return "Pitch bend"
            }
        }
    }
    static let commonSources = [1, 7, 11], commonDestinations = [10, 71, 74]

    func sources(_ p: FaceParams) -> (rows: [Row], lit: Int) {
        var ccs = Self.commonSources
        let inCC = Int(p.value("remap.in").rounded())
        let source = Int(p.value("remap.source").rounded())
        if !ccs.contains(inCC) { ccs = (ccs + [inCC]).sorted() }
        var rows = ccs.map { Row.cc($0) }
        let lit: Row = source == 1 ? .aftertouch : source == 2 ? .bend : .cc(inCC)
        if source == 1 { rows.append(.aftertouch) }
        if source == 2 { rows.append(.bend) }
        return (rows, rows.firstIndex(of: lit) ?? 0)
    }

    func destinations(_ p: FaceParams) -> (rows: [Int], lit: Int) {
        let out = Int(p.value("remap.out").rounded())
        let rows = Self.commonDestinations.contains(out) ? Self.commonDestinations : (Self.commonDestinations + [out]).sorted()
        return (rows, rows.firstIndex(of: out) ?? 0)
    }

    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD {
        FaceHUD(title: "CC mapping",
                controls: [FaceCtl("remap.in", "In CC", .slider), FaceCtl("remap.out", "Out CC", .slider),
                           FaceCtl("remap.add", "Add", .slider), FaceCtl("remap.scale", "Scale", .slider)],
                foot: [.menu("remap.source"), .toggle("remap.thru", "Thru")])
    }

    static let leftCode = 100, rightCode = 200

    func draw(_ s: inout FaceScene, graph g: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode] {
        let (left, l) = sources(p), (right, r) = destinations(p)
        let lx = g.minX + 110 * k, rx = g.maxX - 89 * k
        // Rows spread evenly down the display, three or more.
        let y: (Int, Int) -> CGFloat = { i, n in g.minY + g.height * (CGFloat(i) + 1) / CGFloat(max(n, 3) + 1) }
        // Each row: its name, its dot, a dashed line toward the middle.
        for (i, row) in left.enumerated() {
            let ry = y(i, left.count), on = i == l
            s.text(row.label, CGPoint(x: g.minX + 14 * k, y: ry + 5 * k), 14 * k, .regular, on ? FaceTone.ink : FaceTone.ink2)
            s.lines(DriveFace.dashes([CGPoint(x: lx + 10 * k, y: ry), CGPoint(x: rx - 10 * k, y: ry)], k: k), max(0.6, 0.7 * k), FaceTone.ink3.alpha(on ? 0 : 0.35))
            s.dot(CGPoint(x: lx, y: ry), 5 * k, on ? accent : FaceInk.rgb(90, 92, 96))
            s.localKeys.append((CGRect(x: g.minX, y: ry - 22 * k, width: lx - g.minX + 24 * k, height: 44 * k), Self.leftCode + i))
        }
        for (j, cc) in right.enumerated() {
            let ry = y(j, right.count), on = j == r
            s.text(String(format: "CC %02d", cc), CGPoint(x: g.maxX - 2 * k, y: ry + 5 * k), 14 * k, .regular, on ? FaceTone.ink : FaceTone.ink2, .right)
            s.dot(CGPoint(x: rx, y: ry), 5 * k, on ? accent : FaceInk.rgb(90, 92, 96))
            s.localKeys.append((CGRect(x: rx - 24 * k, y: ry - 22 * k, width: g.maxX - rx + 24 * k, height: 44 * k), Self.rightCode + j))
        }
        // The chosen pair, joined by a curve that leaves and lands level.
        let a = CGPoint(x: lx, y: y(l, left.count)), b = CGPoint(x: rx, y: y(r, right.count))
        let pts: [CGPoint] = (0...80).map { i in
            let t = CGFloat(i) / 80, e = t * t * (3 - 2 * t)
            return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * e)
        }
        s.line(pts, 4.5 * k, accent.alpha(0.16), round: true)
        s.line(pts, 2.2 * k, accent, round: true)
        // The value REMAP sent last rides the curve: where it sits from 0 (left) to 127 (right).
        if let n = feed.lastCC, n.age < 0.5 {
            let q = pts[min(80, max(0, Int(Double(n.value) / 127 * 80)))]
            s.dot(q, 3.2 * k, FaceTone.thumb)
        }
        return [FaceNode(at: pts[28], hud: 0, dragX: "remap.add", dragY: "remap.scale", spanX: 500)]
    }

    func localEvents(_ code: Int, _ p: FaceParams) -> [FaceEvent] {
        if code >= Self.rightCode {
            let rows = destinations(p).rows
            let j = code - Self.rightCode
            guard j < rows.count else { return [] }
            return [.begin("remap.out"), .setValue("remap.out", Double(rows[j])), .end("remap.out")]
        }
        let rows = sources(p).rows
        let i = code - Self.leftCode
        guard i >= 0, i < rows.count else { return [] }
        switch rows[i] {
        case .cc(let n):
            return [.begin("remap.in"), .setValue("remap.source", 0), .setValue("remap.in", Double(n)), .end("remap.in")]
        case .aftertouch:
            return [.begin("remap.source"), .setValue("remap.source", 1), .end("remap.source")]
        case .bend:
            return [.begin("remap.source"), .setValue("remap.source", 2), .end("remap.source")]
        }
    }
}
