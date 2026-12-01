// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

// MARK: - The Modulation window's frame and its CONNECT pick (UI/ModulationWindow.swift)
//
// Pure, so tools/modulation runs it on Linux. The window is one per workspace and shows the
// focused track's modulators, following the focus. CONNECT on a source starts a pick:
// the next control moved on that track (any knob, fader, pan, send, plug-in control or MIX) is
// wired to the source; ✕, closing the window or CONNECT again ends it. A control on another track is refused
// (modulation lives on one track and moves only that track's controls).

enum ModulationWindowGeometry {
    static let titleHeight: CGFloat = 44
    static let edge: CGFloat = 14
    static let gap: CGFloat = 10
    static let minimumSize = CGSize(width: 380, height: 300)

    /// The first open: a tall column, right of centre (the plug-in it moves stays in view).
    static func defaultFrame(in bounds: CGSize) -> CGRect {
        let w = min(460, bounds.width), h = min(560, bounds.height)
        return clamp(CGRect(x: bounds.width - w - 40, y: (bounds.height - h) / 2, width: w, height: h), in: bounds)
    }

    static func clamp(_ r: CGRect, in bounds: CGSize) -> CGRect {
        WindowFrames.clamp(r, in: bounds, minimum: minimumSize)
    }

    static func dragged(_ r: CGRect, handle: WindowFrames.Handle, by d: CGSize, in bounds: CGSize) -> CGRect {
        WindowFrames.dragged(r, handle: handle, by: d, in: bounds, minimum: minimumSize)
    }
}

/// A CONNECT pick waiting for a control: the track and the source that will move it.
struct ModulationPick: Equatable {
    let channel: UUID
    let source: UUID

    enum Outcome: Equatable {
        /// The control is on the pick's track: connect it.
        case connect
        /// A control on another track: refused, the pick waits on.
        case otherTrack
    }

    /// What a control moved on `channel` does to the pick.
    func touched(channel c: UUID) -> Outcome { c == channel ? .connect : .otherTrack }
}

/// The ring a modulated knob draws: where the value sits now and the span the routes can reach,
/// as shares of the control's range (0…1).
enum ModulationRingMath {
    /// The reach of `depths` (each route's depth, bipolar or not) around `base` (0…1), held
    /// inside the range: the arc the ring draws behind the moving dot.
    static func reach(base: Double, routes: [(depth: Double, bipolar: Bool, invert: Bool)]) -> ClosedRange<Double> {
        var lo = 0.0, hi = 0.0
        for r in routes {
            let d = r.invert ? -r.depth : r.depth
            if r.bipolar { lo -= abs(d); hi += abs(d) }
            else if d >= 0 { hi += d } else { lo += d }
        }
        let a = min(1, max(0, base + lo)), b = min(1, max(0, base + hi))
        return min(a, b)...max(a, b)
    }

    /// A value in the control's units as a share of its range.
    static func share(_ v: Double, minimum: Double, maximum: Double) -> Double {
        guard maximum > minimum, v.isFinite else { return 0 }
        return min(1, max(0, (v - minimum) / (maximum - minimum)))
    }
}

/// How a slider in the window maps its travel (0…1) to a setting, and how the setting reads.
struct ModSliderLaw {
    let position: (Double) -> Double
    let value: (Double) -> Double
    let text: (Double) -> String
    let defaultValue: Double

    static func clamp01(_ x: Double) -> Double { x.isFinite ? min(1, max(0, x)) : 0 }

    /// Even travel from `lo` to `hi`, read as a percentage of 0…1.
    static func linear(_ lo: Double, _ hi: Double, defaultValue: Double? = nil) -> ModSliderLaw {
        ModSliderLaw(position: { clamp01(($0 - lo) / (hi - lo)) }, value: { lo + clamp01($0) * (hi - lo) },
                     text: { "\(Int(($0 * 100).rounded())) %" }, defaultValue: defaultValue ?? lo)
    }

