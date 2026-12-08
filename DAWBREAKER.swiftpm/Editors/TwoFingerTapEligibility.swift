// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Undo and redo taps (UI/UndoTapTracker.swift reads the fingers)
//
// Anywhere in the app: a short, still tap with three fingers undoes; two such taps in quick
// succession redo instead. Two fingers stay the context menu (and scroll / zoom). A first tap
// waits for the double-tap window before it undoes, so a double tap never undoes then redoes.
// Kept pure so the thresholds have a platform-independent check (tools/twofingertap).

enum UndoTapRule {
    /// Fingers that make the tap: exactly three, all down together.
    static let fingers = 3
    /// Longest press, from the first finger down to the last up (seconds).
    static let maximumDuration = 0.35
    /// Furthest any finger may move (points): below the scroll threshold, so a three-finger
    /// move across the screen never counts.
    static let maximumTravel = 10.0
    /// A second tap this soon after the first makes the pair a redo (seconds).
    static let doubleTapWindow = 0.3

    /// Whether one press was a tap: three fingers (and never more at once), short and still,
    /// not cancelled by the system.
    static func isTap(touchCount: Int, peakTouchCount: Int, duration: TimeInterval, travel: Double,
                      cancelled: Bool = false) -> Bool {
        !cancelled && touchCount == fingers && peakTouchCount == fingers
            && duration.isFinite && duration >= 0 && duration <= maximumDuration
            && travel.isFinite && travel >= 0 && travel <= maximumTravel
    }
}

/// Taps in a row: one alone undoes once its window has passed, two close together redo.
struct UndoTapSequence {
    enum Step: Equatable {
        /// Wait `UndoTapRule.doubleTapWindow`; if no second tap came, undo.
        case undoUnlessAnotherTap
        /// The second tap of a pair: redo now (the first tap's pending undo is dropped).
        case redo
    }

    private var lastTapAt: TimeInterval?

    mutating func tap(at time: TimeInterval) -> Step {
        if let last = lastTapAt, time - last >= 0, time - last <= UndoTapRule.doubleTapWindow {
            lastTapAt = nil
            return .redo
        }
        lastTapAt = time
        return .undoUnlessAnotherTap
    }

    /// The first tap's window ran out: it undoes (true) unless a second tap took it.
    mutating func windowEnded(for tapAt: TimeInterval) -> Bool {
        guard lastTapAt == tapAt else { return false }
        lastTapAt = nil
        return true
    }
}
