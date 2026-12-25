// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Plug-in windows: the tiling grid and the side tabs (pure rules)
//
// Every plug-in (MIDI FX, instrument, Audio FX) opens in its own floating window over the
// workspace (UI/FloatingPluginWindows.swift). The rules here decide where the windows sit:
//
//   grid      Windows that have not been moved or resized by hand share one grid that fills
//             the workspace: 1 alone, 2 and 3 side by side, 4 as 2 × 2, 5–6 as 3 × 2, 7–9 as
//             3 × 3, 10–16 as 4 × 4, and so on. Cells are filled column by column, MIDI FX and
//             instruments first, Audio FX last, so MIDI FX sit on the left and Audio FX on the
//             right (signal order). A cell never grows past `maximumCell`; the grid sits
//             centred across and on the bottom of the workspace, so the top of the arrangement
//             stays in view when only a few windows are open.
//   side      HIDE (the ⇤⇥ key on a window's bar) tucks every window into a slim tab on the
//             screen's edge: MIDI FX and instruments on the left, Audio FX on the right.
//             A tab (or Shift-V) brings them back exactly
//             where they were. The tabs are the only thing left on screen; they stack down the
//             edge in the same order as the grid.
//
// Pure: no SwiftUI, no Session. Also run on Linux by tools/pluginwindows/check.sh.

enum PluginWindowKind: Int, Equatable, Comparable {
    case midiFX = 0, instrument = 1, audioFX = 2

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// The edge a tucked window goes to. Instruments go with the MIDI FX that play them (the
    /// left: they come before the Audio FX in the channel's signal order).
    var side: PluginWindowSide { self == .audioFX ? .right : .left }

    var label: String {
        switch self {
        case .midiFX: return "MIDI FX"
        case .instrument: return "INSTRUMENT"
        case .audioFX: return "AUDIO FX"
        }
    }
}

enum PluginWindowSide: Equatable { case left, right }

/// One open window's place in the chain: which kind, on which channel (its order in the
/// project) and which slot. Sorting by this gives the grid's order.
struct PluginWindowKey: Equatable {
    let id: UUID
    let kind: PluginWindowKind
    let channelOrder: Int
    let slot: Int
    /// When it was opened (ties, and windows whose channel is gone).
    let openOrder: Int
}

/// A face drawn from a hardware faceplate (the vintage EQs and compressors): its window opens at
/// the plate's own shape, the plate's edge is the window's edge (no margin, no black bands), and
/// every resize keeps that shape, so the face fills the window at any size.
struct WindowPlate: Equatable {
    /// The plate art's size in pixels: only its shape counts.
    let size: CGSize
    /// The plate's width in points when its window opens.
    let openWidth: CGFloat
    /// The window opens at the plate's shape but then takes any shape: the face lays itself out
    /// again for the window's width and height (the drawn plug-in faces). False for printed plates.
    var anyShape = false
    /// Width over height.
    var aspect: CGFloat { size.width / max(size.height, 1) }
}

enum PluginWindowLayout {
    /// The smallest a window can be made by hand or by the grid.
    static let minimumSize = CGSize(width: 280, height: 180)
    /// The biggest a grid cell gets (one window alone does not fill a whole 13-inch screen).
    static let maximumCell = CGSize(width: 980, height: 620)
    /// Space between windows and round the grid.
    static let gap: CGFloat = 8
    /// The window's title bar (drag it to move the window).
    static let titleHeight: CGFloat = 34
    /// Resize handles inside the window's own edges.
    static let edge: CGFloat = 12
    /// A tucked window's tab on the screen's edge.
    static let tabWidth: CGFloat = 26
    static let tabHeight: CGFloat = 112
    static let tabMinimumHeight: CGFloat = 44
    static let tabGap: CGFloat = 6

    /// Columns and rows for `count` windows: side by side up to 3, then the smallest square
    /// grid that holds them (4 → 2 × 2, 9 → 3 × 3, 16 → 4 × 4).
    static func grid(count: Int) -> (columns: Int, rows: Int) {
        guard count > 0 else { return (0, 0) }
        let columns = count <= 3 ? count : Int(ceil(Double(count).squareRoot()))
        let rows = Int(ceil(Double(count) / Double(columns)))
        return (columns, rows)
    }

