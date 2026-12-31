// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Native plug-in faces: what they draw and how they answer a touch
//
// A native face is one big display with a slim top bar (undo, redo, ‹ name ⌄ ›, options), and,
// once a point on the display is picked, a strip under the display holding that point's HUD:
// a title, an optional choice chip, rings and sliders, a foot row of switches and menus, and
// More, which widens the same HUD to the right (never taller) with the rest of its controls.
// Nothing picked: no strip, the display takes the whole face.
//
// Everything here is plain Swift: the face builds a `FaceScene` (shapes in a `DrawList`, drawn by
// the Metal renderer, Graphics/MetalCanvas.swift, and text drawn above it by SwiftUI) and turns
// touches into `FaceEvent`s. UI/NativeFaceView.swift hosts it in the plug-in window; each face's
// display is a `FaceDesign` (Model/NativeFaceDesigns*.swift). tools/nativefaces/check.sh draws
// every face on Linux and lays it beside its mock-up.

/// A colour, straight alpha.
struct FaceInk: Hashable {
    var r: Double, g: Double, b: Double, a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    /// 0…255 channels.
    static func rgb(_ r: Int, _ g: Int, _ b: Int, _ a: Double = 1) -> FaceInk {
        FaceInk(Double(r) / 255, Double(g) / 255, Double(b) / 255, a)
    }

    func alpha(_ x: Double) -> FaceInk { FaceInk(r, g, b, a * x) }

    /// Mixed toward `other` by `t` (0: self).
    func mix(_ other: FaceInk, _ t: Double) -> FaceInk {
        FaceInk(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t, a + (other.a - a) * t)
    }
}

/// Shared 20 Hz–20 kHz analyzer palette. Six equal logarithmic bands;
/// hue encodes frequency only, never amplitude, EQ-band identity or clipping.
/// The bass starts at a warm vermilion rather than the collision warning's pure red.
enum SpatialSpectrumInk {
    static let colors = [FaceInk.rgb(255, 78, 19), FaceInk.rgb(255, 145, 0),
                         FaceInk.rgb(255, 213, 0), FaceInk.rgb(39, 220, 73),
                         FaceInk.rgb(0, 196, 246), FaceInk.rgb(31, 115, 255)]

    static func at(_ fraction: Double) -> FaceInk {
        let x = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        return colors[min(colors.count - 1, Int(x * Double(colors.count)))]
    }

    static func hz(_ hz: Double) -> FaceInk {
        at(log(max(hz, 20) / 20) / log(1000))
    }

    /// Split a measured trace at the exact frequency boundaries, interpolating
    /// only their displayed geometry so neither peaks nor bin spacing change.
    static func segments(_ points: [CGPoint], plot: CGRect) -> [(FaceInk, [CGPoint])] {
        guard points.count > 1, plot.width > 0 else { return [] }
        var out: [(FaceInk, [CGPoint])] = []
        var index = 0
        for b in colors.indices {
            let lo = plot.minX + plot.width * CGFloat(b) / CGFloat(colors.count)
            let hi = plot.minX + plot.width * CGFloat(b + 1) / CGFloat(colors.count)
            var row: [CGPoint] = []
            while index + 1 < points.count && points[index + 1].x < lo { index += 1 }
            var i = index
            while i + 1 < points.count, points[i].x <= hi {
                let a = points[i], z = points[i + 1]
                let l = max(lo, a.x), r = min(hi, z.x)
                if r >= l, z.x > a.x {
                    func point(_ x: CGFloat) -> CGPoint {
                        CGPoint(x: x, y: a.y + (z.y - a.y) * (x - a.x) / (z.x - a.x))
                    }
                    if row.isEmpty { row.append(point(l)) }
                    row.append(point(r))
                }
                if z.x >= hi { break }
                i += 1
            }
            index = i
            if row.count > 1 { out.append((colors[b], row)) }
        }
        return out
    }
}

/// Theme-only pigments for the existing face scene; never touch parameter geometry or DSP.
enum CrayonFaceInk {
    static let paper = FaceInk.rgb(250, 236, 211)
    static let pencil = FaceInk.rgb(66, 40, 72)
    static let rainbow = [
        FaceInk.rgb(193, 28, 39), FaceInk.rgb(209, 91, 10),
        FaceInk.rgb(176, 122, 0), FaceInk.rgb(40, 129, 35),
        FaceInk.rgb(23, 91, 190), FaceInk.rgb(126, 41, 160)
    ]

    /// Neutral dark glass becomes paper; neutral outlines and texts become pencil.
    /// Chromatic signals keep their hue and become rich, legible wax on ivory.
    static func paint(_ original: FaceInk, stroke: Bool = false, text: Bool = false) -> FaceInk {
        let hi = max(original.r, original.g, original.b)
        let lo = min(original.r, original.g, original.b)
        let light = (original.r + original.g + original.b) / 3
        let chroma = hi - lo
        let rgb: FaceInk
        if chroma < 0.14 || hi < 0.18 {
            if text { rgb = pencil.mix(FaceInk.rgb(103, 75, 87), 1 - light) }
            else if stroke { rgb = pencil.mix(paper, max(0, min(0.7, (0.52 - light) * 1.8))) }
            else if light < 0.25 { rgb = paper.mix(FaceInk.rgb(226, 204, 176), max(0, min(1, light * 3.1))) }
            else { rgb = paper.mix(pencil, min(0.92, (light - 0.16) * 1.08)) }
        } else {
            let strength = (stroke || text) ? 0.81 : 0.90
            // Preserve even the yellow/orange meter bands; avoid luminous near-white ink.
            let scale = strength / max(0.25, hi)
            rgb = FaceInk(max(0.02, (original.r - lo * 0.63) * scale),
                          max(0.02, (original.g - lo * 0.63) * scale),
                          max(0.02, (original.b - lo * 0.63) * scale))
        }
        return FaceInk(rgb.r, rgb.g, rgb.b, original.a)
    }

    static func spectrum(_ index: Int, count: Int) -> FaceInk {
        rainbow[min(rainbow.count - 1, max(0, index * rainbow.count / max(1, count)))]
    }
}

/// The faces' own tones: a face is dark glass in every theme (`.pluginFace()` keeps it so).
enum FaceTone {
    static let base = FaceInk.rgb(31, 35, 38)
    static let bar = FaceInk.rgb(51, 51, 53)
    static let barLine = FaceInk.rgb(76, 76, 78)
    static let display = FaceInk.rgb(36, 40, 43)
    static let graph = FaceInk.rgb(30, 34, 37)
    static let grid = FaceInk.rgb(58, 62, 66)
    static let strip = FaceInk.rgb(35, 36, 38)
    static let ink = FaceInk.rgb(243, 243, 245)
    static let ink2 = FaceInk.rgb(196, 198, 202)
    static let ink3 = FaceInk.rgb(140, 143, 148)
    static let track = FaceInk.rgb(100, 101, 105)
    static let thumb = FaceInk.rgb(247, 247, 247)
    static let hudEdge = FaceInk.rgb(255, 255, 255, 0.13)
    static let wave = FaceInk.rgb(150, 154, 158)
}

/// Option 1 — Smoked Glass. A neutral pigment over the work, with an even fine
/// rim and no accent wash. The SwiftUI HUD uses these same values over thin
/// material; Metal uses this inexpensive one-pass equivalent instead of making
/// a second full-size backdrop texture or blurring a changing waveform on the CPU.
enum HUDSmoke {
    static let dark = FaceInk.rgb(31, 31, 31)
    static let light = FaceInk.rgb(237, 237, 237)
    static let cover: Double = 0.90
    static let clearCover: Double = 0.25
    static let labelPlate = dark.alpha(0.88)
    static let edge = FaceInk.rgb(255, 255, 255, 0.22)
    static let seam = FaceInk.rgb(255, 255, 255, 0.12)

    static func fill(solid: Bool, clear: Bool = false) -> FaceInk { dark.alpha(solid ? 1 : clear ? clearCover : cover) }
}

enum FaceWeight: Hashable { case regular, medium, semibold, bold }
enum FaceAlign: Hashable { case left, center, right }

/// One line of text; `at` is the baseline's start (left), middle (center) or end (right).
struct FaceText: Equatable {
    var text: String
    var at: CGPoint
    var size: CGFloat
    var weight: FaceWeight = .regular
    var ink: FaceInk = FaceTone.ink
    var align: FaceAlign = .left
}

/// What a face draws: shapes in painting order, then text over all of them.
struct FaceScene {
    var shapes = DrawList<FaceInk>()
    var crayon = false
    var spatialSpectrum = false
    var texts: [FaceText] = []
    /// Where the live stereo vectorscope sits (STEREO SPREAD, FINISHER's Imager); nil: none. The
    /// host lays the scope's own view there (UI/StereoFieldScope.swift: Polar Sample, Polar
    /// Level, Lissajous, correlation and balance from the plug-in's real output).
    var scope: CGRect? = nil
    /// The scope's picture there (`StereoScopeMode.rawValue`).
    var scopeMode: Int = 0
    /// Keys the face drew itself (a suite face's own: `FaceDesign.tapLocal` gets the code).
    var localKeys: [(CGRect, Int)] = []
    /// Graph-local on/off parameters (same undo events as HUD toggles).
    var toggleKeys: [(CGRect, String)] = []
    /// Persistent controls in a dedicated face. They share the shell's normal drag, menu,
    /// automation, accessibility and undo paths; no contextual selection is required.
    var controlKeys: [(CGRect, FaceCtl)] = []
    var choiceKeys: [(CGRect, String)] = []
    /// Independently draggable marks in a graph (not EQ gain/frequency nodes).
    var graphHandles: [FaceGraphHandle] = []
    /// The suite's HUD card: the host keeps the scope's picture off it.
    var cover: CGRect? = nil
    /// The sound's colour in the scope on a face that is not a suite (nil: the suite's emerald);
    /// such a face draws the scope's grid and words itself, as a suite face does.
    var scopeTint: FaceInk? = nil

    mutating func fill(_ r: CGRect, _ ink: FaceInk, clip: CGRect? = nil) {
        var l = DrawLayer(ink, .fill, clip: clip)
        l.rects = [r]
        shapes.add(l)
    }

