// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A two-finger undo tap is short and stationary. Kept pure so the thresholds have a
/// platform-independent regression check; the UIKit tracker remains non-claiming.
enum TwoFingerTapEligibility {
    static let maximumTravel = 12.0
    static let maximumDuration = 0.35

    static func accepts(touchCount: Int, duration: TimeInterval, travel: Double, cancelled: Bool = false) -> Bool {
        !cancelled && touchCount == 2 && duration.isFinite && travel.isFinite
            && duration >= 0 && duration <= maximumDuration
            && travel >= 0 && travel <= maximumTravel
    }
}
