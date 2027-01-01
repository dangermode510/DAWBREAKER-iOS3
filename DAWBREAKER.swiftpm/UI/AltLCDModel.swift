// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The Alternate control bar: what fits, and how its LCD draws (pure, no SwiftUI)
//
// The Alternate control bar (UI/AltShell.swift `AltTopBar`) never scrolls. Every piece has a
// fixed width here; `AltBarFit.plan(width:hud:)` keeps every piece that fits at the window's
// width and moves the rest, least-used first, into the bar's ••• menu. The Settings key, Play
// and the position never leave the bar, so Settings is always one tap (or one click) away at
// the right edge, at every iPad width, in Split View and Stage Manager.
//
// The LCD (UI/AltLCD.swift) draws numbers as seven-segment digits and words as a 5 × 7 dot
// matrix; the geometry and the glyph tables are here so the Linux checks can run them.

/// One piece of the Alternate control bar, in bar order.
enum AltBarItem: Int, CaseIterable, Comparable {
    case projectName
    case undo, redo
    case back, start, stop, play, record, capture, forward, cycle, playMode, backToArrangement
    case lcdPosition, lcdTime, lcdTempo, lcdSigKey
    case hudSlot, telemetry
    case lowLatency, countIn, metronome, typing, dsp

    static func < (a: AltBarItem, b: AltBarItem) -> Bool { a.rawValue < b.rawValue }

    /// The bar's groups (a wider gap between groups than inside one).
    enum Group: Int { case project, history, transport, lcd, hudSlot, telemetry, right }

    var group: Group {
        switch self {
        case .projectName: return .project
        case .undo, .redo: return .history
        case .back, .start, .stop, .play, .record, .capture, .forward, .cycle, .playMode, .backToArrangement: return .transport
        case .lcdPosition, .lcdTime, .lcdTempo, .lcdSigKey: return .lcd
        case .hudSlot: return .hudSlot
        case .telemetry: return .telemetry
        case .lowLatency, .countIn, .metronome, .typing, .dsp: return .right
        }
    }

    /// Only Precision Dark has these.
    var hudOnly: Bool { self == .hudSlot || self == .telemetry }

    /// Readouts (song time, DSP load) and Precision's extras just leave the bar when it is
    /// narrow; everything else you can press moves into the ••• menu.
    var inMenu: Bool { !hudOnly && self != .lcdTime && self != .dsp }
}

/// What the bar shows at one width. Play and the position are never dropped (they are not in
/// `AltBarFit.dropOrder`).
struct AltBarPlan: Equatable {
    var shown: Set<AltBarItem>
    /// The position digits drawn smaller (only when even the pinned pieces are tight).
    var compactPosition = false
    /// Pieces that did not fit and are pressable: they are in the ••• menu.
    var hidden: [AltBarItem] = []

    func has(_ i: AltBarItem) -> Bool { shown.contains(i) }
    var overflow: Bool { !hidden.isEmpty }
}

enum AltBarFit {
    // Key sizes: slightly smaller than the first Alternate bar (44 × 40, 17 pt glyphs).
    static let key: Double = 36
    static let keyHeight: Double = 34
    static let playKey: Double = 42
    static let glyph: Double = 15
    static let barHeight: Double = 56
    static let lcdHeight: Double = 48

    /// The back chevron that opens All Projects: always there.
    static let chevron: Double = 28
    /// The Settings, contextual Help and ••• keys at the right edge. The smaller
    /// compact edges fit all three alongside Play and the position even at 320 pt.
    static let edgeKey: Double = 36
    static func edgeWidth(compactPosition: Bool) -> Double { compactPosition ? 32 : edgeKey }
    static let gap: Double = 2
    static let groupGap: Double = 8
    static let padding: Double = 7
    /// The LCD's bezel (both sides together) and the rule between two of its fields.
    static let lcdBezel: Double = 16
    static let lcdRule: Double = 13

    static func width(_ i: AltBarItem, compactPosition: Bool = false) -> Double {
        switch i {
        case .projectName: return 100
        case .play: return playKey
        case .countIn: return 48
        case .playMode: return 40
        case .typing: return 44
        case .dsp: return 62
        case .lcdPosition: return compactPosition ? 96 : 132
        case .lcdTime: return 66
        case .lcdTempo: return 96
        case .lcdSigKey: return 58
        case .hudSlot: return 156
        case .telemetry: return 214
        default: return key
        }
    }

