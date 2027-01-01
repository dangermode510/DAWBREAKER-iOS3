// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Keyboard column (scale highlighting; plays the track)

struct KeyboardColumn: View {
    /// A two-finger trackpad / mouse scroll passing over never takes this drag (UI/ToolCursor.swift).
    @State private var pressGate = PressGate()
    @PaletteWatch() private var paletteWatch: ColorPalette
    let width: CGFloat
    let rowHeight: Double
    let scrollRows: Double
    let mask: UInt16
    let root: Int
    let height: CGFloat
    /// Two fingers are down (a scroll or zoom): the keys stop playing until every finger lifts.
    let twoFingers: Bool
    @EnvironmentObject var session: Session
    @State private var held: Int? = nil

    var body: some View {
        Canvas { ctx, size in
            let rows = Int(size.height / rowHeight) + 2
            let top = Int(scrollRows.rounded(.down))
            for i in 0..<rows {
                let pitch = top - i
                guard pitch >= 0 && pitch <= 127 else { continue }
                let y = CGFloat(i) * rowHeight + (scrollRows - Double(top)) * rowHeight
                let rect = CGRect(x: 0, y: y, width: size.width - 2, height: rowHeight - 1)
                let black = RollGeometry.isBlackKey(pitch)
                let inScale = MusicScale.inScale(pitch, mask: mask)
                let isRoot = pitch % 12 == root
                var fill: Color = black ? Hardware.capBlack : Hardware.ivory
                if inScale { fill = isRoot ? Hardware.capAmber : (black ? Color(red: 0.30, green: 0.26, blue: 0.14) : Color(red: 0.98, green: 0.90, blue: 0.70)) }
                if held == pitch { fill = Hardware.ledGreen }
                ctx.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(fill))
                // Every key carries its name (C3, C#3, D3 …), sized to fit its row at every zoom;
                // Cs stay bold so the octaves still read at a glance.
                let isC = pitch % 12 == 0
                let darkKey = black && held != pitch && !(inScale && isRoot)
                ctx.draw(Text(RollKeyLabel.text(pitch))
                            .font(.system(size: CGFloat(RollKeyLabel.fontSize(rowHeight: rowHeight)), weight: isC ? .bold : .medium, design: .monospaced))
                            .foregroundColor(darkKey ? .white.opacity(isC ? 0.9 : 0.7) : .black.opacity(isC ? 0.75 : 0.55)),
                         at: CGPoint(x: size.width - 2 - CGFloat(RollKeyLabel.inset), y: y + CGFloat((rowHeight - 1) / 2)), anchor: .trailing)
            }
        }
        .frame(width: width, height: height)
        .background(Hardware.rail)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                guard pressGate.admit(g.startLocation) else { return }
                guard !twoFingers, !PressDown.rollWasMultiTouch, PressDown.isDown else { return }
                let pitch = RollGeometry.pitch(forY: Double(g.location.y), scrollRows: scrollRows, rowHeight: rowHeight)
                guard pitch >= 0 && pitch <= 127 else { return }
                if held != pitch { if let h = held { session.liveNoteOff(h) }; held = pitch; session.liveNoteOn(pitch) }
            }
            .onEnded { pressStep in guard pressGate.end(pressStep.startLocation) else { return }; if let h = held { session.liveNoteOff(h) }; held = nil })
        // A second finger turns the touch into a scroll: the key the first finger was playing stops.
        .onChange(of: twoFingers) { on in
            if on { pressGate.reset(); if let h = held { session.liveNoteOff(h); held = nil } }
        }
        .onDisappear { pressGate.reset(); if let h = held { session.liveNoteOff(h); held = nil } }
    }
}

// MARK: - Hearing a move (notes dragged to a new pitch play again there)

/// The notes a piano-roll move is sounding. Each new pitch stops what is playing and starts the
/// moved notes (one note, several, a chord) at their new pitches, each at its own velocity; the
/// finger lifting stops them. Out-of-range pitches are skipped, a pitch is played once (at the
/// louder velocity) even if two moved notes land on it, and at most `limit` notes sound at a time. Checked by the self-test.
final class NoteAudition {
    static let limit = 16
    /// Pitches sounding now.
    private(set) var held: [Int] = []

    func play(_ notes: [(pitch: Int, velocity: Int)], on: (Int, Int) -> Void, off: (Int) -> Void) {
        stop(off)
        // One voice per pitch (the loudest of the notes on it), lowest first.
        var loudest: [Int: Int] = [:]
        for n in notes where (0...127).contains(n.pitch) { loudest[n.pitch] = max(loudest[n.pitch] ?? 0, n.velocity) }
        for p in loudest.keys.sorted().prefix(Self.limit) {
            held.append(p)
            on(p, max(1, min(127, loudest[p] ?? 100)))
        }
    }

