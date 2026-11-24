// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: toolbar sections moved by holding their header (Model/ToolbarSectionOrder.swift), R TOOLBAR ORDER
//
// Pure (Foundation only): tools/toolbarorder/check.sh runs it on Linux too.

enum ToolbarOrderSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        let tracks = ToolbarRow.tracks.defaultSections
        check(tracks == ["View", "Tools", "Snap", "Navigate", "Scale"], "R TOOLBAR ORDER: the Tracks row starts View, Tools, Snap, Navigate, Scale")
        check(ToolbarRow.pianoRoll.defaultSections == ["Tools", "Velocity", "Grid", "Scale", "View", "Playback"],
              "R TOOLBAR ORDER: the piano roll row starts Tools, Velocity, Grid, Scale, View, Playback")
        check(Set(ToolbarRow.allCases.map(\.storageKey)).count == ToolbarRow.allCases.count, "R TOOLBAR ORDER: each row keeps its own order")

        // A kept order read back: unknown names dropped, repeats once, missing ones back in place.
        check(ToolbarSectionOrder.merged(saved: [], defaults: tracks) == tracks, "R TOOLBAR ORDER: nothing kept = the default order")
        check(ToolbarSectionOrder.merged(saved: ["Scale", "View", "Tools", "Snap", "Navigate"], defaults: tracks) == ["Scale", "View", "Tools", "Snap", "Navigate"],
              "R TOOLBAR ORDER: a kept order comes back as it was left")
        check(ToolbarSectionOrder.merged(saved: ["Snap", "Gone", "Snap", "View"], defaults: tracks) == ["Snap", "Navigate", "Scale", "View", "Tools"],
              "R TOOLBAR ORDER: old names and repeats dropped, missing sections go back after their default neighbour")
        check(ToolbarSectionOrder.merged(saved: ["Scale"], defaults: tracks).first == "View", "R TOOLBAR ORDER: a missing first section goes back first")

        // Moving.
        check(ToolbarSectionOrder.moved(tracks, id: "View", landing: 4) == ["Tools", "Snap", "Navigate", "Scale", "View"], "R TOOLBAR ORDER: moved to the end")
        check(ToolbarSectionOrder.moved(tracks, id: "Scale", landing: 0) == ["Scale", "View", "Tools", "Snap", "Navigate"], "R TOOLBAR ORDER: moved to the front")
        check(ToolbarSectionOrder.moved(tracks, id: "Nope", landing: 0) == tracks, "R TOOLBAR ORDER: an unknown section moves nothing")

        // A drag over sections of very different widths (room = width + gap).
        let lengths: [String: Double] = ["View": 200, "Tools": 520, "Snap": 220, "Navigate": 210, "Scale": 260]
        check(ToolbarSectionOrder.plan(order: tracks, lengths: lengths, moving: "Gone") == nil, "R TOOLBAR ORDER: no plan for a section not in the row")
        check(ToolbarSectionOrder.plan(order: tracks, lengths: ["View": 200], moving: "View") == nil, "R TOOLBAR ORDER: no plan before every section is measured")
        guard let p = ToolbarSectionOrder.plan(order: tracks, lengths: lengths, moving: "View") else {
            check(false, "R TOOLBAR ORDER: a section drag needs a plan"); return
        }
        check(ToolbarSectionOrder.offsets(p, order: tracks, delta: 20) == ["View": 20],
              "R TOOLBAR ORDER: a short drag moves only the held section")
        // View's trailing edge (200) passes Tools' middle (200 + 260 = 460) after 260 + a bit.
        let o = ToolbarSectionOrder.offsets(p, order: tracks, delta: 300)
        check(o["View"] == 300 && o["Tools"] == -200 && o["Snap"] == nil, "R TOOLBAR ORDER: the section passed slides over by the held section's room, the rest stay")
        check(ToolbarSectionOrder.drop(p, order: tracks, delta: 20).order == tracks, "R TOOLBAR ORDER: let go after a short drag, nothing moves")
        let d = ToolbarSectionOrder.drop(p, order: tracks, delta: 300)
        check(d.order == ["Tools", "View", "Snap", "Navigate", "Scale"], "R TOOLBAR ORDER: let go past the next middle, it lands second")
        // Its new place starts at 520; it was let go at 0 + 300: 220 left to glide (no jump).
        check(abs(d.remainder - (300 - 520)) < 1e-9, "R TOOLBAR ORDER: it glides in from where it was let go")
        let end = ToolbarSectionOrder.drop(p, order: tracks, delta: 10_000)
        check(end.order.last == "View", "R TOOLBAR ORDER: dragged past the end lands last")
        let span = lengths.values.reduce(0, +) - 200
        check(abs(ToolbarSectionOrder.rubberBand(p, delta: span + 100) - (span + 20)) < 1e-9, "R TOOLBAR ORDER: past the end it gives a fifth, never stops dead")
        check(ToolbarSectionOrder.rubberBand(p, delta: 100) == 100, "R TOOLBAR ORDER: inside the row it follows the finger 1:1")
        if let q = ToolbarSectionOrder.plan(order: tracks, lengths: lengths, moving: "Scale") {
            let back = ToolbarSectionOrder.drop(q, order: tracks, delta: -10_000)
            check(back.order.first == "Scale", "R TOOLBAR ORDER: dragged to the front lands first")
            // Every section it passed slid right by its room; landing that order leaves them where they were drawn.
            let shifts = ToolbarSectionOrder.offsets(q, order: tracks, delta: -10_000)
            check(tracks.dropLast().allSatisfy { shifts[$0] == 260 }, "R TOOLBAR ORDER: the sections passed make room, exactly its width")
        } else { check(false, "R TOOLBAR ORDER: a drag from the end needs a plan") }
    }
}
