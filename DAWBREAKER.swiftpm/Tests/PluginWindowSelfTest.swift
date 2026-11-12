// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: plug-in windows' pure rules (Model/PluginWindowLayout.swift), R PLUG-IN WINDOWS
//
// Pure: no Session, no SwiftUI. Also run on Linux by tools/pluginwindows/check.sh. The
// session-level checks (open, tile, tuck, follow) are in PluginWindowSessionSelfTest.

enum PluginWindowSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias L = PluginWindowLayout
        // The grid.
        let grids = [1, 2, 3, 4, 5, 6, 7, 9, 10, 16].map { L.grid(count: $0) }
        check(grids.map(\.columns) == [1, 2, 3, 2, 3, 3, 3, 3, 4, 4] && grids.map(\.rows) == [1, 1, 1, 2, 2, 2, 3, 3, 3, 4],
              "R PLUG-IN WINDOWS: side by side up to 3, then 2 × 2 for 4, 3 × 3 up to 9, 4 × 4 up to 16 (got \(grids))")
        check(L.grid(count: 0) == (0, 0), "R PLUG-IN WINDOWS: no windows, no grid")

        // Tiles fill the workspace without overlapping, column by column.
        let ipad = CGSize(width: 1366, height: 860)
        let four = L.tiles(count: 4, in: ipad)
        check(four.count == 4, "R PLUG-IN WINDOWS: four windows get four cells")
        if four.count == 4 {
            check(four[0].minX == four[1].minX && four[0].minY < four[1].minY && four[2].minX > four[0].maxX && four[2].minY == four[0].minY,
                  "R PLUG-IN WINDOWS: cells fill column by column (MIDI FX down the left, Audio FX down the right)")
        }
        func disjoint(_ r: [CGRect]) -> Bool {
            for i in r.indices { for j in r.indices where j > i { if r[i].intersects(r[j]) { return false } } }
            return true
        }
        for n in 1...16 {
            let t = L.tiles(count: n, in: ipad)
            let inside = t.allSatisfy { $0.minX >= 0 && $0.minY >= 0 && $0.maxX <= ipad.width + 0.001 && $0.maxY <= ipad.height + 0.001 }
            check(t.count == n && inside && disjoint(t), "R PLUG-IN WINDOWS: \(n) windows must tile inside the workspace without overlapping")
        }
        let one = L.tiles(count: 1, in: ipad).first ?? .zero
        check(one.width <= L.maximumCell.width && one.height <= L.maximumCell.height && abs(one.midX - ipad.width / 2) < 1
              && abs(one.maxY - (ipad.height - L.gap)) < 1,
              "R PLUG-IN WINDOWS: one window alone is not blown up; it sits centred on the bottom (got \(one))")
        let small = L.tiles(count: 16, in: CGSize(width: 1024, height: 600))
        check(small.allSatisfy { $0.width >= L.minimumSize.width - 0.001 || $0.width == 1024 },
              "R PLUG-IN WINDOWS: a crowded grid never shrinks a window below its minimum")

        // Order: MIDI FX, instruments, Audio FX; chain order inside each; open order breaks ties.
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let keys = [
            PluginWindowKey(id: a, kind: .audioFX, channelOrder: 0, slot: 9, openOrder: 1),
            PluginWindowKey(id: b, kind: .midiFX, channelOrder: 1, slot: 0, openOrder: 2),
            PluginWindowKey(id: c, kind: .audioFX, channelOrder: 0, slot: 8, openOrder: 3),
            PluginWindowKey(id: d, kind: .instrument, channelOrder: 0, slot: 0, openOrder: 4),
            PluginWindowKey(id: e, kind: .midiFX, channelOrder: 0, slot: 1, openOrder: 5),
        ]
        check(L.ordered(keys) == [e, b, d, c, a], "R PLUG-IN WINDOWS: MIDI FX first, then instruments, then Audio FX, in chain order")

        // Frames: placed windows keep theirs (kept on screen); the rest take their grid cell.
        let mine = CGRect(x: 2000, y: 40, width: 500, height: 300)
        let frames = L.frames(order: [a, b], placed: [b: mine], in: ipad)
        let cells = L.tiles(count: 2, in: ipad)
        check(frames[a] == cells.first && frames[b]?.width == 500 && frames[b]?.maxX == ipad.width,
              "R PLUG-IN WINDOWS: a window moved by hand keeps its size, pulled back on screen; the others keep their cells")

        // Moving and resizing.
        let r = CGRect(x: 100, y: 100, width: 400, height: 300)
        check(L.dragged(r, handle: .move, by: CGSize(width: -500, height: 0), in: ipad).minX == 0,
              "R PLUG-IN WINDOWS: a window never moves off the workspace")
        check(L.dragged(r, handle: .corner, by: CGSize(width: -1000, height: -1000), in: ipad).size == L.minimumSize,
              "R PLUG-IN WINDOWS: a window never gets smaller than its minimum")
        let left = L.dragged(r, handle: .left, by: CGSize(width: -50, height: 0), in: ipad)
        check(left.maxX == r.maxX && left.width == 450, "R PLUG-IN WINDOWS: the left edge moves, the right edge stays")

        // Tucked tabs: MIDI FX and instruments left, Audio FX right, in order, inside the edge.
        check(PluginWindowKind.midiFX.side == .left && PluginWindowKind.instrument.side == .left && PluginWindowKind.audioFX.side == .right,
              "R PLUG-IN WINDOWS: MIDI FX and instruments tuck left, Audio FX right")
        let kinds: [UUID: PluginWindowKind] = [a: .audioFX, b: .midiFX, c: .audioFX, d: .instrument, e: .midiFX]
        let sideOf: (UUID) -> PluginWindowSide = { kinds[$0]?.side ?? .right }
        let order = L.ordered(keys)
        let lt = L.tabs(order: order, side: .left, sideOf: sideOf, in: ipad)
        let rt = L.tabs(order: order, side: .right, sideOf: sideOf, in: ipad)
        check(Set(lt.keys) == [e, b, d] && Set(rt.keys) == [c, a], "R PLUG-IN WINDOWS: every window gets one tab on its own edge")
        check(lt.values.allSatisfy { $0.minX == 0 && $0.width == L.tabWidth } && rt.values.allSatisfy { $0.maxX == ipad.width },
              "R PLUG-IN WINDOWS: tabs sit on the screen's edge")
        if let e1 = lt[e], let b1 = lt[b], let d1 = lt[d] {
            check(e1.maxY <= b1.minY && b1.maxY <= d1.minY, "R PLUG-IN WINDOWS: tabs stack down the edge in the grid's order, never overlapping")
        }
        let many = (0..<30).map { _ in UUID() }
        let crowded = L.tabs(order: many, side: .left, sideOf: { _ in .left }, in: CGSize(width: 1000, height: 700))
        check(crowded.values.allSatisfy { $0.height >= L.tabMinimumHeight && $0.maxY <= 700 },
              "R PLUG-IN WINDOWS: many tabs shrink to fit, never below their minimum, never off screen")

        // Faces scale uniformly, never above 1.
        check(L.faceScale(for: CGSize(width: 2000, height: 2000)) == 1 && abs(L.faceScale(for: CGSize(width: 380, height: 420)) - 0.5) < 1e-9,
              "R PLUG-IN WINDOWS: a face is scaled down to fit a small window (both axes alike), never blown up")

        // Windows tiled above the editor (EditorWindowTiles).
        typealias T = EditorWindowTiles
        let seq = T.Item(key: .sequencer(a), minimum: CGSize(width: 700, height: 380))
        let expr = T.Item(key: .expression, minimum: CGSize(width: 300, height: 240))
        let plug1 = T.Item(key: .plugin(b), minimum: L.minimumSize), plug2 = T.Item(key: .plugin(c), minimum: L.minimumSize)
        let rack = T.Item(key: .rack(d), minimum: CGSize(width: 460, height: 300))
        check(T.height([], width: 1000) == 0 && T.frames([], in: CGRect(x: 0, y: 0, width: 1000, height: 400)).isEmpty,
              "R EDITOR TILES: with no windows nothing is tiled and no room is kept")
        let band = CGRect(x: 300, y: 70, width: 1000, height: 320)
        let two = T.frames([plug1, rack], in: band)
        if let p1 = two[.plugin(b)], let r1 = two[.rack(d)] {
            check(p1.maxX + T.gap <= r1.minX + 0.001 && p1.minY == r1.minY && p1.height == r1.height,
                  "R EDITOR TILES: windows sit side by side in one row, the same height, never overlapping")
            check(abs(p1.minX - (band.minX + T.gap)) < 0.001 && abs(r1.maxX - (band.maxX - T.gap)) < 0.001,
                  "R EDITOR TILES: the row fills the band's width")
            check(p1.minY >= band.minY && p1.maxY <= band.maxY && abs(p1.maxY - (band.maxY - T.gap)) < 0.001,
                  "R EDITOR TILES: the windows fill the band's height, inside it")
            check(r1.width > p1.width, "R EDITOR TILES: a window with a wider minimum gets the wider share")
        } else { check(false, "R EDITOR TILES: both windows must get a tile") }
        check(T.rows([seq, expr, plug1, plug2, rack], width: 1000).count == 3,
              "R EDITOR TILES: windows that don't fit side by side wrap into more rows")
        check(T.height([plug1, rack], width: 1000) == T.gap * 2 + 300,
              "R EDITOR TILES: the room kept is one row at its tallest smallest window")
        let all = [seq, expr, plug1, plug2, rack]
        let tall = CGRect(x: 0, y: 64, width: 1000, height: T.height(all, width: 1000))
        let f = T.frames(all, in: tall)
        let rects = all.compactMap { f[$0.key] }
        var overlap = false
        for i in rects.indices { for j in rects.indices where j > i { if rects[i].insetBy(dx: 0.01, dy: 0.01).intersects(rects[j]) { overlap = true } } }
        check(rects.count == 5 && !overlap && rects.allSatisfy { tall.contains($0.insetBy(dx: 0.01, dy: 0.01)) },
              "R EDITOR TILES: every window gets a tile inside the band, none overlapping")
        check(all.allSatisfy { item in f[item.key].map { $0.width >= item.minimum.width - 0.001 && $0.height >= item.minimum.height - 0.001 } ?? false },
              "R EDITOR TILES: with the room kept every window is at least its smallest size")
        let reading = all.compactMap { f[$0.key] }
        check(zip(reading, reading.dropFirst()).allSatisfy { $0.minY < $1.minY || ($0.minY == $1.minY && $0.minX < $1.minX) },
              "R EDITOR TILES: windows go left to right in order, then on to the next row")
    }
}
