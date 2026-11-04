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

    var shortLabel: String {
        switch self {
        case .volume: return "VOLUME"
        case .pan: return "PAN"
        case .send(let i): return "SEND \(i + 1)"
        case .parameter(_, let id): return id.rawValue.uppercased()
        case .dryWet: return "DRY/WET"
        }
    }

    /// Range in the target's units (for drawing and clamping).
    func range(in track: Track) -> ClosedRange<Double> {
        switch self {
        case .volume: return -60...6
        case .pan: return -1...1
        case .send: return 0...1
        case .dryWet: return 0...1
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
        return out
    }
}
