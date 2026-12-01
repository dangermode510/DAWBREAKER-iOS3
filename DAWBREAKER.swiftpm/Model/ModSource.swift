// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - A modulation source's settings (Model/Modulation.swift has the routes)
//
// Kept apart from the routes so the engine's plan (Engine/ModulationPlan.swift) builds with the
// graph alone, without the song's target types.

enum ModSourceKind: String, Codable, CaseIterable {
    case lfo, envelope, shape, random, steps, velocity, pitch, pressure, follower, sidechain, macro

    var label: String {
        switch self {
        case .lfo: return "LFO"
        case .envelope: return "ENVELOPE"
        case .shape: return "SHAPE"
        case .random: return "RANDOM"
        case .steps: return "STEPS"
        case .velocity: return "VELOCITY"
        case .pitch: return "NOTE PITCH"
        case .pressure: return "PRESSURE"
        case .follower: return "FOLLOWER"
        case .sidechain: return "SIDECHAIN"
        case .macro: return "MACRO"
        }
    }

    /// Runs on a clock (free in Hz or in the song's time).
    var isTimed: Bool { self == .lfo || self == .shape || self == .random || self == .steps }
    /// Follows a level (its own channel's, or another's as a key).
    var followsLevel: Bool { self == .follower || self == .sidechain }
    /// Reads the track's notes.
    var readsNotes: Bool { self == .envelope || self == .velocity || self == .pitch || self == .pressure || self == .shape }
}

enum ModWave: String, Codable, CaseIterable {
    case sine, triangle, sawUp, sawDown, square
    var label: String {
        switch self {
        case .sine: return "SINE"
        case .triangle: return "TRIANGLE"
        case .sawUp: return "SAW UP"
        case .sawDown: return "SAW DOWN"
        case .square: return "SQUARE"
        }
    }
}

/// One point of a SHAPE: where in the cycle (0…1) and how high (0…1).
struct ModShapePoint: Codable, Equatable {
    var time: Double
    var level: Double
}

struct ModSource: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: ModSourceKind
    var name: String

    // Timed sources (LFO, SHAPE, RANDOM, STEPS).
    /// Locked to the song: one cycle (or one step) lasts `syncBeats` quarter notes, and the
    /// phase follows the song position, so it lines up the same on every play.
    var sync = true
    var syncBeats: Double = 1
    /// Free running: cycles (or steps) a second.
    var rateHz: Double = 2
    /// Where in its cycle it starts, 0…1.
    var phase: Double = 0

    var wave: ModWave = .sine
    /// RANDOM: glide between values (true) or hold each one (false).
    var smoothRandom = false
    /// STEPS: the values (16 kept), how many play, and a glide between them 0…1.
    var steps: [Double] = [1, 0.25, 0.75, 0.5, 1, 0, 0.5, 0.25, 1, 0.25, 0.75, 0.5, 1, 0, 0.5, 0.25]
    var stepCount = 16
    var glide: Double = 0
    /// SHAPE: its points (times rising), and whether it loops in time or plays once per note.
    var points: [ModShapePoint] = [ModShapePoint(time: 0, level: 0), ModShapePoint(time: 0.1, level: 1),
                                   ModShapePoint(time: 0.5, level: 0.4), ModShapePoint(time: 1, level: 0)]
    var loops = true

    /// SIDECHAIN: the track or aux it hears (its sound after its plug-ins, before its fader,
    /// like a plug-in's sidechain key). nil = none picked yet (the source rests at 0).
    var keySource: UUID? = nil

    // ENVELOPE (seconds; sustain 0…1). FOLLOWER and SIDECHAIN use attack and release too.
    var attack: Double = 0.01
    var decay: Double = 0.3
    var sustain: Double = 0.6
    var release: Double = 0.4

    /// MACRO: the knob's place, 0…1.
    var macroValue: Double = 0
    /// Smoothing of the output, seconds (0 = none): takes the steps out of RANDOM, STEPS, MACRO.
    var smoothing: Double = 0.005

    init(kind: ModSourceKind, name: String? = nil) {
        self.kind = kind
        self.name = name ?? kind.label
        if kind.followsLevel { attack = 0.005; release = 0.15 }
        if kind == .random { smoothing = 0.01 }
    }
}

extension ModSource {
    /// Songs from before a field existed keep its default.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(ModSourceKind.self, forKey: .kind)
        var d = ModSource(kind: kind)
        d.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        d.name = try c.decodeIfPresent(String.self, forKey: .name) ?? kind.label
        d.sync = try c.decodeIfPresent(Bool.self, forKey: .sync) ?? d.sync
        d.syncBeats = try c.decodeIfPresent(Double.self, forKey: .syncBeats) ?? d.syncBeats
        d.rateHz = try c.decodeIfPresent(Double.self, forKey: .rateHz) ?? d.rateHz
        d.phase = try c.decodeIfPresent(Double.self, forKey: .phase) ?? d.phase
        d.wave = (try? c.decodeIfPresent(ModWave.self, forKey: .wave)) ?? d.wave
        d.smoothRandom = try c.decodeIfPresent(Bool.self, forKey: .smoothRandom) ?? d.smoothRandom
        d.steps = try c.decodeIfPresent([Double].self, forKey: .steps) ?? d.steps
        d.stepCount = try c.decodeIfPresent(Int.self, forKey: .stepCount) ?? d.stepCount
        d.glide = try c.decodeIfPresent(Double.self, forKey: .glide) ?? d.glide
        d.points = try c.decodeIfPresent([ModShapePoint].self, forKey: .points) ?? d.points
        d.loops = try c.decodeIfPresent(Bool.self, forKey: .loops) ?? d.loops
        d.keySource = try c.decodeIfPresent(UUID.self, forKey: .keySource) ?? d.keySource
        d.attack = try c.decodeIfPresent(Double.self, forKey: .attack) ?? d.attack
        d.decay = try c.decodeIfPresent(Double.self, forKey: .decay) ?? d.decay
        d.sustain = try c.decodeIfPresent(Double.self, forKey: .sustain) ?? d.sustain
        d.release = try c.decodeIfPresent(Double.self, forKey: .release) ?? d.release
        d.macroValue = try c.decodeIfPresent(Double.self, forKey: .macroValue) ?? d.macroValue
        d.smoothing = try c.decodeIfPresent(Double.self, forKey: .smoothing) ?? d.smoothing
        self = d
    }
}
