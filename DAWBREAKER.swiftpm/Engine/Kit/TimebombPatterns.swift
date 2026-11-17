// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - TIMEBOMB's factory patterns: 36 TIME and 36 VOLUME
//
// Each is written for a LENGTH of 1 BAR of 4/4 (x: 0…1 through the bar; TIME depth: 0…1 of the
// LENGTH back, so a quarter is one beat), and stretches with LENGTH. Numbered from 1 (0 in a
// slot means the slot's own pattern). Pure data: the face lists them, the self-test plays them.

struct TimebombFactoryPattern {
    let name: String
    let pattern: TimebombPattern
}

enum TimebombFactory {
    static func time(_ number: Int) -> TimebombFactoryPattern { timePatterns[min(max(number, 1), timePatterns.count) - 1] }
    static func volume(_ number: Int) -> TimebombFactoryPattern { volumePatterns[min(max(number, 1), volumePatterns.count) - 1] }

    // MARK: Builders

    private typealias N = TimebombNode

    /// TIME, in equal steps: each step plays from `depths[k]` of the LENGTH back (held, jumping
    /// at the step's start).
    private static func steps(_ depths: [Double]) -> TimebombPattern {
        let n = Double(depths.count)
        var nodes = [N(x: 0, y: 1 - depths[0])]
        for k in 1..<depths.count where depths[k] != depths[k - 1] {
            nodes.append(N(x: Double(k) / n, y: 1 - depths[k], shape: .hold))
        }
        nodes.append(N(x: 1, y: 1 - depths[depths.count - 1]))
        return TimebombPattern(nodes: nodes)
    }

    /// VOLUME, in equal steps of the given levels (held, jumping at each step).
    private static func levels(_ l: [Double]) -> TimebombPattern {
        let n = Double(l.count)
        var nodes = [N(x: 0, y: l[0])]
        for k in 1..<l.count where l[k] != l[k - 1] { nodes.append(N(x: Double(k) / n, y: l[k], shape: .hold)) }
        nodes.append(N(x: 1, y: l[l.count - 1]))
        return TimebombPattern(nodes: nodes)
    }

    /// VOLUME as a gate written x (on), . (off), o (half), - (a quarter), one character a step.
    private static func gate(_ s: String) -> TimebombPattern {
        levels(s.map { c -> Double in c == "x" ? 1 : c == "o" ? 0.5 : c == "-" ? 0.25 : 0 })
    }

    /// Points joined by the given shapes (x, height, shape, handle).
    private static func line(_ p: [(Double, Double, TimebombShape, Double)]) -> TimebombPattern {
        TimebombPattern(nodes: p.map { N(x: $0.0, y: $0.1, shape: $0.2, amount: $0.3) })
    }

    /// The same cycle `count` times across the bar: each cycle starts at `from` (a jump there
    /// with HOLD), goes to `to` with `shape` / `amount`.
    private static func cycles(_ count: Int, from: Double, to: Double, _ shape: TimebombShape, _ amount: Double = 0,
                               back: Bool = false) -> TimebombPattern {
        var nodes = [N(x: 0, y: from)]
        let w = 1 / Double(count)
        for c in 0..<count {
            let a = Double(c) * w
            if back {
                nodes.append(N(x: a + w / 2, y: to, shape: shape, amount: amount))
                nodes.append(N(x: a + w, y: from, shape: shape, amount: amount))
            } else {
                if c > 0 { nodes.append(N(x: a, y: from, shape: .hold)) }
                nodes.append(N(x: a + w, y: to, shape: shape, amount: amount))
            }
        }
        return TimebombPattern(nodes: nodes)
    }

    private static func repeated(_ unit: [Double], _ times: Int) -> [Double] { Array((0..<times).map { _ in unit }.joined()) }

    // MARK: TIME

