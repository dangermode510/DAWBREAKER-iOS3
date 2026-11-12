// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: windows keep their own touches; Shift-V hides and shows the pop-up windows
//
// Pure (Model/GestureShieldRule.swift, Model/PopUpWindows.swift): run in the app by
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
    }
}
