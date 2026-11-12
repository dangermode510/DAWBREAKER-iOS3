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
    static func frames(order: [UUID], placed: [UUID: CGRect], in bounds: CGSize) -> [UUID: CGRect] {
        let cells = tiles(count: order.count, in: bounds)
        var out: [UUID: CGRect] = [:]
        for (i, id) in order.enumerated() {
            if let p = placed[id] { out[id] = clamp(p, in: bounds) }
            else if i < cells.count { out[id] = cells[i] }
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

    // MARK: Faces scaled to fit

    /// The room a built-in face is laid out in before it is scaled: about the Plug-ins dock's
    /// size, where the faces were made to look right.
    static let faceReference = CGSize(width: 760, height: 420)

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

// MARK: - Windows tiled above the editor
//
// While the piano roll or the audio editor is open in its dock, every floating window that shows
// (Step Sequencer, Strum & Expression, the plug-in windows, the Efx Rack) leaves the editor clear:
// the windows tile together in the band between the Tracks area's focus strip and the editor's
// bar, left to right in that order. They share the band: side by side while their smallest
// widths fit, in more rows when not; each row takes a share of the band's height in proportion
// to its tallest window's smallest height, each window a share of its row's width in proportion
// to its smallest width. The docks leave the band at least `height` tall (Session.dockLayout).
// While tiled the windows don't move or resize by hand; closing the editor lets every window go
// back to where it was.

/// A floating window, for the tiles above the editor.
enum FloatingWindowKey: Hashable {
    case sequencer(UUID)
    case expression
    case plugin(UUID)
    case rack(UUID)
}

enum EditorWindowTiles {
    struct Item: Equatable {
        let key: FloatingWindowKey
        let minimum: CGSize
    }

    static let gap = PluginWindowLayout.gap

    /// The items in rows, in order: each row holds as many as fit side by side at their
    /// smallest widths (always at least one).
    static func rows(_ items: [Item], width: CGFloat) -> [[Item]] {
        var out: [[Item]] = []
        var row: [Item] = []
        var used = gap
        for item in items {
            let need = item.minimum.width + gap
            if !row.isEmpty && used + need > width {
                out.append(row)
                row = []
                used = gap
            }
            row.append(item)
            used += need
        }
        if !row.isEmpty { out.append(row) }
        return out
    }

    /// The band height the windows need in a band `width` wide: every row at its tallest
    /// window's smallest height, gaps included (0 with no windows).
    static func height(_ items: [Item], width: CGFloat) -> CGFloat {
        let r = rows(items, width: width)
        guard !r.isEmpty else { return 0 }
        return r.reduce(gap) { $0 + rowMinimum($1) + gap }
    }

    /// Every window's frame in `band` (the workspace's coordinates).
    static func frames(_ items: [Item], in band: CGRect) -> [FloatingWindowKey: CGRect] {
        let r = rows(items, width: band.width)
        guard !r.isEmpty, band.width > 0, band.height > 0 else { return [:] }
        let rowMins = r.map(rowMinimum)
        let totalMin = rowMins.reduce(0, +)
        let freeH = max(0, band.height - gap * CGFloat(r.count + 1))
        var out: [FloatingWindowKey: CGRect] = [:]
        var y = band.minY + gap
        for (i, row) in r.enumerated() {
            let h = totalMin > 0 ? freeH * rowMins[i] / totalMin : freeH / CGFloat(r.count)
            let minW = row.reduce(0) { $0 + $1.minimum.width }
            let freeW = max(0, band.width - gap * CGFloat(row.count + 1))
            var x = band.minX + gap
            for item in row {
                let w = minW > 0 ? freeW * item.minimum.width / minW : freeW / CGFloat(row.count)
                out[item.key] = CGRect(x: x, y: y, width: w, height: h)
                x += w + gap
            }
            y += h + gap
        }
        return out
    }

    private static func rowMinimum(_ row: [Item]) -> CGFloat { row.map(\.minimum.height).max() ?? 0 }
}