    static let timePatterns: [TimebombFactoryPattern] = {
        var list: [(String, TimebombPattern)] = []
        let q = 0.25, e = 0.125, s = 0.0625, t32 = 1.0 / 32
        list.append(("Beat One Four Times", steps([0, q, 2 * q, 3 * q])))
        list.append(("First Half Twice", steps([0, 0, 2 * q, 2 * q])))
        list.append(("Every Beat Twice", steps([0, q, 0, q])))
        list.append(("Eighth Stutter", steps(repeated([0, e], 4))))
        list.append(("Sixteenth Stutter", steps(repeated([0, s], 8))))
        list.append(("Last Beat Roll", steps(Array(repeating: 0, count: 12) + [0, s, 2 * s, 3 * s])))
        list.append(("Thirty-Second Roll", steps(Array(repeating: 0, count: 24) + (0..<8).map { Double($0) * t32 })))
        list.append(("Three Three Two", steps([0, e, 2 * e, 0, e, 2 * e, 0, e])))
        list.append(("Triplet Repeat", steps(repeated([0, 1.0 / 12, 2.0 / 12], 4))))
        list.append(("Half Speed", line([(0, 1, .line, 0), (1, 0.5, .line, 0)])))
        list.append(("Half Speed Back Half", line([(0, 1, .line, 0), (0.5, 1, .line, 0), (1, 0.75, .line, 0)])))
        list.append(("Tape Stop", line([(0, 1, .line, 0), (0.5, 1, .line, 0), (1, 0.75, .curve, 0.2)])))
        list.append(("Long Tape Stop", line([(0, 1, .line, 0), (1, 0.5, .curve, 0.2)])))
        list.append(("Tape Start", line([(0, 1, .line, 0), (0.5, 0.75, .curve, -0.2), (1, 0.75, .line, 0)])))
        list.append(("Reverse Last Beat", line([(0, 1, .line, 0), (0.75, 1, .line, 0), (1, 0.5, .line, 0)])))
        list.append(("Reverse Back Half", line([(0, 1, .line, 0), (0.5, 1, .line, 0), (1, 0, .line, 0)])))
        list.append(("Double Speed Catch-Up", line([(0, 1, .line, 0), (0.5, 1, .line, 0), (0.5, 0.5, .hold, 0), (1, 1, .line, 0)])))
        list.append(("Scratch Back Half", line([(0, 1, .line, 0), (0.5, 1, .line, 0), (0.625, 0.875, .sCurve, 0.5), (0.75, 1, .sCurve, 0.5),
                                               (0.875, 0.875, .sCurve, 0.5), (1, 1, .sCurve, 0.5)])))
        list.append(("Scratch Eighths", cycles(8, from: 1, to: 0.95, .sCurve, 0.5, back: true)))
        list.append(("Baby Scratch", cycles(4, from: 1, to: 0.94, .curve, 0.4, back: true)))
        list.append(("Wobble", cycles(16, from: 1, to: 0.992, .sCurve, 0.3, back: true)))
        list.append(("Swing Drag", steps(repeated([0, 1.0 / 96], 8))))
        list.append(("Lazy Drag", cycles(4, from: 1, to: 0.97, .line)))
        list.append(("One Beat Late", line([(0, 0.75, .line, 0), (1, 0.75, .line, 0)])))
        list.append(("Two Beats Late", line([(0, 0.5, .line, 0), (1, 0.5, .line, 0)])))
        list.append(("Last Bar Again", line([(0, 0, .line, 0), (1, 0, .line, 0)])))
        list.append(("Freeze Eighths", line([(0, 1, .line, 0), (1, 0, .stairs, 0.2)])))
        list.append(("Stairs Down", line([(0, 1, .line, 0), (1, 0.5, .stairs, 0.067)])))
        list.append(("Bounce", steps([0, e, 2 * e, e, 0, e, 2 * e, e])))
        list.append(("Gallop", steps(repeated([0, 0, 2 * s, 0], 4))))
        list.append(("Glitch One", steps([0, 0, s, s, 0, 3 * s, 0, 0, 0, 0, s, 2 * s, 0, 0, 4 * s, 0])))
        list.append(("Glitch Two", steps([0, s, 0, 0, 2 * s, 2 * s, 0, s, 0, 0, 0, 3 * s, 3 * s, 0, s, 2 * s])))
        list.append(("Glitch Three", steps([0, 0, 0, t32 * 3, 0, e, e, 0, 0, s, 0, s, q, q, 0, 0])))
        list.append(("Rewind Spin", line([(0, 1, .line, 0), (0.75, 1, .line, 0), (1, 0.25, .curve, 0.3)])))
        list.append(("Slow Down Speed Up", line([(0, 1, .line, 0), (0.5, 0.75, .curve, 0.2), (1, 1, .curve, 0.2)])))
        list.append(("Drag and Catch", line([(0, 1, .line, 0), (0.5, 0.875, .line, 0), (1, 1, .line, 0)])))
        return list.map { TimebombFactoryPattern(name: $0.0, pattern: $0.1) }
    }()

