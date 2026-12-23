// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Folding, reorderable menu sections (the rules)
//
// A long context menu (the audio clip menu) is split into sections. Each section's header folds
// it, and a hold on the header then a drag moves the whole section up or down the menu. The
// order and the folds are kept on this iPad per menu (UI/DAWMenuSections.swift draws them).
// Pure Swift so tools/menusections/check.sh runs these rules on Linux.

enum MenuSectionOrder {
    /// The order to draw: the saved order, minus sections the menu no longer has, with any new
    /// section added at the place it has in the menu's own order (after the known section before
    /// it), so a section that appears later never lands at the bottom by accident.
    static func merged(saved: [String], known: [String]) -> [String] {
        let knownSet = Set(known)
        var out: [String] = []
        var seen = Set<String>()
        for id in saved where knownSet.contains(id) && !seen.contains(id) {
            out.append(id); seen.insert(id)
        }
        for (i, id) in known.enumerated() where !seen.contains(id) {
            // After the nearest section before it in the menu's own order that is already placed.
            let before = known[..<i].reversed().first { seen.contains($0) }
            let at = before.flatMap { b in out.firstIndex(of: b).map { $0 + 1 } } ?? 0
            out.insert(id, at: at); seen.insert(id)
        }
        return out
    }

    /// Where the section at `from` lands when its header has been dragged `dy` points (down is
    /// positive), given every section's drawn height in the current order. It passes a neighbour
    /// once its leading edge crosses that neighbour's middle.
    static func target(from: Int, heights: [Double], dy: Double) -> Int {
        guard heights.indices.contains(from) else { return from }
        var index = from
        var travelled = dy
        if dy > 0 {
            while index + 1 < heights.count {
                guard travelled > heights[index + 1] / 2 else { break }
                travelled -= heights[index + 1]
                index += 1
            }
        } else if dy < 0 {
            while index > 0 {
                guard -travelled > heights[index - 1] / 2 else { break }
                travelled += heights[index - 1]
                index -= 1
            }
        }
        return index
    }

    /// How far the section at `index` slides aside while the one at `from` is held over `to`:
    /// the sections it passed move by its height the other way, the rest stay.
    static func shift(index: Int, from: Int, to: Int, draggedHeight: Double) -> Double {
        if index == from { return 0 }
        if from < to, index > from, index <= to { return -draggedHeight }
        if to < from, index >= to, index < from { return draggedHeight }
        return 0
    }

    /// The order after the section at `from` is dropped at `to`.
    static func moved(_ order: [String], from: Int, to: Int) -> [String] {
        guard order.indices.contains(from), order.indices.contains(to), from != to else { return order }
        var out = order
        let id = out.remove(at: from)
        out.insert(id, at: to)
        return out
    }

    /// Accessibility Move Up / Move Down: one place, kept inside the menu.
    static func nudged(_ order: [String], id: String, by step: Int) -> [String] {
        guard let i = order.firstIndex(of: id) else { return order }
        return moved(order, from: i, to: min(max(i + step, 0), order.count - 1))
    }
}

