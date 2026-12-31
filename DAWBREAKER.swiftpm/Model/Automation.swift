// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Automation
//
// A track holds lanes; a lane holds points (song beat → value in the target's own units:
// dB for volume, −1…1 for pan, 0…1 for sends, the parameter's units for a module knob).
// Between points the value is linear. The engine evaluates every enabled lane at the start
// of each block while the transport plays (READ / LATCH); LATCH also writes what you touch.

enum AutomationTarget: Codable, Hashable {
    case volume
    case pan
    case send(Int)
    case parameter(instance: UUID, id: ParameterID)
    case dryWet(instance: UUID)
    /// The 3D panner in an immersive project (Model/Immersive.swift): left / right, front / back,
    /// height, size, spread, LFE send.
    case immersive(ImmersiveAxis)
    /// A mixer group's VCA level in dB (Model/MixGroups.swift). The lane sits on the group's
    /// first channel and plays for every member (Model/VCAAutomation.swift).
    case vca(group: UUID)

    var isImmersive: Bool { if case .immersive = self { return true }; return false }
    var isVCA: Bool { if case .vca = self { return true }; return false }

    var shortLabel: String {
        switch self {
        case .volume: return "VOLUME"
        case .pan: return "PAN"
        case .send(let i): return "SEND \(i + 1)"
        case .parameter(_, let id): return id.rawValue.uppercased()
        case .dryWet: return "DRY/WET"
        case .immersive(let a): return a.label
        case .vca: return "VCA"
        }
    }

    /// Range in the target's units (for drawing and clamping).
    func range(in track: Track) -> ClosedRange<Double> {
        switch self {
        case .volume: return -60...6
        case .pan: return -1...1
        case .send: return 0...1
        case .dryWet: return 0...1
        case .immersive(let a): return a.range
        case .vca: return MixGroups.vcaFloor...MixGroups.vcaCeiling
        case .parameter(let instance, let id):
            if let found = track.rack.slot(withInstance: instance), let spec = found.slot.automationSpec(id) { return spec.minimum...spec.maximum }
            if let found = track.midiRack.slot(withInstance: instance), let spec = found.slot.midiDescriptor?.spec(id) { return spec.minimum...spec.maximum }
            if let inst = track.instrument, inst.instanceID == instance, let spec = inst.automationSpec(id) { return spec.minimum...spec.maximum }
            return 0...1
        }
    }

    func label(in track: Track) -> String {
        switch self {
        case .parameter(let instance, let id):
            if let found = track.rack.slot(withInstance: instance), let spec = found.slot.automationSpec(id) {
                return "\(found.slot.displayName) · \(spec.label)"
            }
            if let found = track.midiRack.slot(withInstance: instance), let spec = found.slot.midiDescriptor?.spec(id) {
                return "\(found.slot.displayName) · \(spec.label)"
            }
            if let inst = track.instrument, inst.instanceID == instance, let spec = inst.automationSpec(id) {
                return "\(inst.displayName) · \(spec.label)"
            }
            return id.rawValue
        case .dryWet(let instance):
            return (track.rack.slot(withInstance: instance)?.slot.displayName ?? "MODULE") + " · DRY/WET"
        default: return shortLabel
        }
    }
}

struct AutomationPoint: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var beat: Double
    var value: Double
    /// The bend of the segment from this point to the next, -1 … 1 (0 = straight). Drag the
    /// segment's handle in the lane to bend it; playback follows the curve (AutomationCurve).
    var curve: Double = 0
    /// The segment from this point is an S (eases out and in): `curve` is then its strength.
    var sCurve = false

    /// The segment's shape as playback reads it (a bend, or an S segment's code).
    var playCurve: Double { sCurve ? AutomationCurve.sCode(curve) : curve }
}

extension AutomationPoint {
    /// Songs saved before curves existed have no `curve`: their segments stay straight.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        beat = try c.decode(Double.self, forKey: .beat)
        value = try c.decode(Double.self, forKey: .value)
        curve = try c.decodeIfPresent(Double.self, forKey: .curve) ?? 0
        sCurve = try c.decodeIfPresent(Bool.self, forKey: .sCurve) ?? false
    }
}

struct AutomationLane: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var target: AutomationTarget
    var points: [AutomationPoint] = []
    var enabled = true

    var sorted: [AutomationPoint] { points.sorted { $0.beat < $1.beat } }

    /// Along each segment's curve (straight when its curve is 0); flat before the first and
    /// after the last point. The same maths playback uses (AutomationPlan).
    func value(atBeat b: Double) -> Double? {
        let pts = sorted
        guard let first = pts.first else { return nil }
        if b <= first.beat { return first.value }
        guard let last = pts.last, b < last.beat else { return pts.last?.value }
        var lo = 0, hi = pts.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if pts[mid].beat <= b { lo = mid } else { hi = mid } }
        let a = pts[lo], c = pts[hi]
        let t = (b - a.beat) / max(c.beat - a.beat, 1e-9)
        return AutomationCurve.value(from: a.value, to: c.value, at: t, curve: a.playCurve)
    }

    /// Writes a point at `beat`, replacing any within a 64th of it.
    mutating func write(beat: Double, value: Double) {
        points.removeAll { abs($0.beat - beat) < 1.0 / 16 }
        points.append(AutomationPoint(beat: beat, value: value))
    }
}