    mutating func dot(_ c: CGPoint, _ radius: CGFloat, _ ink: FaceInk) {
        var l = DrawLayer(ink)
        l.ellipses = [CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)]
        shapes.add(l)
    }

    mutating func line(_ pts: [CGPoint], _ width: CGFloat, _ ink: FaceInk, round: Bool = true, clip: CGRect? = nil) {
        guard pts.count > 1 else { return }
        var l = DrawLayer(ink, .stroke(width: width, round: round), clip: clip)
        l.lines = [pts]
        shapes.add(l)
    }

    mutating func lines(_ list: [[CGPoint]], _ width: CGFloat, _ ink: FaceInk, round: Bool = false, clip: CGRect? = nil) {
        var l = DrawLayer(ink, .stroke(width: width, round: round), clip: clip)
        l.lines = list.filter { $0.count > 1 }
        shapes.add(l)
    }

    /// Wax columns terminate at the exact measured dB; frequency is the only
    /// quantity encoded by hue. One stroke layer per octave-band colour.
    mutating func rainbowSpectrum(_ points: [CGPoint], plot: CGRect, k: CGFloat) {
        guard points.count > 1, !plot.isEmpty else { return }
        for colour in CrayonFaceInk.rainbow.indices {
            let a = points.count * colour / CrayonFaceInk.rainbow.count
            let b = min(points.count, points.count * (colour + 1) / CrayonFaceInk.rainbow.count + 1)
            guard b > a else { continue }
            let row = Array(points[a..<b])
            let ink = CrayonFaceInk.rainbow[colour]
            lines(row.map { [$0, CGPoint(x: $0.x, y: plot.maxY)] },
                  max(0.65, 1.25 * k), ink.alpha(0.56), round: true, clip: plot)
            line(row, max(0.8, 1.3 * k), ink, round: true, clip: plot)
        }
    }

    /// Paint the measured spectrum behind existing parameter and collision curves.
    /// Six strips and six edges, no new renderer, timer, FFT or backdrop pass.
    mutating func frequencySpectrum(_ points: [CGPoint], plot: CGRect, k: CGFloat,
                                    fill: Double = 0.23, edge: Double = 0.82) {
        for (ink, row) in SpatialSpectrumInk.segments(points, plot: plot) {
            if fill > 0 {
                band(row.map { DrawStripPoint(x: $0.x, top: $0.y, bottom: plot.maxY) },
                     ink.alpha(fill), clip: plot)
            }
            line(row, max(0.8, k), ink.alpha(edge), round: false, clip: plot)
        }
    }

    mutating func band(_ pts: [DrawStripPoint], _ ink: FaceInk, clip: CGRect? = nil) {
        guard pts.count > 1 else { return }
        var l = DrawLayer(ink, .fill, clip: clip)
        l.strips = [pts]
        shapes.add(l)
    }

    /// A band whose colour fades from `top` alpha at `y0` to `bottom` alpha at `y1`, in slices.
    mutating func fadeBand(_ pts: [DrawStripPoint], _ ink: FaceInk, from top: Double, to bottom: Double,
                           y0: CGFloat, y1: CGFloat, x0: CGFloat, x1: CGFloat, slices: Int = 10) {
        guard pts.count > 1, y1 > y0 else { return }
        let n = max(slices, 1)
        for i in 0..<n {
            let a = y0 + (y1 - y0) * CGFloat(i) / CGFloat(n), b = y0 + (y1 - y0) * CGFloat(i + 1) / CGFloat(n)
            let t = (Double(i) + 0.5) / Double(n)
            band(pts, ink.alpha(top + (bottom - top) * t), clip: CGRect(x: x0, y: a, width: x1 - x0, height: b - a))
        }
    }

    /// A rounded rectangle, filled as one shape.
    mutating func round(_ r: CGRect, _ radius: CGFloat, _ ink: FaceInk, clip: CGRect? = nil) {
        let c = min(radius, r.width / 2, r.height / 2)
        var l = DrawLayer(ink, .fill, clip: clip)
        l.rects = [CGRect(x: r.minX + c, y: r.minY, width: r.width - 2 * c, height: r.height),
                   CGRect(x: r.minX, y: r.minY + c, width: c, height: r.height - 2 * c),
                   CGRect(x: r.maxX - c, y: r.minY + c, width: c, height: r.height - 2 * c)]
        for (x, y) in [(r.minX, r.minY), (r.maxX - 2 * c, r.minY), (r.minX, r.maxY - 2 * c), (r.maxX - 2 * c, r.maxY - 2 * c)] {
            l.ellipses.append(CGRect(x: x, y: y, width: 2 * c, height: 2 * c))
        }
        shapes.add(l)
    }

    /// A rounded rectangle's outline.
    mutating func roundEdge(_ r: CGRect, _ radius: CGFloat, _ width: CGFloat, _ ink: FaceInk) {
        line(FaceGeometry.roundRect(r.insetBy(dx: width / 2, dy: width / 2), radius - width / 2), width, ink)
    }

    mutating func text(_ s: String, _ at: CGPoint, _ size: CGFloat, _ weight: FaceWeight = .regular,
                       _ ink: FaceInk = FaceTone.ink, _ align: FaceAlign = .left) {
        guard !s.isEmpty else { return }
        texts.append(FaceText(text: s, at: at, size: size, weight: weight, ink: ink, align: align))
    }
}

/// Text widths without a font engine: Inter / SF average advance per character class, close
/// enough to place a chevron after a word (the host measures real text where it matters).
enum FaceMetrics {
    static func width(_ t: String, _ size: CGFloat, bold: Bool = false) -> CGFloat {
        var w: CGFloat = 0
        for ch in t {
            switch ch {
            case "i", "l", "I", "j", "!", "|", ".", ",", ":", "'", "1": w += 0.30
            case "f", "t", "r", " ": w += 0.36
            case "m", "w", "M", "W": w += 0.86
            case "A"..."Z": w += 0.68
            case "0"..."9": w += 0.60
            case "−", "+": w += 0.62
            default: w += 0.56
            }
        }
        return w * size * (bold ? 1.04 : 1)
    }
}

enum FaceGeometry {
    /// Points along an arc; angles in radians, y down (0 = right, π/2 = down).
    static func arc(_ c: CGPoint, _ r: CGFloat, from a0: Double, to a1: Double, step: Double = 0.12) -> [CGPoint] {
        let n = max(2, Int((abs(a1 - a0) / step).rounded(.up)) + 1)
        return (0..<n).map { i in
            let a = a0 + (a1 - a0) * Double(i) / Double(n - 1)
            return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
        }
    }

    static func roundRect(_ r: CGRect, _ radius: CGFloat) -> [CGPoint] {
        let c = max(0, min(radius, r.width / 2, r.height / 2))
        var p: [CGPoint] = []
        p += arc(CGPoint(x: r.maxX - c, y: r.minY + c), c, from: -.pi / 2, to: 0)
        p += arc(CGPoint(x: r.maxX - c, y: r.maxY - c), c, from: 0, to: .pi / 2)
        p += arc(CGPoint(x: r.minX + c, y: r.maxY - c), c, from: .pi / 2, to: .pi)
        p += arc(CGPoint(x: r.minX + c, y: r.minY + c), c, from: .pi, to: 1.5 * .pi)
        p.append(p[0])
        return p
    }

    /// A smooth line through points (Catmull-Rom, `per` points between each pair).
    static func smooth(_ pts: [CGPoint], per: Int = 8) -> [CGPoint] {
        guard pts.count > 2 else { return pts }
        var out: [CGPoint] = []
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, pts.count - 1)]
            for s in 0..<per {
                let t = CGFloat(s) / CGFloat(per), t2 = t * t, t3 = t2 * t
                let x = 0.5 * ((2 * p1.x) + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2 + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3)
                let y = 0.5 * ((2 * p1.y) + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2 + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3)
                out.append(CGPoint(x: x, y: y))
            }
        }
        out.append(pts[pts.count - 1])
        return out
    }
}

// MARK: - The plug-in's values, as a face sees them

/// What a face reads and moves. The app answers from the plug-in's parameters (UI/NativeFaceView.swift).
protocol FaceParams: AnyObject {
    func has(_ id: String) -> Bool
    /// 0…1 along the control's travel (its taper).
    func norm(_ id: String) -> Double
    /// The value in the parameter's own units.
    func value(_ id: String) -> Double
    func range(_ id: String) -> ClosedRange<Double>
    /// The readout with its unit ("3.0 ms", "+6.0 dB", "4:1").
    func text(_ id: String) -> String
    /// A choice parameter's names; nil for knobs and switches.
    func choices(_ id: String) -> [String]?
    func isSwitch(_ id: String) -> Bool
    func label(_ id: String) -> String
}

extension FaceParams {
    func on(_ id: String) -> Bool { has(id) && value(id) >= 0.5 }
    /// The readout split into number and unit, for a ring ("3.0" over "ms").
    func parts(_ id: String) -> (String, String) {
        let t = text(id)
        guard let space = t.lastIndex(of: " ") else { return (t, "") }
        let unit = String(t[t.index(after: space)...])
        guard unit.count <= 4, !unit.contains(where: { $0.isNumber }) else { return (t, "") }
        return (String(t[..<space]), unit)
    }
}

// MARK: - The HUD of a picked point

enum FaceCtlStyle: Hashable { case ring, slider }

/// One control in a HUD.
struct FaceCtl: Hashable {
    var id: String
    var label: String
    var style: FaceCtlStyle
    init(_ id: String, _ label: String, _ style: FaceCtlStyle) {
        self.id = id; self.label = label; self.style = style
    }
}

/// A key in a HUD's foot row: a switch, or a menu of a choice parameter's names.
enum FaceFoot: Hashable {
    case toggle(String, String)
    case menu(String)
    /// A choice's menu named on the face ("Mode Tube ⌄").
    case labeled(String, String)
    /// Puts every control of the HUD back to its default (one undo step).
    case reset(String)

    /// The choice parameter a menu key opens; nil for switches and Reset.
    var menuID: String? {
        switch self {
        case .menu(let id), .labeled(let id, _): return id
        case .toggle, .reset: return nil
        }
    }
}

struct FaceHUD: Hashable {
    var title: String
    /// The section's own on/off parameter; nil: the ⏻ powers the plug-in's slot.
    var power: String? = nil
    /// A choice shown beside the title ("4:1 ⌄").
    var chip: String? = nil
    var controls: [FaceCtl] = []
    var more: [FaceCtl] = []
    var foot: [FaceFoot] = []
    /// Optional fixed number of columns for a multirow set of compact keys.
    var footGridColumns: Int? = nil
    /// Headphones key (solo this band); a switch parameter.
    var listen: String? = nil
    /// The card's colour when it is not the face's own (an EQ band's colour).
    var accent: FaceInk? = nil
    /// A bin key (delete the picked point: an EQ band).
    var remove = false
    /// A section that widens the card to the right while its switches are on (an EQ band's
    /// dynamics); it takes More's place.
    var side: FaceSide? = nil
}

/// The widened part of a card that its own switches open (an EQ band's Dynamic and Spectral):
/// a title with its value in the card's colour, a level slider with a dB scale down its left,
/// rings beside it, or, when `wide` is there, the rings' values as numbers over that slider.
struct FaceSide: Hashable {
    /// When supplied, draw the measured detector level on the threshold track, independently of the thumb.
    var detectorDB: Double? = nil
    /// The detector controls may have a compact mode selector (Band / Free).
    var modeMenu: String? = nil
    var title: String
    /// The value shown beside the title (the level slider's).
    var readout: String? = nil
    /// Vertical, with the scale's marks (a threshold).
    var level: FaceCtl? = nil
    var controls: [FaceCtl] = []
    /// A slider across the section's foot with a triangle on it (spectral density).
    var wide: FaceCtl? = nil
    /// The section shows now.
    var open = false
}

/// A point on the display that can be picked and dragged.
struct FaceNode: Equatable {
    var at: CGPoint
    /// Which HUD it opens (`FaceDesign.hud(_:)`).
    var hud: Int
    /// Parameters a drag moves, sideways and up-down (up = more).
    var dragX: String? = nil
    var dragY: String? = nil
    /// Points a whole travel takes (0: the display's width or height).
    var spanX: CGFloat = 0
    var spanY: CGFloat = 0
    var invertY = false
    /// The point's own colour (nil: the face's); `dim`: its section is switched off.
    var ink: FaceInk? = nil
    var dim = false
    /// Pitch-note blocks draw their own selection outline, rather than another point over the note.
    var showsMarker = true
}


/// What a face draws on its display, and which points can be picked there.
protocol FaceDesign: AnyObject {
    var name: String { get }
    var accent: FaceInk { get }
    /// The display's title (top left) and readout (top right).
    func titles(_ p: FaceParams) -> (String, String)
    func hud(_ index: Int, _ p: FaceParams) -> FaceHUD
    /// Draws the display into `graph` and returns its points (in the scene's coordinates).
    func draw(_ s: inout FaceScene, graph: CGRect, k: CGFloat, p: FaceParams, picked: Int?) -> [FaceNode]
    /// A touch on the display that is not a point: which HUD it opens (nil: none).
    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int?
    /// Room under the graph for axis labels (design units).
    var axisRoom: CGFloat { get }
    /// The graph starts this far below the display's top (title row), design units.
    var titleRoom: CGFloat { get }
    /// The readout's right edge, in from the face's right edge (design units).
    var readoutInset: CGFloat { get }
    /// Sections the face switches between, named in the title row in place of the title (FINISHER);
    /// empty: none.
    var tabs: [String] { get }
    var tab: Int { get }
    func selectTab(_ i: Int)
    /// Drawn as a whole plug-in on the suite layout (Model/NativeFaceSuite.swift): header, pages,
    /// output column, footer, a HUD card floating over the display.
    var suite: Bool { get }
    /// The suite's row under the header (the pages, or the preset menu) and its footer.
    func subheader(_ p: FaceParams) -> (left: [SuiteItem], right: [SuiteItem])
    func footer(_ p: FaceParams) -> (left: [SuiteItem], right: [SuiteItem])
    /// One of the face's own keys (`SuiteItem.local`, or a key it drew itself) was pressed.
    func tapLocal(_ code: Int)
    /// A double tap on the display away from every point: what to add there (sent as
    /// `FaceEvent.act("ADD", …)`); nil: nothing is added.
    func add(at: CGPoint, graph: CGRect, p: FaceParams) -> [String: Double]?
    /// A tap on the display away from every point puts the HUD away.
    var tapCloses: Bool { get }
    /// Settings the options menu lists (choices and switches), for the picked HUD (nil: none).
    func settings(_ hud: Int?, _ p: FaceParams) -> [String]
}

