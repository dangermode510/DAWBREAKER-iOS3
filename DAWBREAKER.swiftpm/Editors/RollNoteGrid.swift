// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - The grid of notes

struct NoteGrid: View {
    @PaletteWatch() private var paletteWatch: ColorPalette
    @AppStorage(MIDIPreviewColors.pianoRollKey) private var pitchColors = true
    let track: Track
    let region: Region
    let scrollBeats: Double
    let scrollRows: Double
    /// The roll's zoom (Session.rollZoom), handed in so a pinch redraws the grid.
    let ppb: Double
    let rowH: Double
    let velocity: Int
    let snapStep: Double
    let lineStep: Double
    let rulerHeight: CGFloat
    let size: CGSize
    /// Two or more fingers are down: a scroll or zoom. Whatever the first finger started (a move,
    /// a trim, a new Pencil note, a cut, a box) is taken back, and nothing else edits until every
    /// finger has lifted.
    let twoFingers: Bool
    /// Scrolls the roll by (dx, dy) points (x right / y down): a drag-select at an edge
    /// (UI/EdgeScroller.swift).
    let edgeScroll: (Double, Double) -> Void
    @EnvironmentObject var session: Session
    @Environment(\.gestureShieldLayer) private var shieldLayer
    @EnvironmentObject var clock: DisplayClock

    private enum Drag { case none, move(ids: [UUID], originals: [UUID: MidiNote]), resize(grab: UUID, originals: [UUID: MidiNote]),
                       trimStart(grab: UUID, originals: [UUID: MidiNote]), lasso(beat: Double, row: Double), marquee(beat: Double), stamp, paint, erase(UUID?), cut(Set<UUID>, Double), done }
    @State private var drag: Drag = .none
    /// Where the finger is during a drag-select box or Marquee (grid points, past the edges too).
    /// Its start is kept in song terms (beat, row), so the roll can scroll under the finger at an
    /// edge and the box keeps growing.
    @State private var selectFinger: CGPoint? = nil
    /// Stamp Chord: where the chord would go (root row, song beat on the snap), shown as outlines
    /// under the finger while it is down or under the pointer while it hovers; nil = nothing shown.
    @State private var stampAt: (root: Int, beat: Double)? = nil
    /// The note a Pencil or pointer tap would draw. Updated only when its snapped cell changes;
    /// moving within a cell does not invalidate the grid.
    private struct HoverNote: Equatable {
        let inputPitch: Int
        let pitch: Int
        let beat: Double
        let length: Double
    }
    @State private var hoverNote: HoverNote? = nil
    /// The latest hover location; the note preview redraws only when its snapped cell changes.
    /// ⌘ going down or up shows or hides the Stamp outline before the pointer moves again.
    @State private var hoverSpot = PointerSpot()
    // Cache the harmony, not its pixels: scrolling/zooming only repositions labels.
    @State private var harmonyCache = SelectionHarmonyCache()
    @State private var stampStartedWithCommand = false
    /// Paint: the stroke (one note per snap step the finger passes), the notes it painted by
    /// step, the region's notes before it began, and where the finger was last (song beat, pitch).
    @State private var paintStroke: PaintStroke.NotePainter? = nil
    @State private var paintNotes: [Int: UUID] = [:]
    @State private var paintBefore: [MidiNote] = []
    @State private var paintLast: (beat: Double, pitch: Int) = (0, 0)

    private var step: Double { snapStep }
    /// Grid lines follow the roll's own snap (triplets too); Smart, None, or a snap too fine to
    /// draw at this zoom keep the zoom's line (Model/Snap.swift, SnapGrid).
    private var drawStep: Double {
        SnapGrid.drawStep(snapBeats: snapStep, lineBeats: lineStep, pointsPerBeat: ppb, beatsPerBar: beatsPerBar)
    }
    /// The snap step, or with no snap one grid line: Paint's step and note length.
    private var newNoteLength: Double { session.rollSnapValue == .none ? lineStep : snapStep }
    /// The Pencil's new note at `start` (content beats): the last note's length (Model/NoteVelocity.swift).
    private func drawnLength(at start: Double, pitch: Int) -> Double {
        NewNoteLength.length(remembered: session.lastNoteLength, grid: newNoteLength, start: start, pitch: pitch,
                             notes: region.notes, contentEnd: region.offsetBeats + region.lengthBeats)
    }
    /// The next Pencil note copies this one's length (a note drawn, trimmed or tapped).
    private func rememberLength(_ id: UUID) {
        if let n = session.rollRegion(region.id, trackID: track.id)?.notes.first(where: { $0.id == id }) { session.lastNoteLength = n.lengthBeats }
    }
    private var beatsPerBar: Double { session.beatsPerBar }

    /// The clips on show: every picked clip when several are edited at once (Model/RollJoin.swift),
    /// else just the region.
    private var clips: [Region] {
        region.id == RollJoin.id ? (session.rollJoinMembers(track.id) ?? [region]) : [region]
    }
    /// Song beat `b` is inside a clip on show (never in a gap between picked clips).
    private func inClip(_ b: Double) -> Bool {
        clips.contains { b >= $0.startBeats && b < $0.endBeats }
    }

    private func x(forBeat b: Double) -> CGFloat { CGFloat((b - scrollBeats) * ppb) }
    private func beat(forX x: CGFloat) -> Double { scrollBeats + Double(x) / ppb }
    private func y(forPitch p: Int) -> CGFloat { CGFloat((scrollRows - Double(p)) * rowH) + rulerHeight }
    private func pitch(forY y: CGFloat) -> Int { RollGeometry.pitch(forY: Double(y - rulerHeight), scrollRows: scrollRows, rowHeight: rowH) }
    private func snap(_ b: Double) -> Double { (b / step).rounded(.down) * step }
    /// Rows as a continuous position (pitch p's row top is p), for a box kept while the roll scrolls.
    private func row(forY y: CGFloat) -> Double { scrollRows - Double(y - rulerHeight) / rowH }
    private func y(forRow r: Double) -> CGFloat { CGFloat((scrollRows - r) * rowH) + rulerHeight }

    /// The drag-select box on screen: from where it began (song terms, at the current scroll) to the finger.
    private var lassoRect: CGRect? {
        guard case let .lasso(b, r) = drag, let f = selectFinger else { return nil }
        let o = CGPoint(x: x(forBeat: b), y: y(forRow: r))
        return CGRect(x: min(o.x, f.x), y: min(o.y, f.y), width: abs(f.x - o.x), height: abs(f.y - o.y))
    }

    /// The Marquee from where it began to the finger: every note overlapping it is selected.
    private func marqueeStep() {
        guard mayEdit, case let .marquee(origin) = drag, let f = selectFinger else { return }
        let at = beat(forX: f.x)
        let m = MarqueeRange(tracks: [], start: max(0, snap(min(origin, at))), end: snap(max(origin, at)) + step)
        session.rollMarquee = m
        let hit = Set(region.notes.filter { n in
            let s = region.startBeats + n.startBeats - region.offsetBeats
            return s < m.end && s + n.lengthBeats > m.start
        }.map(\.id))
        // Only a real change publishes (the whole app watches the session).
        if hit != session.selectedNoteIDs { session.selectedNoteIDs = hit }
    }

    /// The notes a drag-select box on screen touches.
    private func lassoHits(_ l: CGRect) -> [MidiNote] {
        region.notes.filter { n in
            let s = region.startBeats + n.startBeats - region.offsetBeats
            return CGRect(x: x(forBeat: s), y: y(forPitch: n.pitch), width: CGFloat(n.lengthBeats * ppb), height: CGFloat(rowH)).intersects(l)
        }
    }