    /// Least-used first: these leave the bar for the ••• menu in this order as it narrows. PAT /
    /// SONG and Back to Arrangement (Model/PlaybackModes.swift) are the first keys to go: an
    /// 11-inch iPad keeps every other key on the bar.
    static let dropOrder: [AltBarItem] = [
        .telemetry, .hudSlot, .lcdTime, .dsp, .backToArrangement, .playMode, .lowLatency, .countIn, .back, .forward, .capture,
        .typing, .redo, .lcdSigKey, .start, .metronome, .cycle, .projectName, .record, .undo, .lcdTempo, .stop
    ]

    /// The bar's whole width with these pieces shown.
    static func width(of shown: Set<AltBarItem>, compactPosition: Bool = false, overflow: Bool) -> Double {
        let items = shown.sorted()
        let edge = edgeWidth(compactPosition: compactPosition)
        var w = padding * 2 + chevron + 2 * edge + gap + (overflow ? gap + edge : 0)
        var lastGroup: AltBarItem.Group? = .project
        for i in items {
            w += width(i, compactPosition: compactPosition)
            if let g = lastGroup, g == i.group {
                // Same group: the small gap (LCD fields are split by a rule instead).
                w += i.group == .lcd ? lcdRule : gap
            } else {
                w += groupGap
                if i.group == .lcd { w += lcdBezel }
            }
            lastGroup = i.group
        }
        // The permanent Help and Settings group.
        w += groupGap
        return w
    }

    /// Every piece that fits at `width` points; Precision Dark adds its HUD slot and telemetry.
    static func plan(width available: Double, hud: Bool) -> AltBarPlan {
        var shown = Set(AltBarItem.allCases.filter { hud || !$0.hudOnly })
        var hidden: [AltBarItem] = []
        func fits(_ compact: Bool = false) -> Bool {
            width(of: shown, compactPosition: compact, overflow: !hidden.isEmpty) <= available
        }
        // Precision Dark: the HUD slot goes first (the LCD shows the value instead), then the song
        // time, the DSP readout and the telemetry, before any key.
        // The telemetry is a readout: it leaves before any key (PAT / SONG and Back to Arrangement
        // included), so the bar never needs the ••• menu for it.
        let early: [AltBarItem] = [.hudSlot, .lcdTime, .dsp, .telemetry]
        let order = hud ? early + dropOrder.filter { !early.contains($0) } : dropOrder
        for i in order where !fits() {
            guard shown.contains(i) else { continue }
            shown.remove(i)
            if i.inMenu { hidden.append(i) }
        }
        let compact = !fits()
        return AltBarPlan(shown: shown, compactPosition: compact, hidden: hidden.sorted())
    }
}

// MARK: - LCD glyphs

enum LCDGlyphs {
    // Seven segments: a top, b upper right, c lower right, d bottom, e lower left, f upper left, g middle.
    static let a: UInt8 = 1, b: UInt8 = 2, c: UInt8 = 4, d: UInt8 = 8, e: UInt8 = 16, f: UInt8 = 32, g: UInt8 = 64
    static let all: UInt8 = 0x7F

    /// The segments lit for a digit or a minus; anything else is blank.
    static func segments(_ ch: Character) -> UInt8 {
        switch ch {
        case "0": return 0x3F
        case "1": return 0x06
        case "2": return 0x5B
        case "3": return 0x4F
        case "4": return 0x66
        case "5": return 0x6D
        case "6": return 0x7D
        case "7": return 0x07
        case "8": return 0x7F
        case "9": return 0x6F
        case "-": return 0x40
        default: return 0
        }
    }

    /// One cell of a seven-segment field.
    enum Cell: Equatable {
        /// A digit position: its lit segments and whether its decimal point is lit.
        case digit(UInt8, point: Bool)
        /// The two dots between fields (lit or ghost).
        case colon(Bool)
    }

    /// The cells of a template ("888:88:888", "8:88:88", "888.8"): every digit and colon in place,
    /// a "." is the decimal point of the digit before it.
    static func cells(_ s: String) -> [Cell] {
        var out: [Cell] = []
        for ch in s {
            switch ch {
            case ":": out.append(.colon(true))
            case ".":
                if case .digit(let bits, _)? = out.last { out[out.count - 1] = .digit(bits, point: true) }
                else { out.append(.digit(0, point: true)) }
            default: out.append(.digit(segments(ch), point: false))
            }
        }
        return out
    }