extension FaceDesign {
    func tapHUD(at: CGPoint, graph: CGRect, p: FaceParams) -> Int? { 0 }
    var axisRoom: CGFloat { 33 }
    var titleRoom: CGFloat { 46 }
    var readoutInset: CGFloat { 17 }
    var tabs: [String] { [] }
    var tab: Int { 0 }
    func selectTab(_ i: Int) {}
    var suite: Bool { false }
    func subheader(_ p: FaceParams) -> (left: [SuiteItem], right: [SuiteItem]) { ([], []) }
    func footer(_ p: FaceParams) -> (left: [SuiteItem], right: [SuiteItem]) { ([], []) }
    func tapLocal(_ code: Int) {}
    func add(at: CGPoint, graph: CGRect, p: FaceParams) -> [String: Double]? { nil }
    var tapCloses: Bool { suite }
    func settings(_ hud: Int?, _ p: FaceParams) -> [String] { [] }
}

/// A separate direct-manipulation target with its own drag law and parameter transaction.
struct FaceGraphHandle {
    var area: CGRect
    var at: CGPoint
    var band: Int
    var parameter: String
    /// Pixel delta from the original touch, not the previous frame.
    var change: (CGPoint) -> [FaceEvent]
}

// MARK: - Touches in, changes out

enum FaceEvent: Equatable {
    case begin(String)
    case set(String, Double)          // 0…1 travel
    case setValue(String, Double)     // own units (switches, choices)
    /// Two linked parameters in one atomic project edit.
    case setPair(String, Double, String, Double)
    case end(String)
    /// A choice parameter's menu, under `rect`.
    case menu(String, CGRect)
    case undo, redo, presetPrevious, presetNext
    case presetMenu(CGRect)
    case options(CGRect)
    case power
    /// Default value (double tap).
    case reset(String)
    /// The suite header's A / B, its ✕ (closes the window), the output column's Reset.
    case compare, closeWindow, resetMeters
    /// Something the plug-in does once, with its numbers: "ADD" (a double tap on the display,
    /// `FaceDesign.add`), "REMOVE" (the bin key, "hud": the picked HUD).
    case act(String, [String: Double])
}

/// The face's own state: what is picked, More, the open/close slides, the touch under way.
final class NativeFaceEngine {
    let design: FaceDesign
    /// The picked point's HUD (nil: none, no strip).
    private(set) var hudIndex: Int?
    private(set) var pickedNode: Int?
    // Selection is logical, not a sample of the current signal. Retain a graph-relative
    // anchor while the analyzer scrolls, the curve changes, or meter values are updated.
    // Its normalized position adapts to window resize without tracking the moving trace.
    private var selectionAnchor: CGPoint?
    private var lastGraph: CGRect?
    private var anchorNeedsNode = false
    private var anchorParameters: Set<String> = []
    var moreOpen = false
    /// 0…1 slides (260 ms; at once under Reduce Motion).
    private(set) var openT: Double = 0
    private(set) var moreT: Double = 0
    var reduceMotion = false
    /// The host follows Reduce Transparency and Increase Contrast independently of motion.
    /// Solid paint is still the identical neutral HUD; only backdrop transmission changes.
    var solidHUDGlass = false
    var clearHUDGlass = false
    var crayon = false
    var spatialSpectrum = false
    /// The plug-in slot plays (the HUD's ⏻ when the section has no switch of its own).
    var slotOn = true
    /// The loaded preset's name (the suite's preset menu; the host sets it).
    var presetName = "Default"
    var lastHUD: Int = 0
    var nodes: [FaceNode] = []
    var hits: [(CGRect, Hit)] = []
    private var drag: Drag?
    private var modulationGraphHUD: Int?
    private var modulationGraphDragging = false
    private var graphHandles: [FaceGraphHandle] = []
    private var graphDrag: (handle: FaceGraphHandle, start: CGPoint)?
    private var lastTap: (id: String, time: Double)?
    /// The last tap on the display's background (a second soon after, close by, adds a point).
    private var lastGraphTap: (at: CGPoint, time: Double)?
    /// A point was just added here: the next scene picks it.
    private var pendingPick: CGPoint?
    /// The card last drawn has a bin key.
    private var removable = false
    /// The open card's colour (its HUD's own, else the face's).
    var cardAccent: FaceInk
    /// Each slider's length as last drawn (points), so a drag moves its thumb with the finger.
    private var sliderTravel: [String: CGFloat] = [:]

    enum Hit {
        case undo, redo, prev, next, name, options
        case tab(Int)
        /// The suite header's A / B and ✕, the output column's Reset, and a face's own key
        /// (`FaceDesign.tapLocal`).
        case compare, closeWindow, resetMeters, local(Int)
        case ctl(FaceCtl)
        /// A side section's control: dragged up-down or sideways over `travel` points.
        case drag(FaceCtl, vertical: Bool, travel: CGFloat)
        /// A side section's level slider, its track from `top` to `bottom`: a press sets it there.
        case level(FaceCtl, top: CGFloat, bottom: CGFloat)
        case chip(String), foot(FaceFoot), listen(String), power(String?), more, close, remove
        case hudBody
    }

    private struct Drag {
        var hit: Hit?
        var node: Int?
        var start: CGPoint
        var startX: Double
        var startY: Double
        var id: [String]
        var moved = false
    }

    init(design: FaceDesign) {
        self.design = design
        cardAccent = design.accent
    }

    static let slide = 0.26

    /// Advances the slides; true while anything still moves.
    @discardableResult
    func step(_ dt: Double) -> Bool {
        let rate = reduceMotion ? 1e9 : 1 / Self.slide
        let wantOpen: Double = hudIndex == nil ? 0 : 1, wantMore: Double = moreOpen ? 1 : 0
        func toward(_ v: Double, _ goal: Double) -> Double {
            v < goal ? min(goal, v + dt * rate) : max(goal, v - dt * rate)
        }
        openT = toward(openT, wantOpen)
        moreT = toward(moreT, wantMore)
        return openT != wantOpen || moreT != wantMore
    }

    var animating: Bool { openT != (hudIndex == nil ? 0 : 1) || moreT != (moreOpen ? 1 : 0) }

    func pick(_ hud: Int?, node: Int? = nil, at point: CGPoint? = nil) {
        if hud != hudIndex { moreOpen = false }
        hudIndex = hud
        pickedNode = hud == nil ? nil : node
        guard let hud else {
            // Keep the old anchor for the closing slide, then replace it on the next pick.
            anchorNeedsNode = false
            anchorParameters.removeAll(keepingCapacity: true)
            return
        }
        lastHUD = hud
        selectionAnchor = nil
        anchorParameters.removeAll(keepingCapacity: true)
        if let node, nodes.indices.contains(node), nodes[node].hud == hud {
            let n = nodes[node]
            anchorParameters = Set([n.dragX, n.dragY].compactMap { $0 })
            if let g = lastGraph { selectionAnchor = normalizedAnchor(n.at, in: g) }
        } else if let point, let g = lastGraph {
            selectionAnchor = normalizedAnchor(point, in: g)
        }
        anchorNeedsNode = selectionAnchor == nil && node != nil
    }

    private func normalizedAnchor(_ at: CGPoint, in g: CGRect) -> CGPoint {
        CGPoint(x: min(max((at.x - g.minX) / max(1, g.width), 0), 1),
                y: min(max((at.y - g.minY) / max(1, g.height), 0), 1))
    }

    /// Only a user edit of the selected node's own position parameters may refresh its
    /// anchor from the next scene. Signal/automation polling never passes this path.
    func userMovedNode(parameters: Set<String>) {
        if hudIndex != nil && !anchorParameters.isDisjoint(with: parameters) {
            anchorNeedsNode = true
        }
    }

    /// Called after drawing the current nodes in either face layout. It intentionally does
    /// not sample the node on ordinary analyzer redraws.
    func syncHUDAnchor(_ L: Layout) {
        lastGraph = L.graph
        guard anchorNeedsNode, let i = pickedNode,
              nodes.indices.contains(i), nodes[i].hud == hudIndex else { return }
        let n = nodes[i]
        selectionAnchor = normalizedAnchor(n.at, in: L.graph)
        anchorParameters = Set([n.dragX, n.dragY].compactMap { $0 })
        anchorNeedsNode = false
    }

    func hudAnchor(_ L: Layout) -> CGPoint {
        let a = selectionAnchor ?? CGPoint(x: 0.5, y: 0.5)
        return CGPoint(x: L.graph.minX + a.x * L.graph.width,
                       y: L.graph.minY + a.y * L.graph.height)
    }

    // MARK: Layout

    struct Layout {
        var k: CGFloat
        var size: CGSize
        var bar: CGRect
        var display: CGRect
        var graph: CGRect
        var strip: CGRect
    }

    /// Design units: the mock-ups' points. The face scales its fixed parts with the window.
    static let designWidth: CGFloat = 926
    static let barHeight: CGFloat = 31
    static let stripHeight: CGFloat = 128
    /// The open HUD has a foot row: the strip grows by its height (set before each scene).
    private var footRows = 0
    /// The open HUD is only its header and a foot row of menus and switches (a meter's): a
    /// shorter card in a shorter strip (set before each scene).
    private var footOnly = false
    private var stripUnits: CGFloat {
        footOnly ? Self.footOnlyStrip + Self.footHeight * CGFloat(max(0, footRows - 1))
                 : Self.stripHeight + Self.footHeight * CGFloat(footRows)
    }
    static let hudHeight: CGFloat = 108
    static let footHeight: CGFloat = 30
    static let footOnlyStrip: CGFloat = 88
    static let footOnlyHUD: CGFloat = 68

    func layout(_ size: CGSize) -> Layout {
        if design.suite { return suiteLayout(size) }
        let nominal = max(0.62, min(1.5, min(size.width / Self.designWidth, size.height / 520)))
        // Keep the full picked card in its own viewport, including the reserved right expansion.
        // A compact host can also expose full-size controls; never let a minimum scale crop the HUD.
        let widest = headerHUD.map { baseWidth($0) + naturalExtraWidth($0) + 24 } ?? Self.designWidth
        let k = max(0.05, min(nominal, size.width / widest, size.height / 240))
        let bar = CGRect(x: 0, y: 0, width: size.width, height: Self.barHeight * k)
        let stripH = stripUnits * k * CGFloat(ease(openT))
        let strip = CGRect(x: 0, y: size.height - stripH, width: size.width, height: stripH)
        let display = CGRect(x: 0, y: bar.maxY, width: size.width, height: strip.minY - bar.maxY)
        let pad = 17 * k
        let top = display.minY + design.titleRoom * k
        let graph = CGRect(x: pad, y: top, width: size.width - 2 * pad,
                           height: max(10, display.maxY - top - design.axisRoom * k))
        return Layout(k: k, size: size, bar: bar, display: display, graph: graph, strip: strip)
    }

    func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    // MARK: Drawing

