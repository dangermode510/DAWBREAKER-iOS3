// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// How a track header's Volume and Pan knobs fit the track's height (UI/TracksHeaderRow.swift
/// `HeaderMixKnob`). Pure numbers, checked on Linux by tools/headerknobs/check.sh.
///
/// The value line shows from 50 pt tracks up, the name over the knob from 76 pt; the knob takes
/// what is left (its drawing is diameter + 8 square), never more than the standard knob size,
/// never under 14 pt,
/// so the whole column always fits inside the track with 3 pt to spare top and bottom.
enum HeaderMixKnobFit {
    static let lineHeight = 12.0     // 11 pt line + 1 pt spacing
    static let titleHeight = 10.0    // 9 pt name + 1 pt spacing
    static let margin = 6.0          // 3 pt top and bottom
    /// Every track knob's size, one size everywhere: the header's Volume and Pan, the Fader
    /// window's Pan and Spread, the mixer's Pan, the sends (Quick Track, Inspector) and the
    /// Inspector's Trim and test signal knobs.
    static let standard = 40.0
    static let largest = standard
    static let smallest = 14.0

    static func showsLine(lane: Double) -> Bool { lane >= 50 }
    static func showsTitle(lane: Double) -> Bool { lane >= 76 }

    static func diameter(lane: Double) -> Double {
        let used = (showsLine(lane: lane) ? lineHeight : 0) + (showsTitle(lane: lane) ? titleHeight : 0)
        return min(largest, max(smallest, lane - margin - used - 8))
    }

    /// The column's whole height at a track height.
    static func height(lane: Double) -> Double {
        diameter(lane: lane) + 8 + (showsLine(lane: lane) ? lineHeight : 0) + (showsTitle(lane: lane) ? titleHeight : 0)
    }
}