    /// The grid's order: MIDI FX, then instruments, then Audio FX; within a kind by channel
    /// and slot (the chain's order), then by when they were opened.
    static func ordered(_ keys: [PluginWindowKey]) -> [UUID] {
        keys.sorted { a, b in
            if a.kind != b.kind { return a.kind < b.kind }
            if a.channelOrder != b.channelOrder { return a.channelOrder < b.channelOrder }
            if a.slot != b.slot { return a.slot < b.slot }
            return a.openOrder < b.openOrder
        }.map(\.id)
    }

    /// The grid cells for `count` windows in a workspace of `bounds`, in fill order (column by
    /// column, top to bottom), each at least `minimumSize` where the workspace allows it.
    static func tiles(count: Int, in bounds: CGSize) -> [CGRect] {
        guard count > 0, bounds.width > 0, bounds.height > 0 else { return [] }
        let (columns, rows) = grid(count: count)
        let cols = CGFloat(columns), rws = CGFloat(rows)
        let cellW = min(maximumCell.width, max(minimumSize.width, (bounds.width - gap * (cols + 1)) / cols))
        let cellH = min(maximumCell.height, max(minimumSize.height, (bounds.height - gap * (rws + 1)) / rws))
        let blockW = cellW * cols + gap * (cols - 1)
        let blockH = cellH * rws + gap * (rws - 1)
        // Centred across, sitting on the bottom (the arrangement's top stays visible).
        let x0 = max(0, (bounds.width - blockW) / 2)
        let y0 = max(0, bounds.height - gap - blockH)
        var out: [CGRect] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            let c = i / rows, r = i % rows
            let x = x0 + CGFloat(c) * (cellW + gap)
            let y = y0 + CGFloat(r) * (cellH + gap)
            out.append(clamp(CGRect(x: x, y: y, width: cellW, height: cellH), in: bounds))
        }
        return out
    }

    /// Each window's frame: its own (moved / resized by hand, kept inside the workspace) or
    /// its grid cell. Windows placed by hand still count in the grid, so a window that comes
    /// back to the grid finds its own cell.
    /// `room`: the part of the workspace the grid fills (clear of the side panels and bottom
    /// docks, `Session.floatingRoom(in:)`); nil = all of it.
    /// `plates`: windows whose face is a faceplate open at the plate's own size, centred on
    /// their cell, and always keep its shape.
    static func frames(order: [UUID], placed: [UUID: CGRect], in bounds: CGSize, room: CGRect? = nil,
                       plates: [UUID: WindowPlate] = [:]) -> [UUID: CGRect] {
        let area = room ?? CGRect(origin: .zero, size: bounds)
        let cells = tiles(count: order.count, in: area.size).map { $0.offsetBy(dx: area.minX, dy: area.minY) }
        var out: [UUID: CGRect] = [:]
        for (i, id) in order.enumerated() {
            if let p = placed[id] { out[id] = plates[id].map { fitted(p, $0, in: bounds) } ?? clamp(p, in: bounds) }
            else if i < cells.count { out[id] = plates[id].map { plateFrame($0, centredOn: cells[i], in: bounds, room: area) } ?? cells[i] }
        }
        return out
    }

    /// The tabs of tucked windows on one edge, top to bottom in `order`'s order. They shrink to
    /// fit the edge when there are many (never below `tabMinimumHeight`).
    static func tabs(order: [UUID], side: PluginWindowSide, sideOf: (UUID) -> PluginWindowSide, in bounds: CGSize) -> [UUID: CGRect] {
        let ids = order.filter { sideOf($0) == side }
        guard !ids.isEmpty, bounds.width > 0, bounds.height > 0 else { return [:] }
        let n = CGFloat(ids.count)
        let room = bounds.height - tabGap * (n + 1)
        let h = max(tabMinimumHeight, min(tabHeight, room / n))
        let x = side == .left ? 0 : bounds.width - tabWidth
        var out: [UUID: CGRect] = [:]
        for (i, id) in ids.enumerated() {
            let y = min(tabGap + CGFloat(i) * (h + tabGap), max(0, bounds.height - h))
            out[id] = CGRect(x: x, y: y, width: tabWidth, height: h)
        }
        return out
    }

    /// A frame kept inside `bounds` and at least the minimum size (as much of it as fits).
    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect { WindowFrames.clamp(r, in: bounds, minimum: minimumSize) }

    typealias Handle = WindowFrames.Handle

    /// A drag of `d` on `handle` from the frame `r`, kept inside `bounds`.
    static func dragged(_ r: CGRect, handle: Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }

    // MARK: Plate windows (a face that is a hardware faceplate)

    /// The window's height for a plate `width` points wide: the title bar and the plate.
    static func plateHeight(width: CGFloat, _ p: WindowPlate) -> CGFloat { titleHeight + width / p.aspect }

    /// The narrowest a plate window gets: the window minimum both ways, the plate's shape kept.
    static func plateMinimumWidth(_ p: WindowPlate) -> CGFloat {
        max(minimumSize.width, (minimumSize.height - titleHeight) * p.aspect)
    }

    /// A plate window `width` wide (at least its minimum, at most what fits `room`), shape kept.
    static func plateSize(width: CGFloat, _ p: WindowPlate, room: CGSize) -> CGSize {
        let widest = min(room.width, (room.height - titleHeight) * p.aspect)
        let w = max(min(width, widest), min(plateMinimumWidth(p), room.width))
        return CGSize(width: w, height: plateHeight(width: w, p))
    }

    /// A plate window opening: its own size (at most what fits `room`), centred on its grid cell,
    /// inside `room`: the part of the workspace clear of the side panels and bottom docks
    /// (`Session.floatingRoom(in:)`), so it opens above Quick Track, never under it. nil = the
    /// whole workspace.
    static func plateFrame(_ p: WindowPlate, centredOn cell: CGRect, in bounds: CGSize, room: CGRect? = nil) -> CGRect {
        let area = room ?? CGRect(origin: .zero, size: bounds)
        let s = plateSize(width: p.openWidth, p, room: area.size)
        let x = min(max(cell.midX - s.width / 2, area.minX), max(area.minX, area.maxX - s.width))
        let y = min(max(cell.midY - s.height / 2, area.minY), max(area.minY, area.maxY - s.height))
        return fitted(CGRect(x: x, y: y, width: s.width, height: s.height), p, in: bounds)
    }

    /// Any frame for a plate window: the plate's shape restored from its width (or from its
    /// height, when that is what limits it), then kept inside the workspace.
    static func fitted(_ r: CGRect, _ p: WindowPlate, in bounds: CGSize) -> CGRect {
        if p.anyShape { return clamp(r, in: bounds) }
        let w = min(r.width, (r.height - titleHeight) * p.aspect)
        let s = plateSize(width: w, p, room: bounds)
        guard bounds.width > 0, bounds.height > 0 else { return CGRect(origin: r.origin, size: s) }
        let x = min(max(r.minX, 0), max(0, bounds.width - s.width))
        let y = min(max(r.minY, 0), max(0, bounds.height - s.height))
        return CGRect(x: x, y: y, width: s.width, height: s.height)
    }

    /// A drag on a plate window's handle: it grows and shrinks with its shape kept. Left / right
    /// and the corner follow the finger across; the bottom edge (and the corner when the finger
    /// went more down than across) follows it down. The edge opposite the handle stays put.
    static func dragged(_ r: CGRect, handle: Handle, by d: CGSize, in bounds: CGSize, plate p: WindowPlate?) -> CGRect {
        guard let p, !p.anyShape, handle != .move else { return dragged(r, handle: handle, by: d, in: bounds) }
        let byWidth: CGFloat, byHeight = (r.height + d.height - titleHeight) * p.aspect
        switch handle {
        case .left: byWidth = r.width - d.width
        default: byWidth = r.width + d.width
        }
        let w: CGFloat
        switch handle {
        case .bottom: w = byHeight
        case .corner: w = abs(byWidth - r.width) >= abs(byHeight - r.width) ? byWidth : byHeight
        default: w = byWidth
        }
        let anchoredRight = handle == .left
        let room = CGSize(width: anchoredRight ? r.maxX : bounds.width - r.minX, height: bounds.height - r.minY)
        let s = plateSize(width: w, p, room: room)
        return CGRect(x: anchoredRight ? r.maxX - s.width : r.minX, y: r.minY, width: s.width, height: s.height)
    }

    // MARK: Faces scaled to fit

    /// The room a built-in face is laid out in before it is scaled: about the Plug-ins dock's
    /// size, where the faces were made to look right.
    static let faceReference = CGSize(width: 760, height: 420)

    /// Below this fitted size, a 44-point control would be only 33 points across. Show an
    /// explicit actual-size/pan mode, rather than forcing a user to resize a tiled window.
    static let compactFaceScale: CGFloat = 0.75

    static func needsFaceMagnifier(_ size: CGSize) -> Bool {
        size.width > 0 && size.height > 0 && faceScale(for: size) < compactFaceScale
    }

    /// Size of the unscaled face in the magnified viewport. Printed plates retain their aspect.
    static func magnifiedFaceSize(reference: CGSize, viewport: CGSize, aspect: CGFloat? = nil) -> CGSize {
        if let aspect, aspect.isFinite, aspect > 0 {
            let w = max(reference.width, reference.height * aspect, viewport.width, viewport.height * aspect)
            return CGSize(width: w, height: w / aspect)
        }
        return CGSize(width: max(reference.width, viewport.width), height: max(reference.height, viewport.height))
    }

    /// Page-sized explicit navigation: the remainder is always reachable, with a little overlap
    /// to retain orientation. No scroll gesture competing with a plug-in knob or graph drag.
    static func facePage(_ position: CGFloat, direction: CGFloat, viewport: CGFloat, content: CGFloat) -> CGFloat {
        let travel = max(0, content - viewport)
        guard travel > 0 else { return 0 }
        return min(max(position + direction * min(1, 0.8 * viewport / travel), 0), 1)
    }

    /// The uniform scale for a face in a window body of `size` (never above 1: a big window
    /// gives the face more room instead of blowing it up). Width and height scale together, so
    /// a face is never stretched.
    static func faceScale(for size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1 }
        return min(1, size.width / faceReference.width, size.height / faceReference.height)
    }
}