    func stop(_ off: (Int) -> Void) {
        for p in held { off(p) }
        held.removeAll()
    }
}

// MARK: - Hearing a drag-select (each note plays as the box reaches it)

/// The notes a drag-select box has reached. Each step gets the notes now inside the box: the
/// ones that just came in play at once (lowest first, one voice per pitch at the louder
/// velocity, at most `NoteAudition.limit` per step); a note that leaves the box and comes back
/// plays again. A pitch that is still ringing from earlier stops first, so it is heard again.
/// Each note rings for a short time: the caller stops it with `release(_:token:off:)` after
/// that, and the release only stops the pitch if nothing played it again since. Checked by
/// tools/rollselect/check.sh.
final class SelectAudition {
    /// Notes inside the box at the last step.
    private(set) var inside: Set<UUID> = []
    /// Pitches ringing now, each with the token of the step that last played it.
    private(set) var ringing: [Int: Int] = [:]
    private var token = 0

    /// The box moved: `hits` is every note inside it now. Returns the pitches played this step
    /// and the token to release them with.
    @discardableResult
    func step(_ hits: [(id: UUID, pitch: Int, velocity: Int)], on: (Int, Int) -> Void, off: (Int) -> Void) -> (pitches: [Int], token: Int) {
        var now = Set<UUID>()
        now.reserveCapacity(hits.count)
        var loudest: [Int: Int] = [:]
        for h in hits {
            now.insert(h.id)
            guard !inside.contains(h.id), (0...127).contains(h.pitch) else { continue }
            loudest[h.pitch] = max(loudest[h.pitch] ?? 0, h.velocity)
        }
        inside = now
        guard !loudest.isEmpty else { return ([], token) }
        token &+= 1
        let played = Array(loudest.keys.sorted().prefix(NoteAudition.limit))
        for p in played {
            if ringing[p] != nil { off(p) }
            ringing[p] = token
            on(p, max(1, min(127, loudest[p] ?? 100)))
        }
        return (played, token)
    }

    /// Stops `pitches` played at `token`, unless a later step played that pitch again.
    func release(_ pitches: [Int], token: Int, off: (Int) -> Void) {
        for p in pitches where ringing[p] == token {
            ringing[p] = nil
            off(p)
        }
    }

    /// The box is gone (a two-finger take-back, the window closing): every ringing note stops.
    func stop(_ off: (Int) -> Void) {
        for p in ringing.keys.sorted() { off(p) }
        ringing.removeAll()
        inside.removeAll()
    }

    /// A new box: nothing is inside yet (notes still ringing from the last box ring out).
    func begin() { inside.removeAll() }
}

// MARK: - Rows ↔ pitches (shared by the grid and the keyboard column; checked by the self-test)

/// The note name on each piano-roll key (Editors/RollKeyboard.swift › KeyboardColumn). Pure, so
/// tools/rollkeys/check.sh can prove every name fits its key at every row height the roll zooms to.
enum RollKeyLabel {
    /// The roll's row height range (PianoRollView's vertical zoom).
    static let rowHeights: ClosedRange<Double> = 6...40
    /// Largest size, and the gap from the key's right edge (points).
    static let maxFont = 10.0, inset = 3.0
    /// Line height of the font relative to its size, and a monospaced glyph's width.
    static let lineFactor = 1.15, glyphWidth = 0.6

    /// "C3", "C#3" … "G9" (MIDI 60 = C4, `NoteName`).
    static func text(_ pitch: Int) -> String { NoteName.of(pitch) }

    /// The font size that fits the row (row height less its 1 pt gap) with room to spare.
    static func fontSize(rowHeight: Double) -> Double { min(maxFont, max(1, rowHeight - 1) / lineFactor) }

    /// The label's width at `rowHeight` (monospaced: every glyph the same).
    static func width(_ pitch: Int, rowHeight: Double) -> Double {
        Double(text(pitch).count) * glyphWidth * fontSize(rowHeight: rowHeight)
    }
}

enum RollGeometry {
    /// What a tap (no drag) on a note does. Pencil: the tap takes the note away again (draw a
    /// note with one tap, remove it with the next). Pointer: selects it and plays it, however
    /// often it is tapped (the Pointer never deletes). Only the Pointer plays a tapped note.
    enum NoteTap: Equatable { case select(audition: Bool), delete }
    static func noteTap(tool: EditTool) -> NoteTap {
        tool == .pencil ? .delete : .select(audition: tool == .pointer)
    }

