// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// Undo and redo taps are short and stationary. Kept pure so the thresholds have a
/// platform-independent regression check; the UIKit tracker remains non-claiming.
enum TwoFingerTapEligibility {
    enum Action: Equatable { case undo, redo }
    static let maximumTravel = 12.0
    static let maximumDuration = 0.35
    /// Below the two-finger scroll threshold, so a three-finger navigation move cannot redo.
    static let maximumRedoTravel = 8.0
    static let maximumRedoDuration = 0.30

    static func action(touchCount: Int, peakTouchCount: Int? = nil, duration: TimeInterval, travel: Double,
                       cancelled: Bool = false, redoEnabled: Bool = false) -> Action? {
        guard !cancelled, peakTouchCount == nil || peakTouchCount == touchCount,
              duration.isFinite, travel.isFinite,
              duration >= 0, duration <= maximumDuration,
              travel >= 0, travel <= maximumTravel else { return nil }
        if touchCount == 2 { return .undo }
        if touchCount == 3 && redoEnabled && travel <= maximumRedoTravel
            && duration <= maximumRedoDuration { return .redo }
        return nil
    }

    static func accepts(touchCount: Int, duration: TimeInterval, travel: Double, cancelled: Bool = false) -> Bool {
        action(touchCount: touchCount, duration: duration, travel: travel, cancelled: cancelled) == .undo
    }
}