enum MenuSectionOrderSelfTest {
    static func failures() -> [String] {
        var out: [String] = []
        func check(_ ok: Bool, _ msg: String) { if !ok { out.append(msg) } }
        let known = ["clip", "position", "tempo", "audio", "edit"]
        check(MenuSectionOrder.merged(saved: [], known: known) == known, "nothing saved: the menu's own order")
        check(MenuSectionOrder.merged(saved: ["tempo", "clip", "position", "audio", "edit"], known: known) == ["tempo", "clip", "position", "audio", "edit"],
              "a saved order is kept")
        check(MenuSectionOrder.merged(saved: ["tempo", "gone", "clip", "tempo"], known: ["clip", "tempo"]) == ["tempo", "clip"],
              "a section the menu dropped (or a repeat) leaves the order")
        check(MenuSectionOrder.merged(saved: ["tempo", "clip"], known: ["clip", "new", "tempo"]) == ["tempo", "clip", "new"],
              "a new section lands after the section before it in the menu's own order")
        check(MenuSectionOrder.merged(saved: ["tempo", "clip"], known: ["first", "clip", "tempo"]) == ["first", "tempo", "clip"],
              "a new first section lands at the top")

        let h: [Double] = [100, 40, 60, 80]
        check(MenuSectionOrder.target(from: 0, heights: h, dy: 0) == 0, "no drag, no move")
        check(MenuSectionOrder.target(from: 0, heights: h, dy: 19) == 0, "under half the neighbour's height: stays")
        check(MenuSectionOrder.target(from: 0, heights: h, dy: 21) == 1, "past half the neighbour's height: passes it")
        check(MenuSectionOrder.target(from: 0, heights: h, dy: 40 + 31) == 2, "past the next one's middle too: two places")
        check(MenuSectionOrder.target(from: 0, heights: h, dy: 5000) == 3, "dragged far down: the bottom")
        check(MenuSectionOrder.target(from: 3, heights: h, dy: -29) == 3, "up, under half: stays")
        check(MenuSectionOrder.target(from: 3, heights: h, dy: -31) == 2, "up, past half: passes it")
        check(MenuSectionOrder.target(from: 3, heights: h, dy: -5000) == 0, "dragged far up: the top")
        check(MenuSectionOrder.target(from: 9, heights: h, dy: 50) == 9, "an index outside the menu stays put")

        check(MenuSectionOrder.shift(index: 1, from: 0, to: 2, draggedHeight: 100) == -100
              && MenuSectionOrder.shift(index: 2, from: 0, to: 2, draggedHeight: 100) == -100
              && MenuSectionOrder.shift(index: 3, from: 0, to: 2, draggedHeight: 100) == 0, "dragging down: the passed sections rise by its height")
        check(MenuSectionOrder.shift(index: 1, from: 3, to: 1, draggedHeight: 80) == 80
              && MenuSectionOrder.shift(index: 0, from: 3, to: 1, draggedHeight: 80) == 0, "dragging up: the passed sections drop by its height")
        check(MenuSectionOrder.shift(index: 0, from: 0, to: 2, draggedHeight: 100) == 0, "the held section follows the pointer, not the shift")

        check(MenuSectionOrder.moved(["a", "b", "c", "d"], from: 0, to: 2) == ["b", "c", "a", "d"], "drop moves the section")
        check(MenuSectionOrder.moved(["a", "b", "c", "d"], from: 3, to: 0) == ["d", "a", "b", "c"], "drop moves the section up")
        check(MenuSectionOrder.moved(["a", "b"], from: 0, to: 5) == ["a", "b"], "a drop outside the menu changes nothing")
        check(MenuSectionOrder.nudged(["a", "b", "c"], id: "a", by: -1) == ["a", "b", "c"]
              && MenuSectionOrder.nudged(["a", "b", "c"], id: "a", by: 1) == ["b", "a", "c"], "Move Up / Move Down stay inside the menu")

        // Drag then drop agrees with the slide: the dropped order puts each section where it was drawn.
        let order = ["a", "b", "c", "d"]
        for from in 0..<4 { for dy in stride(from: -300.0, through: 300.0, by: 7) {
            let to = MenuSectionOrder.target(from: from, heights: h, dy: dy)
            let after = MenuSectionOrder.moved(order, from: from, to: to)
            var top = 0.0, slidTops: [String: Double] = [:]
            for (i, id) in order.enumerated() {
                slidTops[id] = top + MenuSectionOrder.shift(index: i, from: from, to: to, draggedHeight: h[from]); top += h[i]
            }
            var newTop = 0.0, ok = true
            for id in after {
                let i = order.firstIndex(of: id)!
                if id != order[from], abs(slidTops[id]! - newTop) > 1e-9 { ok = false }
                newTop += h[i]
            }
            if !ok { out.append("drop from \(from) by \(dy): a section jumps when the drag ends"); break }
        } }
        return out
    }
}
