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
}

struct AutomationLane: Codable, Equatable, Identifiable {
    var id: UUID = UUID()
    var target: AutomationTarget
    var points: [AutomationPoint] = []
    var enabled = true

    var sorted: [AutomationPoint] { points.sorted { $0.beat < $1.beat } }

    /// Linear interpolation; flat before the first and after the last point.
    func value(atBeat b: Double) -> Double? {
        let pts = sorted
        guard let first = pts.first else { return nil }
        if b <= first.beat { return first.value }
        guard let last = pts.last, b < last.beat else { return pts.last?.value }
        var lo = 0, hi = pts.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if pts[mid].beat <= b { lo = mid } else { hi = mid } }
        let a = pts[lo], c = pts[hi]
        let t = (b - a.beat) / max(c.beat - a.beat, 1e-9)
        return a.value + (c.value - a.value) * t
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
