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

        // A side panel or bottom dock open: the grid fills the room they leave, placed windows stay.
        let room = CGRect(x: 400, y: 0, width: ipad.width - 400, height: ipad.height - 300)
        let inRoom = L.frames(order: [a, b], placed: [b: mine], in: ipad, room: room)
        check(inRoom[a].map { room.contains($0) } == true && inRoom[b] == frames[b],
              "R PLUG-IN WINDOWS: grid windows sit right of the side panels and above the docks; a window moved by hand stays")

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

        // B: a window over Quick Track moves up just enough to sit above its top bar.
        let qtTop: CGFloat = 600
        check(WindowFrames.cleared(CGRect(x: 40, y: 100, width: 400, height: 300), above: qtTop, minimumHeight: 180) == nil,
              "R PLUG-IN WINDOWS: a window already above Quick Track stays where it is")
        check(WindowFrames.cleared(CGRect(x: 40, y: 450, width: 400, height: 300), above: qtTop, minimumHeight: 180) == CGRect(x: 40, y: 300, width: 400, height: 300),
              "R PLUG-IN WINDOWS: a window over Quick Track moves up just enough, same size and place across")
        check(WindowFrames.cleared(CGRect(x: 40, y: 20, width: 400, height: 800), above: qtTop, minimumHeight: 180) == CGRect(x: 40, y: 0, width: 400, height: 600),
              "R PLUG-IN WINDOWS: a window taller than the room above Quick Track starts at the top and gets shorter")
        check(WindowFrames.cleared(CGRect(x: 0, y: 50, width: 400, height: 300), above: 120, minimumHeight: 180)?.height == 180,
              "R PLUG-IN WINDOWS: a window cleared from Quick Track never gets shorter than its minimum")

        // V: a window over the Fader window moves right just enough to sit past its edge.
        let faderRight: CGFloat = 64, wide = CGSize(width: 1200, height: 800), least = CGSize(width: 280, height: 180)
        check(WindowFrames.cleared(CGRect(x: 100, y: 40, width: 400, height: 300), rightOf: faderRight, width: 1200, minimumWidth: 280) == nil,
              "R PLUG-IN WINDOWS: a window already past the Fader window stays where it is")
        check(WindowFrames.cleared(CGRect(x: 10, y: 40, width: 400, height: 300), rightOf: faderRight, width: 1200, minimumWidth: 280) == CGRect(x: 64, y: 40, width: 400, height: 300),
              "R PLUG-IN WINDOWS: a window over the Fader window moves right just enough, same size and place down")
        check(WindowFrames.cleared(CGRect(x: 0, y: 40, width: 1180, height: 300), rightOf: faderRight, width: 1200, minimumWidth: 280) == CGRect(x: 64, y: 40, width: 1136, height: 300),
              "R PLUG-IN WINDOWS: a window wider than the room past the Fader window starts at its edge and gets narrower")
        check(WindowFrames.cleared(CGRect(x: 0, y: 40, width: 300, height: 300), rightOf: 1000, width: 1200, minimumWidth: 280)?.width == 280,
              "R PLUG-IN WINDOWS: a window cleared from the Fader window never gets narrower than its minimum")
        // V and B together: past the Fader window and above Quick Track.
        check(WindowFrames.cleared(CGRect(x: 10, y: 450, width: 400, height: 300), rightOf: faderRight, above: qtTop, in: wide, minimum: least) == CGRect(x: 64, y: 300, width: 400, height: 300),
              "R PLUG-IN WINDOWS: with both open, a window clears the Fader window and Quick Track")
        check(WindowFrames.cleared(CGRect(x: 100, y: 100, width: 400, height: 300), rightOf: faderRight, above: qtTop, in: wide, minimum: least) == nil,
              "R PLUG-IN WINDOWS: with both open, a window clear of both stays where it is")
        check(WindowFrames.cleared(CGRect(x: 10, y: 450, width: 400, height: 300), rightOf: nil, above: qtTop, in: wide, minimum: least) == CGRect(x: 10, y: 300, width: 400, height: 300),
              "R PLUG-IN WINDOWS: with the Fader window closed, only Quick Track is cleared")
    }
}