    func scene(_ size: CGSize, _ p: FaceParams) -> FaceScene {
        if design.suite { return suiteScene(size, p) }
        var s = FaceScene()
        s.crayon = crayon
        s.spatialSpectrum = spatialSpectrum
        let current = design.hud(hudIndex ?? lastHUD, p)
        footRows = footRowCount(current)
        footOnly = current.controls.isEmpty && footRows > 0
        if let side = current.side { moreOpen = side.open }
        measureHeader(current, p)
        let L = layout(size)
        let k = L.k
        hits.removeAll(keepingCapacity: true)
        s.fill(CGRect(origin: .zero, size: size), FaceTone.base)
        // The display.
        s.fill(L.display, FaceTone.display)
        let (title, readout) = design.titles(p)
        if design.tabs.isEmpty {
            s.text(title, CGPoint(x: 17 * k, y: L.display.minY + 28 * k), 15 * k, .semibold)
        } else {
            drawTabs(&s, L)
        }
        // "Ceiling\t−0.3 dB": the name dimmer, the value brighter.
        let parts = readout.split(separator: "\t", maxSplits: 1).map(String.init)
        let ry = L.display.minY + 28 * k, rx = size.width - design.readoutInset * k
        if parts.count == 2 {
            s.text(parts[1], CGPoint(x: rx, y: ry), 13 * k, .regular, FaceTone.ink, .right)
            s.text(parts[0], CGPoint(x: rx - FaceMetrics.width(parts[1], 13 * k) - 11 * k, y: ry), 13 * k, .regular, FaceTone.ink2, .right)
        } else {
            s.text(readout, CGPoint(x: rx, y: ry), 13 * k, .regular, FaceTone.ink2, .right)
        }
        if let prism = design as? PrismFace { prism.slotOn = slotOn }
        nodes = design.draw(&s, graph: L.graph, k: k, p: p, picked: pickedNode)
        syncHUDAnchor(L)
        graphHandles = s.graphHandles
        for (r, code) in s.localKeys { hits.append((r, .local(code))) }
        for (r, id) in s.toggleKeys where p.has(id) { hits.append((r, .foot(.toggle(id, p.label(id))))) }
        for (r, ctl) in s.controlKeys where p.has(ctl.id) { hits.append((r, .ctl(ctl))) }
        for (r, id) in s.choiceKeys where p.has(id) { hits.append((r, .chip(id))) }
        if let at = pendingPick {
            pendingPick = nil
            if let i = nodes.indices.min(by: { dist(nodes[$0].at, at) < dist(nodes[$1].at, at) }), dist(nodes[i].at, at) <= 40 * k {
                pick(nodes[i].hud, node: i)
                return scene(size, p)
            }
        }
        drawNodes(&s, k)
        // The strip and its HUD.
        if L.strip.height > 0.5 {
            drawStrip(&s, L, p)
        }
        drawBar(&s, L, p)
        return s
    }

    /// The sections in the title row: the shown one bright with the face's colour under it.
    private func drawTabs(_ s: inout FaceScene, _ L: Layout) {
        let k = L.k, y = L.display.minY + 28 * k
        var x = 17 * k
        for (i, name) in design.tabs.enumerated() {
            let on = i == design.tab
            let w = FaceMetrics.width(name, 14 * k, bold: true)
            s.text(name, CGPoint(x: x, y: y), 14 * k, on ? .bold : .medium, on ? FaceTone.ink : FaceTone.ink3)
            if on { s.round(CGRect(x: x, y: y + 6 * k, width: w, height: 2.2 * k), 1.1 * k, design.accent) }
            hits.append((CGRect(x: x - 9 * k, y: L.display.minY, width: w + 18 * k, height: 40 * k), .tab(i)))
            x += w + 26 * k
        }
    }

    func drawNodes(_ s: inout FaceScene, _ k: CGFloat) {
        for (i, n) in nodes.enumerated() where n.showsMarker {
            let a = (n.ink ?? design.accent).mix(FaceTone.graph, n.dim ? 0.6 : 0)
            if i == pickedNode && hudIndex != nil {
                s.dot(n.at, 13 * k, a.alpha(0.18))
                s.dot(n.at, 11 * k, FaceTone.thumb)
                s.dot(n.at, 9.5 * k, a.mix(FaceTone.graph, 0.55))
                s.dot(n.at, 8 * k, a)
                s.dot(n.at, 2.6 * k, FaceTone.graph)
            } else {
                s.dot(n.at, 8 * k, FaceTone.thumb.alpha(0.9))
                s.dot(n.at, 7 * k, a)
            }
        }
    }

    private func drawBar(_ s: inout FaceScene, _ L: Layout, _ p: FaceParams) {
        let k = L.k, b = L.bar, mid = b.midY
        s.fill(b, FaceTone.bar)
        s.fill(CGRect(x: 0, y: b.maxY - max(1, 0.5 * k), width: b.width, height: max(1, 0.5 * k)), FaceTone.barLine)
        let ink = FaceTone.ink3, w = 1.4 * k
        // Undo and redo: a hooked arrow each (redo is undo mirrored).
        for (x, mirror, hit) in [(19 * k, CGFloat(1), Hit.undo), (50 * k, CGFloat(-1), Hit.redo)] {
            let c = CGPoint(x: x + 1 * k * mirror, y: mid + 0.5 * k), r = 4.6 * k
            func m(_ q: CGPoint) -> CGPoint { CGPoint(x: c.x + (q.x - c.x) * mirror, y: q.y) }
            var path = [CGPoint(x: c.x - 5 * k, y: c.y - r)]
            path += FaceGeometry.arc(c, r, from: -.pi / 2, to: .pi / 2, step: 0.25)
            path.append(CGPoint(x: c.x - 3 * k, y: c.y + r))
            s.line(path.map(m), w, ink)
            let head = CGPoint(x: c.x - 5 * k, y: c.y - r)
            s.line([CGPoint(x: head.x + 3 * k, y: head.y - 3 * k), head, CGPoint(x: head.x + 3 * k, y: head.y + 3 * k)].map(m), w, ink)
            hits.append((CGRect(x: x - 15 * k, y: 0, width: 30 * k, height: b.height), hit))
        }
        // ‹ NAME ⌄ ›
        let name = design.name
        let nameW = FaceMetrics.width(name, 13 * k, bold: true)
        let cx = b.midX
        s.text(name, CGPoint(x: cx - 6 * k, y: mid + 4.6 * k), 13 * k, .bold, FaceTone.ink, .center)
        let chev = cx - 6 * k + nameW / 2 + 11 * k
        s.line([CGPoint(x: chev - 3.5 * k, y: mid - 1.5 * k), CGPoint(x: chev, y: mid + 2 * k), CGPoint(x: chev + 3.5 * k, y: mid - 1.5 * k)], w, FaceTone.ink)
        let lx = cx - 6 * k - nameW / 2 - 26 * k, rx = chev + 27 * k
        s.line([CGPoint(x: lx + 2.5 * k, y: mid - 5 * k), CGPoint(x: lx - 2.5 * k, y: mid), CGPoint(x: lx + 2.5 * k, y: mid + 5 * k)], w, FaceTone.ink)
        s.line([CGPoint(x: rx - 2.5 * k, y: mid - 5 * k), CGPoint(x: rx + 2.5 * k, y: mid), CGPoint(x: rx - 2.5 * k, y: mid + 5 * k)], w, FaceTone.ink)
        hits.append((CGRect(x: lx - 16 * k, y: 0, width: 32 * k, height: b.height), .prev))
        hits.append((CGRect(x: rx - 16 * k, y: 0, width: 32 * k, height: b.height), .next))
        hits.append((CGRect(x: lx + 16 * k, y: 0, width: rx - lx - 32 * k, height: b.height), .name))
        // PRISM's Settings moved to the face footer; the remaining menu contains actions
        // only (Show Every Control and Reset), so it no longer advertises a Settings icon.
        if design is PrismFace {
            let x = b.maxX - 12 * k
            s.text("Actions", CGPoint(x: x - 11 * k, y: mid + 4 * k), 12 * k, .medium, FaceTone.ink2, .right)
            s.line([CGPoint(x: x - 5 * k, y: mid - 2 * k), CGPoint(x: x - 1 * k, y: mid + 2 * k), CGPoint(x: x + 3 * k, y: mid - 2 * k)], w, ink)
            hits.append((CGRect(x: b.maxX - 82 * k, y: 0, width: 82 * k, height: b.height), .options))
            return
        }
        // Options: three lines with a knob on each.
        let ox = b.maxX - 21 * k
        for (i, knob) in [(-1, 3.0), (0, -3.0), (1, 1.5)] {
            let y = mid + CGFloat(i) * 4.6 * k
            s.line([CGPoint(x: ox - 6.5 * k, y: y), CGPoint(x: ox + 6.5 * k, y: y)], w, ink)
            s.line([CGPoint(x: ox + CGFloat(knob) * k, y: y - 2 * k), CGPoint(x: ox + CGFloat(knob) * k, y: y + 2 * k)], w, ink)
        }
        hits.append((CGRect(x: ox - 18 * k, y: 0, width: 36 * k, height: b.height), .options))
    }

    // MARK: The strip and HUD

    /// Column pitch and width (design units): sliders and rings share one grid.
    static let column: CGFloat = 106
    static let ctlWidth: CGFloat = 88
    static let moreColumn: CGFloat = 97
    static let moreWidth: CGFloat = 79
    static let pad: CGFloat = 16.5

    struct HUDFrame {
        var card: CGRect
        var baseWidth: CGFloat
        var height: CGFloat
    }

    func hudFrame(_ L: Layout, _ hud: FaceHUD) -> HUDFrame {
        let k = L.k
        let base = baseWidth(hud)
        let extra = extraWidth(hud, L)
        let width = (base + extra * CGFloat(ease(moreT))) * k
        let footOnly = hud.controls.isEmpty && !hud.foot.isEmpty
        let rows = footRowCount(hud)
        let height = (footOnly ? Self.footOnlyHUD + Self.footHeight * CGFloat(max(0, rows - 1))
                               : Self.hudHeight + Self.footHeight * CGFloat(rows)) * k
        // Under the picked point, inside the face.
        let anchor = hudAnchor(L).x
        let fullBase = base * k
        // Reserve the entire right extension while closed. More and Less never move
        // the base controls, logical anchor, or left edge, even near a window edge.
        let extraPixels = extra * k
        let x = min(max(anchor - fullBase / 2, 12 * k),
                    max(12 * k, L.size.width - 12 * k - fullBase - extraPixels))
        let y = L.strip.minY + (stripUnits * k - height) / 2
        return HUDFrame(card: CGRect(x: x, y: y, width: width, height: height), baseWidth: fullBase, height: height)
    }

    private func baseWidth(_ hud: FaceHUD) -> CGFloat {
        let cols = max(hud.controls.count, footColumns(hud))
        // Every foot key at least 95 wide, so a switch and its name never run into the next key.
        let foot = hud.foot.isEmpty ? 0 : Self.pad * 2 + 95 * CGFloat(hud.footGridColumns.map { max(1, min($0, hud.foot.count)) } ?? hud.foot.count) - 6
        return max(Self.pad * 2 + Self.column * CGFloat(max(cols, 1) - 1) + Self.ctlWidth, foot, headerNeed)
    }

    /// The open HUD's header, measured with its chip's text (set before each scene): a card with
    /// few controls still fits its title, chip, More and ✕.
    private var headerHUD: FaceHUD?
    private var headerNeed: CGFloat = 0

    private func isPrismShapeChip(_ id: String) -> Bool {
        design is PrismFace && id.hasSuffix(".shape")
    }

    private func measureHeader(_ hud: FaceHUD, _ p: FaceParams) {
        var w = 32.5 + FaceMetrics.width(hud.title, 12, bold: true) + 17
        if let chip = hud.chip, p.has(chip) {
            // Reserve the widest declared choice, not the current label. A live detector/
            // learn state cannot widen the card just because a short label changes to a
            // long one. Numeric chips reserve room for a formatted value and unit.
            let width = p.choices(chip)?.map { FaceMetrics.width(Self.shown($0), 12) }.max() ?? 64
            w += width + 22
            if isPrismShapeChip(chip) { w += 28 }
        }
        if !hud.more.isEmpty { w += 87 }
        if hud.listen != nil { w += hud.more.isEmpty ? 40 : 18 }
        if hud.remove { w += 30 }
        w += hud.more.isEmpty ? 34 : 8
        headerHUD = hud
        headerNeed = w
    }

