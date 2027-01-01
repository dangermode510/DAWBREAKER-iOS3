// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A note drag belongs to the particular physical press that admitted it. UIKit can deliver
/// SwiftUI's change/end late, or cancel without an end, and a scroll can move the grid meanwhile.
final class RollEditPress {
    private(set) var sequence: UInt64?
    private var start: CGPoint?
    private var refused: UInt64?

    func admit(sequence: UInt64, start: CGPoint, pressed: Bool, multi: Bool) -> Bool {
        guard pressed, !multi, refused != sequence else { return false }
        if self.sequence == nil { self.sequence = sequence; self.start = start }
        return self.sequence == sequence && self.start == start
    }

    func mayEdit(sequence: UInt64, pressed: Bool, multi: Bool) -> Bool {
        self.sequence == sequence && pressed && !multi && refused != sequence
    }

    /// Release may arrive after the tracker saw the last finger lift, but never belongs to a
    /// different or multi-touch sequence. Repeated cancellation never restores a stale selection.
    func matches(sequence: UInt64, start: CGPoint) -> Bool {
        self.sequence == sequence && self.start == start
    }

    func end(sequence: UInt64, start: CGPoint, multi: Bool) -> Bool {
        guard matches(sequence: sequence, start: start) else { return false }
        defer { finish() }
        return !multi && refused != sequence
    }

    func isRefused(sequence: UInt64) -> Bool { refused == sequence }

    func cancel(sequence: UInt64, block: Bool = true) {
        if block { refused = sequence }
        finish()
    }

    func finish() { sequence = nil; start = nil }
}

/// The synthetic joined-roll UUID is the same for every set of clips. Scope a grid by its
/// real track and members, not by that UUID alone or by the mutable notes inside the clip.
struct RollEditScope: Hashable {
    let track: UUID
    let regions: Set<UUID>
}

/// Re-picking or deselecting even the same displayed clip starts a fresh grid lifetime.
/// The scope itself stays unchanged, so focus-only changes need not jump the scroll.
struct RollGridIdentity: Hashable {
    let scope: RollEditScope?
    let focusRevision: UInt64
}
