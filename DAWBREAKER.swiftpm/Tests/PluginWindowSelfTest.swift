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

        // Compact window controls: magnify without changing printed plate shape; page
        // both axes to every edge without intercepting the plug-in's own editing gestures.
        check(L.needsFaceMagnifier(CGSize(width: 280, height: 180)) &&
              !L.needsFaceMagnifier(CGSize(width: 926, height: 623)),
              "R PLUG-IN WINDOWS: small faces offer an explicit actual-size control mode")
        let viewport = CGSize(width: 280, height: 136)
        let zoom = L.magnifiedFaceSize(reference: L.faceReference, viewport: viewport)
        check(zoom.width == 760 && zoom.height == 420,
              "R PLUG-IN WINDOWS: magnified controls stay at full design size")
        let scaledPlate = L.magnifiedFaceSize(reference: L.faceReference, viewport: viewport, aspect: 3.5)
        check(abs(scaledPlate.width / scaledPlate.height - 3.5) < 1e-8,
              "R PLUG-IN WINDOWS: magnified vintage plate preserves its analog aspect")
        for (visible, total) in [(viewport.width, zoom.width), (viewport.height, zoom.height)] {
            var v: CGFloat = 0
            for _ in 0..<20 { v = L.facePage(v, direction: 1, viewport: visible, content: total) }
            check(v == 1, "R PLUG-IN WINDOWS: compact control navigation reaches far edge")
            for _ in 0..<20 { v = L.facePage(v, direction: -1, viewport: visible, content: total) }
            check(v == 0, "R PLUG-IN WINDOWS: compact control navigation reaches starting edge")
            check(L.facePage(0.5, direction: 1, viewport: visible, content: visible) == 0,
                  "R PLUG-IN WINDOWS: no phantom panning on an axis that already fits")
        }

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

        // Faceplate windows: open at the plate's size, the plate's shape kept through every resize.
        let fet = WindowPlate(size: CGSize(width: 1896, height: 447), openWidth: 900)
        let tall = WindowPlate(size: CGSize(width: 636, height: 1425), openWidth: 265)
        func shaped(_ r: CGRect, _ p: WindowPlate) -> Bool { abs((r.height - L.titleHeight) * p.aspect - r.width) < 0.01 }
        let id = UUID(), other = UUID()
        let opened = L.frames(order: [other, id], placed: [:], in: ipad, plates: [id: fet])
        check(opened[id].map { $0.width == 900 && shaped($0, fet) } ?? false,
              "R PLUG-IN WINDOWS: a faceplate window opens at the plate's own width and shape (got \(String(describing: opened[id])))")
        check(opened[id].map { CGRect(origin: .zero, size: ipad).contains($0) } ?? false, "R PLUG-IN WINDOWS: a faceplate window opens inside the workspace")
        check(opened[other] == L.tiles(count: 2, in: ipad).first, "R PLUG-IN WINDOWS: other windows keep their grid cells")
        let start = CGRect(x: 100, y: 100, width: 265, height: L.plateHeight(width: 265, tall))
        for (h, d) in [(WindowFrames.Handle.right, CGSize(width: 60, height: 0)), (.left, CGSize(width: -40, height: 0)),
                       (.bottom, CGSize(width: 0, height: 80)), (.corner, CGSize(width: 10, height: 90)), (.corner, CGSize(width: -30, height: 5))] {
            let r = L.dragged(start, handle: h, by: d, in: ipad, plate: tall)
            check(shaped(r, tall) && CGRect(origin: .zero, size: ipad).contains(r),
                  "R PLUG-IN WINDOWS: resizing a faceplate window by \(h) keeps the plate's shape inside the workspace (got \(r))")
        }
        check(L.dragged(start, handle: .left, by: CGSize(width: -40, height: 0), in: ipad, plate: tall).maxX == start.maxX,
              "R PLUG-IN WINDOWS: the left handle keeps the right edge where it is")
        let squashed = L.dragged(start, handle: .right, by: CGSize(width: -1000, height: 0), in: ipad, plate: tall)
        check(squashed.width >= L.minimumSize.width && squashed.height >= L.minimumSize.height && shaped(squashed, tall),
              "R PLUG-IN WINDOWS: a faceplate window never goes under the minimum, shape kept")
        let huge = L.dragged(start, handle: .corner, by: CGSize(width: 3000, height: 3000), in: ipad, plate: tall)
        check(huge.maxY <= ipad.height + 0.01 && shaped(huge, tall), "R PLUG-IN WINDOWS: a faceplate window grows only as far as the workspace allows")
        let nudged = L.fitted(CGRect(x: 900, y: 500, width: 900, height: 200), fet, in: ipad)
        check(shaped(nudged, fet) && CGRect(origin: .zero, size: ipad).contains(nudged), "R PLUG-IN WINDOWS: any frame given to a faceplate window gets the plate's shape back")
        // A drawn face's window opens at 5 : 3 and then takes any shape: width and height move apart.
        let drawn = WindowPlate(size: CGSize(width: 1000, height: 600), openWidth: 1000, anyShape: true)
        let d0 = CGRect(x: 100, y: 100, width: 700, height: 454)
        let wider = L.dragged(d0, handle: .right, by: CGSize(width: 120, height: 0), in: ipad, plate: drawn)
        let taller = L.dragged(d0, handle: .bottom, by: CGSize(width: 0, height: 90), in: ipad, plate: drawn)
        check(wider.width == 820 && wider.height == d0.height && taller.height == 544 && taller.width == d0.width,
              "R PLUG-IN WINDOWS: a drawn face's window resizes width and height apart (got \(wider), \(taller))")
        check(L.fitted(CGRect(x: 50, y: 50, width: 900, height: 300), drawn, in: ipad).size == CGSize(width: 900, height: 300),
              "R PLUG-IN WINDOWS: a drawn face's window keeps the shape it was given")

        // Plate windows open in the room the docks leave: above Quick Track, right of the side panels
        // (a 13-inch workspace with the Library open and Quick Track's 216 pt strip under it).
        let big = CGSize(width: 1366, height: 940)
        let qtRoom = CGRect(x: 320, y: 0, width: big.width - 320, height: big.height - 216)
        func inside(_ r: CGRect?) -> Bool { r.map { qtRoom.insetBy(dx: -0.01, dy: -0.01).contains($0) } ?? false }
        for (p, name) in [(drawn, "drawn"), (fet, "wide"), (tall, "tall")] {
            let pid = UUID()
            let opened = L.frames(order: [pid], placed: [:], in: big, room: qtRoom, plates: [pid: p])[pid]
            check(inside(opened), "R PLUG-IN WINDOWS: a \(name) faceplate window opens above Quick Track and clear of the side panels (got \(String(describing: opened)))")
            check(opened.map { p.anyShape || shaped($0, p) } ?? false, "R PLUG-IN WINDOWS: a \(name) faceplate window opening in the room keeps its shape")
        }
        let several = (0..<4).map { _ in UUID() }
        let grid = L.frames(order: several, placed: [:], in: big, room: qtRoom, plates: Dictionary(uniqueKeysWithValues: several.map { ($0, drawn) }))
        check(several.allSatisfy { inside(grid[$0]) }, "R PLUG-IN WINDOWS: four drawn-face windows all open above Quick Track")
        // A tall plate whose smallest size is taller than the room starts at the room's top, at that size.
        let short = CGRect(x: 0, y: 0, width: ipad.width, height: 500)
        let tid = UUID()
        let squeezed = L.frames(order: [tid], placed: [:], in: ipad, room: short, plates: [tid: tall])[tid]
        check(squeezed.map { $0.minY == 0 && $0.width == L.plateMinimumWidth(tall) && shaped($0, tall) } ?? false,
              "R PLUG-IN WINDOWS: a tall plate too big for the room opens at its smallest, from the room's top (got \(String(describing: squeezed)))")

        // Drawn faces: the front window works every frame, the ones behind less, covered none.
        let (fa, fb, fc, fd) = (UUID(), UUID(), UUID(), UUID())
        let faces = [fa, fb, fc, fd]
        let side = [fa: CGRect(x: 0, y: 0, width: 300, height: 200), fb: CGRect(x: 310, y: 0, width: 300, height: 200),
                    fc: CGRect(x: 620, y: 0, width: 300, height: 200), fd: CGRect(x: 930, y: 0, width: 300, height: 200)]
        let paces = faces.map { PluginFacePace.every($0, order: faces, frames: side) }
        check(paces == [3, 3, 2, 1], "R FACE PACE: front every frame, next every 2nd, the rest every 3rd (got \(paces))")
        var covered = side
        covered[fd] = CGRect(x: -10, y: -10, width: 400, height: 400)
        check(PluginFacePace.every(fa, order: faces, frames: covered) == 0,
              "R FACE PACE: a face wholly under a window in front does no work")
        check(PluginFacePace.every(fd, order: faces, frames: covered) == 1,
              "R FACE PACE: the front face keeps working whatever it covers")
        var partly = side
        partly[fd] = CGRect(x: 100, y: 0, width: 400, height: 400)
        check(PluginFacePace.every(fa, order: faces, frames: partly) == 3,
              "R FACE PACE: a face partly showing keeps working")
        check(PluginFacePace.every(UUID(), order: faces, frames: side) == 1,
              "R FACE PACE: a face whose window isn't listed works every frame")

        // Drawn faces take a new size once it holds still, not on every frame of a move.
        var fr = PluginFaceResize()
        let s0 = CGSize(width: 1000, height: 600)
        check(fr.sized(s0, now: 0) == PluginFaceResize.Step.apply(s0), "R FACE RESIZE: the first size is laid out at once")
        check(fr.sized(s0, now: 1) == PluginFaceResize.Step.none, "R FACE RESIZE: the same size again does nothing")
        var applied = 0, stretched = 0
        for f in 1..<14 {  // a 0.11 s move at 120 frames a second
            let t = 2 + Double(f) / 120
            switch fr.sized(CGSize(width: 1000 - Double(f) * 20, height: 600 - Double(f) * 10), now: t) {
            case .apply: applied += 1
            case .stretch: stretched += 1
            case .none: break
            }
        }
        check(applied == 0 && stretched == 13, "R FACE RESIZE: no layout during a window's move (got \(applied) laid out, \(stretched) stretched)")
        let end = CGSize(width: 1000 - 13 * 20, height: 600 - 13 * 10)
        check(fr.step(now: 2 + 13.0 / 120 + 0.05) != PluginFaceResize.Step.apply(end), "R FACE RESIZE: not laid out before the size holds still")
        check(fr.step(now: 2 + 13.0 / 120 + PluginFaceResize.settle) == PluginFaceResize.Step.apply(end), "R FACE RESIZE: laid out once the size holds still")
        check(fr.laid == end, "R FACE RESIZE: remembers the size it laid out")
        var drag = PluginFaceResize()
        _ = drag.sized(s0, now: 0)
        var laidDuringDrag = 0
        for f in 0..<120 {  // a corner dragged for a second, never still
            if case .apply = drag.sized(CGSize(width: 1000 + Double(f), height: 600), now: 5 + Double(f) / 120) { laidDuringDrag += 1 }
        }
        check((4...6).contains(laidDuringDrag), "R FACE RESIZE: a long drag lays out about 5 times a second (got \(laidDuringDrag))")
    }
}
