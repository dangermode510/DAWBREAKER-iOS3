// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Insta-Master's hands on one plug-in
//
// After the chain is decided (Engine/InstaMasterChain.swift), each plug-in's window opens in turn
// and its controls move from where they were to where Insta-Master set them, one after another,
// the way an engineer works a plug-in (Model/Session+InstaMaster.swift plays it). This is the
// plan for one plug-in: which controls turn, in what order, when each starts and how long it takes.
//
//   - Only controls that change are touched, in the plug-in's own control order (a page or a band
//     at a time, as the face lays them out).
//   - A knob turns along its own travel (`ParameterSpec.normalized`), so a log knob sweeps as the
//     hand sees it, with an ease in and out like a hand that starts, carries and settles.
//   - A switch or a menu does not glide: it clicks over halfway through its turn.
//   - Each turn starts before the last one settles (a hand already reaching for the next control),
//     the gap shrinking with the number of controls so a busy plug-in is not slower to watch than a
//     simple one: `spacing` is at most `gap`, and all of them start inside `reach`.
//   - At the end every control holds exactly the value set (no rounding left behind).

struct InstaMasterPerformance: Equatable {
    struct Turn: Equatable {
        /// The control's index in the plug-in's values.
        let index: Int
        let start: Double
        let duration: Double
        /// A switch or menu: clicks over at the middle of its turn.
        let clicks: Bool
    }

    /// How long one knob turn takes, the most time between two turns starting, and the time in
    /// which every turn of one plug-in has started.
    static let turn = 0.42
    static let gap = 0.30
    static let reach = 2.4

    let from: [Double]
    let to: [Double]
    let turns: [Turn]
    private let specs: [ParameterSpec]

    /// When the last turn settles (0 when nothing changes).
    var length: Double { turns.map { $0.start + $0.duration }.max() ?? 0 }

    init(specs: [ParameterSpec], from: [Double], to: [Double]) {
        self.specs = specs
        let n = min(specs.count, from.count, to.count)
        let clampedFrom = (0..<n).map { specs[$0].clamped(from[$0]) }
        let clampedTo = (0..<n).map { specs[$0].clamped(to[$0]) }
        self.from = clampedFrom
        self.to = clampedTo
        let moving = (0..<n).filter { clampedFrom[$0] != clampedTo[$0] }
        let spacing = moving.count > 1 ? min(Self.gap, Self.reach / Double(moving.count - 1)) : 0
        turns = moving.enumerated().map { k, i in
            Turn(index: i, start: Double(k) * spacing, duration: Self.turn, clicks: specs[i].isSwitch)
        }
    }

    /// Every control's value `t` seconds in.
    func values(at t: Double) -> [Double] {
        if t >= length { return to }
        var v = from
        for turn in turns where t > turn.start {
            let i = turn.index
            let p = min((t - turn.start) / turn.duration, 1)
            if turn.clicks {
                v[i] = p >= 0.5 ? to[i] : from[i]
            } else if p >= 1 {
                v[i] = to[i]
            } else {
                let s = specs[i], a = s.normalized(from[i]), b = s.normalized(to[i])
                v[i] = s.clamped(s.denormalized(a + (b - a) * Self.hand(p)))
            }
        }
        return v
    }

    /// The control the hand is on `t` seconds in: the last one it reached for, until the plug-in
    /// is done (nil before the first and after the last settles).
    func touching(at t: Double) -> Int? {
        guard t < length else { return nil }
        return turns.last { t >= $0.start }?.index
    }

    /// Ease in and out (smootherstep: no jolt at either end): starts, carries, settles.
    static func hand(_ p: Double) -> Double {
        let x = min(max(p, 0), 1)
        return x * x * x * (x * (6 * x - 15) + 10)
    }
}
