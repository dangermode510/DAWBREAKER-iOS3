// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// MARK: - Trackpad and mouse
//
// One set of rules for every window (Tracks area, automation lanes, piano roll, audio editor,
// mixer, rack):
//
//   Click                      select / deselect (regions, notes, automation points, tracks,
//                              strips); play keys and pads on a Play Surface.
//   Control-click, two-finger  the item's menu (UI/DAWMenu.swift). The item under the pointer
//   click / tap                is selected first when it isn't already.
//   Drag                       move regions, notes and points, draw automation, turn knobs and
//                              faders.
//   Two-finger scroll          up / down or sideways, one axis at a time (never diagonal).
//   ⌘ + two-finger scroll      the axes swap: an up / down swipe scrolls sideways and a
//                              sideways swipe scrolls up / down.
//   ⌥ + two-finger scroll      zooms (time; with Shift, time and height together).
//   Pinch                      zooms time only. Shift + pinch zooms time and height together
//                              (track height, piano roll rows, waveform height).
//   Shift-drag                 copies (regions by the middle, notes, automation points, plug-ins
//                              and channel strips onto other tracks): Shift still down when the
//                              drag ends = a copy, let go of first = a move. ⌥-drag copies too.
//                              The control bar's Shift key does the same by touch
//                              (Model/CopyDrag.swift).
//   Shift-click                adds to or takes out of the selection.
//
// The pure rules are here so the self-test checks them; each window's recognizers call them.

enum Trackpad {
    /// ⌘ swaps a scroll's axes (Command-swipe inverts the scroll axis).
    static func scrollDelta(_ d: CGPoint, command: Bool) -> CGPoint {
        command ? CGPoint(x: d.y, y: d.x) : d
    }

    /// A trackpad scroll with ⌥ held zooms instead of scrolling.
    static func scrollZooms(_ mods: UIKeyModifierFlags) -> Bool { mods.contains(.alternate) }

    /// Which ways a trackpad pinch (or ⌥-scroll) zooms: always time / width; Shift adds height.
    static func pinchAxes(shift: Bool) -> (horizontal: Bool, vertical: Bool) { (true, shift) }

    /// The zoom factor of a ⌥-scroll step (up / away zooms in).
    static func scrollZoomFactor(dy: CGFloat) -> Double { exp(Double(-dy) / 200) }

    /// Touches from the trackpad / mouse pointer only. A finger on the screen must never count:
    /// iPadOS lets a plain finger tap through a `.secondary` button-mask check, so a right-click
    /// recogniser without this opened a menu on every touch.
    static let pointerOnly = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]

    /// A right-click (mouse) or two-finger click / tap (trackpad), never a finger on the screen.
    static func secondaryClick(target: Any? = nil, action: Selector? = nil) -> UITapGestureRecognizer {
        let g = UITapGestureRecognizer(target: target, action: action)
        g.buttonMaskRequired = .secondary
        g.allowedTouchTypes = pointerOnly
        return g
    }

    /// A click that opens the item's menu: the secondary button, or the primary with Control.
    static func opensMenu(buttons: UIEvent.ButtonMask, modifiers: UIKeyModifierFlags) -> Bool {
        if buttons.contains(.secondary) { return true }
        return buttons.contains(.primary) && modifiers.contains(.control)
    }
}

/// Where the trackpad pointer is over a view (a trackpad pinch's anchor). A plain reference kept
/// in @State: setting it never redraws the view, so moving the pointer costs nothing (as view
/// state, every pointer move redrew the whole editor).
final class PointerSpot {
    var at: CGPoint? = nil
    /// An onContinuousHover phase: the point while the pointer is over the view, else nil.
    func follow(_ phase: HoverPhase) { if case .active(let p) = phase { at = p } else { at = nil } }
}

/// One trackpad / mouse-wheel scroll, locked to the axis it starts along, with ⌘ swapping the
/// axes. Feed it the scroll's running translation and speed; it gives back each step's movement.
/// A trackpad's first steps are tiny, so the first step's speed decides the axis at once (the
/// same rule as the mixer's ScrollAxisLock): the content moves with the very first event.
struct TrackpadScrollLock {
    /// Travel (pt) that decides the axis when the speed has not.
    static let decideAfter: CGFloat = 4
    private var last: CGPoint = .zero
    private var axis: TwoFingerIntent.Axis? = nil

    mutating func begin() { last = .zero; axis = nil }

    /// The content movement for this step (already filtered to one axis and swapped with ⌘).
    mutating func step(translation t: CGPoint, velocity v: CGPoint = .zero, command: Bool) -> CGPoint {
        if axis == nil {
            if hypot(t.x, t.y) >= Self.decideAfter {
                axis = TwoFingerIntent.axis(for: t)
            } else if t != .zero, hypot(v.x, v.y) >= ScrollAxisLock.decideSpeed {
                axis = TwoFingerIntent.axis(for: v)
            } else {
                return .zero
            }
        }
        guard let axis else { return .zero }
        let d = TwoFingerIntent.filtered(CGPoint(x: t.x - last.x, y: t.y - last.y), axis)
        last = t
        return Trackpad.scrollDelta(d, command: command)
    }
}

/// A Control-click with the primary button: begins the moment the button goes down with Control
/// held (so the item's own click never fires), and only for the trackpad / mouse pointer.
final class ControlClickRecognizer: UIGestureRecognizer {
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = Trackpad.pointerOnly
        cancelsTouchesInView = true
        delaysTouchesBegan = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if Trackpad.opensMenu(buttons: event.buttonMask, modifiers: event.modifierFlags),
           !event.buttonMask.contains(.secondary) {
            state = .began
        } else {
            state = .failed
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if state == .began || state == .changed { state = .changed }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if state == .began || state == .changed { state = .ended } else { state = .failed }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        state = .cancelled
    }
}
