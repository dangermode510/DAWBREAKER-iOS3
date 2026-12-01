// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Universal modulation: a track's modulators and where they go
//
// Every track (and aux, and the master) can hold modulation sources and routes. A source makes
// a moving value 0…1; a route adds it, scaled by DEPTH, to one of the track's automatable
// targets: any stock plug-in or module parameter, an AUv3 parameter, the instrument's
// parameters, volume, pan, sends or a plug-in's MIX (the same targets automation has, so
// modulation rides on top of automation). Several sources can reach one target (they add, then
// the sum is held inside the target's range) and one source can reach many targets.
//
// Sources: LFO, ENVELOPE (ADSR on the track's notes), SHAPE (a drawn multi-stage envelope, one
// shot per note or looping in time), RANDOM, STEPS (a 16-step sequence), VELOCITY, NOTE PITCH,
// PRESSURE, FOLLOWER (the level of the track's own sound before its plug-ins) and MACRO (a
// performance knob). LFO, SHAPE, RANDOM and STEPS run free in Hz or locked to the song's tempo
// and position.
//
// Saved in the song (Track.modulation); every change is an undo step. The engine runs it at block
// rate from preallocated state (Engine/ModulationPlan.swift); a track without routes costs nothing.
// Loops are refused: a FOLLOWER reads the sound the instrument makes, so it can never move the
// instrument (ModRack.allows).

/// One connection: a source into a target, how far, and how.
struct ModRoute: Codable, Equatable, Identifiable {
    var id = UUID()
    var source: UUID
    var target: AutomationTarget
    /// How far, as a share of the target's whole range: −1…1 (negative pulls the other way).
    var depth: Double = 0.25
    /// Bipolar: the source swings round the target's value (−1…1). Unipolar: only one way (0…1).
    var bipolar = true
    var invert = false
    /// Bend: −1…1, 0 straight. Above 0 the source stays low longer, below 0 it rises sooner.
    var curve: Double = 0
}

/// A track's modulators and routes.
struct ModRack: Codable, Equatable {
    var sources: [ModSource] = []
    var routes: [ModRoute] = []

    static let maxSources = 16
    static let maxRoutes = 64

    var isEmpty: Bool { routes.isEmpty }

    /// The channels the routed SIDECHAIN sources hear (the engine keeps a key for each).
    var keySources: [UUID] {
        var out: [UUID] = []
        for s in sources where s.kind == .sidechain {
            if let k = s.keySource, !out.contains(k), routes.contains(where: { $0.source == s.id && $0.depth != 0 }) { out.append(k) }
        }
        return out
    }

    func source(_ id: UUID) -> ModSource? { sources.first { $0.id == id } }
    func routes(from source: UUID) -> [ModRoute] { routes.filter { $0.source == source } }
    func routes(to target: AutomationTarget) -> [ModRoute] { routes.filter { $0.target == target } }

    /// Can `source` move `target` without a loop? A FOLLOWER hears the sound the instrument
    /// makes, so it never moves the instrument's own parameters (the instrument would follow
    /// itself). `instrumentInstance` is the track's instrument, if it has one.
    func allows(source: UUID, target: AutomationTarget, instrumentInstance: UUID?) -> Bool {
        guard let s = self.source(source) else { return false }
        if s.kind == .follower, case .parameter(let instance, _) = target, instance == instrumentInstance { return false }
        return true
    }

    /// Adds a source (up to `maxSources`); returns its id.
    @discardableResult
    mutating func addSource(_ kind: ModSourceKind) -> UUID? {
        guard sources.count < Self.maxSources else { return nil }
        let n = sources.filter { $0.kind == kind }.count + 1
        let s = ModSource(kind: kind, name: n == 1 ? kind.label : "\(kind.label) \(n)")
        sources.append(s)
        return s.id
    }

    /// Connects `source` to `target`. A second route between the same two is refused (change
    /// the first one's depth instead), as is a loop or one past `maxRoutes`.
    @discardableResult
    mutating func connect(_ source: UUID, to target: AutomationTarget, depth: Double = 0.25, instrumentInstance: UUID?) -> UUID? {
        guard routes.count < Self.maxRoutes, allows(source: source, target: target, instrumentInstance: instrumentInstance),
              !routes.contains(where: { $0.source == source && $0.target == target }) else { return nil }
        let r = ModRoute(source: source, target: target, depth: depth)
        routes.append(r)
        return r.id
    }

    /// Removes a source and every route from it.
    mutating func removeSource(_ id: UUID) {
        sources.removeAll { $0.id == id }
        routes.removeAll { $0.source == id }
    }

    /// Routes to targets that are gone (a removed plug-in) go too.
    mutating func prune(keeping valid: (AutomationTarget) -> Bool) {
        let ids = Set(sources.map(\.id))
        routes.removeAll { !valid($0.target) || !ids.contains($0.source) }
    }
}

/// Dragging a modulator (its name in the Modulation window) onto a knob connects it: the drag
/// carries the channel and the source as text, the knob reads it back.
enum ModulationDrag {
    static let prefix = "dawbreaker.modulator:"

    static func payload(channel: UUID, source: UUID) -> String { "\(prefix)\(channel.uuidString):\(source.uuidString)" }

    static func parse(_ text: String) -> (channel: UUID, source: UUID)? {
        guard text.hasPrefix(prefix) else { return nil }
        let parts = text.dropFirst(prefix.count).split(separator: ":")
        guard parts.count == 2, let c = UUID(uuidString: String(parts[0])), let s = UUID(uuidString: String(parts[1])) else { return nil }
        return (c, s)
    }
}