/// The pure range splice used by Sequencer Record. Keep lane identity and every
/// untouched point. Only segments intersected by the cut need resampling, because
/// a truncated quadratic/S curve is not generally representable by the same shape.
enum SequencerAutomationSplice {
    static let edge = 1e-6

    // Linearize only truncated nonlinear segments. An S has a distinct join at
    // its midpoint (a cusp at full strength); subdivide on that exact beat first.
    private static func interior(_ a: AutomationPoint, _ b: AutomationPoint, _ from: Double, _ to: Double) -> [AutomationPoint] {
        guard to > from, b.beat > a.beat, abs(a.playCurve) > 1e-9 else { return [] }
        let tolerance = max(1e-10, abs(b.value - a.value) * 1e-5)
        func value(_ x: Double) -> Double {
            AutomationCurve.value(from: a.value, to: b.value, at: (x - a.beat) / (b.beat - a.beat), curve: a.playCurve)
        }
        var out: [AutomationPoint] = []
        func split(_ lo: Double, _ hi: Double, _ vl: Double, _ vh: Double, depth: Int) {
            let mid = (lo + hi) / 2
            var error: Double = 0
            let fractions: [Double] = [0.25, 0.5, 0.75]
            let beatSpan: Double = hi - lo
            let levelSpan: Double = vh - vl
            for f in fractions {
                let x: Double = lo + beatSpan * f
                let linear: Double = vl + levelSpan * f
                let delta: Double = value(x) - linear
                error = max(error, abs(delta))
            }
            guard error > tolerance, depth < 40, beatSpan > 2e-9, mid > lo, mid < hi else { return }
            let v = value(mid)
            split(lo, mid, vl, v, depth: depth + 1)
            out.append(AutomationPoint(beat: mid, value: v))
            split(mid, hi, v, vh, depth: depth + 1)
        }
        let join = a.beat + (b.beat - a.beat) / 2
        if AutomationCurve.isS(a.playCurve), join > from, join < to {
            let v = value(join)
            split(from, join, value(from), v, depth: 0)
            out.append(AutomationPoint(beat: join, value: v))
            split(join, to, v, value(to), depth: 0)
        } else {
            split(from, to, value(from), value(to), depth: 0)
        }
        return out
    }

    static func sample(_ lane: AutomationLane, from: Double, to: Double, base: Double) -> [AutomationPoint] {
        guard to > from else { return [] }
        let sorted = lane.sorted
        let last = to - min(edge, (to - from) / 4)
        let beats = [from] + sorted.filter { $0.beat > from && $0.beat < last }.map(\.beat) + [last]
        var result: [AutomationPoint] = []
        for i in 0..<(beats.count - 1) {
            let lo = beats[i], hi = beats[i + 1]
            var point = sorted.first(where: { $0.beat == lo }) ?? AutomationPoint(beat: lo, value: lane.value(atBeat: lo) ?? base)
            if let a = sorted.last(where: { $0.beat <= lo }),
               let b = sorted.first(where: { $0.beat > lo }),
               lo != a.beat || hi != b.beat {
                point.curve = 0
                point.sCurve = false
                result.append(point)
                result += interior(a, b, lo, hi)
            } else {
                result.append(point)
            }
        }
        result.append(AutomationPoint(beat: last, value: lane.value(atBeat: last) ?? base))
        return result
    }

    /// A small deterministic fade-free boundary: the left-side value holds right up
    /// to the new attack, and the previous song value resumes at the exclusive end.
    /// Resample the affected exterior portions only; points on untouched segments
    /// (including their IDs and curve shape) remain as saved.
    static func replacing(_ old: AutomationLane, with points: [AutomationPoint],
                          sourceStart: Double, at start: Double, end: Double, base: Double) -> AutomationLane {
        guard end > start, !points.isEmpty else { return old }
        var lane = old
        let sorted = old.sorted
        let epsilon = min(edge, (end - start) / 4)
        let leftEdge = max(0, start - epsilon)
        var left = sorted.filter { $0.beat < leftEdge }
        var right = sorted.filter { $0.beat >= end }
        if start > 0 {
            if let a = left.last, let b = sorted.first(where: { $0.beat >= leftEdge }), a.beat < leftEdge {
                if b.beat > leftEdge {
                    left[left.count - 1].curve = 0
                    left[left.count - 1].sCurve = false
                    left += interior(a, b, a.beat, leftEdge)
                }
            } else if !left.isEmpty {
                left[left.count - 1].curve = 0
                left[left.count - 1].sCurve = false
            }
            if let boundary = sorted.first(where: { $0.beat == leftEdge }) {
                var p = boundary; p.curve = 0; p.sCurve = false; left.append(p)
            } else {
                left.append(AutomationPoint(beat: leftEdge, value: old.value(atBeat: leftEdge) ?? base))
            }
        }
        if right.first?.beat != end {
            var restored = [AutomationPoint(beat: end, value: old.value(atBeat: end) ?? base)]
            if let b = right.first, let a = sorted.last(where: { $0.beat < end }) {
                restored += interior(a, b, end, b.beat)
            }
            right = restored + right
        }
        let copied = points.map { point -> AutomationPoint in
            var p = point
            p.id = UUID()
            p.beat = start + (point.beat - sourceStart)
            return p
        }
        lane.points = left + copied + right
        return lane
    }
}