    /// The drag-select box grew, shrank or the roll scrolled under it: every note it touches is
    /// selected now (not only when the finger lifts), and with the Pointer each note plays the
    /// moment the box reaches it (a note that leaves the box and comes back plays again).
    private func lassoStep() {
        guard mayEdit, let l = lassoRect else { return }
        let hits = lassoHits(l)
        let picked = Set(hits.map(\.id))
        let selection = shiftAtStart ? selectionAtStart.union(picked) : picked
        // Only a real change publishes (the whole app watches the session).
        if selection != session.selectedNoteIDs { session.selectedNoteIDs = selection }
        guard RollGeometry.noteTap(tool: session.activeTool(.pianoRoll)) == .select(audition: true) else { return }
        let trackID = track.id, s = session, heard = selectAudition
        let played = heard.step(hits.map { (id: $0.id, pitch: $0.pitch, velocity: $0.velocity) },
                                on: { s.auditionNoteOn($0, velocity: $1, trackID: trackID) },
                                off: { s.auditionNoteOff($0, trackID: trackID) })
        guard !played.pitches.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + NoteVelocity.auditionSeconds) { [weak s] in
            heard.release(played.pitches, token: played.token) { s?.auditionNoteOff($0, trackID: trackID) }
        }
    }

    /// Every note a drag-select box is sounding stops.
    private func stopSelectAudition() { selectAudition.stop { session.auditionNoteOff($0, trackID: track.id) } }

    /// A drag-select step: the finger at `p`. At an edge it is heading towards, the roll scrolls
    /// that way (the Marquee only sideways: it spans every pitch).
    private func followSelect(_ p: CGPoint) {
        selectFinger = p
        let heading: CGSize
        switch drag {
        case let .lasso(b, r): heading = CGSize(width: p.x - x(forBeat: b), height: p.y - y(forRow: r))
        case let .marquee(b): heading = CGSize(width: p.x - x(forBeat: b), height: 0)
        default: return
        }
        let scroll = edgeScroll
        EdgeScroller.shared.follow(finger: p, heading: heading,
                                   view: CGRect(x: 0, y: rulerHeight, width: size.width, height: max(0, size.height - rulerHeight)),
                                   scroll: scroll)
    }

    /// Stamp Chord: the root row and snapped song beat under a point, or nil outside the region.
    private func stampSpot(_ pt: CGPoint) -> (root: Int, beat: Double)? {
        guard pt.y >= rulerHeight else { return nil }
        let b = snap(beat(forX: pt.x))
        let p = pitch(forY: pt.y)
        guard (0...127).contains(p), inClip(b) else { return nil }
        return (p, b)
    }

    private func notePreview(at pt: CGPoint, tool: EditTool) -> HoverNote? {
        guard tool == .pencil, !twoFingers, pt.x >= 0, pt.x < size.width,
              pt.y >= rulerHeight, pt.y < size.height else { return nil }
        let beat = snap(beat(forX: pt.x))
        let row = pitch(forY: pt.y)
        guard (0...127).contains(row), inClip(beat) else { return nil }
        let start = beat - region.startBeats + region.offsetBeats
        let firstLength = drawnLength(at: start, pitch: row)
        let pitch = session.scaleLockPitch(row, startBeats: start, lengthBeats: firstLength,
                                           regionID: region.id, trackID: track.id)
        return HoverNote(inputPitch: row, pitch: pitch, beat: beat, length: drawnLength(at: start, pitch: pitch))
    }

    private func refreshHoverNote(at point: CGPoint?, tool: EditTool) {
        let next = point.flatMap { notePreview(at: $0, tool: tool) }
        if next != hoverNote { hoverNote = next }
    }

    private func followHoverNote(at point: CGPoint?, tool: EditTool) {
        if tool == .pencil, let point, let current = hoverNote,
           point.x >= 0, point.x < size.width, point.y >= rulerHeight, point.y < size.height,
           current.beat == snap(beat(forX: point.x)), current.inputPitch == pitch(forY: point.y) {
            return
        }
        refreshHoverNote(at: point, tool: tool)
    }

    /// The notes Stamp Chord puts down at `spot`. Scale Lock: a fixed chord's out-of-key notes are
    /// fitted into the scale (Fit to Scale's rules, so a chord tone never lands on another one)
    /// like every other note. The outline shown before the lift is these same notes.
    private func stampNotes(_ spot: (root: Int, beat: Double)) -> [MidiNote] {
        let raw = session.stampChord.notes(root: spot.root, start: spot.beat - region.startBeats + region.offsetBeats,
                                           length: session.stampLength(snap: newNoteLength), velocity: velocity,
                                           key: session.project.key, voicing: session.stampVoicing)
        return ScaleFit.fit(raw, targets: Set(raw.map(\.id)), mask: session.scaleLockMask(for: track.id)).notes
    }

    /// Puts the picked chord down: one undo step, the chord heard (only while stopped). Nothing
    /// is left selected (RollPlacement): a mouse wheel turned next scrolls, it never re-lengthens
    /// the chord just placed or brings back an earlier selection.
    private func placeStamp(_ spot: (root: Int, beat: Double)) {
        let notes = stampNotes(spot)
        guard !notes.isEmpty else { session.endGesture(label: "Stamp Chord"); return }
        session.updateNotes(regionID: region.id, trackID: track.id, commit: true) { $0.append(contentsOf: notes) }
        session.selectedNoteIDs = RollPlacement.selectionAfterPlacing
        session.auditionAdded(notes.map { (pitch: $0.pitch, velocity: velocity) }, trackID: track.id, seconds: 0.35)
    }

    /// Paint: every snap step from where the finger was to `pt` gets a note at the pitch under
    /// the finger (Scale Lock fits it to the scale), one per step, never on top of a note that was
    /// there before; going up or down inside a step moves that step's painted note. Live (not
    /// yet an undo step); the stroke is one undo step when the finger lifts.
    private func paintTo(_ pt: CGPoint) {
        guard var painter = paintStroke else { return }
        let b = beat(forX: pt.x), p = pitch(forY: pt.y)
        let cells = PaintStroke.cells(fromBeat: paintLast.beat, pitch: paintLast.pitch, toBeat: b, pitch: p, step: painter.step)
        paintLast = (b, p)
        let offset = region.startBeats - region.offsetBeats          // content → song beats
        let before = paintBefore
        var adds: [MidiNote] = []
        var repitch: [UUID: Int] = [:]
        for var c in cells where (0...127).contains(c.pitch) && inClip(c.beat) {
            c.pitch = session.scaleLockPitch(c.pitch, startBeats: c.beat - offset, lengthBeats: painter.length,
                                             regionID: region.id, trackID: track.id)
            let action = painter.paint(c) { pitch, s, e in
                before.contains { $0.pitch == pitch && $0.startBeats + offset < e - 1e-9 && $0.endBeats + offset > s + 1e-9 }
            }
            switch action {
            case .none: break
            case let .add(col, at, pitch):
                let n = MidiNote(pitch: pitch, startBeats: at - offset, lengthBeats: painter.length, velocity: velocity)
                paintNotes[col] = n.id
                adds.append(n)
            case let .repitch(col, pitch):
                if let id = paintNotes[col] { repitch[id] = pitch }
            }
        }
        paintStroke = painter
        guard !adds.isEmpty || !repitch.isEmpty else { return }
        session.updateNotes(regionID: region.id, trackID: track.id, commit: false) { notes in
            for i in notes.indices { if let np = repitch[notes[i].id] { notes[i].pitch = np } }
            notes.append(contentsOf: adds)
        }
        session.selectedNoteIDs = Set(paintNotes.values)
        if let heard = adds.last?.pitch ?? repitch.values.first {
            session.auditionAdded([(pitch: heard, velocity: velocity)], trackID: track.id, seconds: 0.12)
        }
    }

    /// A tap on a note (RollGeometry.noteTap): the Pencil removes it; the Pointer selects and
    /// plays it (it never deletes, however often it is tapped). Ends the gesture.
    private func tapNote(_ id: UUID) {
        guard let n = region.notes.first(where: { $0.id == id }) else { session.endGesture(label: "Select"); return }
        session.selectedNoteIDs = [n.id]
        switch RollGeometry.noteTap(tool: session.activeTool(.pianoRoll)) {
        case .delete:
            session.endGesture(label: "Select")
            session.deleteSelectedNotes(trackID: track.id)
        case let .select(audition):
            session.lastNoteLength = n.lengthBeats
            if audition { session.auditionBriefly([(pitch: n.pitch, velocity: n.velocity)], trackID: track.id, seconds: NoteVelocity.auditionSeconds) }
            session.endGesture(label: "Select")
        }
    }

    private func endPaint() { paintStroke = nil; paintNotes = [:]; paintBefore = [] }

    /// Ghost notes: other regions on this track and the other MIDI tracks picked in the Ghost
    /// key's menu, in song beats, only those on screen (Model/GhostNotes.swift).
    private func ghosts(from: Double, to: Double) -> [GhostNote] {
        guard session.ghostNotesOn else { return [] }
        return GhostNotes.notes(in: session.project, editing: Set(clips.map(\.id)), window: from...max(from, to))
    }

    // Redraws on drag steps too (Model/GestureBox.swift).
    var body: some View { Watching(session.gesture) { gestureBody } }

    @ViewBuilder private var gestureBody: some View {
        // Capture the current note values for this Canvas, including uncommitted joined edits.
        let region = session.rollRegion(self.region.id, trackID: track.id) ?? self.region
        // Scale highlighting follows Scale Lock (2026-11-04): lit rows only while it is on.
        let mask = session.project.key.highlightMask
        let root = session.project.key.root
        ZStack(alignment: .topLeading) {
            if paletteWatch.crayon { CrayonPlate(shape: Rectangle(), fill: paletteWatch.canvas, rim: false, strong: paletteWatch.strongEdges) }
            Canvas { ctx, sz in
                // Rows: in-scale rows lighter, root a touch warmer, black keys darker.
                let top = Int(scrollRows.rounded(.down))
                let rows = Int((sz.height - rulerHeight) / rowH) + 2
                for i in 0..<rows {
                    let p = top - i
                    guard p >= 0 && p <= 127 else { continue }
                    let yy = y(forPitch: p)
                    let inScale = MusicScale.inScale(p, mask: mask)
                    let black = RollGeometry.isBlackKey(p)
                    var c = black ? Hardware.wash(0.02) : Hardware.wash(0.05)
                    if inScale { c = p % 12 == root ? Hardware.capAmber.opacity(0.10) : Hardware.wash(0.09) }
                    ctx.fill(Path(CGRect(x: 0, y: yy, width: sz.width, height: CGFloat(rowH) - 0.5)), with: .color(c))
                }
                // Region bounds shaded; outside is dim (with several clips, the gaps between them too).
                var lit: CGFloat = 0
                for c in clips.sorted(by: { $0.startBeats < $1.startBeats }) {
                    let rx0 = x(forBeat: c.startBeats), rx1 = x(forBeat: c.endBeats)
                    if rx0 > lit { ctx.fill(Path(CGRect(x: lit, y: rulerHeight, width: rx0 - lit, height: sz.height)), with: .color(.black.opacity(0.35))) }
                    lit = max(lit, rx1)
                }
                if lit < sz.width { ctx.fill(Path(CGRect(x: lit, y: rulerHeight, width: sz.width - lit, height: sz.height)), with: .color(.black.opacity(0.35))) }
                // Grid lines + ruler.
                ctx.fill(Path(CGRect(x: 0, y: 0, width: sz.width, height: rulerHeight)), with: .color(Hardware.rail))
                // Each line is a whole multiple of the step (never summed up), so triplet
                // lines stay exactly on their beats however far the roll scrolls.
                let gridStep = drawStep
                var line = Int((scrollBeats / gridStep).rounded(.down))
                let endBeat = scrollBeats + Double(sz.width) / ppb
                // Bar numbers step 1, 2, 4, 8… as you zoom out, like the Tracks area's ruler.
                let labelStep = RulerBars.step(pointsPerBar: ppb * beatsPerBar)
                while Double(line) * gridStep <= endBeat {
                    let b = Double(line) * gridStep
                    let xx = x(forBeat: b)
                    let isBar = abs(b - (b / beatsPerBar).rounded() * beatsPerBar) < 1e-4
                    let isBeat = abs(b - b.rounded()) < 1e-4
                    let col: Color = isBar ? Hardware.textSecondary.opacity(0.9) : (isBeat ? Hardware.textSecondary.opacity(0.45) : Hardware.textSecondary.opacity(0.18))
                    ctx.fill(Path(CGRect(x: xx, y: isBar ? 0 : rulerHeight, width: isBar ? 1.2 : 0.6, height: sz.height)), with: .color(col))
                    if isBar, Int((b / beatsPerBar).rounded()) % labelStep == 0 {
                        ctx.draw(Text("\(Int((b / beatsPerBar).rounded()) + 1)").font(.system(size: 9, weight: .semibold, design: .monospaced)).foregroundColor(Hardware.textPrimary),
                                 at: CGPoint(x: xx + 10, y: rulerHeight / 2))
                    }
                    line += 1
                }
                // Ghost notes, each in its track's colour (translucent fill, faint edge).
                for g in ghosts(from: scrollBeats, to: endBeat) {
                    let ghostWidth: CGFloat = max(CGFloat(2), CGFloat((g.end - g.start) * ppb) - 1)
                    let r = CGRect(x: x(forBeat: g.start), y: y(forPitch: g.pitch) + 1, width: ghostWidth, height: CGFloat(rowH) - 2)
                    let tint = g.color.color
                    let shape = Path(roundedRect: r, cornerRadius: 2)
                    ctx.fill(shape, with: .color(tint.opacity(0.26)))
                    ctx.stroke(shape, with: .color(tint.opacity(0.55)), lineWidth: 0.8)
                }
                // This region's notes (only those on screen are drawn: a long region scrolls and
                // zooms at the cost of what is in view, not of every note in it).
                let selected = session.selectedNoteIDs
                var trimBands = Path()
                var selEdges = Path()
                var selectedNotes: [MidiNote] = []
                var selectedRects: [UUID: CGRect] = [:]
                // Region Quantize on: where each moved note plays, as an outline (the notes stay
                // where they were recorded; Apply Quantize to Notes writes the outlines in).
                // Each picked clip has its own Quantize, so each draws its own outlines.
                for clip in clips where clip.params.quantizes {
                    var outlines = Path()
                    let stored = Dictionary(clip.notes.map { ($0.id, $0.startBeats) }, uniquingKeysWith: { a, _ in a })
                    for n in clip.playbackNotes {
                        guard let was = stored[n.id], abs(was - n.startBeats) > 1e-6 else { continue }
                        let s = clip.startBeats + n.startBeats - clip.offsetBeats
                        let r = CGRect(x: x(forBeat: s), y: y(forPitch: n.pitch - clip.params.transpose) + 1, width: max(CGFloat(3), CGFloat(n.lengthBeats * ppb) - 1), height: CGFloat(rowH) - 2)
                        guard r.maxX >= 0, r.minX <= sz.width, r.maxY >= rulerHeight, r.minY <= sz.height else { continue }
                        outlines.addRoundedRect(in: r, cornerSize: CGSize(width: 2, height: 2))
                    }
                    ctx.stroke(outlines, with: .color(Hardware.accent.opacity(0.85)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                }
                for n in region.notes {
                    let sel = selected.contains(n.id)
                    if sel { selectedNotes.append(n) }
                    let s = region.startBeats + n.startBeats - region.offsetBeats
                    let r = CGRect(x: x(forBeat: s), y: y(forPitch: n.pitch) + 1, width: max(CGFloat(3), CGFloat(n.lengthBeats * ppb) - 1), height: CGFloat(rowH) - 2)
                    guard r.maxX >= 0, r.minX <= sz.width, r.maxY >= rulerHeight, r.minY <= sz.height else { continue }
                    // Coloured by velocity, soft = purple/blue … hard = red (Model/VelocityColours.swift);
                    // read from the note each draw, so every velocity edit shows at once. Selected:
                    // the same colour lighter, with an edge in the text colour (white on dark tones, dark on light).
                    // A muted note (Ctrl-M) is the same colour, faint, with a dashed edge: it stays
                    // where it is, and is plainly not playing.
                    if sel { selectedRects[n.id] = r }
                    // Hue encodes fundamental pitch, brightness retains velocity; selection
                    // still uses its existing high-contrast outline and note labels.
                    let fill = pitchColors
                        ? MIDIPreviewColors.palette[MIDIPreviewBands.band(n.pitch)].opacity(sel ? 1 : 0.45 + 0.55 * Double(n.velocity) / 127)
                        : (sel ? VelocityPaint.selected(n.velocity) : VelocityPaint.note(n.velocity))
                    let shape = Path(roundedRect: r, cornerRadius: 2)
                    ctx.fill(shape, with: .color(n.isMuted ? fill.opacity(sel ? 0.42 : 0.24) : fill))
                    if n.isMuted && !sel {
                        ctx.stroke(shape, with: .color(fill.opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
                    }
                    // The trim areas: a faint band inside each end, drawn as part of the note
                    // (its own colour, never past its edge), collected into one path below.
                    if RollGeometry.showsTrimBands(width: Double(r.width)) {
                        let z = CGFloat(RollGeometry.trimZone(width: Double(r.width)))
                        trimBands.addRect(CGRect(x: r.minX, y: r.minY, width: z, height: r.height))
                        trimBands.addRect(CGRect(x: r.maxX - z, y: r.minY, width: z, height: r.height))
                    }
                    if sel { selEdges.addRoundedRect(in: r, cornerSize: CGSize(width: 2, height: 2)) }
                    else if !n.isMuted {
                        if paletteWatch.crayon { ctx.stroke(shape, with: .color(CrayonShell.ink.opacity(0.8)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, dash: [4, 1, 2])) }
                        else { ctx.stroke(shape, with: .color(.black.opacity(0.6)), lineWidth: 0.8) }
                    }
                }
                ctx.fill(trimBands, with: .color(.black.opacity(0.16)))
                ctx.stroke(selEdges, with: .color(Hardware.textPrimary), lineWidth: 1.6)
                // Tiny engraved-style text INSIDE the selected note, never a badge.
                // Fit against the visible note interior, not the whole piano roll.
                if !selectedNotes.isEmpty {
                    let gridBounds = CGRect(x: 0, y: rulerHeight, width: sz.width, height: max(0, sz.height - rulerHeight))
                    let mutedIDs = Set(selectedNotes.filter { $0.isMuted }.map(\.id))
                    for mark in harmonyCache.labels(selectedNotes, key: session.project.key) {
                        guard let r = selectedRects[mark.noteID] else { continue }
                        let inside = r.insetBy(dx: 2, dy: 1.5).intersection(gridBounds)
                        guard !inside.isNull, inside.width >= 5, inside.height >= 5 else { continue }
                        let ink: Color = mutedIDs.contains(mark.noteID) ? Hardware.textPrimary : .black.opacity(0.86)
                        let nominal = min(8.0, inside.height * 0.82)
                        var label = ctx.resolve(Text(mark.text).font(.system(size: nominal, weight: .semibold, design: .monospaced)).foregroundColor(ink))
                        let unconstrained = CGSize(width: 1000, height: 1000)
                        let measured = label.measure(in: unconstrained)
                        guard measured.width > 0, measured.height > 0 else { continue }
                        let scale = min(1, min(inside.width / measured.width, inside.height / measured.height))
                        let fitted = nominal * scale
                        // At extreme zoom-out, hide rather than spill or display illegible text.
                        guard fitted >= 5 else { continue }
                        if scale < 1 {
                            label = ctx.resolve(Text(mark.text).font(.system(size: fitted, weight: .semibold, design: .monospaced)).foregroundColor(ink))
                        }
                        let finalSize = label.measure(in: unconstrained)
                        guard finalSize.width <= inside.width, finalSize.height <= inside.height else { continue }
                        var clipped = ctx
                        clipped.clip(to: Path(inside))
                        clipped.draw(label, at: CGPoint(x: inside.minX, y: inside.midY), anchor: .leading)
                    }
                }
                // Pencil hover: the exact pitch and remembered length a tap would place. A
                // preview is visual only; it never edits the region or enters undo history.
                if let note = hoverNote, case .none = drag {
                    let r = CGRect(x: x(forBeat: note.beat), y: y(forPitch: note.pitch) + 1,
                                   width: max(CGFloat(3), CGFloat(note.length * ppb) - 1), height: CGFloat(rowH) - 2)
                    let outline = Path(roundedRect: r, cornerRadius: 2)
                    ctx.fill(outline, with: .color(Hardware.accent.opacity(0.20)))
                    ctx.stroke(outline, with: .color(Hardware.accent.opacity(0.85)), lineWidth: 1)
                }
                // Stamp Chord: the chord about to be placed, outlined (nothing is written yet).
                if let at = stampAt {
                    let len = session.stampLength(snap: newNoteLength)
                    // Exactly where the lift puts them (Scale Lock fits them the same way).
                    for p in Set(stampNotes(at).map(\.pitch)) {
                        let r = CGRect(x: x(forBeat: at.beat), y: y(forPitch: p) + 1, width: max(CGFloat(3), CGFloat(len * ppb) - 1), height: CGFloat(rowH) - 2)
                        ctx.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(Hardware.accent.opacity(0.25)))
                        ctx.stroke(Path(roundedRect: r, cornerRadius: 2), with: .color(Hardware.accent), lineWidth: p == at.root ? 1.6 : 1)
                    }
                }
                // Marquee: a time range across every pitch.
                if let m = session.rollMarquee, m.end > m.start {
                    let band = CGRect(x: x(forBeat: m.start), y: rulerHeight, width: CGFloat((m.end - m.start) * ppb), height: sz.height - rulerHeight)
                    ctx.fill(Path(band), with: .color(Color.white.opacity(0.12)))
                    ctx.stroke(Path(band), with: .color(Color.white.opacity(0.75)), lineWidth: 1)
                }
                // Lasso.
                if let l = lassoRect {
                    ctx.fill(Path(l), with: .color(Hardware.accent.opacity(0.12)))
                    ctx.stroke(Path(l), with: .color(Hardware.accent), lineWidth: 1)
                }
            }
            .frame(width: size.width, height: size.height)
            // Playhead: a Core Animation layer (UI/LayerPlayhead.swift), so neither the grid nor a
            // SwiftUI view is redrawn every frame to move it.
            .overlay(LayerPlayhead(position: clock.position, scrollBeats: scrollBeats, pointsPerBeat: ppb, lineWidth: 1.5,
                                  color: Hardware.textPrimary))
            .contentShape(Rectangle())
            .gesture(mainGesture)
            // Shift going down or up while notes are dragged: copies appear (originals back in
            // place) or go away (the notes themselves move) at once; the release decides.
            // ⌘ down / up with the Stamp as the ⌘ tool: its outline shows / goes at once (⌘ + wheel
            // sets its length there, Editors/RollWheelTake.swift).
            .onReceive(session.$cmdHeld.removeDuplicates()) { held in
                if case .none = drag {
                    let tool = MomentaryToolRule.tool(main: session.tool(.pianoRoll), secondary: session.cmdTool(.pianoRoll), cmdHeld: held)
                    refreshHoverNote(at: hoverSpot.at, tool: tool)
                }
                if !held {
                    stampAt = nil
                    // A Command-initiated stamp is only committed while that hold
                    // remains active. Releasing first must not place a stale chord.
                    if case .stamp = drag, stampStartedWithCommand {
                        session.endGesture(label: "Stamp Chord")
                        drag = .done
                    }
                    return
                }
                guard case .none = drag, let p = hoverSpot.at else { return }
                // The new value (the publisher sends it before the session holds it).
                let tool = MomentaryToolRule.tool(main: session.tool(.pianoRoll), secondary: session.cmdTool(.pianoRoll), cmdHeld: held)
                let spot = tool == .stamp ? stampSpot(p) : nil
                if spot?.root != stampAt?.root || spot?.beat != stampAt?.beat { stampAt = spot }
            }
            .onReceive(session.copyKey.$held) { _ in
                guard mayEdit, case let .move(_, originals) = drag, !lastMoved.isEmpty else { return }
                placeMove(originals: originals, moved: lastMoved, commit: false)
            }
            // Right-click / Control-click on a note that isn't selected selects it first, so the
            // menu works on that note.
            .onDAWContextMenuOpen { p in
                if let n = note(at: p), !session.selectedNoteIDs.contains(n.id) { session.selectedNoteIDs = [n.id] }
            }
            // Stamp Chord with a trackpad / mouse: the chord follows the pointer before the click.
            // Over a note's trim area (Pointer or Pencil) the pointer turns into |↔|.
            .cursorEditorTarget(.pianoRoll) { phase in
                hoverSpot.follow(phase)
                guard case .none = drag else { refreshHoverNote(at: nil, tool: .pencil); return }
                let tool = session.activeTool(.pianoRoll)
                if case .active(let p) = phase { followHoverNote(at: p, tool: tool) }
                else { refreshHoverNote(at: nil, tool: tool) }
                if case .active(let p) = phase, tool == .stamp { stampAt = stampSpot(p) }
                else if stampAt != nil { stampAt = nil }
                if case .active(let p) = phase, tool == .pointer || tool == .pencil { ToolCursor.setResizePointer(trimGrab(at: p) != nil) }
                else { ToolCursor.setResizePointer(false) }
                cursorHover(phase)
            }
            // Keys held down while a take records on this track: notes growing with the playhead
            // until each key comes up and is written in (UI/LiveTakeViews.swift).
            if session.takeInProgress {
                LiveRollNotes(trackID: track.id, scrollBeats: scrollBeats, scrollRows: scrollRows, ppb: ppb, rowH: rowH, rulerHeight: rulerHeight)
                    .frame(width: size.width, height: size.height)
            }
            // Chord Assist: the Next Chord sparkle / bubble (Editors/ChordAssistBubble.swift).
            ChordAssistLayer(live: session.chordAssist, trackID: track.id, region: region, key: session.project.key,
                             selectedIDs: session.selectedNoteIDs, sequencerLane: session.project.isSequencerRow(track.id),
                             editing: chordAssistEditing, toolAllows: Self.chordTools.contains(session.activeTool(.pianoRoll)),
                             snap: snapStep, beatsPerBar: beatsPerBar, scrollBeats: scrollBeats, scrollRows: scrollRows,
                             ppb: ppb, rowH: rowH, rulerHeight: rulerHeight, size: size)
        }
        .clipped().contentShape(Rectangle()).dawMenuClip()
        // The roll scrolled under a Marquee held at an edge: it grows to the beat now under the finger.
        .onChange(of: scrollBeats) { _ in
            marqueeStep(); lassoStep(); scrolledUnderMove()
            if case .none = drag { refreshHoverNote(at: hoverSpot.at, tool: session.activeTool(.pianoRoll)) }
        }
        .onChange(of: scrollRows) { _ in
            lassoStep(); scrolledUnderMove()
            if case .none = drag { refreshHoverNote(at: hoverSpot.at, tool: session.activeTool(.pianoRoll)) }
        }
        .onChange(of: session.project.key.highlightMask) { _ in
            if case .none = drag { refreshHoverNote(at: hoverSpot.at, tool: session.activeTool(.pianoRoll)) }
        }
        .onChange(of: session.tool(.pianoRoll)) { _ in
            if case .none = drag { refreshHoverNote(at: hoverSpot.at, tool: session.activeTool(.pianoRoll)) }
        }
        .onChange(of: session.lastNoteLength) { _ in
            if case .none = drag { refreshHoverNote(at: hoverSpot.at, tool: session.activeTool(.pianoRoll)) }
        }
        .onChange(of: twoFingers) { on in
            if on { hoverNote = nil; takeBack(); return }
            refreshHoverNote(at: hoverSpot.at, tool: session.activeTool(.pianoRoll))
        }
        // SwiftUI can cancel a drag without delivering onEnded (window/gesture takeover).
        // Defer one turn so a normal release commits first; an old turn cannot cancel a new press.
        .onChange(of: gestureActive) { on in
            guard !on, let sequence = press.sequence else { return }
            DispatchQueue.main.async {
                guard press.sequence == sequence else { return }
                takeBack()
            }
        }
        // A grid is keyed to its actual editing scope. Never restore the old scope's selection
        // on disappearance or leave an edge scroll, held chord or unfinished edit behind.
        .onDisappear {
            hoverNote = nil
            takeBack(restoreSelection: false)
            ToolCursor.setResizePointer(false)
            CursorEngine.shared.leave(cursorSource)
        }
    }

    /// Trackpad / mouse over the grid: the pointer shows the action a press here takes
    /// (Intelligent Cursor): Pencil over empty grid, a move over a note's body, |↔| over its
    /// ends, the tool's own shape for Stamp, Paint and Marquee; the ruler keeps the system pointer.
    private func cursorHover(_ phase: HoverPhase) {
        let engine = CursorEngine.shared
        guard !engine.quiet, case .active(let p) = phase, p.y >= rulerHeight else { engine.leaveImmediately(cursorSource); return }
        let view = self
        let resolve: () -> CursorKind = {
            let action = RollPointerRule.action(tool: view.session.activeTool(.pianoRoll),
                                                note: view.hit(at: p).map { RollNotePart($0.part) },
                                                cmdHeld: view.session.cmdHeld)
            return RollPointerRule.cursor(action, copyHeld: view.session.copyHeld)
        }
        engine.claim(cursorSource, CursorClaim(kind: resolve(), level: CursorLevel.surface, layer: shieldLayer), again: resolve, live: true)
    }

    private var cursorSource: String { "roll.grid." + region.id.uuidString }

    /// The part of note `n` at grid x `px`: its start trim area, its end trim area or its body.
    private func grab(_ n: MidiNote, atX px: CGFloat) -> RollGeometry.NoteGrab {
        let s = region.startBeats + n.startBeats - region.offsetBeats
        return RollGeometry.noteGrab(x: Double(px), headX: Double(x(forBeat: s)), tailX: Double(x(forBeat: s + n.lengthBeats)))
    }

    /// The trim area under `pt` (nil = no note there, or its body).
    private func trimGrab(at pt: CGPoint) -> RollGeometry.NoteGrab? {
        guard pt.y >= rulerHeight, let h = hit(at: pt), h.part != .body else { return nil }
        return h.part
    }

    /// The note a press at `pt` works on and which part of it: on a note, its start / end trim
    /// area or body; else (not with the Pencil, which draws there), just outside the end or start
    /// of a note on that row (`RollGeometry.edgeGrab`). The cursor, the hover |↔| and the press
    /// all ask this one function, so what the pointer shows is what a click and drag does.
    private func hit(at pt: CGPoint) -> (note: MidiNote, part: RollGeometry.NoteGrab)? {
        if let n = note(at: pt) { return (n, grab(n, atX: pt.x)) }
        guard session.activeTool(.pianoRoll) != .pencil else { return nil }
        let p = pitch(forY: pt.y), px = Double(pt.x)
        var best: (note: MidiNote, part: RollGeometry.NoteGrab)? = nil
        var bestGap = Double.infinity
        for n in region.notes where n.pitch == p {
            let s = region.startBeats + n.startBeats - region.offsetBeats
            let head = Double(x(forBeat: s)), tail = Double(x(forBeat: s + n.lengthBeats))
            guard let part = RollGeometry.edgeGrab(x: px, headX: head, tailX: tail) else { continue }
            let gap = part == .tail ? px - tail : head - px
            if gap < bestGap { best = (n, part); bestGap = gap }
        }
        return best
    }

    private func note(at pt: CGPoint) -> MidiNote? {
        let b = beat(forX: pt.x)
        let p = pitch(forY: pt.y)
        return region.notes.last { n in
            let s = region.startBeats + n.startBeats - region.offsetBeats
            return n.pitch == p && b >= s && b < s + max(n.lengthBeats, 4 / ppb)
        }
    }

    /// The notes a length / start drag works on: the whole selection when the grabbed note is in
    /// it, else just that note (which becomes the selection).
    private func grabbedSelection(_ n: MidiNote) -> [UUID: MidiNote] {
        var ids = session.selectedNoteIDs
        if !ids.contains(n.id) { ids = [n.id]; session.selectedNoteIDs = ids }
        var out: [UUID: MidiNote] = [:]
        for m in region.notes where ids.contains(m.id) { out[m.id] = m }
        return out
    }

    @State private var lastMarqueeTap: TimeInterval = 0
    /// A note drag: each grabbed note's copy id (used while Shift is down) and where the notes
    /// were last dragged to (Model/CopyDrag.swift, `NoteCopyDrag`).
    @State private var copyIDs: [UUID: UUID] = [:]
    @State private var lastMoved: [UUID: MidiNote] = [:]
    /// The move's finger travel on screen, and the roll's scroll when the move began: the roll
    /// can scroll under a finger held at an edge and the notes keep following it.
    @State private var moveDrag: CGSize? = nil
    @State private var moveScrollStart: (beats: Double, rows: Double)? = nil
    /// The song beat the finger grabbed the notes at (Cell moves count the cells crossed from it).
    @State private var moveGrabBeat: Double = 0
    /// The note the finger came down on (a tap acts on it, not on the whole selection).
    @State private var pressedNote: UUID? = nil
    /// Shift was held when the touch began: a tap toggles that note in or out of the
    /// selection, a drag-select adds to it, a tap on empty grid keeps it.
    @State private var shiftAtStart = false
    /// A trim drag has passed `NoteTrim.deadZone`: from here on every step trims.
    @State private var trimLive = false
    /// The trim's last step was ⌥⇧ Align Ends (names its undo step).
    @State private var trimAligned = false

    private func applyTrim(travel: Double, commit: Bool) {
        let grid = commit ? step : 0
        switch drag {
        case let .resize(grab, originals):
            // End trim (Model/NoteTrim.swift): nothing moves until the drag passes the dead
            // zone; then the dragged note's END lands on the grid (song beats) and every
            // other selected note changes length by the same amount. ⌥⇧ held: every
            // selected note ends on that same grid line instead (Align Ends).
            guard let original = originals[grab] else { return }
            let offset = region.startBeats - region.offsetBeats          // content → song beats
            let songStart = original.startBeats + offset
            let songEnd = original.endBeats + offset + travel / ppb
            var lengths: [UUID: Double]
            trimAligned = session.shiftHeld && session.optionHeld
            if trimAligned {
                let line = NoteTrim.alignLine(start: songStart, end: songEnd, grid: grid, original: original.lengthBeats) - offset
                lengths = NoteTrim.alignedLengths(Array(originals.values), line: line)
            } else {
                let newLength = NoteTrim.length(start: songStart, end: songEnd, grid: grid, original: original.lengthBeats)
                let delta = newLength - original.lengthBeats
                let floor = grid > 0 ? grid : 1.0 / 960
                lengths = originals.mapValues { RollGeometry.groupLength($0.lengthBeats, delta: delta, minLength: floor) }
                lengths[grab] = newLength
            }
            session.updateNotes(regionID: region.id, trackID: track.id, commit: commit, label: trimAligned ? "Align Note Ends" : "Trim Notes") { notes in
                for i in notes.indices { if let l = lengths[notes[i].id] { notes[i].lengthBeats = l } }
            }

        case let .trimStart(grab, originals):
            // Start trim: nothing moves until the drag passes the dead zone; then the
            // dragged note's START lands on the grid (song beats) with its end kept, and
            // every other selected note's start moves by the same amount.
            guard let original = originals[grab] else { return }
            let offset = region.startBeats - region.offsetBeats          // content → song beats
            let songStart = original.startBeats + offset
            let wanted = songStart + travel / ppb
            let floor = grid > 0 ? grid : 1.0 / 960
            let newSong = NoteTrim.start(wanted: wanted, end: songStart + original.lengthBeats, grid: grid, original: original.lengthBeats)
            let delta = newSong - songStart
            session.updateNotes(regionID: region.id, trackID: track.id, commit: commit, label: trimAligned ? "Align Note Ends" : "Trim Notes") { notes in
                for i in notes.indices {
                    guard let o = originals[notes[i].id] else { continue }
                    let t = RollGeometry.groupStart(start: o.startBeats, length: o.lengthBeats, delta: delta, minLength: floor)
                    notes[i].startBeats = t.start
                    notes[i].lengthBeats = t.length
                }
            }
        default: break
        }
    }

    /// The drag's physical press identity and the session transaction it owns. A stale grid
    /// callback can neither edit on a scroll nor cancel another control's later undo gesture.
    @State private var press = RollEditPress()
    @State private var editOwner = UUID()
    @GestureState private var gestureActive = false

    private var multiTouch: Bool { twoFingers || PressDown.rollWasMultiTouch || PressDown.count >= 2 }
    private var mayEdit: Bool {
        session.rollEditOwner == editOwner &&
        press.mayEdit(sequence: PressDown.rollSequence, pressed: PressDown.isDown, multi: multiTouch)
    }
    /// Notes sounding while a move is dragged up / down (they retrigger at each new pitch).
    @State private var audition = NoteAudition()
    /// Notes a drag-select box has reached play as it reaches them (Pointer), each ringing briefly.
    @State private var selectAudition = SelectAudition()
    /// The pitches the move last played, so a sideways drag (or, with Scale Lock, a drag that
    /// snaps back onto the same scale notes) never retriggers.
    @State private var heardPitches: [Int] = []
    /// What the selection and the Marquee were when the one-finger edit began (restored on take-back).
    @State private var selectionAtStart: Set<UUID> = []
    @State private var marqueeAtStart: MarqueeRange? = nil
    /// Chord Assist: a press held still on empty grid opens Next Chord there (token of the hold
    /// being timed; whether this press opened it).
    @State private var chordHold = 0
    @State private var chordHoldOpened = false

    /// Tools that write chords: the Next Chord sparkle shows with these only.
    static let chordTools: Set<EditTool> = [.pointer, .pencil, .stamp]

    /// A note gesture is under way (the press that opened Next Chord isn't one).
    private var chordAssistEditing: Bool {
        if chordHoldOpened { return false }
        if case .none = drag { return false }
        return true
    }

    /// Times a Pointer press on empty grid: held still for half a second, it opens Next Chord
    /// with the next chord at that spot (on the snap). Moving, a second finger or lifting first
    /// leaves it a drag-select / tap. Never a menu: menus stay on two-finger tap / right-click.
    private func armChordHold(at p: CGPoint) {
        chordHold += 1
        let token = chordHold
        guard session.chordAssistOptions.enabled, !session.project.isPadTrack(track.id) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard token == chordHold, mayEdit else { return }
            guard case .lasso = drag else { return }
            if let f = selectFinger, abs(f.x - p.x) > 8 || abs(f.y - p.y) > 8 { return }
            let at = snap(beat(forX: p.x))
            guard inClip(at) else { return }
            chordHoldOpened = true
            drag = .done
            selectFinger = nil
            EdgeScroller.shared.stop()
            Motion.run(.menu) { session.chordAssistOpen(at: at - region.startBeats + region.offsetBeats) }
        }
    }

    /// A move step: the grabbed notes follow the finger, measured in song terms, so a roll that
    /// scrolls under a finger held at an edge carries them on (Model/EdgeScroll.swift ›
    /// NoteMoveScroll). Called by the drag and again whenever the roll scrolls during it.
    private func moveStep(_ originals: [UUID: MidiNote]) {
        guard mayEdit, let travel = moveDrag, let start = moveScrollStart else { return }
        let t = NoteMoveScroll.translation(drag: travel, scrolledBeats: scrollBeats - start.beats,
                                           scrolledRows: scrollRows - start.rows, pointsPerBeat: ppb, rowHeight: rowH)
        // Nothing changes until the drag really moves (a tap stays a tap).
        guard abs(t.width) > 4 || abs(t.height) > 4 || !lastMoved.isEmpty else { return }
        // One shift for the whole group, in whole grid steps: every note keeps its
        // rhythm (NoteDragShift, Model/CopyDrag.swift); notes are never snapped one by one.
        let dBeats = NoteDragShift.beats(drag: Double(t.width) / ppb, step: step,
                                         earliestStart: originals.values.map(\.startBeats).min() ?? 0,
                                         snap: session.rollSnapValue, grab: moveGrabBeat)
        let dPitch = -Int((Double(t.height) / rowH).rounded())
        // Scale Lock: moved notes land on the scale's notes (they skip the rows
        // outside it), as drawn notes do.
        let mask = session.scaleLockMask(for: track.id)
        let moved = Array(originals.values)
        let pitches = MusicScale.movedPitches(moved.map(\.pitch), by: dPitch, mask: mask)
        var placed: [UUID: MidiNote] = [:]
        for (o, p) in zip(moved, pitches) {
            var m = o
            m.startBeats = max(0, o.startBeats + dBeats)
            m.pitch = p
            placed[o.id] = m
        }
        lastMoved = placed
        placeMove(originals: originals, moved: placed, commit: false)
        // Up / down onto a new pitch: the moved notes play again there (the last
        // pitch stops first), so you hear the note or chord where it now sits.
        if pitches != heardPitches {
            heardPitches = pitches
            audition.play(zip(moved, pitches).map { (pitch: $1, velocity: $0.velocity) },
                          on: { session.auditionNoteOn($0, velocity: $1, trackID: track.id) },
                          off: { session.auditionNoteOff($0, trackID: track.id) })
        }
    }

    /// A move step: the finger at `p`. Held at an edge it is heading towards, the roll scrolls
    /// that way (sideways and up / down) and the notes go with it.
    private func followMove(_ p: CGPoint) {
        guard let travel = moveDrag else { return }
        EdgeScroller.shared.follow(finger: p, heading: travel,
                                   view: CGRect(x: 0, y: rulerHeight, width: size.width, height: max(0, size.height - rulerHeight)),
                                   scroll: edgeScroll)
    }

    /// The roll scrolled during a move (a finger held at an edge): the notes follow.
    private func scrolledUnderMove() {
        if mayEdit, case let .move(_, originals) = drag { moveStep(originals) }
    }

    /// Every note the move auditioned stops.
    private func stopAudition() { audition.stop { session.auditionNoteOff($0, trackID: track.id) } }

    /// Two fingers came down: undo the first finger's edit (no undo step, nothing saved) and put
    /// the selection back, so the scroll never moves, adds, cuts or selects notes.
    private func takeBack(restoreSelection: Bool = true, blockPress: Bool = true) {
        // Only the FIRST cancellation of this grid's active transaction restores selection.
        // An idle scroll must never restore a selection snapshot from the last trim or move.
        if restoreSelection && blockPress && press.sequence == nil && press.isRefused(sequence: PressDown.rollSequence) { return }
        let wasPressed = press.sequence != nil
        let owned = session.cancelRollEdit(editOwner)
        if owned && restoreSelection {
            session.selectedNoteIDs = selectionAtStart
            session.rollMarquee = marqueeAtStart
        }
        press.cancel(sequence: PressDown.rollSequence, block: blockPress)
        stopAudition()
        stopSelectAudition()
        session.cancelRollAuditions(trackID: track.id)
        chordHold += 1
        chordHoldOpened = false
        drag = .none
        selectFinger = nil
        if owned || wasPressed { EdgeScroller.shared.stop() }
        stampAt = nil
        endPaint()
        copyIDs = [:]; lastMoved = [:]
        moveDrag = nil; moveScrollStart = nil
        pressedNote = nil; heardPitches = []
        trimLive = false; trimAligned = false
        selectionAtStart = []; marqueeAtStart = nil
    }

    /// The dragged notes where they go now: a move (the notes themselves) or, with Shift (or ⌥)
    /// down, a copy (the originals back in place, copies at the new pitch / time, the copies
    /// selected). `commit` makes it one undo step.
    private func placeMove(originals: [UUID: MidiNote], moved: [UUID: MidiNote], commit: Bool) {
        let copy = session.copyHeld
        let ids = copyIDs
        session.updateNotes(regionID: region.id, trackID: track.id, commit: commit, label: copy ? "Copy notes" : "Move notes") { notes in
            notes = NoteCopyDrag.notes(notes, originals: originals, moved: moved, copyIDs: ids, copy: copy)
        }
        let picked = copy ? Set(originals.keys.compactMap { ids[$0] }) : Set(originals.keys)
        if session.selectedNoteIDs != picked { session.selectedNoteIDs = picked }
    }

    private var mainGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($gestureActive) { _, active, _ in active = true }
            .onChanged { g in
                if multiTouch { takeBack(); return }
                guard PressDown.isDown else { return }
                // A new physical press after UIKit cancelled the old drag without an end:
                // take the old transaction back first; the new press may immediately edit.
                if let old = press.sequence, old != PressDown.rollSequence {
                    takeBack(blockPress: false)
                }
                guard press.admit(sequence: PressDown.rollSequence, start: g.startLocation,
                                  pressed: PressDown.isDown, multi: multiTouch) else { return }
                if case .none = drag {
                    // A wheel turn still setting note lengths ends here: its own undo step.
                    RollWheelTake.finish(session)
                } else if !mayEdit {
                    // A focus change or a different editor has already released this transaction.
                    return
                }
                switch drag {
                case .none:
                    hoverNote = nil
                    guard g.startLocation.y >= rulerHeight else { return }
                    // Next Chord open: a touch outside it only closes it.
                    if session.chordAssist.expanded {
                        Motion.run(.menu) { session.chordAssistClose() }
                        drag = .done
                        return
                    }
                    let tool = session.activeTool(.pianoRoll)
                    selectionAtStart = session.selectedNoteIDs
                    shiftAtStart = session.shiftHeld
                    pressedNote = nil
                    marqueeAtStart = session.rollMarquee
                    guard session.beginRollEdit(editOwner) else { press.cancel(sequence: PressDown.rollSequence); return }
                    // The action is the one the pointer shows here (RollPointerRule, Model/CursorRules.swift).
                    let hitAt = hit(at: g.startLocation)
                    let hitNote = hitAt?.note
                    let action = RollPointerRule.action(tool: tool, note: hitAt.map { RollNotePart($0.part) }, cmdHeld: session.cmdHeld)
                    trimLive = false
                    trimAligned = false
                    if action == .erase {
                        drag = .erase(hitNote?.id)
                    } else if action == .stamp {
                        // Stamp Chord: the chord shows under the finger and is placed where it lifts
                        // (on top of notes too: the tool always stamps).
                        stampStartedWithCommand = session.cmdHeld
                        stampAt = stampSpot(g.startLocation)
                        drag = .stamp
                    } else if action == .paint {
                        // Paint: a note on every snap step the finger passes (over notes too: a
                        // step where that pitch already sounds is left as it is).
                        paintStroke = PaintStroke.NotePainter(step: newNoteLength, length: newNoteLength,
                                                              regionStart: region.startBeats, regionEnd: region.endBeats)
                        paintNotes = [:]
                        paintBefore = region.notes
                        paintLast = (beat(forX: g.startLocation.x), pitch(forY: g.startLocation.y))
                        drag = .paint
                        paintTo(g.startLocation)
                    } else if action == .marquee {
                        drag = .marquee(beat: beat(forX: g.startLocation.x))
                    } else if let n = hitNote, action != .draw, action != .lasso {
                        if action == .cut {
                            // Scissors: cut the note where it was touched (on the snap). On a
                            // selected note, every selected note crossing that beat is cut too.
                            // Each piece is its own note and plays its own note-on.
                            let cut = RollGeometry.scissorsBeat(beat(forX: g.startLocation.x), step: step, cell: session.rollSnapValue == .cell) - region.startBeats + region.offsetBeats
                            let ids: Set<UUID> = session.selectedNoteIDs.contains(n.id) ? session.selectedNoteIDs : [n.id]
                            drag = .cut(ids, cut)
                            return
                        }
                        pressedNote = n.id
                        if action == .resizeEnd {
                            // End trim area: length. A selected note takes every selected note with it.
                            drag = .resize(grab: n.id, originals: grabbedSelection(n))
                        } else if action == .trimStart {
                            // Start trim area: trim the start, end kept; every selected note's start with it.
                            drag = .trimStart(grab: n.id, originals: grabbedSelection(n))
                        } else {
                            var ids = session.selectedNoteIDs
                            if !ids.contains(n.id) {
                                // Shift: the note joins the selection (and moves / copies with it).
                                if shiftAtStart { ids.insert(n.id) } else { ids = [n.id] }
                                session.selectedNoteIDs = ids
                            }
                            var originals: [UUID: MidiNote] = [:]
                            for m in region.notes where ids.contains(m.id) { originals[m.id] = m }
                            // Shift-drag (or ⌥-drag) copies: decided by the key when the drag ends.
                            copyIDs = Dictionary(uniqueKeysWithValues: originals.keys.map { ($0, UUID()) })
                            lastMoved = [:]
                            heardPitches = Array(originals.values.map(\.pitch))
                            moveDrag = nil
                            moveScrollStart = (scrollBeats, scrollRows)
                            moveGrabBeat = beat(forX: g.startLocation.x)
                            drag = .move(ids: Array(ids), originals: originals)
                        }
                    } else if action == .draw {
                        // Pencil: a new note under the finger; dragging sets its length.
                        let b = snap(beat(forX: g.startLocation.x))
                        var p = pitch(forY: g.startLocation.y)
                        guard p >= 0 && p <= 127 && inClip(b) else { drag = .done; return }
                        let start = b - region.startBeats + region.offsetBeats
                        p = session.scaleLockPitch(p, startBeats: start, lengthBeats: drawnLength(at: start, pitch: p),
                                                   regionID: region.id, trackID: track.id)
                        let n = MidiNote(pitch: p, startBeats: start, lengthBeats: drawnLength(at: start, pitch: p), velocity: velocity)
                        session.updateNotes(regionID: region.id, trackID: track.id, commit: false) { $0.append(n) }
                        session.selectedNoteIDs = [n.id]
                        session.auditionAdded([(pitch: p, velocity: velocity)], trackID: track.id, seconds: NoteVelocity.auditionSeconds)
                        drag = .resize(grab: n.id, originals: [n.id: n])
                    } else {
                        drag = .lasso(beat: beat(forX: g.startLocation.x), row: row(forY: g.startLocation.y))
                        selectAudition.begin()
                        if tool == .pointer { armChordHold(at: g.startLocation) }
                    }
                case let .move(_, originals):
                    moveDrag = g.translation
                    moveStep(originals)
                    followMove(g.location)
                case .resize, .trimStart:
                    guard NoteTrim.live(dragX: Double(g.translation.width), started: trimLive) else { break }
                    trimLive = true
                    applyTrim(travel: Double(g.translation.width), commit: false)
                case .lasso:
                    followSelect(g.location)
                    lassoStep()
                case .marquee:
                    followSelect(g.location)
                    marqueeStep()
                case .stamp:
                    stampAt = stampSpot(g.location)
                case .paint:
                    paintTo(g.location)
                case .erase, .cut, .done:
                    break
                }
            }
            .onEnded { g in
                // An old/cancelled sequence (including the late end after a two-finger lift)
                // cannot tap, commit, restore selection or stop another drag's edge scroll.
                guard press.matches(sequence: PressDown.rollSequence, start: g.startLocation) else { return }
                if multiTouch { takeBack(); return }
                guard press.end(sequence: PressDown.rollSequence, start: g.startLocation, multi: multiTouch) else { return }
                stopAudition()
                EdgeScroller.shared.stop()
                chordHold += 1
                // A press outside the grid or one refused by another transaction owns no edit.
                guard session.rollEditOwner == editOwner else {
                    drag = .none; selectFinger = nil; return
                }
                if chordHoldOpened {
                    // The hold opened Next Chord: no tap, no selection change.
                    chordHoldOpened = false
                    session.endGesture(label: "Select")
                    drag = .none; selectFinger = nil
                    return
                }
                if case .paint = drag {
                    // Paint: the whole stroke is one undo step (nothing painted: no step).
                    if paintNotes.isEmpty { session.endGesture(label: "Paint notes") }
                    else { session.updateNotes(regionID: region.id, trackID: track.id, commit: true, label: "Paint notes") { _ in } }
                    // Painted notes are placed: nothing stays selected (RollPlacement).
                    if !paintNotes.isEmpty { session.selectedNoteIDs = RollPlacement.selectionAfterPlacing }
                    endPaint()
                    drag = .none
                    return
                }
                if case .stamp = drag {
                    // Stamp Chord: place it where the finger lifted (the Marquee's tap rules don't apply).
                    if (!stampStartedWithCommand || session.cmdHeld), let spot = stampSpot(g.location) {
                        placeStamp(spot)
                    } else { session.endGesture(label: "Stamp Chord") }
                    stampAt = nil
                    drag = .none
                    return
                }
                let moved = abs(g.translation.width) > 4 || abs(g.translation.height) > 4
                if case let .cut(ids, beat) = drag {
                    session.splitNotes(ids, regionID: region.id, trackID: track.id, atContentBeat: beat)
                    drag = .none
                    return
                }
                if case let .erase(id) = drag {
                    if !moved, let id {
                        session.updateNotes(regionID: region.id, trackID: track.id, commit: true, label: "Erase note") { $0.removeAll { $0.id == id } }
                        session.selectedNoteIDs.remove(id)
                    } else { session.endGesture(label: "Erase note") }
                    drag = .none
                    return
                }
                // A tap inside the Marquee range: play just that section; a second tap cuts there.
                var resizing = false
                switch drag { case .resize, .trimStart: resizing = true; default: break }
                if !moved, !resizing, let m = session.rollMarquee {
                    let b = beat(forX: g.startLocation.x)
                    if b >= m.start && b <= m.end {
                        let now = Date().timeIntervalSinceReferenceDate
                        if now - lastMarqueeTap < 0.35 {
                            session.isolateRollMarquee(m, regionID: region.id, trackID: track.id, contentOffset: region.startBeats - region.offsetBeats)
                            lastMarqueeTap = 0
                        } else {
                            session.playRange(m)
                            lastMarqueeTap = now
                        }
                        session.endGesture(label: "Select")
                        drag = .none
                        return
                    }
                    session.rollMarquee = nil
                }
                switch drag {
                case .none, .done, .stamp, .paint, .erase, .cut: session.endGesture(label: "Edit notes")
                case .marquee:
                    if !moved { session.rollMarquee = nil }
                    session.endGesture(label: "Select")
                case .move(let ids, let originals):
                    if moved || !lastMoved.isEmpty {
                        // Release order: Shift still down = copies; let go of first = a move.
                        if lastMoved.isEmpty { session.updateNotes(regionID: region.id, trackID: track.id, commit: true) { _ in } }
                        else { placeMove(originals: originals, moved: lastMoved, commit: true) }
                    } else if shiftAtStart, let id = pressedNote ?? ids.first {
                        // Shift-tap: that note in or out of the selection, the rest kept.
                        if selectionAtStart.contains(id) { session.selectedNoteIDs = selectionAtStart.subtracting([id]) }
                        else { session.selectedNoteIDs = selectionAtStart.union([id]) }
                        session.endGesture(label: "Select")
                    } else if let id = pressedNote ?? ids.first {
                        tapNote(id)
                    }
                case .resize, .trimStart:
                    // A press on an existing note's end that never passed the dead zone trims
                    // nothing: it is a tap (the Pointer selects and plays the note, the Pencil
                    // removes it). A note the Pencil just drew has no pressedNote, so drawing it
                    // never removes it.
                    if !trimLive, let id = pressedNote {
                        session.cancelGesture()
                        tapNote(id)
                    } else {
                        applyTrim(travel: Double(g.translation.width), commit: true)
                        if case let .resize(grab, _) = drag { rememberLength(grab) } else if case let .trimStart(grab, _) = drag { rememberLength(grab) }
                        // A note the Pencil just drew (no note was pressed) is placed: nothing stays
                        // selected (RollPlacement). Trimming an existing note keeps its selection.
                        if pressedNote == nil, case .resize = drag { session.selectedNoteIDs = RollPlacement.selectionAfterPlacing }
                    }
                case .lasso:
                    if moved, let l = lassoRect {
                        let picked = Set(lassoHits(l).map(\.id))
                        // Shift-drag adds what the box touches to the selection.
                        session.selectedNoteIDs = shiftAtStart ? selectionAtStart.union(picked) : picked
                        session.endGesture(label: "Select")
                    } else if g.startLocation.y >= rulerHeight {
                        // Pointer tap on empty grid: clear the selection (the Pencil draws notes);
                        // with Shift the selection stays.
                        if !shiftAtStart { session.selectedNoteIDs = [] }
                        session.endGesture(label: "Select")
                    } else {
                        // Ruler tap: locate.
                        session.locate(beats: max(0, beat(forX: g.startLocation.x)))
                        session.endGesture(label: "Locate")
                    }
                }
                drag = .none
                selectFinger = nil
                trimLive = false; trimAligned = false
                copyIDs = [:]; lastMoved = [:]
                moveDrag = nil; moveScrollStart = nil
            }
    }
}


// Value comparison keeps recognition off the hot hover/scroll/transport path.
// This cache is private to one NoteGrid and never publishes view updates.
private final class SelectionHarmonyCache {
    private var notes: [MidiNote] = []
    private var key: MusicalKey?
    private var marks: [RollSelectionLabel] = []
    func labels(_ next: [MidiNote], key nextKey: MusicalKey) -> [RollSelectionLabel] {
        if notes != next || key != nextKey {
            notes = next
            key = nextKey
            marks = RollSelectionHarmony.labels(next, key: nextKey)
        }
        return marks
    }
}