    /// `text` laid into `template`'s cells from the right: the template's shape (where its colons
    /// and digits are) never changes, so nothing on the display moves; positions the text leaves
    /// empty stay unlit. A text that does not match the template's shape at some cell leaves that
    /// cell unlit rather than moving anything.
    static func fit(_ text: String, into template: String) -> [Cell] {
        let slots = cells(template)
        let lit = cells(text)
        var out = slots.map { slot -> Cell in
            switch slot {
            case .digit: return .digit(0, point: false)
            case .colon: return .colon(false)
            }
        }
        var j = lit.count - 1
        var i = slots.count - 1
        while i >= 0 && j >= 0 {
            switch (slots[i], lit[j]) {
            case (.digit, .digit(let bits, let point)): out[i] = .digit(bits, point: point)
            case (.colon, .colon(let on)): out[i] = .colon(on)
            default:
                // Shapes disagree here: skip the text's cell and try again at the same slot.
                j -= 1
                continue
            }
            i -= 1; j -= 1
        }
        return out
    }

    /// Relative widths: a digit is 1, a colon 0.42 of a digit's width.
    static let colonWidth = 0.42
    /// The space between two cells, as a fraction of a digit's width.
    static let spacing = 0.18

    /// The x of each cell and the whole width for digits `digitWidth` wide.
    static func layout(_ cells: [Cell], digitWidth: Double) -> (xs: [Double], width: Double) {
        var xs: [Double] = []
        var x = 0.0
        for (k, c) in cells.enumerated() {
            if k > 0 { x += digitWidth * spacing }
            xs.append(x)
            switch c {
            case .digit: x += digitWidth
            case .colon: x += digitWidth * colonWidth
            }
        }
        return (xs, x)
    }

    /// One segment as a six-sided bar, in a cell `w` × `h` with strokes `t` thick: its points
    /// before the slant. Segments stop short of each other by a hairline, like real glass.
    static func segmentPoints(_ seg: UInt8, w: Double, h: Double, t: Double) -> [(Double, Double)] {
        let gap = t * 0.16, half = t / 2
        func horizontal(_ y: Double) -> [(Double, Double)] {
            let x0 = half + gap, x1 = w - half - gap
            return [(x0, y), (x0 + half, y - half), (x1 - half, y - half), (x1, y), (x1 - half, y + half), (x0 + half, y + half)]
        }
        func vertical(_ x: Double, _ y0: Double, _ y1: Double) -> [(Double, Double)] {
            let a = y0 + gap, b = y1 - gap
            return [(x, a), (x + half, a + half), (x + half, b - half), (x, b), (x - half, b - half), (x - half, a + half)]
        }
        let mid = h / 2
        switch seg {
        case a: return horizontal(half)
        case d: return horizontal(h - half)
        case g: return horizontal(mid)
        case f: return vertical(half, half, mid)
        case b: return vertical(w - half, half, mid)
        case e: return vertical(half, mid, h - half)
        case c: return vertical(w - half, mid, h - half)
        default: return []
        }
    }

    /// The italic lean of the digits (x moves right this much per point of height above the foot).
    static let slant = 0.09

    // MARK: 5 × 7 dot matrix (words: metre, key, the value being changed)

    /// Seven rows of five dots, top row first, leftmost dot in bit 4. Unknown characters are blank.
    static func dots(_ ch: Character) -> [UInt8] {
        switch ch {
        case "0": return [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E]
        case "1": return [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E]
        case "2": return [0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F]
        case "3": return [0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E]
        case "4": return [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02]
        case "5": return [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E]
        case "6": return [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E]
        case "7": return [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08]
        case "8": return [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E]
        case "9": return [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C]
        case "A": return [0x0E, 0x11, 0x11, 0x11, 0x1F, 0x11, 0x11]
        case "B": return [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E]
        case "C": return [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E]
        case "D": return [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C]
        case "E": return [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F]
        case "F": return [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10]
        case "G": return [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F]
        case "H": return [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]
        case "I": return [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E]
        case "J": return [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C]
        case "K": return [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11]
        case "L": return [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F]
        case "M": return [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11]
        case "N": return [0x11, 0x11, 0x19, 0x15, 0x13, 0x11, 0x11]
        case "O": return [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E]
        case "P": return [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10]
        case "Q": return [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D]
        case "R": return [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11]
        case "S": return [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E]
        case "T": return [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04]
        case "U": return [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E]
        case "V": return [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04]
        case "W": return [0x11, 0x11, 0x11, 0x15, 0x15, 0x15, 0x0A]
        case "X": return [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11]
        case "Y": return [0x11, 0x11, 0x11, 0x0A, 0x04, 0x04, 0x04]
        case "Z": return [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F]
        case "#": return [0x0A, 0x0A, 0x1F, 0x0A, 0x1F, 0x0A, 0x0A]
        case "/": return [0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x00]
        case "-", "−": return [0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00]
        case "+": return [0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00]
        case ".", "·": return [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C]
        case ",": return [0x00, 0x00, 0x00, 0x00, 0x0C, 0x04, 0x08]
        case ":": return [0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00]
        case "%": return [0x18, 0x19, 0x02, 0x04, 0x08, 0x13, 0x03]
        case "<", "‹": return [0x02, 0x04, 0x08, 0x10, 0x08, 0x04, 0x02]
        case ">", "›": return [0x08, 0x04, 0x02, 0x01, 0x02, 0x04, 0x08]
        case "(": return [0x02, 0x04, 0x08, 0x08, 0x08, 0x04, 0x02]
        case ")": return [0x08, 0x04, 0x02, 0x02, 0x02, 0x04, 0x08]
        case "=": return [0x00, 0x00, 0x1F, 0x00, 0x1F, 0x00, 0x00]
        case "°": return [0x0C, 0x12, 0x12, 0x0C, 0x00, 0x00, 0x00]
        case "∞": return [0x00, 0x00, 0x0A, 0x15, 0x0A, 0x00, 0x00]
        case "✕", "×": return [0x00, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x00]
        case "♭", "b": return [0x10, 0x10, 0x16, 0x19, 0x11, 0x11, 0x1E]
        default: return [0, 0, 0, 0, 0, 0, 0]
        }
    }