    /// Equal travel for equal ratios: every decade gets the same length of slider.
    static func logarithmic(_ lo: Double, _ hi: Double, defaultValue: Double, text: @escaping (Double) -> String) -> ModSliderLaw {
        let span = log(hi / lo)
        return ModSliderLaw(position: { clamp01(log(max($0, lo) / lo) / span) }, value: { lo * exp(clamp01($0) * span) },
                            text: text, defaultValue: defaultValue)
    }

    static func secondsText(_ s: Double) -> String {
        s < 1 ? "\(Int((s * 1000).rounded())) ms" : String(format: "%.2f s", s)
    }

    /// Envelope and follower times: 1 ms … 10 s.
    static let seconds = logarithmic(0.001, 10, defaultValue: 0.1, text: secondsText)
    /// Free rate: 0.01 … 50 Hz.
    static let hertz = logarithmic(0.01, 50, defaultValue: 2) { $0 < 1 ? String(format: "%.2f Hz", $0) : String(format: "%.1f Hz", $0) }
    /// Where the cycle starts: 0 … 360°.
    static let phase = ModSliderLaw(position: { clamp01($0) }, value: { clamp01($0) },
                                    text: { "\(Int(($0 * 360).rounded()))°" }, defaultValue: 0)
    /// Output smoothing: 0 … 1 s, most of the travel on the short times (cubed).
    static let smoothing = ModSliderLaw(position: { cbrt(clamp01($0)) }, value: { pow(clamp01($0), 3) },
                                        text: { $0 <= 0.0005 ? "Off" : secondsText($0) }, defaultValue: 0.005)
    /// Route depth: −100 … +100 % of the control's range, 0 in the middle.
    static let depth = ModSliderLaw(position: { clamp01(($0 + 1) / 2) }, value: { clamp01($0) * 2 - 1 },
                                    text: { "\($0 > 0.0005 ? "+" : "")\(Int(($0 * 100).rounded())) %" }, defaultValue: 0)
    /// Route curve: −1 … +1, straight in the middle.
    static let curve = ModSliderLaw(position: { clamp01(($0 + 1) / 2) }, value: { clamp01($0) * 2 - 1 },
                                    text: { abs($0) < 0.005 ? "Straight" : String(format: "%+.2f", $0) }, defaultValue: 0)

    /// Synced rates: a cycle (or a step) as a note length, in quarter notes.
    static let noteLengths: [(label: String, beats: Double)] = [
        ("1/32", 0.125), ("1/16T", 1.0 / 6), ("1/16", 0.25), ("1/8T", 1.0 / 3), ("1/8", 0.5), ("1/4T", 2.0 / 3),
        ("1/4", 1), ("1/2", 2), ("1 BAR", 4), ("2 BARS", 8), ("4 BARS", 16), ("8 BARS", 32),
    ]
}

/// SHAPE editing: which point a press takes, and moving it without passing its neighbours.
enum ModShapeEdit {
    /// The point nearest `p` (time, level; both 0…1).
    static func nearest(_ pts: [ModShapePoint], to p: (Double, Double)) -> Int? {
        pts.indices.min { a, b in
            let da = pow(pts[a].time - p.0, 2) + pow(pts[a].level - p.1, 2)
            let db = pow(pts[b].time - p.0, 2) + pow(pts[b].level - p.1, 2)
            return da < db
        }
    }

    /// Point `i` moved to (`time`, `level`): the first stays at 0 and the last at 1 in time, the
    /// rest stay between their neighbours; levels are held to 0…1.
    static func moved(_ pts: [ModShapePoint], _ i: Int, time: Double, level: Double) -> [ModShapePoint] {
        guard pts.indices.contains(i) else { return pts }
        var out = pts
        let lo = i == 0 ? 0 : pts[i - 1].time, hi = i == pts.count - 1 ? 1 : pts[i + 1].time
        let t: Double
        if i == 0 { t = 0 } else if i == pts.count - 1 { t = 1 } else { t = min(hi, max(lo, time.isFinite ? time : lo)) }
        out[i] = ModShapePoint(time: t, level: ModSliderLaw.clamp01(level))
        return out
    }
}
