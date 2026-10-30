// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import SwiftUI

// MARK: - The grid, the keyboard column and the bar ruler
//
// Pitch runs up the left (the keyboard), time runs across (the ruler). Every tool works with one
// finger: draw makes a note and drags it, paint fills cells, erase wipes, select rubber-bands or
// moves / resizes, slice cuts at the finger, join glues, mute toggles. Two faded clips can show
// behind the one being edited (GHOSTS).

enum GridGeometry {
    static let gridX: CGFloat = 78, gridY: CGFloat = 236, gridW: CGFloat = 1042, gridH: CGFloat = 554
    static let keyX: CGFloat = 4, keyW: CGFloat = 64
    static let rulerY: CGFloat = 207, rulerH: CGFloat = 26
    static let rowsVisible = 29
    static var rowH: CGFloat { gridH / CGFloat(rowsVisible) }
    static let minNoteTicks = Ticks.quarter / 16
}

struct RollGridView: View {
    @ObservedObject var c: RollController

    private enum Mode { case none, move, resize, band, create, paint, erase, stretchRight, stretchLeft, scrub, closeX, cancelled, stamp }

    private struct Drag {
        var mode: Mode = .none
        var start: CGPoint = .zero
        var ids: Set<UInt32> = []
        var original: [Note] = []
        var originalSelection: Set<UInt32> = []
        var lastCell: (pitch: Int, tick: Int)? = nil
        var moved = false
        var bandRect: CGRect? = nil
    }

    @State private var drag = Drag()
    @State private var keyHeld: Int? = nil
    @State private var keyScroll: (startY: CGFloat, lowNote: Int)? = nil
    @State private var rulerDrag: (mode: Int, startX: CGFloat, scroll: Double)? = nil   // 0 scroll, 1 loop start, 2 loop end
    @State private var wheelTool: CGFloat = 0
    @State private var pinchStartBars: Double? = nil
    @State private var rightDragOriginal: [Note]? = nil

