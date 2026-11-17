// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - The Projects deck's J37 tape (the pure rules)
//
// The deck plays its tape through the J37 Tape machine (Engine/J37TapeDSP.swift) while J37 is ON,
// and DUB bakes the machine into the file; OFF plays and dubs the plain tape, as before.
// The controls on the deck: ON, WOW, FLUTTER, NOISE, SAT, DELAY L, DELAY R, SYNC, LINK, the delay
// MODE (Slap / Ping Pong / Loop / Feedback), FDBK, LEVEL, SPEED (7.5 / 15 / 30 ips), FORMULA
// (Hot / Warm / Clean), the two MODELED TRACKS (2 and 3) and MIX. Each drives J37's own
// parameter (Engine/J37TapeParams.swift: the one map), with J37's own knob rules:
//   • WOW, FLUTTER, FDBK, MIX: whole percent; SAT: whole percent of its 0–30 scale. MIX blends
//     the machine with the plain tape at the same level (`dryWet`).
//   • NOISE: all the way down is Off, then Noise Level −24 … +24 dB in whole-percent steps.
//   • LEVEL: the echo's power in whole percent of the source's; 0 % is Off, and the delay is on
//     exactly when LEVEL is above Off (as on J37's face).
//   • DELAY L / R: whole milliseconds 1 … 2000, or with SYNC lit a note value 1/64T … 1/1. LINK
//     gangs them, keeping any offset between them (L 200, R 300: L to 250 takes R to 350).
//   • MODELED TRACKS: each key turns its track on or off; both lit is Track 2 + 3; the last lit
//     key can't be turned off.
// Each project keeps its own settings (`DeckTapeStore`); a new one starts at J37's defaults, OFF.
// Foundation only (tools/j37deck/check.sh compiles it on Linux).

struct DeckTapeSettings: Codable, Equatable {
    /// J37 ON: the deck plays and dubs through the machine.
    var on = false
    /// J37 values by key; a key not here is at J37's default.
    var values: [String: Float] = [:]

    func value(_ address: Int) -> Float {
        let p = J37Params.all[address]
        return J37Params.clamp(address, values[p.key] ?? p.defaultValue)
    }

    mutating func set(_ address: Int, _ value: Float) {
        values[J37Params.all[address].key] = J37Params.clamp(address, value)
    }

    /// Every J37 parameter by address, for the engine. The engine runs fully wet: the deck's MIX
    /// blends the machine with the plain tape itself (`dryWet`), level for level. (J37's own Mix
    /// keeps the dry signal ahead of its Output gain, so its dry end is 9 dB up at the default
    /// Input −9 / Output +9; on the deck MIX 0 % is the plain tape at its own level.)
    var engineValues: [Float] {
        var v = (0..<J37P.count).map { value($0) }
        v[J37P.mix] = 100
        return v
    }

    /// MIX as 0…1: the share of the J37 sound against the plain tape.
    var dryWet: Float { value(J37P.mix) / 100 }

    /// The deck plays at the machine's own oversampling (2×), so live and dub sound the same.
    static let defaults = DeckTapeSettings()
}

enum DeckKnob: String, CaseIterable, Identifiable {
    case wow, flutter, noise, sat, delayL, delayR, feedback, level, mix
    var id: String { rawValue }

    var label: String {
        switch self {
        case .wow: return "WOW"
        case .flutter: return "FLUTTER"
        case .noise: return "NOISE"
        case .sat: return "SAT"
        case .delayL: return "DELAY L"
        case .delayR: return "DELAY R"
        case .feedback: return "FDBK"
        case .level: return "LEVEL"
        case .mix: return "MIX"
        }
    }

    /// Steps the knob lands on (whole percent, whole ms, or the note values).
    func steps(_ s: DeckTapeSettings) -> Int {
        switch self {
        case .delayL, .delayR: return s.value(J37P.delaySync) >= 0.5 ? 12 : 1999
        default: return 100
        }
    }

    /// The knob's position 0…1 for the settings.
    func position(_ s: DeckTapeSettings) -> Double {
        switch self {
        case .wow: return Double(s.value(J37P.wowDepth)) / 100
        case .flutter: return Double(s.value(J37P.flutterDepth)) / 100
        case .noise:
            guard s.value(J37P.noiseOn) >= 0.5 else { return 0 }
            return max(0.01, Double(s.value(J37P.noiseLevel) + 24) / 48)
        case .sat: return Double(s.value(J37P.saturation)) / 30
        case .delayL, .delayR:
            let left = self == .delayL
            if s.value(J37P.delaySync) >= 0.5 { return Double(s.value(left ? J37P.delayDivisionL : J37P.delayDivisionR)) / 12 }
            return Double(s.value(left ? J37P.delayTimeL : J37P.delayTimeR) - 1) / 1999
        case .feedback: return Double(s.value(J37P.delayFeedback)) / 100
        case .level:
            let db = s.value(J37P.delayLevel)
            return db <= J37Params.all[J37P.delayLevel].minValue ? 0 : min(pow(10, Double(db) / 10), 1)
        case .mix: return Double(s.value(J37P.mix)) / 100
        }
    }

    /// The position as the knob lands on it (its own steps).
    func snapped(_ position: Double, _ s: DeckTapeSettings) -> Double {
        let n = Double(steps(s))
        return (min(max(position, 0), 1) * n).rounded() / n
    }

