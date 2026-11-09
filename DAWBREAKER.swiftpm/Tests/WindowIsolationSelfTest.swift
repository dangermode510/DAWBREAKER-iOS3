// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - Self-test: windows keep their own touches; Shift-V shows only the arrangement
//
// Pure (Model/GestureShieldRule.swift, Model/ArrangementOnly.swift): run in the app by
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
        typealias A = ArrangementOnly
        var busy = ArrangementOnlyView()
        busy.rack = UUID(); busy.mixer = true; busy.pluginWindows = true; busy.library = true
        busy.settings = true; busy.transient = true; busy.fullScreenDock = 2
        guard case .clear(let saved) = A.press(now: busy, saved: nil) else {
            check(false, "R WINDOWS: Shift-V with windows open must clear them"); return
        }
        check(saved.rack == busy.rack && saved.mixer && saved.pluginWindows && saved.library && saved.fullScreenDock == 2,
              "R WINDOWS: Shift-V remembers the FX rack, plug-in windows, docks and panels it hides")
        check(!saved.settings && !saved.transient,
              "R WINDOWS: Settings, menus, the tool pie and Strum & Expression close for good (not brought back)")
        check(A.press(now: .arrangement, saved: saved) == .restore(saved),
              "R WINDOWS: Shift-V again (only the arrangement showing) brings them all back")
        check(A.press(now: .arrangement, saved: nil) == .nothing,
              "R WINDOWS: nothing open and nothing cleared: Shift-V changes nothing")
        var opened = ArrangementOnlyView(); opened.editor = true
        check(A.press(now: opened, saved: saved) == .clear(save: opened),
              "R WINDOWS: something opened after a clear is what the next Shift-V clears")
        var onlySettings = ArrangementOnlyView(); onlySettings.settings = true
        check(A.press(now: onlySettings, saved: saved) == .clear(save: .arrangement),
              "R WINDOWS: Settings alone is cleared too")
        var tabs = ArrangementOnlyView(); tabs.pluginTabs = true
        check(tabs.anythingShowing, "R WINDOWS: tucked plug-in tabs count as something over the arrangement")
    }
}