enum SequencerAutomationSpliceSelfTest {
    static func failures() -> [String] {
        var errors: [String] = []
        let raw = AutomationLane(target: .volume, points: [
            AutomationPoint(beat: 4, value: -20),
            AutomationPoint(beat: 5, value: -10),
            AutomationPoint(beat: 6, value: -30)])
        let captured = SequencerAutomationSplice.sample(raw, from: 4.5, to: 5.5, base: -60)
        for curve in [-1.0, -0.8, 0, 0.8, 1.0] {
            for isS in [false, true] {
                let a = AutomationPoint(beat: 0, value: -60, curve: curve, sCurve: isS)
                let b = AutomationPoint(beat: 8, value: 6, curve: curve, sCurve: isS)
                let c = AutomationPoint(beat: 16, value: -60)
                let d = AutomationPoint(beat: 20, value: -30)
                let old = AutomationLane(target: .volume, points: [a,b,c,d])
                let partial = SequencerAutomationSplice.sample(old, from: 1.7, to: 6.3, base: -60)
                let partialLane = AutomationLane(target: .volume, points: partial)
                for step in 0...2300 {
                    let t = 1.7 + Double(step) / 500
                    if abs((partialLane.value(atBeat: t) ?? 0) - (old.value(atBeat: t) ?? 0)) > 0.002 {
                        errors.append("captured nonlinear segment changed at \(t)"); break
                    }
                }
                let after = SequencerAutomationSplice.replacing(old, with: captured, sourceStart: 4.5, at: 2.5, end: 3.5, base: -60)
                if after.id != old.id || !after.points.contains(where: { $0 == b }) || !after.points.contains(where: { $0 == d }) {
                    errors.append("unaffected lane/point identity changed")
                }
                for step in 0...10000 {
                    let t = Double(step) / 500
                    if t < 2.49999 || t >= 3.5 {
                        if abs((after.value(atBeat: t) ?? 0) - (old.value(atBeat: t) ?? 0)) > 0.002 {
                            errors.append("exterior curve changed at \(t)"); break
                        }
                    } else if t >= 2.5 && t < 3.49999 {
                        if abs((after.value(atBeat: t) ?? 0) - (raw.value(atBeat: t + 2) ?? 0)) > 0.0001 {
                            errors.append("captured curve changed at \(t)"); break
                        }
                    }
                }
            }
        }
        let empty = AutomationLane(target: .volume)
        let new = SequencerAutomationSplice.replacing(empty, with: captured, sourceStart: 4.5, at: 8, end: 9, base: -11)
        if new.value(atBeat: 0) != -11 || new.value(atBeat: 9) != -11 || new.value(atBeat: 8) != -15 {
            errors.append("new lane did not restore previous baseline")
        }
        if let data = try? JSONEncoder().encode(new), let recalled = try? JSONDecoder().decode(AutomationLane.self, from: data) {
            if recalled != new { errors.append("recorded lane did not recall exactly") }
        } else { errors.append("recorded lane could not encode/decode") }
        return errors
    }
}

/// The shapes a segment can take from the lane's menu (a handle drag then bends it further).
enum AutomationShape: CaseIterable {
    case straight, exponential, logarithmic, sCurve

    var title: String {
        switch self {
        case .straight: return "Straight"
        case .exponential: return "Exponential"
        case .logarithmic: return "Logarithmic"
        case .sCurve: return "S-Curve"
        }
    }

    /// Exponential starts slowly and speeds up, logarithmic the reverse; an S eases out and in.
    func apply(_ p: inout AutomationPoint) {
        switch self {
        case .straight: p.curve = 0; p.sCurve = false
        case .exponential: p.curve = -0.8; p.sCurve = false
        case .logarithmic: p.curve = 0.8; p.sCurve = false
        case .sCurve: p.curve = 0.8; p.sCurve = true
        }
    }

    /// The shape a point's segment has now (nil: a hand-bent curve).
    static func of(_ p: AutomationPoint) -> AutomationShape? {
        allCases.first { s in var q = p; s.apply(&q); return q.curve == p.curve && q.sCurve == p.sCurve }
    }
}