    /// Text as the dot matrix spells it: upper case (a flat "b" after a note letter stays a flat).
    static func matrixText(_ s: String) -> [Character] {
        var out: [Character] = []
        for ch in s {
            if ch == "b", let last = out.last, "ABCDEFG".contains(last) { out.append("♭"); continue }
            out.append(contentsOf: String(ch).uppercased())
        }
        return out
    }

    /// Columns a dot-matrix text takes (five per character, one blank between characters).
    static func matrixColumns(_ count: Int) -> Int { count <= 0 ? 0 : count * 6 - 1 }

    // MARK: Readouts

    /// The key on the LCD: root and a three-letter scale ("D MIN", "F# MAJ", "C DOR").
    static func keyText(rootName: String, scaleID: String, scaleName: String) -> String {
        let short: String
        switch scaleID {
        case "minor": short = "MIN"
        case "major": short = "MAJ"
        case "harmonic-minor": short = "HMN"
        case "melodic-minor": short = "MMN"
        case "major-pentatonic": short = "PMJ"
        case "minor-pentatonic": short = "PMN"
        case "phrygian-dominant": short = "PDM"
        case "hungarian-minor": short = "HUN"
        case "whole-tone": short = "WHL"
        default: short = String(scaleName.uppercased().filter { $0.isLetter }.prefix(3))
        }
        return "\(rootName) \(short)"
    }

    /// The tempo on the LCD, always one decimal ("120.0", "92.5").
    static func tempoText(_ bpm: Double) -> String {
        let t = bpm.isFinite ? min(max(bpm, 0), 999.9) : 0
        return String(format: "%.1f", (t * 10).rounded() / 10)
    }

    // MARK: Colours

    /// The LCD's segment colour per palette (dark glass in every tone): Studio Black ice blue,
    /// Graphite amber, Midnight Blue seafoam, Red a warm red.
    static func inkHex(_ paletteRaw: String) -> UInt32 {
        switch paletteRaw {
        case "graphite": return 0xFFB65C
        case "midnightBlue": return 0x7DF5DA
        case "red": return 0xFF5F52
        default: return 0x8CD9FF
        }
    }
}

// MARK: - Self-test (Tests/SelfTest.swift via ShellThemeSelfTest; tools/theme/check.sh on Linux)

