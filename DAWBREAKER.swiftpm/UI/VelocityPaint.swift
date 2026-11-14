// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import SwiftUI

// MARK: - The note colours, ready to draw
//
// `VelocityColours` (Model/VelocityColours.swift) made into 128 colours once, plus the lighter
// selected ones, so drawing a note is one array look-up (no colour is built per note per frame).
// Index = velocity; index 0 reads as 1.

enum VelocityPaint {
    static let note: [Color] = (0...127).map { v in
        let c = VelocityColours.rgb(v)
        return Color(red: c.r, green: c.g, blue: c.b)
    }
    static let selected: [Color] = (0...127).map { v in
        let c = VelocityColours.lightened(VelocityColours.rgb(v))
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    static func note(_ v: Int) -> Color { note[max(0, min(127, v))] }
    static func selected(_ v: Int) -> Color { selected[max(0, min(127, v))] }
}