/// One channel's lane being written while the song plays (Model/Session+AutomationWrite.swift).
struct AutomationPassKey: Hashable {
    var channel: UUID
    var target: AutomationTarget
}

/// How a track's lanes play and record (Model/AutomationWriter.swift has the writing rules).
enum AutomationMode: String, Codable, CaseIterable {
    case off = "OFF", read = "READ", touch = "TOUCH", latch = "LATCH", write = "WRITE", trim = "TRIM"

    /// Moving a control while the song plays writes to its lane.
    var records: Bool { self == .touch || self == .latch || self == .write || self == .trim }
}

extension Track {
    func lane(for target: AutomationTarget) -> AutomationLane? { automation.first { $0.target == target } }

    /// Every target this track can automate right now.
    var automationTargets: [AutomationTarget] {
        var out: [AutomationTarget] = [.volume, .pan] + (0..<max(sendLevels.count, 2)).map { .send($0) }
        for s in rack.loaded {
            out.append(.dryWet(instance: s.instanceID))
            for p in s.automatableParameters { out.append(.parameter(instance: s.instanceID, id: p.id)) }
        }
        for m in midiRack.loaded {
            for p in m.midiDescriptor?.parameters ?? [] { out.append(.parameter(instance: m.instanceID, id: p.id)) }
        }
        if let inst = instrument {
            for p in inst.automatableParameters { out.append(.parameter(instance: inst.instanceID, id: p.id)) }
        }
        // The 3D panner's lanes (shown only in an immersive project, UI/AutomationLaneView.swift).
        if kind != .master { out += ImmersiveAxis.allCases.map { .immersive($0) } }
        return out
    }
}

// MARK: - Point editing with the pointer (trackpad rules, UI/Trackpad.swift)
//
//   Click a point             selects it (only it). Click empty lane: adds a point there.
//   Shift-click a point       adds it to the selection or takes it out.
//   Drag a point              moves it; a selected point carries every selected point in the lane.
//   Shift-drag a point        copies (the selection, or the point) to where the drag ends, if
//                             Shift is still down then (⌥-drag too).
//   Drag on empty lane        draws: a point at each snap step the drag passes, replacing the
//                             points it crosses.
//   Double-click a point      deletes it. Delete deletes the selected points.
//   Right-click / Control-click / two-finger click: the lane's menu (the point under the
//   pointer is selected first).

/// The pure maths of point edits, checked by the self-test.
enum AutomationEdit {
    /// Points moved by `dBeat` / `dValue` from where they started, kept inside the lane's range
    /// and never before beat 0. The group keeps its shape: the move is clamped as one.
    static func moved(_ originals: [AutomationPoint], dBeat: Double, dValue: Double, range: ClosedRange<Double>) -> [AutomationPoint] {
        guard !originals.isEmpty else { return [] }
        let minBeat = originals.map(\.beat).min() ?? 0
        let lo = originals.map(\.value).min() ?? 0, hi = originals.map(\.value).max() ?? 0
        let db = max(dBeat, -minBeat)
        let dv = min(max(dValue, range.lowerBound - lo), range.upperBound - hi)
        return originals.map { var p = $0; p.beat = p.beat + db; p.value = p.value + dv; return p }
    }

    /// Freehand draw from `a` to `b` (beats): the points strictly between them go, and one point
    /// at `b` with `value` replaces any already within a 64th of it.
    static func draw(_ points: [AutomationPoint], from a: Double, to b: Double, value: Double) -> [AutomationPoint] {
        let lo = min(a, b), hi = max(a, b)
        var out = points.filter { !($0.beat > lo + 1e-9 && $0.beat < hi - 1e-9) && abs($0.beat - b) >= 1.0 / 16 }
        out.append(AutomationPoint(beat: max(0, b), value: value))
        return out
    }
}

/// What a click or drag does in an automation lane, by tool (the piano roll's rules, d803ac7):
/// the Pointer selects (a click picks one point, a drag on empty lane is a drag-select box,
/// a click on empty lane clears the selection; clicks never add or delete points), the Pencil
/// draws (a click on empty lane adds a point, a drag draws, a click on a point removes it).
/// Dragging a point (moves the selection with it) and a curve handle (bends) work with both.
enum AutomationLaneTool: Equatable {
    case pointer, pencil

    /// The lane's tool for the window tool in use (only the Pencil draws).
    init(_ t: EditTool) { self = t == .pencil ? .pencil : .pointer }

    enum EmptyClick: Equatable { case addPoint, clearSelection, nothing }
    enum EmptyDrag: Equatable { case draw, select }
    enum PointClick: Equatable { case select, delete }