enum AltBarFitSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        // The whole bar fits a 13-inch iPad in landscape, every key.
        for w in [1366.0, 1376] where !AltBarFit.plan(width: w, hud: false).hidden.isEmpty || AltBarFit.plan(width: w, hud: false).shown.count != 22 {
            f.append("Bar: every piece fits at \(Int(w)) pt")
        }
        // An 11-inch iPad in landscape keeps every key (only readouts, PAT / SONG and Back to
        // Arrangement may go; those two are in the ••• menu).
        if !Set(AltBarFit.plan(width: 1194, hud: false).hidden).isSubset(of: [.playMode, .backToArrangement]) {
            f.append("Bar: every key but PAT / SONG and Back to Arrangement fits at 1194 pt")
        }
        // Never wider than the window, from Slide Over up; Play and the position always stay; a
        // wider window never shows less; anything that went is in the ••• menu unless it is a readout.
        var last: AltBarPlan? = nil
        for w in stride(from: 320.0, through: 1700, by: 2) {
            for hud in [false, true] {
                let p = AltBarFit.plan(width: w, hud: hud)
                let used = AltBarFit.width(of: p.shown, compactPosition: p.compactPosition, overflow: p.overflow)
                if used > w { f.append("Bar: \(Int(used)) pt drawn in a \(Int(w)) pt window (hud \(hud))"); break }
                if !p.has(.play) || !p.has(.lcdPosition) { f.append("Bar: Play and the position stay at \(Int(w)) pt") }
                for i in AltBarItem.allCases where !p.has(i) && i.inMenu && (hud || !i.hudOnly) && !p.hidden.contains(i) {
                    f.append("Bar: \(i) left the bar at \(Int(w)) pt without a ••• entry")
                }
                if !hud {
                    if let l = last, !l.shown.isSubset(of: p.shown) { f.append("Bar: \(Int(w)) pt shows less than a narrower window") }
                    last = p
                }
            }
            if f.count > 8 { break }
        }
        // Precision Dark: a 13-inch iPad keeps every key (the telemetry readout gives way to PAT /
        // SONG and Back to Arrangement); a wider window (external display) shows the telemetry too.
        if !AltBarFit.plan(width: 1376, hud: true).hidden.isEmpty { f.append("Bar: Precision Dark keeps every key on a 13-inch iPad") }
        if !AltBarFit.plan(width: 1460, hud: true).has(.telemetry) { f.append("Bar: Precision Dark shows its telemetry in a 1460 pt window") }
        // LCD glyphs.
        if LCDGlyphs.fit("00:12", into: "8:88:88") != [.digit(0, point: false), .colon(false), .digit(0x3F, point: false), .digit(0x3F, point: false), .colon(true), .digit(0x06, point: false), .digit(0x5B, point: false)] {
            f.append("LCD: the song time sits right-aligned in its field")
        }
        if LCDGlyphs.fit("92.5", into: "888.8") != [.digit(0, point: false), .digit(0x6F, point: false), .digit(0x5B, point: true), .digit(0x6D, point: false)] {
            f.append("LCD: the tempo's decimal point is lit on the digit before it")
        }
        if LCDGlyphs.tempoText(120) != "120.0" || LCDGlyphs.tempoText(92.46) != "92.5" { f.append("LCD: the tempo always shows one decimal") }
        if LCDGlyphs.keyText(rootName: "D", scaleID: "minor", scaleName: "Natural Minor") != "D MIN"
            || LCDGlyphs.keyText(rootName: "F#", scaleID: "dorian", scaleName: "Dorian") != "F# DOR" { f.append("LCD: the key reads D MIN / F# DOR") }
        if LCDGlyphs.matrixText("Bb min") != ["B", "♭", " ", "M", "I", "N"] { f.append("LCD: a flat stays a flat in the dot matrix") }
        for ch in "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ#/-+.:%" where LCDGlyphs.dots(ch).allSatisfy({ $0 == 0 }) || LCDGlyphs.dots(ch).count != 7 {
            f.append("LCD: the dot matrix spells \(ch)")
        }
        for d in "0123456789" where LCDGlyphs.segments(d) == 0 { f.append("LCD: seven segments for \(d)") }
        // Every field fits its slot at the digit sizes the bar uses.
        func segWidth(_ t: String, _ h: Double) -> Double {
            LCDGlyphs.layout(LCDGlyphs.cells(t), digitWidth: h * 0.52).width + h * LCDGlyphs.slant
        }
        if segWidth("888:88:888", 23) > AltBarFit.width(.lcdPosition) || segWidth("888:88:888", 17) > AltBarFit.width(.lcdPosition, compactPosition: true) {
            f.append("LCD: the position fits its field")
        }
        if segWidth("8:88:88", 15) > AltBarFit.width(.lcdTime) { f.append("LCD: the song time fits its field") }
        if segWidth("888.8", 20) + 32 > AltBarFit.width(.lcdTempo) { f.append("LCD: ‹ tempo › fits its field") }
        if Double(LCDGlyphs.matrixColumns(6)) * 1.45 > AltBarFit.width(.lcdSigKey) { f.append("LCD: metre and key fit their field") }
        // Every palette has its own segment colour.
        if Set(["studioBlack", "graphite", "midnightBlue", "red"].map { LCDGlyphs.inkHex($0) }).count != 4 { f.append("LCD: each palette lights its own colour") }
        return f
    }
}