    /// The settings with the knob at `position` (snapped to its steps).
    func setting(_ position: Double, in s: DeckTapeSettings) -> DeckTapeSettings {
        var out = s
        let n = snapped(position, s)
        let percent = Float((n * 100).rounded())
        switch self {
        case .wow: out.set(J37P.wowDepth, percent)
        case .flutter: out.set(J37P.flutterDepth, percent)
        case .noise:
            out.set(J37P.noiseOn, percent > 0 ? 1 : 0)
            if percent > 0 { out.set(J37P.noiseLevel, -24 + 48 * percent / 100) }
        case .sat: out.set(J37P.saturation, 30 * percent / 100)
        case .feedback: out.set(J37P.delayFeedback, percent)
        case .mix: out.set(J37P.mix, percent)
        case .level:
            let minDB = J37Params.all[J37P.delayLevel].minValue
            let db: Float = percent == 0 ? minDB : max(minDB, min(0, Float(10 * log10(Double(percent) / 100))))
            out.set(J37P.delayLevel, db)
            out.set(J37P.delayOn, percent > 0 ? 1 : 0)
        case .delayL, .delayR:
            let left = self == .delayL
            let sync = s.value(J37P.delaySync) >= 0.5
            let mine = sync ? (left ? J37P.delayDivisionL : J37P.delayDivisionR) : (left ? J37P.delayTimeL : J37P.delayTimeR)
            let partner = sync ? (left ? J37P.delayDivisionR : J37P.delayDivisionL) : (left ? J37P.delayTimeR : J37P.delayTimeL)
            let newValue = sync ? Float((n * 12).rounded()) : Float(1 + (n * 1999).rounded())
            let delta = newValue - s.value(mine)
            out.set(mine, newValue)
            if s.value(J37P.delayLink) >= 0.5 && delta != 0 { out.set(partner, s.value(partner) + delta) }
        }
        return out
    }

    /// The readout: exactly what plays.
    func text(_ s: DeckTapeSettings) -> String {
        switch self {
        case .wow: return "\(Int(s.value(J37P.wowDepth).rounded())) %"
        case .flutter: return "\(Int(s.value(J37P.flutterDepth).rounded())) %"
        case .noise:
            guard s.value(J37P.noiseOn) >= 0.5 else { return "Off" }
            return String(format: "%+.2f dB", s.value(J37P.noiseLevel)).replacingOccurrences(of: ".00 ", with: " ")
        case .sat: return "\(Int((s.value(J37P.saturation) / 30 * 100).rounded())) %"
        case .delayL, .delayR:
            let left = self == .delayL
            if s.value(J37P.delaySync) >= 0.5 {
                let a = left ? J37P.delayDivisionL : J37P.delayDivisionR
                return J37Params.all[a].valueNames?[Int(s.value(a))] ?? ""
            }
            return "\(Int(s.value(left ? J37P.delayTimeL : J37P.delayTimeR))) ms"
        case .feedback: return "\(Int(s.value(J37P.delayFeedback).rounded())) %"
        case .level:
            let p = position(s)
            return p <= 0 ? "Off" : "\(Int((p * 100).rounded())) %"
        case .mix: return "\(Int(s.value(J37P.mix).rounded())) %"
        }
    }

    /// The default position (double-tap), in the knob's present mode (a delay knob with SYNC lit
    /// goes to the default note value).
    func defaultPosition(_ s: DeckTapeSettings) -> Double {
        var d = DeckTapeSettings.defaults
        d.set(J37P.delaySync, s.value(J37P.delaySync))
        return position(d)
    }
}

/// The deck's switch rows.
enum DeckSwitch {
    static let modes = ["SLAP", "PING PONG", "LOOP", "FDBK"]
    static let speeds = ["7.5", "15", "30"]
    static let formulas = ["HOT", "WARM", "CLEAN"]

    /// Is MODELED TRACK 2 or 3 lit?
    static func trackLit(_ track: Int, _ s: DeckTapeSettings) -> Bool {
        let i = Int(s.value(J37P.tracks))
        return track == 2 ? i <= 1 : i >= 1
    }

    /// Pressing MODELED TRACK 2 or 3: toggles it; the last lit one stays lit.
    static func pressTrack(_ track: Int, _ s: DeckTapeSettings) -> DeckTapeSettings {
        var two = trackLit(2, s), three = trackLit(3, s)
        if track == 2 { two.toggle() } else { three.toggle() }
        guard two || three else { return s }
        var out = s
        out.set(J37P.tracks, Float(two && three ? J37Switch.tracks2Plus3 : two ? J37Switch.tracks2 : J37Switch.tracks3))
        return out
    }

    static func toggled(_ address: Int, _ s: DeckTapeSettings) -> DeckTapeSettings {
        var out = s
        out.set(address, s.value(address) >= 0.5 ? 0 : 1)
        return out
    }
}

/// Each project's deck settings, kept on this iPad (by project id).
final class DeckTapeStore {
    static let shared = DeckTapeStore()
    private let key = "dawbreaker.deckTape"
    private let defaults: UserDefaults
    private var all: [String: DeckTapeSettings]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        all = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: DeckTapeSettings].self, from: $0) } ?? [:]
    }

    func settings(for project: UUID) -> DeckTapeSettings { all[project.uuidString] ?? .defaults }

    func save(_ s: DeckTapeSettings, for project: UUID) {
        all[project.uuidString] = s == .defaults ? nil : s
        if let data = try? JSONEncoder().encode(all) { defaults.set(data, forKey: key) }
    }

    /// A deleted project's settings go with it.
    func forget(_ project: UUID) { save(.defaults, for: project) }
}