    /// A click on empty lane (`hasSelection`: points are picked; `shift`: Shift is down).
    func emptyClick(hasSelection: Bool, shift: Bool) -> EmptyClick {
        switch self {
        case .pencil: return .addPoint
        case .pointer: return hasSelection && !shift ? .clearSelection : .nothing
        }
    }
    var emptyDrag: EmptyDrag { self == .pencil ? .draw : .select }
    /// A click on a point (never deletes with the Pointer, however often it is clicked).
    var pointClick: PointClick { self == .pencil ? .delete : .select }
}

/// The Pointer's drag-select box in an automation lane. Held in song terms (beats, values) with
/// the finger kept on screen (points from the left edge of what is on screen, past the edges
/// too), so at an edge the lane scrolls that way and the box keeps growing under a finger that
/// holds still (Model/EdgeScroll.swift, UI/EdgeScroller.swift).
struct AutomationBand: Equatable {
    var startBeat: Double
    var startValue: Double
    /// The finger: screen x from the visible left edge, and the lane value under it.
    var fingerX: Double
    var fingerValue: Double
    /// The song beat at the visible left edge at the last step.
    var viewBeat: Double
    /// The selection kept from before the drag (Shift-drag adds to it; a plain drag starts empty).
    var base: Set<UUID>
    /// When the press that drives it went down (a lost drag never carries into the next one).
    var pressAt: TimeInterval

    /// The song beat under the finger.
    func endBeat(pointsPerBeat: Double) -> Double { max(0, viewBeat + fingerX / max(pointsPerBeat, 1e-9)) }

    /// The box's beats and values, either way round.
    func span(pointsPerBeat: Double) -> (beats: ClosedRange<Double>, values: ClosedRange<Double>) {
        let b = endBeat(pointsPerBeat: pointsPerBeat)
        return (min(startBeat, b)...max(startBeat, b), min(startValue, fingerValue)...max(startValue, fingerValue))
    }

    /// The selection while the box is out: what it was before (kept with Shift) plus every point inside.
    func selection(_ pts: [AutomationPoint], pointsPerBeat: Double) -> Set<UUID> {
        let s = span(pointsPerBeat: pointsPerBeat)
        return base.union(pts.filter { s.beats.contains($0.beat) && s.values.contains($0.value) }.map(\.id))
    }

    /// Which way the finger has gone from where the box began (on screen, sideways only: a lane
    /// is one row, so the box only scrolls it left or right).
    func heading(pointsPerBeat: Double) -> CGSize {
        CGSize(width: fingerX - (startBeat - viewBeat) * pointsPerBeat, height: 0)
    }
}

enum AutomationSelectSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        let pointer = AutomationLaneTool(.pointer), pencil = AutomationLaneTool(.pencil)
        if AutomationLaneTool(.paint) != .pointer || AutomationLaneTool(.scissors) != .pointer { f.append("only the Pencil may draw in a lane") }
        if pointer.emptyClick(hasSelection: false, shift: false) != .nothing { f.append("a Pointer click on empty lane must not add a point") }
        if pointer.emptyClick(hasSelection: true, shift: false) != .clearSelection { f.append("a Pointer click on empty lane must clear the selection") }
        if pointer.emptyClick(hasSelection: true, shift: true) != .nothing { f.append("a Shift-click on empty lane must keep the selection") }
        if pencil.emptyClick(hasSelection: false, shift: false) != .addPoint || pencil.emptyClick(hasSelection: true, shift: false) != .addPoint { f.append("every Pencil click must add a point") }
        if pointer.emptyDrag != .select { f.append("a Pointer drag on empty lane must drag-select") }
        if pencil.emptyDrag != .draw { f.append("a Pencil drag must draw") }
        if pointer.pointClick != .select { f.append("a Pointer click on a point must select it, never delete") }
        if pencil.pointClick != .delete { f.append("a Pencil click on a point must remove it") }
        // The box picks what lies inside it, either direction, and Shift keeps the earlier selection.
        let a = AutomationPoint(beat: 1, value: 0.2), b = AutomationPoint(beat: 2, value: 0.5), c = AutomationPoint(beat: 3, value: 0.9)
        let old = UUID()
        var band = AutomationBand(startBeat: 2.5, startValue: 0.3, fingerX: 50, fingerValue: 0.6, viewBeat: 0, base: [], pressAt: 0)
        if band.selection([a, b, c], pointsPerBeat: 100) != [b.id] { f.append("a box right-to-left must pick only the points inside it") }
        band.base = [old]
        if band.selection([a, b, c], pointsPerBeat: 100) != [old, b.id] { f.append("Shift-drag must add to the selection") }
        // The view scrolls under a finger held still: the box grows to the beat now under it.
        band.base = []
        band.viewBeat = 2
        if abs(band.endBeat(pointsPerBeat: 100) - 2.5) > 1e-9 || band.selection([a, b, c], pointsPerBeat: 100) != [] { f.append("a scroll must move the box's end with the view") }
        band.fingerX = 150; band.fingerValue = 1
        if band.selection([a, b, c], pointsPerBeat: 100) != [c.id] { f.append("a box scrolled on must pick what it reaches") }
        if band.heading(pointsPerBeat: 100).width <= 0 || band.heading(pointsPerBeat: 100).height != 0 { f.append("the box heads the way the finger went, sideways only") }
        let back = AutomationBand(startBeat: 4, startValue: 0, fingerX: 10, fingerValue: 1, viewBeat: 0, base: [], pressAt: 0)
        if back.heading(pointsPerBeat: 100).width >= 0 { f.append("a box dragged left must head left") }
        return f
    }
}