    /// The More columns' pitch: the usual one, closed up (never under 70) when the widest HUD
    /// would not fit the face.
    private func morePitch(_ hud: FaceHUD, _ L: Layout) -> CGFloat {
        guard hud.more.count > 1 else { return Self.moreColumn }
        let room = L.size.width / L.k - 24 - baseWidth(hud) - 14 - Self.moreWidth - Self.pad
        return max(70, min(Self.moreColumn, room / CGFloat(hud.more.count - 1)))
    }

    private func naturalExtraWidth(_ hud: FaceHUD) -> CGFloat {
        if hud.side != nil { return Self.sideWidth }
        return hud.more.isEmpty ? 0 : 14 + Self.moreColumn * CGFloat(hud.more.count - 1) + Self.moreWidth + Self.pad
    }

    private func extraWidth(_ hud: FaceHUD, _ L: Layout) -> CGFloat {
        if hud.side != nil { return Self.sideWidth }
        return hud.more.isEmpty ? 0 : 14 + morePitch(hud, L) * CGFloat(hud.more.count - 1) + Self.moreWidth + Self.pad
    }

    /// A side section's width (design units): the level slider and its scale, three columns.
    static let sideWidth: CGFloat = 292

    private func footColumns(_ hud: FaceHUD) -> Int {
        hud.foot.isEmpty ? 0 : (hud.footGridColumns.map { max(1, min($0, hud.foot.count)) } ?? max(1, (hud.foot.count + 1) / 2))
    }

    private func footRowCount(_ hud: FaceHUD) -> Int {
        guard !hud.foot.isEmpty else { return 0 }
        let columns = hud.footGridColumns.map { max(1, min($0, hud.foot.count)) } ?? hud.foot.count
        return (hud.foot.count + columns - 1) / columns
    }

    private func drawStrip(_ s: inout FaceScene, _ L: Layout, _ p: FaceParams) {
        let index = hudIndex ?? lastHUD
        let hud = design.hud(index, p)
        let k = L.k, a = hud.accent ?? design.accent
        cardAccent = a
        s.fill(L.strip, FaceTone.strip)
        s.fill(CGRect(x: 0, y: L.strip.minY, width: L.size.width, height: max(1, 0.6 * k)), FaceTone.barLine.alpha(0.8))
        // A soft band of the accent's light across the strip.
        let glowY = L.strip.minY + 64 * k
        for (h, alpha) in [(96.0, 0.018), (80.0, 0.02), (64.0, 0.022), (48.0, 0.024), (32.0, 0.026), (18.0, 0.026)] {
            let hh = CGFloat(h) * k
            s.round(CGRect(x: -20 * k, y: glowY - hh / 2, width: L.size.width + 40 * k, height: hh), hh / 2, a.alpha(alpha))
        }
        removable = hud.remove
        let f = hudFrame(L, hud)
        let c = f.card
        let r = 10 * k
        // The smoked card stays in the same reserved strip, with color only on its
        // functional accent tab and controls. One translucent fill and fine edge.
        s.round(c, r, HUDSmoke.fill(solid: solidHUDGlass, clear: clearHUDGlass))
        s.roundEdge(c, r, max(1, 0.7 * k), HUDSmoke.edge)
        let pointX = hudAnchor(L).x
        let tabX = min(max(pointX, c.minX + 30 * k), c.minX + f.baseWidth - 30 * k)
        s.round(CGRect(x: tabX - 15 * k, y: c.minY - 1.2 * k, width: 30 * k, height: 2.6 * k), 1.3 * k, a)
        hits.append((c, .hudBody))

        // Header. Keep the labels readable without covering the card.
        if clearHUDGlass && !solidHUDGlass {
            s.round(CGRect(x: c.minX + 5 * k, y: c.minY + 3 * k, width: c.width - 10 * k, height: 23 * k), 4 * k, HUDSmoke.labelPlate)
        }
        let hy = c.minY + 18 * k
        let baseLeft = c.minX
        let px = baseLeft + Self.pad * k
        let powered = hud.power.map { p.on($0) } ?? slotOn
        drawPower(&s, CGPoint(x: px, y: hy - 4 * k), 6 * k, powered ? a : FaceTone.ink3)
        hits.append((CGRect(x: px - 14 * k, y: c.minY, width: 28 * k, height: 27 * k), .power(hud.power)))
        s.text(hud.title, CGPoint(x: baseLeft + 32.5 * k, y: hy), 12 * k, .bold)
        var cursor = baseLeft + 32.5 * k + FaceMetrics.width(hud.title, 12 * k, bold: true) + 17 * k
        if let chip = hud.chip, p.has(chip) {
            let t = Self.shown(p.text(chip))
            let glyphRoom: CGFloat = isPrismShapeChip(chip) ? 28 * k : 0
            if glyphRoom > 0 {
                let shape = Int(p.value(chip).rounded())
                let rect = CGRect(x: cursor, y: hy - 14 * k, width: 22 * k, height: 13 * k)
                s.line(PrismFace.shapeGlyph(shape, in: rect), 1.5 * k, FaceTone.ink, round: true)
            }
            s.text(t, CGPoint(x: cursor + glyphRoom, y: hy), 12 * k, .regular, FaceTone.ink)
            let w = FaceMetrics.width(t, 12 * k) + glyphRoom
            let cx = cursor + w + 8 * k
            s.line([CGPoint(x: cx - 3 * k, y: hy - 5.5 * k), CGPoint(x: cx, y: hy - 2.5 * k), CGPoint(x: cx + 3 * k, y: hy - 5.5 * k)], 1.3 * k, FaceTone.ink)
            hits.append((CGRect(x: cursor - 6 * k, y: c.minY, width: w + 22 * k, height: 27 * k), .chip(chip)))
            cursor = cx + 14 * k
        }
        // More › / ‹ Less: the header remains fixed on the base.
        let baseRight = baseLeft + f.baseWidth
        if !hud.more.isEmpty {
            let open = moreOpen
            let mx = baseRight - 87 * k
            let word = open ? "Less" : "More"
            let ink = open ? a : FaceTone.ink
            s.text(word, CGPoint(x: mx, y: hy), 12 * k, .bold, ink)
            let ax = mx + 40 * k
            if !open {
                s.line([CGPoint(x: ax - 2 * k, y: hy - 8 * k), CGPoint(x: ax + 2 * k, y: hy - 4 * k), CGPoint(x: ax - 2 * k, y: hy)], 1.4 * k, ink)
            } else {
                s.line([CGPoint(x: ax + 2 * k, y: hy - 8 * k), CGPoint(x: ax - 2 * k, y: hy - 4 * k), CGPoint(x: ax + 2 * k, y: hy)], 1.4 * k, ink)
            }
            hits.append((CGRect(x: mx - 10 * k, y: c.minY, width: 64 * k, height: 27 * k), .more))
        }
        // Keep all header keys on the base so their hit targets do not move.
        let keysRight = hud.remove || hud.side != nil
        if let listen = hud.listen, p.has(listen) {
            let lx = keysRight ? baseRight - (hud.remove ? 76 : 46) * k : baseRight - (hud.more.isEmpty ? 40 : 102) * k
            drawHeadphones(&s, CGPoint(x: lx, y: hy - 4 * k), k, p.on(listen) ? a : FaceTone.ink2)
            hits.append((CGRect(x: lx - 14 * k, y: c.minY, width: 28 * k, height: 27 * k), .listen(listen)))
        }
        if hud.remove {
            let bx = baseRight - 46 * k
            drawBin(&s, CGPoint(x: bx, y: hy - 4 * k), k, FaceTone.ink2)
            hits.append((CGRect(x: bx - 14 * k, y: c.minY, width: 28 * k, height: 27 * k), .remove))
        }
        // ✕ at the base's right edge.
        let xx = baseRight - 16 * k, xy = hy - 4 * k
        s.line([CGPoint(x: xx - 4.5 * k, y: xy - 4.5 * k), CGPoint(x: xx + 4.5 * k, y: xy + 4.5 * k)], 1.4 * k, FaceTone.ink)
        s.line([CGPoint(x: xx - 4.5 * k, y: xy + 4.5 * k), CGPoint(x: xx + 4.5 * k, y: xy - 4.5 * k)], 1.4 * k, FaceTone.ink)
        hits.append((CGRect(x: xx - 16 * k, y: c.minY, width: 30 * k, height: 27 * k), .close))
        // Header rule.
        s.fill(CGRect(x: c.minX + 9 * k, y: c.minY + 27.5 * k, width: c.width - 18 * k, height: max(1, 0.6 * k)), HUDSmoke.seam)

        // Controls. One alone on a card its foot row widens: a ring in the middle, a slider across.
        if hud.controls.count == 1, f.baseWidth > (2 * Self.pad + Self.ctlWidth + 1) * k, let ctl = hud.controls.first {
            let across = f.baseWidth - 2 * Self.pad * k
            if ctl.style == .ring {
                drawControl(&s, ctl, x: baseLeft + (f.baseWidth - Self.ctlWidth * k) / 2, width: Self.ctlWidth * k, top: c.minY, k: k, p: p)
            } else {
                drawControl(&s, ctl, x: baseLeft + Self.pad * k, width: across, top: c.minY, k: k, p: p)
            }
        } else {
            for (i, ctl) in hud.controls.enumerated() {
                let x = baseLeft + (Self.pad + Self.column * CGFloat(i)) * k
                drawControl(&s, ctl, x: x, width: Self.ctlWidth * k, top: c.minY, k: k, p: p)
            }
        }
        // The extra columns stay at their final positions to the right of the base.
        // Reveal only fully contained controls so hidden hit targets cannot be activated.
        if !hud.more.isEmpty && moreT > 0.001 {
            let wall = CGRect(x: baseRight, y: c.minY, width: max(0, c.maxX - baseRight), height: c.height)
            s.fill(CGRect(x: baseRight, y: c.minY + 12 * k, width: max(1, 0.6 * k), height: c.height - 24 * k), FaceTone.hudEdge, clip: wall)
            let heading = CGPoint(x: baseRight + 14 * k, y: hy)
            if heading.x + 30 * k <= c.maxX {
                s.text("More", heading, 12 * k, .bold, FaceTone.ink2)
            }
            for (i, ctl) in hud.more.enumerated() {
                let x = baseRight + (14 + morePitch(hud, L) * CGFloat(i)) * k + 3 * k
                guard x + (Self.moreWidth + 6) * k <= c.maxX + 0.01 else { continue }
                drawControl(&s, ctl, x: x, width: Self.moreWidth * k, top: c.minY, k: k, p: p, clip: wall)
            }
        }
        if let side = hud.side, moreT >= 0.999 {
            // Draw the complete dynamics/spectral section once its viewport is open. Its
            // threshold meter, detector choice and slider retain their original drag laws.
            let section = CGRect(x: baseRight, y: c.minY,
                                 width: Self.sideWidth * k, height: c.height)
            drawSide(&s, side, section, baseRight: section.minX, hy: hy, k: k, p: p)
        }
        // Foot row: switches and menus, two to a column.
        if !hud.foot.isEmpty {
            let footOnly = hud.controls.isEmpty
            let y = c.minY + (footOnly ? 34 : Self.hudHeight - 6) * k
            let span = (f.baseWidth - 2 * Self.pad * k)
            let n = hud.footGridColumns.map { max(1, min($0, hud.foot.count)) } ?? hud.foot.count
            let gap = 6 * k
            let w = (span - gap * CGFloat(n - 1)) / CGFloat(n)
            for (i, foot) in hud.foot.enumerated() {
                let r = CGRect(x: baseLeft + Self.pad * k + CGFloat(i % n) * (w + gap), y: y + CGFloat(i / n) * Self.footHeight * k, width: w, height: (footOnly ? 26 : 22) * k)
                drawFoot(&s, foot, r, k, p)
            }
        }
    }

    /// A choice's name as the HUD shows it: the plug-ins' capitals ("MID·SIDE") in title case;
    /// names with numbers ("-14 LUFS", "12 dB") or a plus ("TRUE PEAK + RMS") stay as they are.
    static func shown(_ t: String) -> String {
        t.contains(where: \.isLowercase) || !t.contains(where: \.isLetter) || t.contains(where: \.isNumber) || t.contains("+") ? t : t.capitalized
    }