// MARK: - Moving and resizing any floating window (plug-in, Efx Rack, Step Sequencer, Strum & Expression)
//
// The touch side (title bar, edge handles, corner grip) is UI/FloatingWindowChrome.swift.

enum WindowFrames {
    /// The frame kept inside `bounds` and at least `minimum` (as much of it as fits).
    static func clamp(_ r: CGRect, in bounds: CGSize, minimum: CGSize) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return r }
        let w = min(max(r.width, minimum.width), bounds.width)
        let h = min(max(r.height, minimum.height), bounds.height)
        let x = min(max(r.minX, 0), bounds.width - w)
        let y = min(max(r.minY, 0), bounds.height - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// B opening Quick Track: a floating window reaching below Quick Track's top bar (`top`)
    /// moves up just enough to sit above it, same width and place across. If it is taller than
    /// the room above, it starts at the workspace's top and gets shorter (never under
    /// `minimumHeight`). nil = already clear, it stays where it is. A nudge, never a fixed place:
    /// the window is still dragged and resized anywhere afterwards.
    static func cleared(_ r: CGRect, above top: CGFloat, minimumHeight: CGFloat) -> CGRect? {
        guard top > 0, r.maxY > top else { return nil }
        let h = max(minimumHeight, min(r.height, top))
        let out = CGRect(x: r.minX, y: max(0, top - h), width: r.width, height: h)
        return out == r ? nil : out
    }

    /// V opening the Fader window: a floating window reaching left of the Fader window's right
    /// edge (`left`) moves right just enough to sit past it, same height and place down. If it is
    /// wider than the room to the right, it starts at that edge and gets narrower (never under
    /// `minimumWidth`). nil = already clear, it stays where it is. A nudge, never a fixed place.
    static func cleared(_ r: CGRect, rightOf left: CGFloat, width bounds: CGFloat, minimumWidth: CGFloat) -> CGRect? {
        guard left > 0, r.minX < left else { return nil }
        let w = max(minimumWidth, min(r.width, bounds - left))
        let out = CGRect(x: left, y: r.minY, width: w, height: r.height)
        return out == r ? nil : out
    }

    /// Both docked windows at once: past the Fader window's right edge (`left`, nil = closed),
    /// then above Quick Track's top bar (`top`, nil = not showing). nil = already clear of both.
    static func cleared(_ r: CGRect, rightOf left: CGFloat?, above top: CGFloat?, in bounds: CGSize, minimum: CGSize) -> CGRect? {
        var out = r
        if let left, let c = cleared(out, rightOf: left, width: bounds.width, minimumWidth: minimum.width) { out = c }
        if let top, let c = cleared(out, above: top, minimumHeight: minimum.height) { out = c }
        return out == r ? nil : out
    }

    enum Handle: Equatable { case move, left, right, bottom, corner }

    /// A drag of `d` on `handle` from the frame `r`, kept inside `bounds`, never under `minimum`.
    static func dragged(_ r: CGRect, handle: Handle, by d: CGSize, in bounds: CGSize, minimum: CGSize) -> CGRect {
        var out = r
        switch handle {
        case .move:
            out.origin.x += d.width
            out.origin.y += d.height
        case .right:
            out.size.width = min(max(r.width + d.width, minimum.width), bounds.width - r.minX)
        case .bottom:
            out.size.height = min(max(r.height + d.height, minimum.height), bounds.height - r.minY)
        case .corner:
            out.size.width = min(max(r.width + d.width, minimum.width), bounds.width - r.minX)
            out.size.height = min(max(r.height + d.height, minimum.height), bounds.height - r.minY)
        case .left:
            // The right edge stays put; the left edge follows the finger.
            let right = r.maxX
            let x = min(max(r.minX + d.width, 0), right - minimum.width)
            out.origin.x = x
            out.size.width = right - x
        }
        return clamp(out, in: bounds, minimum: minimum)
    }
}