extension Session {
    /// Click (or Shift-click with `extend`) on a point.
    func selectAutomationPoint(_ id: UUID, extend: Bool) {
        if selectedRegionID != nil { selectedRegionID = nil }
        if extend {
            if selectedAutomationPoints.contains(id) { selectedAutomationPoints.remove(id) } else { selectedAutomationPoints.insert(id) }
        } else {
            selectedAutomationPoints = [id]
        }
    }

    /// The automation selection set by a drag-select box (only a real change publishes).
    func setAutomationSelection(_ ids: Set<UUID>) {
        if selectedRegionID != nil, !ids.isEmpty { selectedRegionID = nil }
        if ids != selectedAutomationPoints { selectedAutomationPoints = ids }
    }

    /// Every point of the lane shown on `trackID` selected.
    func selectAllAutomationPoints(trackID: UUID, target: AutomationTarget) {
        if selectedRegionID != nil { selectedRegionID = nil }
        selectedAutomationPoints = Set(project.track(trackID)?.lane(for: target)?.points.map(\.id) ?? [])
    }

    /// A group move of points that started at `originals` (live while dragging, one undo step at the end).
    func moveAutomationPoints(trackID: UUID, target: AutomationTarget, originals: [AutomationPoint],
                              dBeat: Double, dValue: Double, commit: Bool) {
        guard let track = project.track(trackID) else { return }
        let moved = AutomationEdit.moved(originals, dBeat: dBeat, dValue: dValue, range: target.range(in: track))
        let byID = Dictionary(uniqueKeysWithValues: moved.map { ($0.id, $0) })
        let change: (inout Project) -> Void = { p in
            p.update(trackID) { t in
                guard let i = t.automation.firstIndex(where: { $0.target == target }) else { return }
                for k in t.automation[i].points.indices {
                    if let m = byID[t.automation[i].points[k].id] { t.automation[i].points[k] = m }
                }
            }
        }
        if commit { edit(originals.count == 1 ? "Move automation" : "Move automation points", change) } else { liveEdit(change) }
    }

    /// Shift-drag: copies of `originals` moved by `dBeat` / `dValue`; the copies become the selection.
    func copyAutomationPoints(trackID: UUID, target: AutomationTarget, originals: [AutomationPoint], dBeat: Double, dValue: Double) {
        guard let track = project.track(trackID) else { return }
        let copies = AutomationEdit.moved(originals, dBeat: dBeat, dValue: dValue, range: target.range(in: track))
            .map { p -> AutomationPoint in var c = p; c.id = UUID(); return c }
        guard !copies.isEmpty else { return }
        edit(copies.count == 1 ? "Copy automation point" : "Copy automation points") { p in
            p.update(trackID) { t in
                if let i = t.automation.firstIndex(where: { $0.target == target }) { t.automation[i].points.append(contentsOf: copies) }
                else { t.automation.append(AutomationLane(target: target, points: copies)) }
            }
        }
        if selectedRegionID != nil { selectedRegionID = nil }
        selectedAutomationPoints = Set(copies.map(\.id))
    }

    /// Freehand draw step from beat `a` to `b` (live; `commit` on the last step makes one undo step).
    func drawAutomation(trackID: UUID, target: AutomationTarget, from a: Double, to b: Double, value: Double, commit: Bool) {
        let change: (inout Project) -> Void = { p in
            p.update(trackID) { t in
                if let i = t.automation.firstIndex(where: { $0.target == target }) {
                    t.automation[i].points = AutomationEdit.draw(t.automation[i].points, from: a, to: b, value: value)
                } else {
                    t.automation.append(AutomationLane(target: target, points: AutomationEdit.draw([], from: a, to: b, value: value)))
                }
            }
        }
        if commit { edit("Draw automation", change) } else { liveEdit(change) }
    }

    /// Bends the segment that starts at `pointID` (live while the handle is dragged, one undo
    /// step at the end; 0 makes it straight again).
    func setAutomationCurve(trackID: UUID, target: AutomationTarget, pointID: UUID, curve: Double, commit: Bool) {
        let k = min(1, max(-1, curve))
        let change: (inout Project) -> Void = { p in
            p.update(trackID) { t in
                guard let i = t.automation.firstIndex(where: { $0.target == target }),
                      let j = t.automation[i].points.firstIndex(where: { $0.id == pointID }) else { return }
                // An S segment's handle sets how steep it is; straightened, it is a plain segment.
                if t.automation[i].points[j].sCurve {
                    t.automation[i].points[j].curve = abs(k)
                    if k == 0 { t.automation[i].points[j].sCurve = false }
                } else {
                    t.automation[i].points[j].curve = k
                }
            }
        }
        if commit { edit(k == 0 ? "Straighten automation curve" : "Bend automation curve", change) } else { liveEdit(change) }
    }

