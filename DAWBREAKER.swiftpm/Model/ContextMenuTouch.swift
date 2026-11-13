// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - What opens a context menu, and what a held finger on a control may start
//
// 2026-11-11: a finger on a track header opened the track menu on every touch (the window-wide
// one-finger hold), and a slow volume slide lifted the whole track and its clips (the header's
// hold-to-move). The rules now, for every context menu and menu-with-a-tap-action in the app:
//   - a two-finger TAP on the screen opens it (both fingers down and up quickly, neither moving);
//   - a secondary click opens it: right-click with a mouse, two-finger click or tap on a trackpad;
//   - Control-click opens it;
//   - one finger, however long it is held, never does. A finger is for keys, faders and knobs;
//   - a two-finger HOLD stays the tool pie (UI/RootView.swift), never a menu.
// A press that lands on a control (fader, slider, knob) belongs to that control until it lifts:
// holding it never lifts the track to move it. Pure (no UIKit): the recognizer in UI/DAWMenu.swift
// and the track handle in UI/TrackReorderGesture.swift use it; tools/contextmenu/check.sh runs
// the self-test on Linux.

/// One touch sequence read as a two-finger tap (or not). Feed it every touch change; it answers
/// `.tapped` once, when the last finger lifts. Times in seconds, distances in points.
struct TwoFingerTap {
    enum Verdict: Equatable { case pending, failed, tapped }

    /// The fingers must be up again this soon after the first landed (the two-finger hold that
    /// opens the tool pie starts at 0.45 s, so the two never overlap).
    static let maxSeconds: Double = 0.35
    /// How far a finger may wander and still tap (more is a two-finger scroll).
    static let slop: Double = 10

    private(set) var verdict: Verdict = .pending
    private var start: Double? = nil
    private var down = 0
    private var most = 0

    /// `count` fingers landed at time `t`.
    mutating func landed(_ count: Int, at t: Double) {
        guard verdict == .pending else { return }
        if start == nil { start = t }
        down += count
        most = max(most, down)
        if most > 2 || late(t) { verdict = .failed }
    }

    /// A finger has moved `distance` from where it landed.
    mutating func moved(_ distance: Double, at t: Double) {
        guard verdict == .pending else { return }
        if distance > Self.slop || late(t) { verdict = .failed }
    }

    /// `count` fingers lifted at time `t`.
    @discardableResult
    mutating func lifted(_ count: Int, at t: Double) -> Verdict {
        guard verdict == .pending else { return verdict }
        down = max(0, down - count)
        if late(t) { verdict = .failed; return verdict }
        if down == 0 { verdict = most == 2 ? .tapped : .failed }
        return verdict
    }

    /// The touch was taken away (a sheet, a system gesture).
    mutating func cancel() { verdict = .failed }

    private func late(_ t: Double) -> Bool { t - (start ?? t) > Self.maxSeconds }
}

/// A press held on a track header (or another hold-then-drag handle) may lift the track to move
/// it only when the press did not land on a control: a fader, slider or knob holds the finger
/// from touch-down (KnobTurnActivity, UI/KnobTurn.swift) and the track stays where it is.
enum HoldDragRule {
    static func mayLift(controlHeld: Bool) -> Bool { !controlHeld }
}

/// Which context menu answers when several areas lie under the pointer (UI/DAWMenu.swift ›
/// `DAWMenuPresenter.area(at:)`): a clip's menu always beats the lane it sits on (higher
/// `priority`), then the smallest SHOWN area wins. Shown = the frame cut to its clipping
/// containers: zoomed in, a long clip is drawn past both screen edges (plus a margin) and was
/// "bigger" than its lane, so the lane's menu opened on it (2026-11-13).
enum ContextMenuPick {
    struct Candidate { var priority: Int; var frame: CGRect; var visible: CGRect? }

    static func shownSize(_ c: Candidate) -> CGFloat {
        let v = c.visible.map { c.frame.intersection($0) } ?? c.frame
        return v.isNull ? 0 : v.width * v.height
    }

    /// `a` answers before `b`.
    static func before(_ a: Candidate, _ b: Candidate) -> Bool {
        a.priority != b.priority ? a.priority > b.priority : shownSize(a) < shownSize(b)
    }

    /// The index of the one that answers.
    static func pick(_ cs: [Candidate]) -> Int? {
        cs.indices.min { before(cs[$0], cs[$1]) }
    }
}