// MARK: - How often a drawn face works, and when it takes a new size (pure rules)
//
// Every drawn face (UI/PluginWebFace.swift) feeds its page the slot's sound and redraws its
// whole screen each frame, so several open windows multiply that work. Two rules keep it in hand:
//
//   pace      The front plug-in window works every frame (60 a second). The one behind it works
//             every 2nd frame (30), every other window every 3rd (20). A window wholly covered by
//             windows in front of it does no work at all until it shows again.
//   resize    A window that is moving into place (opening, the grid re-tiling, a drag) does not
//             lay its face out again on every frame of the move: the face is stretched to the
//             window and laid out once the size has held still for `settle`, or every `most`
//             while a hand keeps dragging a corner.

enum PluginFacePace {
    /// Frames per piece of work: 1 = every frame, 2 = every 2nd, 3 = every 3rd; 0 = none (covered).
    /// `order`: the shown plug-in windows, back to front. `frames`: their frames on screen.
    static func every(_ id: UUID, order: [UUID], frames: [UUID: CGRect]) -> Int {
        guard let at = order.lastIndex(of: id) else { return 1 }
        let front = order.suffix(from: at + 1)
        if let mine = frames[id], front.contains(where: { frames[$0]?.contains(mine) == true }) { return 0 }
        switch front.count {
        case 0: return 1
        case 1: return 2
        default: return 3
        }
    }
}