    func drawPower(_ s: inout FaceScene, _ c: CGPoint, _ r: CGFloat, _ ink: FaceInk) {
        s.line(FaceGeometry.arc(c, r, from: -.pi / 2 + 0.75, to: 1.5 * .pi - 0.75, step: 0.2), 1.5 * r / 6, ink)
        s.line([CGPoint(x: c.x, y: c.y - r - 1), CGPoint(x: c.x, y: c.y - r * 0.15)], 1.5 * r / 6, ink)
    }

    private func drawHeadphones(_ s: inout FaceScene, _ c: CGPoint, _ k: CGFloat, _ ink: FaceInk) {
        s.line(FaceGeometry.arc(c, 5.5 * k, from: .pi, to: 2 * .pi, step: 0.2), 1.4 * k, ink)
        s.round(CGRect(x: c.x - 6.8 * k, y: c.y, width: 3.2 * k, height: 5 * k), 1 * k, ink)
        s.round(CGRect(x: c.x + 3.6 * k, y: c.y, width: 3.2 * k, height: 5 * k), 1 * k, ink)
    }

    /// A bin: lid with its handle, body with two slots.
    private func drawBin(_ s: inout FaceScene, _ c: CGPoint, _ k: CGFloat, _ ink: FaceInk) {
        let w = 1.3 * k
        s.line([CGPoint(x: c.x - 6 * k, y: c.y - 4 * k), CGPoint(x: c.x + 6 * k, y: c.y - 4 * k)], w, ink)
        s.line([CGPoint(x: c.x - 2 * k, y: c.y - 4 * k), CGPoint(x: c.x - 2 * k, y: c.y - 6 * k),
                CGPoint(x: c.x + 2 * k, y: c.y - 6 * k), CGPoint(x: c.x + 2 * k, y: c.y - 4 * k)], w, ink)
        s.line([CGPoint(x: c.x - 4.5 * k, y: c.y - 4 * k), CGPoint(x: c.x - 3.8 * k, y: c.y + 6 * k),
                CGPoint(x: c.x + 3.8 * k, y: c.y + 6 * k), CGPoint(x: c.x + 4.5 * k, y: c.y - 4 * k)], w, ink)
        s.line([CGPoint(x: c.x - 1.4 * k, y: c.y - 1.5 * k), CGPoint(x: c.x - 1.4 * k, y: c.y + 3.5 * k)], w, ink)
        s.line([CGPoint(x: c.x + 1.4 * k, y: c.y - 1.5 * k), CGPoint(x: c.x + 1.4 * k, y: c.y + 3.5 * k)], w, ink)
    }

    /// The side section occupies the reserved right extension of the card.
    private func drawSide(_ s: inout FaceScene, _ side: FaceSide, _ c: CGRect, baseRight: CGFloat, hy: CGFloat,
                          k: CGFloat, p: FaceParams) {
        let a = cardAccent
        let wall = CGRect(x: baseRight, y: c.minY, width: c.maxX - baseRight, height: c.height)
        var words = FaceScene()
        s.fill(CGRect(x: c.minX, y: c.minY + 10 * k, width: max(1, 0.6 * k), height: c.height - 20 * k), FaceTone.hudEdge, clip: wall)
        let x0 = baseRight + 12 * k
        words.text(side.title, CGPoint(x: x0, y: hy), 12 * k, .bold)
        if let r = side.readout, p.has(r) {
            words.text(p.text(r), CGPoint(x: x0 + FaceMetrics.width(side.title, 12 * k, bold: true) + 18 * k, y: hy), 12 * k, .bold, a)
        }
        // The mode menu lives in the dynamics header, not a new page or permanent foot row.
        if let id = side.modeMenu, p.has(id), c.maxX - x0 >= 245 * k {
            drawFoot(&s, .menu(id), CGRect(x: x0 + 125 * k, y: c.minY + 3 * k,
                                         width: 57 * k, height: 21 * k), k, p)
        }
        // The level slider: a track down the left, lit from the foot to the thumb, the scale beside it.
        var left = x0
        if let lv = side.level, p.has(lv.id) {
            let top = c.minY + 38 * k, bottom = c.maxY - 12 * k, x = x0 + 8 * k, w = 4 * k
            let t = CGFloat(min(max(p.norm(lv.id), 0), 1)), y = bottom - (bottom - top) * t
            s.round(CGRect(x: x - w / 2, y: top, width: w, height: bottom - top), w / 2, FaceTone.track.alpha(0.6), clip: wall)
            if let db = side.detectorDB {
                let range = p.range(lv.id)
                let span = max(range.upperBound - range.lowerBound, 1)
                let actual = min(max((db - range.lowerBound) / span, 0), 1)
                let green = FaceInk.rgb(26, 215, 81), yellow = FaceInk.rgb(255, 183, 0), red = FaceInk.rgb(255, 51, 45)
                // A continuous low-to-high scale, with the detector's real level brighter than
                // the unlit track. The neutral thumb is still the configured threshold.
                for i in 0..<20 {
                    let lo = Double(i) / 20, hi = Double(i + 1) / 20
                    let t = (lo + hi) / 2
                    let ink = t < 0.67 ? green.mix(yellow, t / 0.67) : yellow.mix(red, (t - 0.67) / 0.33)
                    let h = (bottom - top) * CGFloat(hi - lo)
                    let sy = bottom - (bottom - top) * CGFloat(hi)
                    s.fill(CGRect(x: x - w / 2, y: sy, width: w, height: h), ink.alpha(0.28), clip: wall)
                    if actual > lo {
                        let lit = min(actual, hi)
                        s.fill(CGRect(x: x - w / 2, y: bottom - (bottom - top) * CGFloat(lit), width: w,
                                      height: (bottom - top) * CGFloat(lit - lo)), ink, clip: wall)
                    }
                }
            } else {
                s.round(CGRect(x: x - w / 2, y: y, width: w, height: bottom - y), w / 2, a, clip: wall)
            }
            s.round(CGRect(x: x - 9 * k, y: y - 1.6 * k, width: 18 * k, height: 3.2 * k), 1.6 * k, FaceTone.thumb, clip: wall)
            let range = p.range(lv.id)
            var marks: [[CGPoint]] = []
            var db = range.upperBound
            while db >= range.lowerBound - 0.01 {
                let u = CGFloat((db - range.lowerBound) / (range.upperBound - range.lowerBound))
                let my = bottom - (bottom - top) * u
                marks.append([CGPoint(x: x + 8 * k, y: my), CGPoint(x: x + 11 * k, y: my)])
                words.text(db == 0 ? "0" : String(format: "%.0f", db).replacingOccurrences(of: "-", with: "−"),
                           CGPoint(x: x + 38 * k, y: my + 3.8 * k), 10.5 * k, .regular, FaceTone.ink2, .right)
                db -= 12
            }
            s.lines(marks, max(0.7, 0.8 * k), FaceTone.ink3, clip: wall)
            hits.append((CGRect(x: x - 14 * k, y: top - 8 * k, width: 52 * k, height: bottom - top + 16 * k), .level(lv, top: top, bottom: bottom)))
            left = x0 + 60 * k
        }
        let right = c.maxX - 10 * k
        if let wide = side.wide {
            // The rings' values as numbers in a row, the wide slider under a rule.
            let col = (right - left) / CGFloat(max(side.controls.count, 1))
            for (i, ctl) in side.controls.enumerated() where p.has(ctl.id) {
                let cx = left + col * (CGFloat(i) + 0.5)
                words.text(ctl.label, CGPoint(x: cx, y: c.minY + 47 * k), 11 * k, .regular, FaceTone.ink2, .center)
                words.text(p.text(ctl.id), CGPoint(x: cx, y: c.minY + 66 * k), 12.5 * k, .bold, FaceTone.ink, .center)
                hits.append((CGRect(x: cx - col / 2, y: c.minY + 32 * k, width: col, height: 42 * k), .drag(ctl, vertical: true, travel: 180 * k)))
            }
            s.fill(CGRect(x: left, y: c.minY + 80 * k, width: right - left, height: max(1, 0.6 * k)), FaceTone.hudEdge, clip: wall)
            if p.has(wide.id) {
                words.text(wide.label, CGPoint(x: left, y: c.minY + 98 * k), 11.5 * k, .regular, FaceTone.ink)
                words.text(p.text(wide.id), CGPoint(x: right - 4 * k, y: c.minY + 98 * k), 11.5 * k, .bold, FaceTone.ink, .right)
                let y = c.minY + 124 * k, h = 2.4 * k, w = right - left - 4 * k
                let t = CGFloat(min(max(p.norm(wide.id), 0), 1)), at = left + w * t
                s.round(CGRect(x: left, y: y - h / 2, width: w, height: h), h / 2, FaceTone.track, clip: wall)
                s.round(CGRect(x: left, y: y - h / 2, width: at - left, height: h), h / 2, a, clip: wall)
                var tri = DrawLayer(FaceTone.thumb, .fill, clip: wall)
                tri.strips = [[DrawStripPoint(x: at - 5.5 * k, top: y - 11 * k, bottom: y - 11 * k),
                               DrawStripPoint(x: at, top: y - 11 * k, bottom: y - 1 * k),
                               DrawStripPoint(x: at + 5.5 * k, top: y - 11 * k, bottom: y - 11 * k)]]
                s.shapes.add(tri)
                hits.append((CGRect(x: left - 6 * k, y: c.minY + 84 * k, width: w + 12 * k, height: 50 * k),
                             .drag(wide, vertical: false, travel: w)))
            }
        } else {
            // Rings, one a column.
            let col = (right - left) / CGFloat(max(side.controls.count, 1))
            for (i, ctl) in side.controls.enumerated() {
                let x = left + col * CGFloat(i) + (col - 60 * k) / 2
                drawControl(&s, ctl, x: x, width: 60 * k, top: c.minY + 18 * k, k: k, p: p, clip: wall)
            }
        }
        s.texts += words.texts.filter { $0.at.x > baseRight + 4 * k && $0.at.x < c.maxX }
    }

    func drawControl(_ s: inout FaceScene, _ ctl: FaceCtl, x: CGFloat, width: CGFloat, top: CGFloat,
                             k: CGFloat, p: FaceParams, clip: CGRect? = nil) {
        guard p.has(ctl.id) else { return }
        if clearHUDGlass && !solidHUDGlass { s.round(CGRect(x: x - 3 * k, y: top + 33 * k, width: width + 6 * k, height: 68 * k), 5 * k, HUDSmoke.labelPlate, clip: clip) }
        let a = cardAccent
        let t = CGFloat(p.norm(ctl.id))
        switch ctl.style {
        case .slider:
            s.text(ctl.label, CGPoint(x: x, y: top + 48.5 * k), 11 * k, .regular, FaceTone.ink2)
            s.text(p.text(ctl.id), CGPoint(x: x, y: top + 70 * k), 14 * k, .bold)
            let y = top + 84.5 * k, h = max(1.5, 2 * k)
            s.round(CGRect(x: x, y: y - h / 2, width: width, height: h), h / 2, FaceTone.track)
            let range = p.range(ctl.id)
            if range.lowerBound < 0 && range.upperBound > 0 {
                // Bipolar: lit from the middle out.
                let mid = x + width / 2, at = x + width * t
                s.round(CGRect(x: min(mid, at), y: y - h / 2, width: abs(at - mid), height: h), h / 2, a)
            } else {
                s.round(CGRect(x: x, y: y - h / 2, width: width * t, height: h), h / 2, a)
            }
            s.round(CGRect(x: x + width * t - 1.5 * k, y: y - 6 * k, width: 3 * k, height: 12 * k), 1.5 * k, FaceTone.thumb)
            hits.append((CGRect(x: x - 6 * k, y: top + 30 * k, width: width + 12 * k, height: 70 * k), .ctl(ctl)))
            sliderTravel[ctl.id] = width
        case .ring:
            let c = CGPoint(x: x + width / 2, y: top + 72.5 * k), r = 25 * k, w = 3 * k
            s.text(ctl.label, CGPoint(x: c.x, y: top + 44 * k), 11 * k, .regular, FaceTone.ink2, .center)
            let a0 = 0.75 * .pi, a1 = 2.25 * .pi
            s.line(FaceGeometry.arc(c, r, from: a0, to: a1), w, FaceTone.track.alpha(0.55), round: true, clip: clip)
            let bipolar = p.range(ctl.id).lowerBound < 0 && p.range(ctl.id).upperBound > 0
            let from = bipolar ? 1.5 * .pi : a0
            let to = a0 + (a1 - a0) * Double(t)
            if abs(to - from) > 0.01 {
                s.line(FaceGeometry.arc(c, r, from: min(from, to), to: max(from, to)), w, a, round: true, clip: clip)
            }
            let end = CGPoint(x: c.x + r * CGFloat(cos(to)), y: c.y + r * CGFloat(sin(to)))
            s.dot(end, 2.6 * k, FaceTone.thumb)
            let (num, unit) = p.parts(ctl.id)
            s.text(num, CGPoint(x: c.x, y: c.y + (unit.isEmpty ? 4.5 : 2) * k), 13 * k, .bold, FaceTone.ink, .center)
            if !unit.isEmpty { s.text(unit, CGPoint(x: c.x, y: c.y + 14.5 * k), 10 * k, .regular, FaceTone.ink2, .center) }
            hits.append((CGRect(x: c.x - 40 * k, y: top + 30 * k, width: 80 * k, height: 75 * k), .ctl(ctl)))
        }
    }