    private var g: GridGeometry.Type { GridGeometry.self }
    private var state: RollState { c.state }
    private var ticksVisible: Double { state.barsVisible * Double(c.barTicks) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            keyboard.at(g.keyX, g.gridY, g.keyW, g.gridH)
            ruler.at(g.gridX, g.rulerY, g.gridW, g.rulerH)
            grid.at(g.gridX, g.gridY, g.gridW, g.gridH)
            MouseOverlay(noteAt: { noteAt($0) }, rightClick: rightClick, rightDrag: rightDrag, wheel: wheel,
                         wantsHover: { c.stampArmed }, hover: { p in
                             if let p, c.stampArmed { c.stampPreview = (self.pitch(forY: p.y), c.snapFloor(max(0, tick(forX: p.x)))) }
                             else { c.stampPreview = nil }
                         })
                .at(g.gridX, g.gridY, g.gridW, g.gridH)
            PinchZoom(began: pinchBegan, changed: pinchChanged, ended: { pinchStartBars = nil })
                .at(g.gridX, g.gridY, g.gridW, g.gridH)
            RollShortcuts(c: c)
        }
        .onChange(of: c.playheadTick) { t in followPlayhead(t) }
    }

    // MARK: Coordinates

    private func x(forTick tick: Double) -> CGFloat {
        CGFloat((tick - state.scrollTick) / ticksVisible) * g.gridW
    }
    private func tick(forX x: CGFloat) -> Int {
        Int((Double(x / g.gridW) * ticksVisible + state.scrollTick).rounded(.down))
    }
    private func y(forPitch pitch: Int) -> CGFloat {
        g.gridH - CGFloat(pitch - state.lowNote + 1) * g.rowH
    }
    private func pitch(forY y: CGFloat) -> Int {
        state.lowNote + Int(((g.gridH - y) / g.rowH).rounded(.down))
    }
    private func rect(for n: Note) -> CGRect {
        let x0 = x(forTick: Double(n.start))
        let x1 = x(forTick: Double(n.end))
        return CGRect(x: x0, y: y(forPitch: n.pitch) + 2, width: max(3, x1 - x0 - 1), height: g.rowH - 4)
    }

    private func followPlayhead(_ t: Double) {
        guard c.isPlaying else { return }
        if t < state.scrollTick || t >= state.scrollTick + ticksVisible {
            let page = (t / ticksVisible).rounded(.down) * ticksVisible
            c.setView(scrollTick: page)
        }
    }

    // MARK: The grid

    private var grid: some View {
        Canvas { ctx, size in
            guard ticksVisible > 0, ticksVisible.isFinite else { return }
            drawBackground(&ctx, size)
            if state.ghosts {
                for (i, clip) in state.clips.enumerated() where i != state.activeClip {
                    for n in clip.notes { drawNote(&ctx, n, ghost: true) }
                }
            }
            for n in state.clip.notes { drawNote(&ctx, n, ghost: false) }
            drawHandles(&ctx)
            drawCloseX(&ctx)
            drawStampPreview(&ctx)
            if let band = drag.bandRect {
                ctx.stroke(Path(band), with: .color(Face.red.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                ctx.fill(Path(band), with: .color(Face.red.opacity(0.1)))
            }
            // Playhead.
            let px = x(forTick: c.playheadTick)
            if px >= 0 && px <= size.width {
                ctx.fill(Path(CGRect(x: px - 1, y: 0, width: 2, height: size.height)), with: .color(Face.playhead))
            }
        }
        .clipShape(Rectangle())
        .contentShape(Rectangle())
        .gesture(gridGesture)
    }

    private func drawBackground(_ ctx: inout GraphicsContext, _ size: CGSize) {
        ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Face.surface))
        let scale = c.scale
        for row in 0..<(g.rowsVisible + 1) {
            let pitch = state.lowNote + row
            let yy = y(forPitch: pitch)
            let pc = ((pitch % 12) + 12) % 12
            let black = [1, 3, 6, 8, 10].contains(pc)
            var color = black ? Face.surfaceAlt : Face.surface
            if state.scaleLock {
                color = scale.contains(pitch, root: state.scaleRoot) ? (pc == state.scaleRoot ? Face.rowLight : Face.surface) : Face.surfaceAlt.opacity(0.92)
            }
            ctx.fill(Path(CGRect(x: 0, y: yy, width: size.width, height: g.rowH)), with: .color(color))
            ctx.fill(Path(CGRect(x: 0, y: yy + g.rowH - 0.5, width: size.width, height: 0.5)), with: .color(Face.fineLine))
        }
        // Time lines: the Snap value's grid (faint), beats and bars on top.
        let division = Double(c.gridTicks)
        let pxPerDivision = g.gridW / CGFloat(ticksVisible / division)
        if pxPerDivision >= 5 {
            var t = (state.scrollTick / division).rounded(.down) * division
            while t <= state.scrollTick + ticksVisible {
                let it = Int(t.rounded())
                if it % Ticks.quarter != 0 {
                    ctx.fill(Path(CGRect(x: x(forTick: t), y: 0, width: 1, height: size.height)), with: .color(Face.fineLine))
                }
                t += division
            }
        }
        let quarter = Double(Ticks.quarter)
        var t = (state.scrollTick / quarter).rounded(.down) * quarter
        let pxPerBeat = g.gridW / CGFloat(ticksVisible / quarter)
        while t <= state.scrollTick + ticksVisible {
            let it = Int(t.rounded())
            let bar = it % c.barTicks == 0
            if bar || pxPerBeat >= 6 {
                ctx.fill(Path(CGRect(x: x(forTick: t), y: 0, width: bar ? 1.5 : 1, height: size.height)), with: .color(bar ? Face.barLine : Face.beatLine))
            }
            t += quarter
        }
        // Loop range shading outside the loop.
        let ls = x(forTick: Double(state.loopStart)), le = x(forTick: Double(state.loopEnd))
        if ls > 0 { ctx.fill(Path(CGRect(x: 0, y: 0, width: ls, height: size.height)), with: .color(.black.opacity(0.25))) }
        if le < size.width { ctx.fill(Path(CGRect(x: le, y: 0, width: size.width - le, height: size.height)), with: .color(.black.opacity(0.25))) }
    }

    private func noteColor(_ n: Note) -> Color {
        switch state.colorMode {
        case .velocity:
            let v = Double(n.velocity) / 127
            return Color(hue: 0.985, saturation: 0.78, brightness: 0.4 + 0.6 * v)
        case .channel:
            return Color(hue: Double(n.channel % 16) / 16, saturation: 0.7, brightness: 0.9)
        case .pitchClass:
            return Color(hue: Double(((n.pitch % 12) + 12) % 12) / 12, saturation: 0.65, brightness: 0.9)
        case .clip:
            return [Face.red, Color(hex: 0xFF8A3D), Color(hex: 0x3DA9FF)][state.activeClip % 3]
        }
    }

    private func drawNote(_ ctx: inout GraphicsContext, _ n: Note, ghost: Bool) {
        let r = rect(for: n)
        guard r.maxX > 0, r.minX < g.gridW, r.maxY > 0, r.minY < g.gridH else { return }
        let path = Path(roundedRect: r, cornerRadius: 3)
        if ghost {
            ctx.fill(path, with: .color(Face.ghost))
            return
        }
        if n.muted {
            ctx.fill(path, with: .color(Face.ghost))
            ctx.stroke(path, with: .color(noteColor(n).opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        } else {
            ctx.fill(path, with: .color(noteColor(n)))
        }
        if c.selection.contains(n.id) {
            ctx.stroke(Path(roundedRect: r.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 4), with: .color(.white), lineWidth: 2)
        }
    }

    private func selectionBox() -> CGRect? {
        let chosen = state.clip.notes.filter { c.selection.contains($0.id) }
        guard let a = chosen.map(\.start).min(), let b = chosen.map(\.end).max(),
              let lo = chosen.map(\.pitch).min(), let hi = chosen.map(\.pitch).max() else { return nil }
        return CGRect(x: x(forTick: Double(a)), y: y(forPitch: hi), width: x(forTick: Double(b)) - x(forTick: Double(a)), height: y(forPitch: lo) + g.rowH - y(forPitch: hi))
    }

    /// The armed chord stamp, laid out under the pointer or finger before it's placed.
    private func drawStampPreview(_ ctx: inout GraphicsContext) {
        guard let preview = c.stampPreview else { return }
        let length = max(state.noteLength.noteLength, Ticks.quarter)
        for p in c.stampPitches(root: preview.root) {
            let n = Note(id: 0, pitch: p, start: preview.tick, length: length, velocity: 92)
            let r = rect(for: n)
            guard r.maxX > 0, r.minX < g.gridW, r.maxY > 0, r.minY < g.gridH else { continue }
            let path = Path(roundedRect: r, cornerRadius: 3)
            ctx.fill(path, with: .color(Face.red.opacity(0.35)))
            ctx.stroke(path, with: .color(Face.red), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
        }
    }

    /// The × on the one selected note: tap it to delete (Tyrone, Oct 25).
    private func closeXRect() -> CGRect? {
        guard c.selection.count == 1, let id = c.selection.first,
              let n = state.clip.notes.first(where: { $0.id == id }) else { return nil }
        let r = rect(for: n)
        guard r.width >= 30, r.maxX > 0, r.minX < g.gridW else { return nil }
        return CGRect(x: r.maxX - 15, y: r.minY - 2, width: 14, height: 14)
    }

    private func drawCloseX(_ ctx: inout GraphicsContext) {
        guard let x = closeXRect() else { return }
        ctx.fill(Path(ellipseIn: x), with: .color(Face.keyBlack))
        ctx.stroke(Path(ellipseIn: x), with: .color(.white), lineWidth: 1)
        var p = Path()
        p.move(to: CGPoint(x: x.minX + 4, y: x.minY + 4)); p.addLine(to: CGPoint(x: x.maxX - 4, y: x.maxY - 4))
        p.move(to: CGPoint(x: x.maxX - 4, y: x.minY + 4)); p.addLine(to: CGPoint(x: x.minX + 4, y: x.maxY - 4))
        ctx.stroke(p, with: .color(.white), lineWidth: 1.5)
    }

    // MARK: Mouse / trackpad

    private func rightClick(_ note: Note?) {
        guard let note else { return }
        c.deleteNotes(c.selection.contains(note.id) ? c.selection : [note.id])
    }

    /// Right-drag on a note: up louder, down softer, 1 velocity step per 2 points.
    private func rightDrag(_ note: Note, _ dy: CGFloat, _ finished: Bool) {
        if rightDragOriginal == nil { rightDragOriginal = state.clip.notes; c.beginStroke() }
        guard let original = rightDragOriginal else { return }
        let ids = c.selection.contains(note.id) ? c.selection : [note.id]
        let delta = -Int((dy / 2).rounded())
        c.edit(undoable: false) { s in
            for o in original where ids.contains(o.id) {
                if let i = s.clip.notes.firstIndex(where: { $0.id == o.id }) { s.clip.notes[i].velocity = max(1, min(127, o.velocity + delta)) }
            }
        }
        if finished { rightDragOriginal = nil; if ids.count == 1 { c.selection = ids } }
    }

    /// The scroll wheel: with the right button held it swaps tools; alone it scrolls the roll.
    private func wheel(_ delta: CGPoint, _ rightHeld: Bool, _ finished: Bool) {
        if rightHeld {
            wheelTool += delta.y
            let step: CGFloat = 24
            while abs(wheelTool) >= step {
                let dir = wheelTool > 0 ? 1 : -1
                wheelTool -= CGFloat(dir) * step
                let all = Tool.allCases
                let i = (all.firstIndex(of: state.tool) ?? 0) + dir
                c.set { $0.tool = all[((i % all.count) + all.count) % all.count] }
            }
            if finished { wheelTool = 0 }
            return
        }
        if delta.y != 0 { c.setView(lowNote: state.lowNote + Int((delta.y / g.rowH).rounded())) }
        if delta.x != 0 { c.setView(scrollTick: state.scrollTick - Double(delta.x / g.gridW) * ticksVisible) }
    }

    private func drawHandles(_ ctx: inout GraphicsContext) {
        guard state.timeHandles, c.selection.count > 0, let box = selectionBox(), box.width > 8 else { return }
        for xx in [box.minX, box.maxX] {
            let r = CGRect(x: xx - 4, y: box.minY - 6, width: 8, height: box.height + 12)
            ctx.fill(Path(roundedRect: r, cornerRadius: 3), with: .color(Face.playhead))
            ctx.stroke(Path(roundedRect: r, cornerRadius: 3), with: .color(Face.red), lineWidth: 1)
        }
    }

    // MARK: Gestures on the grid

    private func noteAt(_ p: CGPoint) -> Note? {
        for n in state.clip.notes.reversed() where rect(for: n).insetBy(dx: -2, dy: -1).contains(p) { return n }
        return nil
    }

    private var gridGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                // A new touch while an old gesture was cut short (a call, an app switch) starts over.
                if drag.mode != .none, v.startLocation != drag.start { drag = Drag(); if let k = keyHeld { c.keyUp(k); keyHeld = nil } }
                if drag.mode == .none { begin(v.startLocation) }
                update(v.location)
            }
            .onEnded { v in end(v.location) }
    }

    private func begin(_ p: CGPoint) {
        drag = Drag()
        drag.start = p
        drag.original = state.clip.notes
        drag.originalSelection = c.selection
        let hit = noteAt(p)
        c.stampTick = c.snapFloor(max(0, tick(forX: p.x)))
        if c.stampArmed {
            // A finger shows the stamp while it's down and places it when it lifts.
            drag.mode = .stamp
            c.stampPreview = (self.pitch(forY: p.y), c.stampTick ?? 0)
            return
        }
        if let x = closeXRect(), x.insetBy(dx: -4, dy: -4).contains(p) { drag.mode = .closeX; return }

        // Time handles first: the edges of the selection stretch it.
        if state.timeHandles, c.selection.count > 0, let box = selectionBox(), box.width > 8 {
            if abs(p.x - box.maxX) <= 10, p.y >= box.minY - 8, p.y <= box.maxY + 8 { drag.mode = .stretchRight; drag.ids = c.selection; return }
            if abs(p.x - box.minX) <= 10, p.y >= box.minY - 8, p.y <= box.maxY + 8 { drag.mode = .stretchLeft; drag.ids = c.selection; return }
        }

        switch state.tool {
        case .draw, .select:
            if let hit {
                let r = rect(for: hit)
                if c.shiftHeld { c.toggleSelect(hit.id); drag.mode = .cancelled; return }     // ⇧ + tap: add / remove
                if !c.selection.contains(hit.id) { c.selection = [hit.id] }
                drag.ids = c.selection
                drag.mode = (r.maxX - p.x <= 9 && r.width > 18) ? .resize : .move
                if state.tool == .draw { c.keyDown(hit.pitch, velocity: hit.velocity); keyHeld = hit.pitch }
            } else if state.tool == .draw {
                let row = self.pitch(forY: p.y)
                if let id = c.addNote(pitch: row, tick: max(0, tick(forX: p.x))) {
                    drag.ids = [id]
                    drag.original = state.clip.notes
                    drag.mode = .move
                    if let n = state.clip.notes.first(where: { $0.id == id }) { c.keyDown(n.pitch, velocity: n.velocity); keyHeld = n.pitch }
                }
            } else {
                drag.mode = .band
                c.selection = []
            }
        case .paint:
            drag.mode = .paint
            paint(at: p)
        case .erase:
            drag.mode = .erase
            if let hit { c.deleteNotes([hit.id]) }
        case .slice, .join, .mute:
            drag.mode = .scrub
        }
    }

    private func paint(at p: CGPoint) {
        let row = self.pitch(forY: p.y)
        let t = c.snapFloor(max(0, tick(forX: p.x)))
        let snapped = state.scaleLock ? c.scale.snap(row, root: state.scaleRoot) : row
        if let last = drag.lastCell, last.pitch == snapped, last.tick == t { return }
        drag.lastCell = (snapped, t)
        if state.clip.notes.contains(where: { $0.pitch == snapped && $0.start == t }) { return }
        c.addNote(pitch: snapped, tick: t, snap: false)
    }

    // MARK: Pinch

    /// The second finger landing turns the first finger's draw / move back into nothing.
    private func pinchBegan() {
        pinchStartBars = state.barsVisible
        if drag.mode != .none && drag.mode != .cancelled {
            c.edit(undoable: false) { s in s.clip.notes = drag.original }
            c.selection = drag.originalSelection
            drag.mode = .cancelled
            if let k = keyHeld { c.keyUp(k); keyHeld = nil }
        }
    }

    /// Spread = zoom in (fewer bars across), pinch = zoom out (more bars), around the fingers.
    private func pinchChanged(_ scale: CGFloat, _ centre: CGPoint) {
        guard let start = pinchStartBars, scale > 0 else { return }
        c.setZoom(bars: start / Double(scale), anchorX: Double(max(0, min(1, centre.x / g.gridW))))
    }

    private func update(_ p: CGPoint) {
        if drag.mode == .cancelled { return }
        if drag.mode == .stamp {
            c.stampPreview = (self.pitch(forY: p.y), c.snapFloor(max(0, tick(forX: p.x))))
            return
        }
        let dx = p.x - drag.start.x, dy = p.y - drag.start.y
        if abs(dx) > 3 || abs(dy) > 3 { drag.moved = true }
        switch drag.mode {
        case .move:
            guard drag.moved else { return }
            let dTick = Int(Double(dx / g.gridW) * ticksVisible)
            let dPitch = -Int((dy / g.rowH).rounded())
            c.moveNotes(drag.ids, deltaPitch: dPitch, deltaTick: dTick, from: drag.original, commit: false)
            if let held = keyHeld, let first = drag.ids.first, let n = state.clip.notes.first(where: { $0.id == first }), n.pitch != held {
                c.keyUp(held); c.keyDown(n.pitch, velocity: n.velocity); keyHeld = n.pitch
            }
        case .resize:
            let dTick = Int(Double(dx / g.gridW) * ticksVisible)
            c.resizeNotes(drag.ids, deltaTick: dTick, from: drag.original, commit: false)
        case .stretchRight:
            let dTick = Int(Double(dx / g.gridW) * ticksVisible)
            c.stretchSelection(deltaTick: dTick, from: drag.original, commit: false)
        case .stretchLeft:
            // Dragging the left handle moves the block start and squeezes toward the end.
            let dTick = Int(Double(dx / g.gridW) * ticksVisible)
            stretchFromLeft(deltaTick: dTick, commit: false)
        case .band:
            let r = CGRect(x: min(p.x, drag.start.x), y: min(p.y, drag.start.y), width: abs(dx), height: abs(dy))
            drag.bandRect = r
            c.selection = Set(state.clip.notes.filter { rect(for: $0).intersects(r) }.map(\.id))
        case .paint:
            paint(at: p)
        case .erase:
            if let hit = noteAt(p) { c.deleteNotes([hit.id]) }
        default:
            break
        }
    }

    private func stretchFromLeft(deltaTick: Int, commit: Bool) {
        let chosen = drag.original.filter { drag.ids.contains($0.id) }
        guard let first = chosen.map(\.start).min(), let last = chosen.map(\.end).max(), last > first else { return }
        let newFirst = max(0, min(last - Ticks.quarter / 8, first + deltaTick))
        let ratio = Double(last - newFirst) / Double(last - first)
        // Re-use the controller's stretch by anchoring at the end: move so the end stays put.
        c.moveNotes(drag.ids, deltaPitch: 0, deltaTick: 0, from: drag.original, commit: false)
        let shifted = drag.original.map { n -> Note in
            guard drag.ids.contains(n.id) else { return n }
            var m = n
            m.start = last - Int((Double(last - n.start) * ratio).rounded())
            m.length = max(GridGeometry.minNoteTicks, Int((Double(n.length) * ratio).rounded()))
            return m
        }
        c.edit(undoable: commit) { s in
            for m in shifted where drag.ids.contains(m.id) {
                if let i = s.clip.notes.firstIndex(where: { $0.id == m.id }) { s.clip.notes[i].start = max(0, m.start); s.clip.notes[i].length = m.length }
            }
        }
    }

    private func end(_ p: CGPoint) {
        defer { drag = Drag(); if let k = keyHeld { c.keyUp(k); keyHeld = nil } }
        let dx = p.x - drag.start.x, dy = p.y - drag.start.y
        switch drag.mode {
        case .move:
            if drag.moved {
                let dTick = Int(Double(dx / g.gridW) * ticksVisible)
                let dPitch = -Int((dy / g.rowH).rounded())
                // Put the originals back without an undo entry, then commit once with one.
                c.moveNotes(drag.ids, deltaPitch: 0, deltaTick: 0, from: drag.original, commit: false)
                c.moveNotes(drag.ids, deltaPitch: dPitch, deltaTick: dTick, from: drag.original, commit: true)
            } else if state.tool == .select, let hit = noteAt(drag.start) {
                c.selection = [hit.id]
            }
        case .resize:
            let dTick = Int(Double(dx / g.gridW) * ticksVisible)
            c.resizeNotes(drag.ids, deltaTick: 0, from: drag.original, commit: false)
            c.resizeNotes(drag.ids, deltaTick: dTick, from: drag.original, commit: true)
        case .stretchRight:
            let dTick = Int(Double(dx / g.gridW) * ticksVisible)
            c.stretchSelection(deltaTick: 0, from: drag.original, commit: false)
            c.stretchSelection(deltaTick: dTick, from: drag.original, commit: true)
        case .stretchLeft:
            let dTick = Int(Double(dx / g.gridW) * ticksVisible)
            stretchFromLeft(deltaTick: 0, commit: false)
            stretchFromLeft(deltaTick: dTick, commit: true)
        case .band:
            if !drag.moved { c.selection = [] }
        case .closeX:
            if !drag.moved { c.deleteSelection() }
        case .stamp:
            c.placeStamp(root: self.pitch(forY: p.y), tick: max(0, tick(forX: p.x)))
        case .scrub:
            guard let hit = noteAt(drag.start) else { return }
            switch state.tool {
            case .slice: c.slice(hit.id, at: tick(forX: drag.start.x))
            case .join: c.join(c.selection.contains(hit.id) ? c.selection : [hit.id])
            case .mute: c.toggleMute(c.selection.contains(hit.id) ? c.selection : [hit.id])
            default: break
            }
        default:
            break
        }
    }

    // MARK: Keyboard column

    private var keyboard: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Face.keyBlack))
            for row in 0..<(g.rowsVisible + 1) {
                let pitch = state.lowNote + row
                let yy = y(forPitch: pitch)
                let pc = ((pitch % 12) + 12) % 12
                let black = [1, 3, 6, 8, 10].contains(pc)
                let lit = c.litKeys.contains(pitch)
                let r = CGRect(x: 0, y: yy + 0.5, width: black ? size.width * 0.62 : size.width, height: g.rowH - 1)
                let color: Color = lit ? Face.red : (black ? Face.keyBlack : Face.keyWhite)
                ctx.fill(Path(roundedRect: r, cornerRadius: black ? 2 : 1), with: .color(color))
                if !black {
                    ctx.fill(Path(CGRect(x: 0, y: yy + g.rowH - 1, width: size.width, height: 1)), with: .color(Face.keyBlack.opacity(0.6)))
                }
                if pc == 0 {
                    let text = Text(MusicScale.noteName(pitch)).font(Face.font(12, .bold)).foregroundColor(lit ? .white : Face.keyBlack)
                    ctx.draw(text, at: CGPoint(x: size.width - 14, y: yy + g.rowH / 2), anchor: .center)
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if keyScroll == nil && keyHeld == nil {
                    let p = pitch(forY: v.startLocation.y)
                    keyHeld = p
                    c.keyDown(p)
                }
                let dy = v.location.y - v.startLocation.y
                if keyScroll == nil, abs(dy) > 14 {
                    if let k = keyHeld { c.keyUp(k); keyHeld = nil }
                    keyScroll = (v.startLocation.y, state.lowNote)
                }
                if let ks = keyScroll {
                    c.setView(lowNote: ks.lowNote + Int((dy / g.rowH).rounded()))
                }
            }
            .onEnded { _ in
                if let k = keyHeld { c.keyUp(k); keyHeld = nil }
                keyScroll = nil
            })
    }

    // MARK: Ruler

    private var ruler: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Face.ruler))
            guard ticksVisible > 0, ticksVisible.isFinite else { return }
            let ls = x(forTick: Double(state.loopStart)), le = x(forTick: Double(state.loopEnd))
            ctx.fill(Path(CGRect(x: max(0, ls), y: 0, width: max(0, min(size.width, le) - max(0, ls)), height: 2)), with: .color(Face.red))
            // Bar numbers and beat ticks.
            var bar = Int((state.scrollTick / Double(c.barTicks)).rounded(.down))
            while true {
                let t = Double(bar * c.barTicks)
                let xx = x(forTick: t)
                if xx > size.width { break }
                if xx >= -40 {
                    ctx.fill(Path(CGRect(x: xx, y: 0, width: 1, height: size.height)), with: .color(Face.barLine))
                    ctx.draw(Text("\(bar + 1)").font(Face.font(13, .semibold)).foregroundColor(Face.text), at: CGPoint(x: xx + 6, y: size.height / 2), anchor: .leading)
                    let beats = c.barTicks / Ticks.quarter
                    for b in 1..<max(1, beats) {
                        let bx = x(forTick: t + Double(b * Ticks.quarter))
                        ctx.fill(Path(CGRect(x: bx, y: size.height - 8, width: 1, height: 8)), with: .color(Face.beatLine))
                    }
                    if state.barsVisible <= 4.01 {
                        for s in 1..<16 {
                            let sx = x(forTick: t + Double(s * Ticks.quarter / 4))
                            ctx.fill(Path(CGRect(x: sx, y: size.height - 4, width: 1, height: 4)), with: .color(Face.beatLine.opacity(0.7)))
                        }
                    }
                }
                bar += 1
            }
            // Loop handles.
            for (xx, left) in [(ls, true), (le, false)] where xx >= -8 && xx <= size.width + 8 {
                var p = Path()
                if left { p.move(to: CGPoint(x: xx, y: 2)); p.addLine(to: CGPoint(x: xx + 10, y: 2)); p.addLine(to: CGPoint(x: xx, y: 14)) }
                else { p.move(to: CGPoint(x: xx, y: 2)); p.addLine(to: CGPoint(x: xx - 10, y: 2)); p.addLine(to: CGPoint(x: xx, y: 14)) }
                p.closeSubpath()
                ctx.fill(p, with: .color(Face.red))
            }
            // Playhead marker.
            let px = x(forTick: c.playheadTick)
            if px >= 0 && px <= size.width {
                var p = Path()
                p.move(to: CGPoint(x: px - 7, y: size.height - 12)); p.addLine(to: CGPoint(x: px + 7, y: size.height - 12)); p.addLine(to: CGPoint(x: px, y: size.height))
                p.closeSubpath()
                ctx.fill(p, with: .color(Face.playhead))
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { v in
                if rulerDrag == nil {
                    let ls = x(forTick: Double(state.loopStart)), le = x(forTick: Double(state.loopEnd))
                    let mode = abs(v.startLocation.x - ls) <= 12 ? 1 : (abs(v.startLocation.x - le) <= 12 ? 2 : 0)
                    rulerDrag = (mode, v.startLocation.x, state.scrollTick)
                }
                guard let rd = rulerDrag else { return }
                let t = max(0, tick(forX: v.location.x))
                switch rd.mode {
                case 1: c.setLoop(start: SnapValue.beat.snapped(t, barsVisible: 4, barTicks: c.barTicks), end: state.loopEnd)
                case 2: c.setLoop(start: state.loopStart, end: SnapValue.beat.snapped(t, barsVisible: 4, barTicks: c.barTicks))
                default:
                    let dTicks = Double(v.location.x - rd.startX) / Double(g.gridW) * ticksVisible
                    c.setView(scrollTick: rd.scroll - dTicks)
                }
            }
            .onEnded { v in
                if let rd = rulerDrag, rd.mode == 0, abs(v.location.x - rd.startX) < 4 {
                    let t = c.snapTick(max(0, tick(forX: v.location.x)))
                    c.locate(tick: t)
                    c.stampTick = t
                }
                rulerDrag = nil
            })
    }
}
