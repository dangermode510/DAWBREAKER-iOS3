// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
// Ported from CPTP (Can't Play The Piano), Danger Audio's piano roll, with the DAW's transport as the host.
import Foundation

// MARK: - The parameter map
//
// Every control the host can automate lives here once. The faceplate's sliders and switches,
// the AUv3 parameter tree, presets and the engine all read the same list, so a value means the
// same thing everywhere.

enum PParam: Int, CaseIterable {
    case hostSync          // 0 / 1
    case scaleLock         // 0 / 1
    case scaleRoot         // 0...11
    case scaleType         // index into MusicScale.all
    case humanize          // 0...50 ms
    case strum             // 0...120 ms
    case flam              // 0...40 ms
    case swing             // 50...75 %
    case transpose         // -24...24 semitones
    case activeClip        // 0...2
    case tempo             // 40...240 (standalone; the host's tempo wins with HOST SYNC on)
    case chordMode         // 0 / 1: one key plays the chord of the scale (C3 = I)

    var id: String {
        switch self {
        case .hostSync: return "hostSync"
        case .scaleLock: return "scaleLock"
        case .scaleRoot: return "scaleRoot"
        case .scaleType: return "scaleType"
        case .humanize: return "humanize"
        case .strum: return "strum"
        case .flam: return "flam"
        case .swing: return "swing"
        case .transpose: return "transpose"
        case .activeClip: return "activeClip"
        case .tempo: return "tempo"
        case .chordMode: return "chordMode"
        }
    }

    var name: String {
        switch self {
        case .hostSync: return "Host Sync"
        case .scaleLock: return "Scale Lock"
        case .scaleRoot: return "Scale Root"
        case .scaleType: return "Scale"
        case .humanize: return "Humanize"
        case .strum: return "Strum"
        case .flam: return "Flam"
        case .swing: return "Swing"
        case .transpose: return "Transpose"
        case .activeClip: return "Clip"
        case .tempo: return "Tempo"
        case .chordMode: return "Chord Mode"
        }
    }

    var range: ClosedRange<Float> {
        switch self {
        case .hostSync, .scaleLock: return 0...1
        case .scaleRoot: return 0...11
        case .scaleType: return 0...Float(MusicScale.all.count - 1)
        case .humanize: return 0...50
        case .strum: return 0...120
        case .flam: return 0...40
        case .swing: return 50...75
        case .transpose: return -24...24
        case .activeClip: return 0...2
        case .tempo: return 40...240
        case .chordMode: return 0...1
        }
    }

    var defaultValue: Float {
        switch self {
        case .hostSync: return 1
        case .scaleLock: return 1
        case .scaleRoot: return 2
        case .scaleType: return Float(MusicScale.index(of: "Natural Minor"))
        case .humanize: return 12
        case .strum: return 18
        case .flam: return 6
        case .swing: return 54
        case .transpose: return 0
        case .activeClip: return 0
        case .tempo: return 92
        case .chordMode: return 0
        }
    }

    /// Whole-number parameters show their choices by name in the host.
    var choices: [String]? {
        switch self {
        case .hostSync, .scaleLock, .chordMode: return ["Off", "On"]
        case .scaleRoot: return MusicScale.noteNames
        case .scaleType: return MusicScale.all.map(\.name)
        case .activeClip: return ["Melody", "Chords", "Bass"]
        default: return nil
        }
    }

    var unit: String {
        switch self {
        case .humanize, .strum, .flam: return "ms"
        case .swing: return "%"
        case .transpose: return "st"
        case .tempo: return "bpm"
        default: return ""
        }
    }

    func text(_ value: Float) -> String {
        if let choices {
            let i = min(max(Int(value.rounded()), 0), choices.count - 1)
            return choices[i]
        }
        switch self {
        case .tempo: return String(format: "%.1f", value)
        case .transpose: return (value >= 0 ? "+" : "") + "\(Int(value.rounded())) st"
        default: return "\(Int(value.rounded())) \(unit)"
        }
    }

    func clamp(_ value: Float) -> Float { min(max(value, range.lowerBound), range.upperBound) }
}

/// The live values the engine reads on the audio thread: one float per parameter, written by
/// the main thread (whole words, so a read never sees a half-written value).
final class ParamStore {
    private let values: UnsafeMutablePointer<Float>

    init() {
        values = .allocate(capacity: PParam.allCases.count)
        for p in PParam.allCases { values[p.rawValue] = p.defaultValue }
    }

    deinit { values.deallocate() }

    @inline(__always) func get(_ p: PParam) -> Float { values[p.rawValue] }
    @inline(__always) func set(_ p: PParam, _ value: Float) { values[p.rawValue] = p.clamp(value) }
}
