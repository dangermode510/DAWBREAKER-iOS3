// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Self-test: what opens a context menu on the screen; header controls never move the track
//
// Pure (Model/ContextMenuTouch.swift): run in the app by R CONTEXT MENU TOUCH and on Linux by
// tools/contextmenu/check.sh.

enum ContextMenuTouchSelfTest {
    static func run(_ check: (Bool, String) -> Void) {
        func tap(_ steps: (inout TwoFingerTap) -> Void) -> TwoFingerTap.Verdict {
            var t = TwoFingerTap(); steps(&t); return t.verdict
        }
        // Two fingers down together and up quickly: the menu.
        check(tap { $0.landed(2, at: 0); $0.lifted(2, at: 0.15) } == .tapped,
              "R CONTEXT MENU TOUCH: two fingers tapped together open the menu")
        check(tap { $0.landed(1, at: 0); $0.landed(1, at: 0.04); $0.moved(3, at: 0.08); $0.lifted(1, at: 0.16); $0.lifted(1, at: 0.19) } == .tapped,
              "R CONTEXT MENU TOUCH: fingers landing and lifting a moment apart still tap")
        // One finger, however long: never a menu.
        check(tap { $0.landed(1, at: 0); $0.lifted(1, at: 0.1) } == .failed,
              "R CONTEXT MENU TOUCH: a one-finger tap never opens a menu")
        check(tap { $0.landed(1, at: 0); $0.lifted(1, at: 1.5) } == .failed,
              "R CONTEXT MENU TOUCH: a one-finger hold never opens a menu")
        // Two fingers held: the tool pie (0.45 s), never the menu as well.
        check(tap { $0.landed(2, at: 0); $0.lifted(2, at: 0.6) } == .failed && TwoFingerTap.maxSeconds < 0.45,
              "R CONTEXT MENU TOUCH: a two-finger hold is the tool pie, not a menu")
        check(tap { $0.landed(2, at: 0); $0.moved(2, at: 0.4) } == .failed,
              "R CONTEXT MENU TOUCH: fingers still down past the tap time are no tap")
        // Two fingers that move: a scroll or pinch.
        check(tap { $0.landed(2, at: 0); $0.moved(TwoFingerTap.slop + 1, at: 0.1); $0.lifted(2, at: 0.2) } == .failed,
              "R CONTEXT MENU TOUCH: a two-finger scroll or pinch never opens a menu")
        check(tap { $0.landed(2, at: 0); $0.landed(1, at: 0.05); $0.lifted(3, at: 0.2) } == .failed,
              "R CONTEXT MENU TOUCH: three fingers are no two-finger tap")
        check(tap { $0.landed(2, at: 0); $0.cancel(); $0.lifted(2, at: 0.1) } == .failed,
              "R CONTEXT MENU TOUCH: a touch the system took away opens nothing")
        var once = TwoFingerTap()
        once.landed(2, at: 0); once.lifted(1, at: 0.1)
        check(once.verdict == .pending && once.lifted(1, at: 0.12) == .tapped,
              "R CONTEXT MENU TOUCH: the tap is decided when the last finger lifts")
        // A press on a header fader / knob never lifts the track (the bounce).
        check(!HoldDragRule.mayLift(controlHeld: true) && HoldDragRule.mayLift(controlHeld: false),
              "R CONTEXT MENU TOUCH: holding a header fader or knob never lifts or moves the track")
    }
}
