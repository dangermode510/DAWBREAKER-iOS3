// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Swipe across M or S keys
//
// Press an M or S key on a track header and slide up or down: the first key flips, and every
// track the finger passes takes the same state (all on or all off, never a toggle each), as on
// a hardware console. One undo step for the whole swipe. A plain tap still toggles one key.
// The rules are here (tools/solo lifts them); the gesture is UI/SwitchSwipeGesture.swift.

enum SwitchSwipeKind: Equatable {
    case mute, solo

    func value(_ t: Track) -> Bool {
        switch self {
        case .mute: return t.mute
        case .solo: return t.solo
        }
    }

    func set(_ t: inout Track, _ on: Bool) {
        switch self {
        case .mute: t.mute = on
        case .solo: t.solo = on
        }
    }

    func undoLabel(_ on: Bool) -> String {
        switch self {
        case .mute: return on ? "Swipe Mute" : "Swipe Unmute"
        case .solo: return on ? "Swipe Solo" : "Swipe Unsolo"
        }
    }
}

/// One swipe: what it sets, from which key, and the channels it has reached (each once, so
/// sliding back over a key never flips it again).
struct SwitchSwipeRun {
    let kind: SwitchSwipeKind
    let turnOn: Bool
    let start: UUID
    private(set) var reached: [UUID] = []

    /// `current`: the first key's state before the press; the swipe sets the opposite.
    init(kind: SwitchSwipeKind, start: UUID, current: Bool) {
        self.kind = kind
        self.start = start
        turnOn = !current
        reached = [start]
    }

    /// True the first time the finger reaches `id`.
    mutating func reach(_ id: UUID) -> Bool {
        guard !reached.contains(id) else { return false }
        reached.append(id)
        return true
    }
}

extension Project {
    /// Gives channel `id` the swipe's state. Returns whether anything changed.
    @discardableResult
    mutating func applySwipe(_ run: SwitchSwipeRun, to id: UUID) -> Bool {
        guard let t = track(id), run.kind.value(t) != run.turnOn else { return false }
        update(id) { run.kind.set(&$0, run.turnOn) }
        return true
    }
}

/// The swipe in progress (main thread). Only start/end is observed by the mixer scroll view;
/// the keys redraw from the project.
final class SwitchSwipeBox: ObservableObject {
    var run: SwitchSwipeRun?
    /// Changes only at gesture start and end; the mixer uses it to hold its scroll without
    /// redrawing every strip each time the finger reaches another channel.
    @Published private(set) var active = false
    func begin(_ run: SwitchSwipeRun) { self.run = run; active = true }
    func end() { run = nil; active = false }
    /// The key a swipe started on, and when it ended: that key's own tap, which the system may
    /// still deliver as the finger lifts, is not a second toggle.
    var endedStart: UUID?
    var endedKind: SwitchSwipeKind?
    var endedAt: TimeInterval = 0
    static let tapGrace: TimeInterval = 0.35
}

extension Session {
    /// The finger is over channel `id` (nil: between rows) during a swipe that began on
    /// `start`'s `kind` key. The first call flips the start key as one undo step; every channel
    /// reached afterwards joins that step.
    func swipeSwitch(_ kind: SwitchSwipeKind, from start: UUID, over id: UUID?) {
        if switchSwipe.run == nil {
            guard let t = project.track(start) else { return }
            let run = SwitchSwipeRun(kind: kind, start: start, current: kind.value(t))
            switchSwipe.begin(run)
            edit(kind.undoLabel(run.turnOn)) { $0.applySwipe(run, to: start) }
        }
        guard let id, var run = switchSwipe.run, run.reach(id) else { return }
        switchSwipe.run = run
        var copy = project
        guard copy.applySwipe(run, to: id) else { return }
        commit(copy)        // no history push: the swipe's first edit holds the undo step
    }

    func endSwitchSwipe() {
        guard let run = switchSwipe.run else { return }
        switchSwipe.endedStart = run.start
        switchSwipe.endedKind = run.kind
        switchSwipe.endedAt = ProcessInfo.processInfo.systemUptime
        switchSwipe.end()
    }

    /// A key's tap counts unless it is the key a swipe is running from or just ended on.
    func switchTapAllowed(_ id: UUID, kind: SwitchSwipeKind? = nil) -> Bool {
        if let run = switchSwipe.run, run.start == id, kind == nil || run.kind == kind { return false }
        if switchSwipe.endedStart == id,
           kind == nil || switchSwipe.endedKind == kind,
           ProcessInfo.processInfo.systemUptime - switchSwipe.endedAt < SwitchSwipeBox.tapGrace { return false }
        return true
    }

    /// The track header at `y` in the header column's own space (top of the first row = 0, rows
    /// 2 pt apart, automation lanes under their tracks when shown).
    func arrangeHeaderTrack(atY y: CGFloat) -> UUID? {
        var top: CGFloat = 0
        for t in drawnArrangeTracks() {
            let bottom = top + CGFloat(t.laneHeight)
            if y >= top && y < bottom { return t.id }
            top = bottom + 2
            if automationView { top += CGFloat(automationLaneHeight) + 2 }
        }
        return nil
    }
}