    func drawFoot(_ s: inout FaceScene, _ foot: FaceFoot, _ r: CGRect, _ k: CGFloat, _ p: FaceParams) {
        let a = cardAccent
        switch foot {
        case .toggle(let id, let label):
            guard p.has(id) else { return }
            let on = p.on(id)
            s.round(r, 5 * k, on ? a.alpha(0.24) : FaceInk.rgb(255, 255, 255, 0.07))
            // Keep the established spacing when it fits. A longer label in a compact
            // foot row (e.g. PRISM's Resonance) needs its switch and caption centred together,
            // instead of letting the switch spill into the neighbouring toggle.
            let preferredX = r.midX - CGFloat(label.count) * 3.1 * k - 22 * k
            let compact = preferredX < r.minX + 3 * k
            let labelSize = compact ? min(10.5 * k, 10.5 * k * max(r.width - 28 * k, 1) / max(FaceMetrics.width(label, 10.5 * k), 1)) : 10.5 * k
            let labelWidth = FaceMetrics.width(label, labelSize)
            let swX = compact ? r.midX - (21 * k + labelWidth) / 2 : preferredX
            let sw = CGRect(x: swX, y: r.midY - 4.5 * k, width: 16 * k, height: 9 * k)
            s.round(sw, 4.5 * k, on ? a : FaceTone.track)
            s.dot(CGPoint(x: on ? sw.maxX - 4.5 * k : sw.minX + 4.5 * k, y: sw.midY), 3.4 * k, FaceTone.thumb)
            let labelX = compact ? sw.maxX + 5 * k + labelWidth / 2 : r.midX + 4 * k
            s.text(label, CGPoint(x: labelX, y: r.midY + 3.8 * k), labelSize, .medium, FaceTone.ink, .center)
            hits.append((r, .foot(foot)))
        case .reset(let label):
            s.round(r, 5 * k, FaceInk.rgb(255, 255, 255, 0.07))
            s.text(label, CGPoint(x: r.midX, y: r.midY + 3.8 * k), 10.5 * k, .medium, FaceTone.ink, .center)
            hits.append((r, .foot(foot)))
        case .menu(let id), .labeled(let id, _):
            guard p.has(id) else { return }
            s.round(r, 5 * k, FaceInk.rgb(255, 255, 255, 0.07))
            let v = Self.shown(p.text(id))
            var t: String
            if case .labeled(_, let label) = foot, !label.isEmpty { t = label + " " + v } else { t = v }
            // Ellipsize long scale, mode and voice names, keeping the full name in the menu.
            // Do not shrink them into unreadable microtext on a compact floating window.
            let available = max(1, r.width - 18 * k)
            let font = 10.5 * k
            if FaceMetrics.width(t, font) > available {
                while !t.isEmpty && FaceMetrics.width(t + "…", font) > available { t.removeLast() }
                t += "…"
            }
            let textCenter = r.midX - 5 * k
            s.text(t, CGPoint(x: textCenter, y: r.midY + 3.8 * k), font, .medium, FaceTone.ink, .center)
            let cx = min(r.maxX - 5 * k, textCenter + FaceMetrics.width(t, font) / 2 + 8 * k)
            s.line([CGPoint(x: cx - 2.5 * k, y: r.midY - 1.5 * k), CGPoint(x: cx, y: r.midY + 1 * k), CGPoint(x: cx + 2.5 * k, y: r.midY - 1.5 * k)], 1.2 * k, FaceTone.ink)
            hits.append((r, .foot(foot)))
        }
    }

    // MARK: Touches

    private func hit(_ pt: CGPoint) -> Hit? {
        // Last drawn is on top; the card's body only catches what its keys miss.
        var body: Hit?
        for (r, h) in hits.reversed() where r.contains(pt) {
            if case .hudBody = h { body = h; continue }
            return h
        }
        return body
    }

    func press(_ pt: CGPoint, size: CGSize, p: FaceParams, time: Double) -> [FaceEvent] {
        let L = layout(size)
        if let h = hit(pt) {
            switch h {
            case .ctl(let c):
                var events: [FaceEvent] = []
                if let last = lastTap, last.id == c.id, time - last.time < 0.3 {
                    lastTap = nil
                    events.append(.reset(c.id))
                } else {
                    lastTap = (c.id, time)
                }
                drag = Drag(hit: h, node: nil, start: pt, startX: p.norm(c.id), startY: 0, id: [c.id])
                return events + [.begin(c.id)]
            case .drag(let c, _, _):
                var events: [FaceEvent] = []
                if let last = lastTap, last.id == c.id, time - last.time < 0.3 {
                    lastTap = nil
                    events.append(.reset(c.id))
                } else {
                    lastTap = (c.id, time)
                }
                drag = Drag(hit: h, node: nil, start: pt, startX: p.norm(c.id), startY: 0, id: [c.id])
                return events + [.begin(c.id)]
            case .level(let c, let top, let bottom):
                // The thumb jumps to the press, then follows the finger.
                let t = Double(min(max((bottom - pt.y) / max(bottom - top, 1), 0), 1))
                drag = Drag(hit: .drag(c, vertical: true, travel: bottom - top), node: nil, start: pt, startX: t, startY: 0, id: [c.id])
                return [.begin(c.id), .set(c.id, t)]
            default:
                drag = Drag(hit: h, node: nil, start: pt, startX: 0, startY: 0, id: [])
                return []
            }
        }
        // A graph mark has a separate hit target from the normal band node. Choose the closest
        // mark when the handles of a narrow range overlap.
        if let handle = graphHandles.filter({ $0.area.contains(pt) }).min(by: { dist($0.at, pt) < dist($1.at, pt) }) {
            // When the HUD is closed, opening it would resize the graph under the finger.
            // Keep the geometry stable during the drag and select the band on release.
            graphDrag = (handle, pt)
            lastGraphTap = nil
            return [.begin(handle.parameter)]
        }
        if let editor = design as? ModulationGraphGesture,
           let (hud, events) = editor.beginGraph(pt, graph: L.graph, p: p) {
            drag = nil
            modulationGraphDragging = true
            modulationGraphHUD = hud
            return events
        }
        // A point on the display.
        let grab = 22 * L.k
        if let i = nodes.indices.min(by: { dist(nodes[$0].at, pt) < dist(nodes[$1].at, pt) }),
           dist(nodes[i].at, pt) <= grab {
            let n = nodes[i]
            pick(n.hud, node: i)
            let ids = [n.dragX, n.dragY].compactMap { $0 }.filter { p.has($0) }
            drag = Drag(hit: nil, node: i, start: pt, startX: n.dragX.map { p.norm($0) } ?? 0,
                        startY: n.dragY.map { p.norm($0) } ?? 0, id: ids)
            return ids.map { .begin($0) }
        }
        // A second tap soon after, close by, on the display's background adds a point there.
        if L.graph.contains(pt) {
            if let last = lastGraphTap, time - last.time < 0.35, dist(last.at, pt) < 24 * L.k,
               let fields = design.add(at: pt, graph: L.graph, p: p) {
                lastGraphTap = nil
                pendingPick = pt
                drag = nil
                return [.act("ADD", fields)]
            }
            lastGraphTap = (pt, time)
        }
        if L.graph.insetBy(dx: -8, dy: -8).contains(pt), let h = design.tapHUD(at: pt, graph: L.graph, p: p) {
            let near = nodes.indices.filter { nodes[$0].hud == h }.min { abs(nodes[$0].at.x - pt.x) < abs(nodes[$1].at.x - pt.x) }
            pick(h, node: near, at: pt)
            drag = nil
            return []
        }
        // A tap on the display away from every point puts the HUD away (the suite, an EQ).
        if design.tapCloses, L.graph.contains(pt) { pick(nil) }
        drag = nil
        return []
    }

    func move(_ pt: CGPoint, size: CGSize, p: FaceParams) -> [FaceEvent] {
        if modulationGraphDragging, let editor = design as? ModulationGraphGesture {
            return editor.moveGraph(pt, p: p)
        }
        if let g = graphDrag {
            return g.handle.change(CGPoint(x: pt.x - g.start.x, y: pt.y - g.start.y))
        }
        guard var d = drag else { return [] }
        let L = layout(size)
        if dist(pt, d.start) > Self.tapSlop { d.moved = true }
        drag = d
        if let h = d.hit, case .ctl(let c) = h {
            let t: Double
            switch c.style {
            case .ring: t = d.startX + Double(d.start.y - pt.y) / Double(180 * L.k) + Double(pt.x - d.start.x) / Double(600 * L.k)
            case .slider:
                // The thumb follows the finger along the slider's own length.
                let travel = sliderTravel[c.id] ?? (moreOpen ? Self.moreWidth : Self.ctlWidth) * L.k
                t = d.startX + Double(pt.x - d.start.x) / Double(max(travel, 1))
            }
            return [.set(c.id, min(max(t, 0), 1))]
        }
        if let h = d.hit, case .drag(let c, let vertical, let travel) = h {
            let moved = vertical ? d.start.y - pt.y : pt.x - d.start.x
            return [.set(c.id, min(max(d.startX + Double(moved / max(travel, 1)), 0), 1))]
        }
        if let i = d.node, i < nodes.count {
            let n = nodes[i]
            var out: [FaceEvent] = []
            if let x = n.dragX, p.has(x) {
                let span = n.spanX > 0 ? n.spanX * L.k : L.graph.width
                out.append(.set(x, min(max(d.startX + Double((pt.x - d.start.x) / span), 0), 1)))
            }
            if let y = n.dragY, p.has(y) {
                let span = n.spanY > 0 ? n.spanY * L.k : L.graph.height
                let dy = Double((d.start.y - pt.y) / span) * (n.invertY ? -1 : 1)
                out.append(.set(y, min(max(d.startY + dy, 0), 1)))
            }
            return out
        }
        return []
    }

    func release(_ pt: CGPoint, size: CGSize, p: FaceParams) -> [FaceEvent] {
        if modulationGraphDragging, let editor = design as? ModulationGraphGesture {
            modulationGraphDragging = false
            let node = nodes.indices.filter { nodes[$0].hud == modulationGraphHUD }
                .min { dist(nodes[$0].at, pt) < dist(nodes[$1].at, pt) }
            pick(modulationGraphHUD, node: node, at: pt)
            modulationGraphHUD = nil
            return editor.endGraph()
        }
        if let g = graphDrag {
            graphDrag = nil
            pick(g.handle.band, node: nodes.firstIndex { $0.hud == g.handle.band })
            return [.end(g.handle.parameter)]
        }
        guard let d = drag else { return [] }
        drag = nil
        let ends = d.id.map { FaceEvent.end($0) }
        guard let h = d.hit, !d.moved else { return ends }
        let near = hits.first { r, _ in r.contains(pt) }?.0 ?? CGRect(origin: pt, size: .zero)
        return ends + activate(h, size: size, p: p, near: near)
    }

