// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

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

    var isImmersive: Bool { if case .immersive = self { return true }; return false }

    var shortLabel: String {
        switch self {
        case .volume: return "VOLUME"
        case .pan: return "PAN"
        case .send(let i): return "SEND \(i + 1)"
        case .parameter(_, let id): return id.rawValue.uppercased()
        case .dryWet: return "DRY/WET"
        case .immersive(let a): return a.label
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
}

extension AutomationPoint {
    /// Songs saved before curves existed have no `curve`: their segments stay straight.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        beat = try c.decode(Double.self, forKey: .beat)
        value = try c.decode(Double.self, forKey: .value)
        curve = try c.decodeIfPresent(Double.self, forKey: .curve) ?? 0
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
        return AutomationCurve.value(from: a.value, to: c.value, at: t, curve: a.curve)
    }

    /// Writes a point at `beat`, replacing any within a 64th of it.
    mutating func write(beat: Double, value: Double) {
        points.removeAll { abs($0.beat - beat) < 1.0 / 16 }
        points.append(AutomationPoint(beat: beat, value: value))
    }
}

enum AutomationMode: String, Codable, CaseIterable {
    case off = "OFF", read = "READ", latch = "LATCH"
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

// MARK: - Point editing with the pointer (Logic Pro for iPad's trackpad rules, UI/Trackpad.swift)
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
                t.automation[i].points[j].curve = k
            }
        }
        if commit { edit(k == 0 ? "Straighten automation curve" : "Bend automation curve", change) } else { liveEdit(change) }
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
        return f
    }
}
