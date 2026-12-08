// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Combine
import Foundation

// MARK: - Swipe across M, S or R keys
//
// Press an M, S or R key on a track header and slide up or down (across, in the mixer): the
// first key flips, and every track the finger passes takes the same state (all on or all off,
// never a toggle each), as on a hardware console. One undo step for the whole swipe. A plain tap
// still toggles one key; held still for a moment, M or S is momentary (MomentaryHold, below).
// R arms audio tracks only (a MIDI track's R arms the one selected track,
// so a swipe from it is not offered); frozen tracks and tracks switched off are passed over.
// The rules are here (tools/solo lifts them); the gesture is UI/SwitchSwipeGesture.swift.

enum SwitchSwipeKind: Equatable {
    case mute, solo, arm

    func value(_ t: Track) -> Bool {
        switch self {
        case .mute: return t.mute
        case .solo: return t.solo
        case .arm: return t.recordArmed
        }
    }

    func set(_ t: inout Track, _ on: Bool) {
        switch self {
        case .mute: t.mute = on
        case .solo: t.solo = on
        case .arm: t.recordArmed = on
        }
    }

    /// Whether the key on `t` takes part: R only on an audio track that isn't frozen.
    func accepts(_ t: Track) -> Bool {
        switch self {
        case .mute, .solo: return true
        case .arm: return t.kind == .audio && t.frozenClipID == nil
        }
    }

    func undoLabel(_ on: Bool) -> String {
        switch self {
        case .mute: return on ? "Swipe Mute" : "Swipe Unmute"
        case .solo: return on ? "Swipe Solo" : "Swipe Unsolo"
        case .arm: return on ? "Swipe Arm" : "Swipe Disarm"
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
        guard let t = track(id), run.kind.accepts(t), run.kind.value(t) != run.turnOn else { return false }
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
    /// A held M or S key (momentary): its key and what it was before the hold.
    var held: MomentaryHold?
    var holdTimer: DispatchWorkItem?
    /// This press was a hold: sliding on from it swipes nothing (cleared by the next press).
    var heldThenMoved = false
}

/// Hold an M or S key: the switch flips while the finger stays down and goes back when it lifts,
/// for a quick listen with nothing left changed (no undo step). A tap still latches it; a slide
/// still swipes (the hold gives way the moment the finger moves).
struct MomentaryHold: Equatable {
    /// Held this long without moving, the press is momentary (seconds), as the FX key.
    static let holdSeconds: TimeInterval = 0.35
    let kind: SwitchSwipeKind
    let channel: UUID
    let before: Bool

    /// The kinds that hold: M and S (R arms recording, which is never momentary).
    static func holds(_ kind: SwitchSwipeKind) -> Bool { kind != .arm }
}

extension Session {
    /// The finger is over channel `id` (nil: between rows) during a swipe that began on
    /// `start`'s `kind` key. The first call flips the start key as one undo step; every channel
    /// reached afterwards joins that step.
    func swipeSwitch(_ kind: SwitchSwipeKind, from start: UUID, over id: UUID?) {
        if switchSwipe.run == nil {
            // The finger moved: no hold (a pending one is dropped, an engaged one ends first).
            switchSwipe.holdTimer?.cancel()
            switchSwipe.holdTimer = nil
            if switchSwipe.held != nil { releaseMomentary() }
            // A press that was already a hold ends as a hold: sliding on is not a swipe.
            if switchSwipe.heldThenMoved { return }
            guard let t = project.track(start), kind.accepts(t), !swipePassesOver(kind, start) else { return }
            let run = SwitchSwipeRun(kind: kind, start: start, current: kind.value(t))
            switchSwipe.begin(run)
            edit(kind.undoLabel(run.turnOn)) { $0.applySwipe(run, to: start) }
        }
        guard let id, var run = switchSwipe.run, run.reach(id), !swipePassesOver(run.kind, id) else { return }
        switchSwipe.run = run
        var copy = project
        guard copy.applySwipe(run, to: id) else { return }
        commit(copy)        // no history push: the swipe's first edit holds the undo step
    }

    func endSwitchSwipe() {
        switchSwipe.heldThenMoved = false
        guard let run = switchSwipe.run else { return }
        switchSwipe.endedStart = run.start
        switchSwipe.endedKind = run.kind
        switchSwipe.endedAt = ProcessInfo.processInfo.systemUptime
        switchSwipe.end()
        if run.kind == .arm { armSwipeEnded(turnOn: run.turnOn, tracks: run.reached) }
    }

    /// An R swipe leaves a track switched off (its power light) as it is: it can't record.
    private func swipePassesOver(_ kind: SwitchSwipeKind, _ id: UUID) -> Bool {
        kind == .arm && project.trackIsOff(id)
    }

    /// An M or S key went down (or came up, `down` false) without moving. Held past
    /// `MomentaryHold.holdSeconds`, the switch flips until the finger lifts.
    func switchKeyPressing(_ kind: SwitchSwipeKind, channel id: UUID, down: Bool) {
        guard MomentaryHold.holds(kind) else { return }
        switchSwipe.holdTimer?.cancel()
        switchSwipe.holdTimer = nil
        guard down else { releaseMomentary(); return }
        switchSwipe.heldThenMoved = false
        let work = DispatchWorkItem { [weak self] in self?.beginMomentary(kind, channel: id) }
        switchSwipe.holdTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + MomentaryHold.holdSeconds, execute: work)
    }

    private func beginMomentary(_ kind: SwitchSwipeKind, channel id: UUID) {
        switchSwipe.holdTimer = nil
        guard switchSwipe.run == nil, switchSwipe.held == nil, let t = project.track(id) else { return }
        let hold = MomentaryHold(kind: kind, channel: id, before: kind.value(t))
        switchSwipe.held = hold
        var copy = project
        copy.update(id) { kind.set(&$0, !hold.before) }
        commit(copy)        // no history push: the hold leaves nothing to undo
    }

    private func releaseMomentary() {
        guard let hold = switchSwipe.held else { return }
        switchSwipe.held = nil
        switchSwipe.heldThenMoved = true
        // The key's own tap, delivered as the finger lifts, is not a latch.
        switchSwipe.endedStart = hold.channel
        switchSwipe.endedKind = hold.kind
        switchSwipe.endedAt = ProcessInfo.processInfo.systemUptime
        guard let t = project.track(hold.channel), hold.kind.value(t) != hold.before else { return }
        var copy = project
        copy.update(hold.channel) { hold.kind.set(&$0, hold.before) }
        commit(copy)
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