    /// C♯, D♯, F♯, G♯ and A♯ (a bit per pitch class: no array is made per row drawn).
    @inline(__always) static func isBlackKey(_ pitch: Int) -> Bool { (0b0101_0100_1010 >> (((pitch % 12) + 12) % 12)) & 1 == 1 }

    /// Vertical scroll limits: the top row can go up to the highest MIDI note (127) and down
    /// until the lowest note (0) sits on the bottom row — the whole range, nothing past it.
    static func clampedScrollRows(_ rows: Double, visibleRows: Double) -> Double {
        let lowest = min(127, max(0, visibleRows - 1))
        return min(127, max(lowest, rows))
    }
    /// Scissors: the cut lands on the NEAREST snap line (with Cell, the start of the cell
    /// touched), or exactly under the finger when the snap is off (its step is one tick).
    static func scissorsBeat(_ beat: Double, step: Double, cell: Bool = false) -> Double {
        guard step > 0 else { return beat }
        let n = cell ? (beat / step + 1e-9).rounded(.down) : (beat / step).rounded()
        return max(0, n * step)
    }
    /// Top of pitch `p`'s row, measured down from the top of the rows (below the ruler).
    static func rowTop(_ p: Int, scrollRows: Double, rowHeight: Double) -> Double { (scrollRows - Double(p)) * rowHeight }
    /// The pitch whose row contains `y` (same measure). Row p spans [rowTop(p), rowTop(p) + rowHeight).
    /// (It used to round down, which landed every touch one row low: grabbing a note missed it
    /// and started a selection box, and a tap added its note a row below the finger.)
    static func pitch(forY y: Double, scrollRows: Double, rowHeight: Double) -> Int {
        Int((scrollRows - y / rowHeight).rounded(.up))
    }
    /// The trim area inside each end of a note: 16 pt (a fingertip, 2026-11-12; was 10 pt and
    /// too thin to hit with a finger), or a third of a short note, so the middle third of every
    /// note still moves it. Drawn as a faint band inside the note (`showsTrimBands`).
    static let trimZoneMax = 16.0
    static func trimZone(width: Double) -> Double { min(trimZoneMax, max(0, width) / 3) }

    /// Which part of a note a press or the pointer is over: its start trim area, its end trim
    /// area or the body (move). `headX` / `tailX` are the note's drawn ends, `x` the press, all in
    /// the grid's points. Each area is at most a third of the note, so even a tiny note trims
    /// from both ends and keeps a middle to move it by.
    enum NoteGrab: Equatable { case head, tail, body }
    static func noteGrab(x: Double, headX: Double, tailX: Double) -> NoteGrab {
        let zone = trimZone(width: tailX - headX)
        if x > tailX - zone { return .tail }
        if x < headX + zone { return .head }
        return .body
    }
    /// A note this wide (points) or wider shows its trim bands; narrower ones are all trim area
    /// and edge, so a band would only cover the note's colour.
    static let trimBandMinWidth = 18.0
    static func showsTrimBands(width: Double) -> Bool { width >= trimBandMinWidth }

    /// Just outside a note's ends (points) still trims it, when no other note is there: a
    /// trackpad pointer resting on the end line of a short note grabs the end, not empty grid
    /// (which would start a drag-select).
    static let outsideGrab = 5.0
    static func edgeGrab(x: Double, headX: Double, tailX: Double) -> NoteGrab? {
        if x >= tailX && x <= tailX + outsideGrab { return .tail }
        if x < headX && x >= headX - outsideGrab { return .head }
        return nil
    }

    /// The group length edit: every selected note gets longer or shorter by the same amount
    /// as the note being dragged (`delta` beats). A note already shorter than `minLength` is
    /// never lengthened by a shrink; no note goes below that floor otherwise.
    static func groupLength(_ length: Double, delta: Double, minLength: Double) -> Double {
        max(min(length, minLength), length + delta)
    }
    /// The group start trim: every selected note's start moves by the same `delta` beats with
    /// its end kept where it was; a start never passes `minLength` before the end or goes below 0.
    static func groupStart(start: Double, length: Double, delta: Double, minLength: Double) -> (start: Double, length: Double) {
        let end = start + length
        let floor = min(length, minLength)
        let s = max(0, min(start + delta, end - floor))
        return (s, end - s)
    }
    /// The group velocity edit: every note keeps its distance from the others; each moves by
    /// `delta` from where it was when the edit started, held inside 1…127.
    static func offsetVelocity(_ v: Int, by delta: Int) -> Int { max(1, min(127, v + delta)) }
}

extension RollNotePart {
    /// The rule's name for the grid's note part (Model/CursorRules.swift).
    init(_ g: RollGeometry.NoteGrab) {
        switch g {
        case .head: self = .head
        case .tail: self = .tail
        case .body: self = .body
        }
    }
}