    /// Shape ›: the segments that start at the selected points of a lane take one shape.
    func setAutomationShape(trackID: UUID, target: AutomationTarget, _ shape: AutomationShape) {
        let ids = selectedAutomationPoints
        guard project.track(trackID)?.lane(for: target)?.points.contains(where: { ids.contains($0.id) }) == true else { return }
        edit("Automation \(shape.title)") { p in
            p.update(trackID) { t in
                guard let i = t.automation.firstIndex(where: { $0.target == target }) else { return }
                for j in t.automation[i].points.indices where ids.contains(t.automation[i].points[j].id) {
                    shape.apply(&t.automation[i].points[j])
                }
            }
        }
    }

    /// Delete: every selected automation point, on every track and lane.
    func deleteSelectedAutomationPoints() {
        let ids = selectedAutomationPoints
        guard !ids.isEmpty else { return }
        edit(ids.count == 1 ? "Delete automation point" : "Delete automation points") { p in
            for t in p.allChannels.map(\.id) {
                p.update(t) { track in
                    for i in track.automation.indices.reversed() {
                        track.automation[i].points.removeAll { ids.contains($0.id) }
                        if track.automation[i].points.isEmpty { track.automation.remove(at: i) }
                    }
                }
            }
        }
        selectedAutomationPoints = []
        flash(ids.count == 1 ? "AUTOMATION POINT DELETED" : "\(ids.count) AUTOMATION POINTS DELETED")
    }
}

// MARK: - Self-test (R AUTOMATION CURVE)

