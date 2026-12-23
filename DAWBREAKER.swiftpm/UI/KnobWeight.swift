// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Knob weight (the vintage hardware faces' knobs)
//
// The feel of a real pot packed with thick damping grease, shared by the knobs of the vintage
// hardware faces: the CONSOLE E channel strip and the VINTAGE TUBE / GRAPHIC / CONSOLE EQs
// (VintageTouch, UI/VintageEQControls.swift) and the vintage compressors OPTO, FET, VCA,
// RED COMP, BUS COMP and OPTICAL (KnobTurn's `.vintage` feel). Every other knob keeps
// KnobTurn's standard feel.
//
//   • Break-away (`slack`): the finger must travel 10 pt before the knob lets go and starts to
//     turn, the static friction of a real pot. A resting or tapping finger never nudges it.
//   • Weight (`travel`): 700 pt of steady drag for a full sweep (about 0.39° of turn per point).
//   • Damping (`give`): grease resists speed, not position. Up to `freeSpeed` the knob follows the
//     finger at its full, steady rate; a faster flick only gets part of its distance, down to
//     `firmest` of it, so a quick swipe can never slam a knob from end to end. Slow and normal
//     turns are never slowed (a speed-dependent fine rate made trackpad drags crawl before).
//   • Shift held: a fifth of the rate (`fine`).
//
// No DAWBREAKER dependencies, so any face's touch code (and the Linux checks) can use it.
struct KnobWeight {
    /// Points of drag before a press becomes a turn.
    static let slack: CGFloat = 10
    /// Points of steady vertical drag for a knob's whole sweep.
    static let travel = 700.0
    /// Shift held: this fraction of the rate.
    static let fine = 0.2
    /// Finger speed (points per second) the knob follows at its full rate.
    static let freeSpeed = 500.0
    /// The least share of a move a very fast flick still gets.
    static let firmest = 0.5
    /// How quickly the felt speed follows the finger (seconds): long enough that a trackpad's
    /// uneven, coalesced events never flick the rate, short enough that a flick is felt at once.
    static let speedSmoothing = 0.05

    /// Share of a move a knob takes at a felt finger speed (points per second).
    static func give(atSpeed speed: Double) -> Double {
        speed <= freeSpeed ? 1 : max(firmest, freeSpeed / speed)
    }

    /// The finger's speed as the grease feels it (points per second).
    private(set) var speed = 0.0
    private var lastTime: Date?

    /// Starts counting from `time` (the moment the break-away is passed), at rest.
    mutating func start(at time: Date) {
        speed = 0
        lastTime = time
    }

    /// Share (firmest … 1) of a move of `distance` points, made at `time`, that turns the knob.
    mutating func give(_ distance: Double, at time: Date) -> Double {
        if let lastTime {
            let dt = max(time.timeIntervalSince(lastTime), 0.0005)
            let follow = 1 - exp(-dt / KnobWeight.speedSmoothing)
            speed += (abs(distance) / dt - speed) * follow
        }
        lastTime = time
        return KnobWeight.give(atSpeed: speed)
    }
}
