// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: windows keep their own touches; Shift-V hides and shows the pop-up windows
//
// Pure (Model/GestureShieldRule.swift, Model/PopUpWindows.swift, Model/WindowStack.swift): run in the app by
// R ROLL TWO-FINGER and on Linux by tools/windowisolation/check.sh.

enum WindowIsolationSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        typealias G = GestureShieldRule
        let rack = UUID(), plugin = UUID()
        let shields: [UUID: CGRect] = [rack: CGRect(x: 100, y: 400, width: 600, height: 300),
                                       plugin: CGRect(x: 500, y: 100, width: 400, height: 400)]
        let inRack = CGPoint(x: 200, y: 500), inBoth = CGPoint(x: 600, y: 450), clear = CGPoint(x: 1000, y: 50)
        check(G.covering(inRack, shields: shields) == [rack] && G.covering(inBoth, shields: shields) == [rack, plugin]
              && G.covering(clear, shields: shields).isEmpty,
              "R WINDOWS: the windows over a point are exactly the ones whose frames hold it")
        // The FX rack floating over the arrangement: a hold while reordering its units.
        check(!G.answers(layer: nil, covering: [rack]),
              "R WINDOWS: a hold or right-click in the FX rack never opens the arrangement's menu behind it")
        check(G.answers(layer: rack, covering: [rack]),
              "R WINDOWS: a window's own menus still open inside it")
        check(!G.answers(layer: plugin, covering: [rack]),
              "R WINDOWS: one window's menus never answer inside another window")
        check(G.answers(layer: nil, covering: []) && G.answers(layer: rack, covering: []),
              "R WINDOWS: with nothing over the point, the arrangement's menus answer as before")
        check(G.answers(layer: plugin, covering: [rack, plugin]) && !G.answers(layer: nil, covering: [rack, plugin]),
              "R WINDOWS: where windows overlap, the arrangement behind both still keeps still")

        // Shift-V.
        typealias P = PopUpWindows
        check(P.press(hidden: false, anyOpen: true) == .hide, "R WINDOWS: Shift-V with pop-up windows open hides them")
        check(P.press(hidden: true, anyOpen: true) == .show, "R WINDOWS: Shift-V again brings them back")
        check(P.press(hidden: false, anyOpen: false) == .nothing, "R WINDOWS: with no pop-up window open Shift-V changes nothing")
        check(P.press(hidden: true, anyOpen: false) == .show, "R WINDOWS: hidden with every window since closed, Shift-V clears the hidden state")

        // The pressed pop-up window comes to the front (Model/WindowStack.swift).
        var s = WindowStack()
        check(s.front(among: [.rack, .plugins]) == .plugins && s.z(.sequencer) < s.z(.rack),
              "R WINDOWS: before any press, plug-in windows sit over the rack and the rack over the sequencer")
        check(s.raise(.rack) && s.front(among: [.rack, .plugins]) == .rack && s.z(.rack) > s.z(.plugins),
              "R WINDOWS: pressing the Efx Rack puts it over the plug-in windows")
        check(!s.raise(.rack), "R WINDOWS: pressing the window already in front changes nothing (no redraw)")
        s.raise(.expression); s.raise(.sequencer)
        check(s.order.suffix(3) == [.rack, .expression, .sequencer],
              "R WINDOWS: the others keep their order behind the pressed one")
        check(s.front(among: [.rack, .expression]) == .expression && s.front(among: []) == nil,
              "R WINDOWS: the front window is the front-most of those on screen")
        let a = UUID(), b = UUID()
        let frames: [FloatingWindowID: CGRect] = [.window(.rack): CGRect(x: 0, y: 0, width: 500, height: 400),
                                                  .plugin(a): CGRect(x: 300, y: 200, width: 400, height: 300),
                                                  .plugin(b): CGRect(x: 350, y: 250, width: 400, height: 300)]
        var t = WindowStack()
        check(t.touched(CGPoint(x: 400, y: 300), frames: frames, pluginOrder: [a, b]) == .plugin(b),
              "R WINDOWS: where plug-in windows overlap the rack, a press lands on the top plug-in window")
        check(t.touched(CGPoint(x: 320, y: 220), frames: frames, pluginOrder: [a, b]) == .plugin(a),
              "R WINDOWS: a press on the part of a back plug-in window that shows lands on it")
        check(t.touched(CGPoint(x: 400, y: 300), frames: frames, pluginOrder: [a]) == .plugin(a),
              "R WINDOWS: a stale face frame from the previous track cannot steal the current face's press")
        check(t.touched(CGPoint(x: 400, y: 300), frames: frames, pluginOrder: []) == .window(.rack),
              "R WINDOWS: stale manually tucked face frames cannot steal the floating rack's press")
        t.raise(.rack)
        check(t.touched(CGPoint(x: 400, y: 300), frames: frames, pluginOrder: [a, b]) == .window(.rack),
              "R WINDOWS: with the rack in front, a press where it overlaps a plug-in window stays with the rack")
        check(t.touched(CGPoint(x: 753, y: 400), frames: frames, pluginOrder: [a, b]) == .plugin(b),
              "R WINDOWS: a press on a window's resize edge, just outside it, brings it forward too")
        check(t.touched(CGPoint(x: 900, y: 900), frames: frames, pluginOrder: [a, b]) == nil
              && FloatingWindowID.plugin(a).kind == .plugins,
              "R WINDOWS: a press outside every window brings nothing forward")
    }
}