enum AutomationCurveSelfTest {
    static func failures() -> [String] {
        var f: [String] = []
        // Straight at 0; the ends always land on the points; a bend never overshoots.
        for x in stride(from: 0.0, through: 1.0, by: 0.125) where abs(AutomationCurve.shaped(x, 0) - x) > 1e-9 { f.append("curve 0 must be the straight line (x \(x))") }
        for k in [-1.0, -0.5, 0.3, 1] {
            if abs(AutomationCurve.shaped(0, k)) > 1e-9 || abs(AutomationCurve.shaped(1, k) - 1) > 1e-9 { f.append("a bent segment must start and end on its points (curve \(k))") }
            var last = -1.0
            for i in 0...64 {
                let v = AutomationCurve.shaped(Double(i) / 64, k)
                if v < last - 1e-9 || v < -1e-9 || v > 1 + 1e-9 { f.append("a bent segment must move one way only, inside its points (curve \(k))"); break }
                last = v
            }
        }
        // +1 moves early (convex), -1 late (concave), and they mirror each other.
        let up = AutomationCurve.shaped(0.5, 1), down = AutomationCurve.shaped(0.5, -1)
        if !(up > 0.85) || !(down < 0.15) { f.append("full bends must be strong (mid \(up) / \(down))") }
        if abs(up + down - 1) > 1e-9 { f.append("+1 and -1 must mirror each other") }
        // The handle sits on the curve that plays.
        for k in [-0.8, 0, 0.6] {
            let hnd = AutomationCurve.handle(k)
            if abs(AutomationCurve.shaped(hnd.x, k) - hnd.y) > 1e-6 { f.append("the handle must sit on the curve (curve \(k))") }
        }
        // Dragging the handle up bends the line up on rising and falling segments; it stays in range.
        if !(AutomationCurve.bent(start: 0, up: 0.2, rising: true) > 0) || !(AutomationCurve.bent(start: 0, up: 0.2, rising: false) < 0) { f.append("dragging a handle up must bow the line up") }
        if AutomationCurve.bent(start: 0.9, up: 5, rising: true) != 1 || AutomationCurve.bent(start: -0.9, up: 5, rising: false) != -1 { f.append("a bend stays within -1 … 1") }
        // A lane plays its curve: halfway through a bent segment from 0 to 1.
        let lane = AutomationLane(target: .volume, points: [AutomationPoint(beat: 0, value: 0, curve: 1), AutomationPoint(beat: 4, value: 1)])
        if let v = lane.value(atBeat: 2), abs(v - AutomationCurve.shaped(0.5, 1)) > 1e-9 { f.append("the lane must follow the bend (got \(v))") }
        if lane.value(atBeat: 0) != 0 || lane.value(atBeat: 4) != 1 || lane.value(atBeat: 9) != 1 { f.append("the lane's ends stay on its points") }
        // Songs saved before curves open with straight segments; curves save and load.
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","beat":2,"value":0.5}"#
        if let p = try? JSONDecoder().decode(AutomationPoint.self, from: Data(old.utf8)) {
            if p.curve != 0 || p.beat != 2 || p.value != 0.5 { f.append("an old point must open straight") }
        } else { f.append("an old point (no curve) must open") }
        let bent = AutomationPoint(beat: 1, value: 0.2, curve: -0.4)
        if let d = try? JSONEncoder().encode(bent), let back = try? JSONDecoder().decode(AutomationPoint.self, from: d) {
            if back != bent { f.append("a curve must save and load") }
        } else { f.append("a bent point must encode") }
        // Moving or copying points keeps their bends.
        if AutomationEdit.moved([bent], dBeat: 1, dValue: 0.1, range: 0...1).first?.curve != -0.4 { f.append("moving a point keeps its bend") }
        if AutomationCopy.converted([bent], from: 0...1, to: -60...6).first?.curve != -0.4 { f.append("Copy Curve To keeps the bends") }
        // S segments: on their points at both ends and halfway, one way only, eased at both ends
        // (slower than a straight line near each end), and stronger the higher the strength.
        for a in [0.0, 0.4, 0.8, 1.0] {
            let code = AutomationCurve.sCode(a)
            if !AutomationCurve.isS(code) { f.append("an S code must read as an S (strength \(a))") }
            if abs(AutomationCurve.value(from: 0, to: 1, at: 0, curve: code)) > 1e-9 || abs(AutomationCurve.value(from: 0, to: 1, at: 1, curve: code) - 1) > 1e-9
                || abs(AutomationCurve.value(from: 0, to: 1, at: 0.5, curve: code) - 0.5) > 1e-9 { f.append("an S must start, cross halfway and end on its points (strength \(a))") }
            var last = -1.0
            for i in 0...64 {
                let v = AutomationCurve.value(from: 0, to: 1, at: Double(i) / 64, curve: code)
                if v < last - 1e-9 { f.append("an S must move one way only (strength \(a))"); break }
                last = v
            }
        }
        if !(AutomationCurve.sShaped(0.2, 0.8) < 0.2) || !(AutomationCurve.sShaped(0.8, 0.8) > 0.8) { f.append("an S must ease out of and into its points") }
        if !(AutomationCurve.sShaped(0.2, 1) < AutomationCurve.sShaped(0.2, 0.4)) { f.append("a stronger S eases more") }
        if abs(AutomationCurve.sShaped(0.3, 0) - 0.3) > 1e-9 { f.append("an S of strength 0 is straight") }
        let sHandle = AutomationCurve.handle(AutomationCurve.sCode(0.7))
        if sHandle.x != 0.5 || sHandle.y != 0.5 { f.append("an S's handle sits on its middle") }
        // Bends never read as S codes, whatever their sign.
        for k in [-1.0, 0, 1] where AutomationCurve.isS(k) { f.append("a bend of \(k) must not read as an S") }
        // The lane plays an S; it saves and loads; old points open as plain segments.
        let sLane = AutomationLane(target: .volume, points: [AutomationPoint(beat: 0, value: 0, curve: 0.8, sCurve: true), AutomationPoint(beat: 4, value: 1)])
        if let v = sLane.value(atBeat: 1), abs(v - AutomationCurve.sShaped(0.25, 0.8)) > 1e-9 { f.append("the lane must follow its S (got \(v))") }
        let sPoint = AutomationPoint(beat: 1, value: 0.2, curve: 0.6, sCurve: true)
        if let d = try? JSONEncoder().encode(sPoint), let back = try? JSONDecoder().decode(AutomationPoint.self, from: d) {
            if back != sPoint { f.append("an S must save and load") }
        } else { f.append("an S point must encode") }
        if (try? JSONDecoder().decode(AutomationPoint.self, from: Data(old.utf8)))?.sCurve != false { f.append("an old point must open without an S") }
        if AutomationCopy.converted([sPoint], from: 0...1, to: -60...6).first?.sCurve != true { f.append("Copy Curve To keeps S segments") }
        // The menu's shapes: each one is what it says and reads back as itself.
        for shape in AutomationShape.allCases {
            var q = AutomationPoint(beat: 0, value: 0, curve: 0.33)
            shape.apply(&q)
            if AutomationShape.of(q) != shape { f.append("\(shape.title) must read back as itself") }
        }
        var e = AutomationPoint(beat: 0, value: 0); AutomationShape.exponential.apply(&e)
        var l = AutomationPoint(beat: 0, value: 0); AutomationShape.logarithmic.apply(&l)
        if !(AutomationCurve.value(from: 0, to: 1, at: 0.5, curve: e.playCurve) < 0.3) || !(AutomationCurve.value(from: 0, to: 1, at: 0.5, curve: l.playCurve) > 0.7) {
            f.append("Exponential must start slowly and Logarithmic quickly")
        }
        if AutomationShape.of(AutomationPoint(beat: 0, value: 0, curve: 0.33)) != nil { f.append("a hand bend is no menu shape") }
        return f
    }
}