    // MARK: VOLUME

    static let volumePatterns: [TimebombFactoryPattern] = {
        var list: [(String, TimebombPattern)] = []
        list.append(("Quarter Gate", gate("xxx.xxx.xxx.xxx.")))
        list.append(("Eighth Gate", gate("x.x.x.x.x.x.x.x.")))
        list.append(("Sixteenth Chop", gate(String(repeating: "x.", count: 16))))
        list.append(("Offbeat Eighths", gate("..xx..xx..xx..xx")))
        list.append(("Trance Gate One", gate("x.xx.x.xx.x.xx.x")))
        list.append(("Trance Gate Two", gate("xx.x.xx.xx.x.x.x")))
        list.append(("Trance Gate Three", gate("x..x..x.x..x..x.")))
        list.append(("Three Three Two Gate", gate("xx.xx.x.xx.xx.x.")))
        list.append(("Dotted Eighths", gate("xx.xx.xx.xx.xx.x")))
        list.append(("Pump Quarters", cycles(4, from: 0, to: 1, .curve, -0.5)))
        list.append(("Pump Eighths", cycles(8, from: 0, to: 1, .curve, -0.5)))
        list.append(("Soft Pump", cycles(4, from: 0.35, to: 1, .curve, -0.4)))
        list.append(("Swell Each Beat", cycles(4, from: 0, to: 1, .curve, 0.5)))
        list.append(("Fade Out Bar", line([(0, 1, .line, 0), (1, 0, .curve, -0.3)])))
        list.append(("Fade In Bar", line([(0, 0, .line, 0), (1, 1, .curve, 0.3)])))
        list.append(("Duck Beat One", line([(0, 0, .line, 0), (0.25, 1, .curve, -0.5), (1, 1, .line, 0)])))
        list.append(("Half Bar Mute", gate("xxxxxxxx........")))
        list.append(("Last Beat Mute", gate("xxxxxxxxxxxx....")))
        list.append(("Last Beat Stutter", gate(String(repeating: "x", count: 24) + "x.x.x.x.")))
        list.append(("Tremolo Eighths", cycles(8, from: 1, to: 0.2, .sCurve, 0, back: true)))
        list.append(("Tremolo Sixteenths", cycles(16, from: 1, to: 0.25, .sCurve, 0, back: true)))
        list.append(("Triplet Gate", gate("x.x.x.x.x.x.")))
        list.append(("Triplet Pump", cycles(12, from: 0, to: 1, .curve, -0.5)))
        list.append(("Ramp Down Beats", cycles(4, from: 1, to: 0, .line)))
        list.append(("Ramp Up Beats", cycles(4, from: 0, to: 1, .line)))
        list.append(("Saw Down Eighths", cycles(8, from: 1, to: 0, .curve, -0.3)))
        list.append(("Square Halves", gate("xxxx....xxxx....")))
        list.append(("Dot Dash", gate("x.x.xxx.x.xxx...")))
        list.append(("Drop Beat Two", gate("xxxx....xxxxxxxx")))
        list.append(("Sparse Hits", gate("x.......x..x....")))
        list.append(("Shuffle Gate", gate(String(repeating: "xxx.x.", count: 4))))
        list.append(("Breath", line([(0, 1, .line, 0), (0.5, 0.4, .sCurve, 0), (1, 1, .sCurve, 0)])))
        list.append(("Wave Halves", cycles(2, from: 1, to: 0, .sCurve, 0, back: true)))
        list.append(("Choppy Fade", levels([1, 0, 0.85, 0, 0.7, 0, 0.6, 0, 0.5, 0, 0.4, 0, 0.3, 0, 0.2, 0])))
        list.append(("Accent One and Three", gate("xxxxooooxxxxoooo")))
        list.append(("Ghost Sixteenths", gate(String(repeating: "x-", count: 8))))
        return list.map { TimebombFactoryPattern(name: $0.0, pattern: $0.1) }
    }()
}