struct PluginFaceResize: Equatable {
    /// How long a size holds still before the face is laid out for it.
    static let settle = 0.08
    /// While the size keeps changing, the longest the face waits before laying out again.
    static let most = 0.2

    enum Step: Equatable {
        /// Lay the face out at this size now.
        case apply(CGSize)
        /// Stretch the face's last layout over the window; ask again after `after` seconds.
        case stretch(after: Double)
        /// Nothing to do.
        case none
    }

    /// The size the face was last laid out at (nil = never).
    private(set) var laid: CGSize?
    /// The size the window has now.
    private var wanted: CGSize?
    /// When the size last changed.
    private var lastChange = 0.0
    /// Since when the face has been stretched (the first change after it was laid out, or its
    /// last layout during a long drag).
    private var since = 0.0

    /// The window's size is `size` at time `now` (seconds).
    mutating func sized(_ size: CGSize, now: Double) -> Step {
        guard size.width > 0, size.height > 0 else { return .none }
        if size != wanted {
            if wanted == laid { since = now }
            wanted = size
            lastChange = now
        }
        return step(now: now)
    }

    /// The time `now` has come (a timer asked again).
    mutating func step(now: Double) -> Step {
        guard let size = wanted, size != laid else { return .none }
        // The first size, a size that has held still, and a long drag's latest size are laid out.
        if laid == nil || now - lastChange >= Self.settle || now - since >= Self.most {
            laid = size
            since = now
            return .apply(size)
        }
        let wait = min(Self.settle - (now - lastChange), Self.most - (now - since))
        return .stretch(after: max(wait, 0.005))
    }
}