    private func activate(_ h: Hit, size: CGSize, p: FaceParams, near: CGRect) -> [FaceEvent] {
        let L = layout(size)
        switch h {
        case .undo: return [.undo]
        case .redo: return [.redo]
        case .prev: return [.presetPrevious]
        case .next: return [.presetNext]
        case .name: return [.presetMenu(CGRect(x: L.bar.midX - 60, y: L.bar.minY, width: 120, height: L.bar.height))]
        case .options: return [.options(near)]
        case .tab(let i):
            if i != design.tab { design.selectTab(i); pick(nil) }
            return []
        case .ctl, .drag, .level: return []
        case .remove: return removePicked()
        case .chip(let id): return [.menu(id, near)]
        case .foot(let f):
            switch f {
            case .toggle(let id, _): return [.begin(id), .setValue(id, p.on(id) ? 0 : 1), .end(id)]
            case .menu(let id), .labeled(let id, _): return [.menu(id, near)]
            case .reset:
                let hud = design.hud(hudIndex ?? lastHUD, p)
                let ids = (hud.controls + hud.more).map(\.id).filter { p.has($0) }
                guard let first = ids.first else { return [] }
                return [.begin(first)] + ids.map { .reset($0) } + [.end(first)]
            }
        case .compare: return [.compare]
        case .closeWindow: return [.closeWindow]
        case .resetMeters: return [.resetMeters]
        case .local(let code):
            if let action = (design as? UtilityFaceActions)?.action(code) { return [.act(action, [:])] }
            design.tapLocal(code)
            return []
        case .listen(let id): return [.begin(id), .setValue(id, p.on(id) ? 0 : 1), .end(id)]
        case .power(let id):
            if let id { return [.begin(id), .setValue(id, p.on(id) ? 0 : 1), .end(id)] }
            return [.power]
        case .more:
            moreOpen.toggle()
            return []
        case .close:
            pick(nil)
            return []
        case .hudBody:
            return []
        }
    }

    /// How far a finger may wander on a key and still press it (points): a fingertip's tap
    /// rolls a few points as it lifts.
    static let tapSlop: CGFloat = 10

    /// UIKit took the touch away. When the face's top bar is moving the window, every edit under
    /// way ends where it stands and no key acts (`cancel`). Any other taker, such as the
    /// window's bring-to-front tap recognising as the finger lifts, still leaves a tap on the
    /// face: it ends as a release where the finger was, so tabs and HUD keys act.
    func taken(_ pt: CGPoint, size: CGSize, p: FaceParams, windowMoving: Bool) -> [FaceEvent] {
        windowMoving ? cancel() : release(pt, size: size, p: p)
    }

    /// The touch was taken away (the window is being moved by its top bar): every edit under
    /// way ends where it stands and no key acts.
    func cancel() -> [FaceEvent] {
        if modulationGraphDragging, let editor = design as? ModulationGraphGesture {
            modulationGraphDragging = false
            modulationGraphHUD = nil
            return editor.endGraph()
        }
        if let g = graphDrag {
            graphDrag = nil
            return [.end(g.handle.parameter)]
        }
        guard let d = drag else { return [] }
        drag = nil
        return d.id.map { FaceEvent.end($0) }
    }

    /// Escape: closes the HUD.
    func dismiss() { pick(nil) }

    /// The bin key, or Delete: the picked point goes (its HUD has a bin).
    func removePicked() -> [FaceEvent] {
        guard let h = hudIndex, removable else { return [] }
        pick(nil)
        return [.act("REMOVE", ["hud": Double(h)])]
    }

    /// The options menu's Show Every Control: the HUD open with More.
    func showAll() {
        pick(hudIndex ?? lastHUD, node: pickedNode ?? (nodes.isEmpty ? nil : 0))
        moreOpen = true
    }

    // MARK: Accessibility for the same scene and controls

    struct AccessTarget {
        enum Action {
            case parameter(String)
            case selectNode(Int)
            case hit(Hit)
            case addBand
            case showControls
        }
        let key: String
        let label: String
        let rect: CGRect
        let value: String?
        let adjustable: Bool
        let action: Action
    }

    /// The hit map is the source of truth, not a second hand-maintained parameter list. Menus
    /// use their actual UIButtons, and obscured/off-screen graph points are excluded.
    func accessTargets(_ size: CGSize, _ p: FaceParams, texts: [FaceText]) -> [AccessTarget] {
        let L = layout(size), bounds = CGRect(origin: .zero, size: size)
        let cards = hits.compactMap { r, h -> CGRect? in
            if case .hudBody = h { return r }; return nil
        }
        var out: [AccessTarget] = []
        var keys = Set<String>()
        func add(_ key: String, _ label: String, _ rect: CGRect, value: String? = nil,
                 adjustable: Bool = false, action: AccessTarget.Action) {
            let r = rect.intersection(bounds)
            guard !r.isNull, r.width > 0, r.height > 0, keys.insert(key).inserted else { return }
            out.append(AccessTarget(key: key, label: label, rect: r, value: value,
                                    adjustable: adjustable, action: action))
        }
        func parameter(_ id: String, _ label: String, _ rect: CGRect) {
            guard p.has(id) else { return }
            add("parameter:" + id, label, rect, value: p.text(id),
                adjustable: !p.isSwitch(id) || p.choices(id) != nil, action: .parameter(id))
        }
        func key(_ name: String, _ label: String, _ r: CGRect, _ h: Hit, value: String? = nil) {
            add(name, label, r, value: value, action: .hit(h))
        }
        for (r, h) in hits {
            switch h {
            case .ctl(let c), .drag(let c, _, _), .level(let c, _, _):
                parameter(c.id, c.label, r)
            case .foot(.toggle(let id, let label)): parameter(id, label, r)
            case .listen(let id): parameter(id, "Listen to band", r)
            case .power(let id):
                if let id { parameter(id, p.label(id), r) }
                else { key("power", "Plug-in power", r, h, value: slotOn ? "On" : "Off") }
            case .foot(.reset(let title)): key("resetCard", title, r, h)
            case .undo: key("undo", "Undo", r, h)
            case .redo: key("redo", "Redo", r, h)
            case .prev: key("previousPreset", "Previous preset", r, h)
            case .next: key("nextPreset", "Next preset", r, h)
            case .tab(let i):
                if design.tabs.indices.contains(i) {
                    key("tab:\(i)", design.tabs[i], r, h, value: design.tab == i ? "Selected" : nil)
                }
            case .compare: key("compare", "Compare A and B", r, h)
            case .closeWindow: key("closeWindow", "Close plug-in window", r, h)
            case .resetMeters: key("resetMeters", "Reset meters", r, h)
            case .more: key("more", moreOpen ? "Less controls" : "More controls", r, h)
            case .close: key("closeHUD", "Close parameter card", r, h)
            case .remove: key("removeBand", "Delete selected band", r, h)
            case .local(let code):
                if (design as? UtilityFaceActions)?.menu(code) != nil { break }
                let label = texts.last(where: { r.insetBy(dx: 0, dy: -3).contains($0.at) })?.text
                    ?? (design as? UtilityFaceActions)?.action(code) ?? "Graph option \(code)"
                key("local:\(code)", label, r, h)
            case .hudBody, .chip, .foot(.menu), .foot(.labeled), .name, .options: break
            }
        }
        // A node opens its real contextual controls, each then independently adjustable.
        for (i, n) in nodes.enumerated() where L.graph.contains(n.at) &&
            !cards.contains(where: { $0.contains(n.at) }) {
            let hud = design.hud(n.hud, p)
            let label = hud.title.isEmpty ? design.name : hud.title
            let value = [n.dragX, n.dragY].compactMap { $0 }.filter { p.has($0) }.map { p.label($0) + " " + p.text($0) }
            let r = CGRect(x: n.at.x - 18 * L.k, y: n.at.y - 18 * L.k, width: 36 * L.k, height: 36 * L.k)
            add("node:\(n.hud):\(i)", label, r, value: value.isEmpty ? nil : value.joined(separator: ", "),
                action: .selectNode(i))
        }
        for handle in graphHandles where !cards.contains(where: { $0.contains(handle.at) }) {
            parameter(handle.parameter, p.label(handle.parameter), handle.area)
        }
        // A graph without visible nodes still has an explicit entry to its contextual control.
        if hudIndex == nil && nodes.isEmpty && design.tapHUD(at: CGPoint(x: L.graph.midX, y: L.graph.midY), graph: L.graph, p: p) != nil {
            add("showControls", "Show graph controls", L.graph, action: .showControls)
        }
        if design.add(at: CGPoint(x: L.graph.midX, y: L.graph.midY), graph: L.graph, p: p) != nil {
            add("addBand", "Add band at graph center", L.graph, action: .addBand)
        }
        return out.sorted { a, b in
            let rowA = Int(a.rect.midY / 10), rowB = Int(b.rect.midY / 10)
            return rowA == rowB ? a.rect.midX < b.rect.midX : rowA < rowB
        }
    }

    func accessActivate(_ action: AccessTarget.Action, size: CGSize, p: FaceParams) -> [FaceEvent] {
        let L = layout(size)
        let at = CGPoint(x: L.graph.midX, y: L.graph.midY)
        switch action {
        case .parameter(let id):
            guard p.has(id), p.isSwitch(id), p.choices(id) == nil else { return [] }
            return [.begin(id), .setValue(id, p.on(id) ? 0 : 1), .end(id)]
        case .selectNode(let i):
            guard nodes.indices.contains(i) else { return [] }
            pick(nodes[i].hud, node: i)
            return []
        case .hit(let h):
            return activate(h, size: size, p: p, near: .zero)
        case .showControls:
            if let index = design.tapHUD(at: at, graph: L.graph, p: p) { pick(index, at: at) }
            return []
        case .addBand:
            guard let fields = design.add(at: at, graph: L.graph, p: p) else { return [] }
            pendingPick = at
            return [.act("ADD", fields)]
        }
    }

    /// VoiceOver adjustment uses exactly the same normalized range and undo path as a drag.
    func accessAdjust(_ id: String, by direction: Double, p: FaceParams) -> [FaceEvent] {
        guard p.has(id) else { return [] }
        if let choices = p.choices(id), !choices.isEmpty {
            let range = p.range(id)
            let v = min(max(p.value(id) + direction, range.lowerBound), range.upperBound)
            return [.begin(id), .setValue(id, v), .end(id)]
        }
        guard !p.isSwitch(id) else { return [] }
        let t = min(max(p.norm(id) + direction * 0.02, 0), 1)
        return [.begin(id), .set(id, t), .end(id)]
    }

    // MARK: Keys that open a menu (the host lays the system's menu buttons over them)

    enum MenuKind: Equatable {
        case choice(String)
        case presets
        case options
    }

    struct MenuKey: Equatable {
        var rect: CGRect
        var label: String
        var kind: MenuKind
    }

    /// From the last scene drawn.
    func menuKeys(_ size: CGSize, _ p: FaceParams) -> [MenuKey] {
        hits.compactMap { r, h in
            switch h {
            case .name: return MenuKey(rect: r, label: design.name + " presets", kind: .presets)
            case .options: return MenuKey(rect: r, label: design is PrismFace ? "Actions" : "Options", kind: .options)
            case .chip(let id): return MenuKey(rect: r, label: p.label(id), kind: .choice(id))
            case .foot(let f):
                if let id = f.menuID { return MenuKey(rect: r, label: p.label(id), kind: .choice(id)) }
                return nil
            case .local(let code):
                if let id = (design as? UtilityFaceActions)?.menu(code) { return MenuKey(rect: r, label: "Key track", kind: .choice(id)) }
                return nil
            case .undo, .redo, .prev, .next, .tab, .ctl, .drag, .level, .listen, .power, .more, .close, .remove, .hudBody,
                 .compare, .closeWindow, .resetMeters:
                return nil
            }
        }
    }

    func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}

