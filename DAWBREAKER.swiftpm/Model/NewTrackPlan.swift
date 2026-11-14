// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Create New Track: the pure rules (UI/NewTrackPanel.swift, Model/Session+NewTracks.swift)
//
// + over the track headers (and Alternate's + Add Track) opens Create New Track:
//   MIDI · Audio · Sequencer   a card each, its default under the name; tap = create, ••• = options
//   Number of Tracks           any count, 1 and up, no upper limit; every track in one undo step
// The options pages (••• on a card) keep their choices for the next time.
//
// What lives here (no UIKit, checked on Linux by tools/newtrack/check.sh):
//   NewTrackType     the three kinds of track the panel makes
//   NewTrackCount    the Number of Tracks field: digits only, never below 1, no upper limit
//   NewTrackFormat   an audio track's input format: Mono (Input 1 or Input 2) or Stereo (Input 1-2)
//   NewTrackInputs   each new audio track's input, Ascending stepping one input per track
//   NewTrackNames    "MIDI 5", "AUDIO 6", "SEQ 3": numbered on from what the song already has

/// The kinds of track Create New Track makes.
enum NewTrackType: String, CaseIterable, Codable, Identifiable {
    case midi, audio, sequencer
    var id: String { rawValue }
    var title: String {
        switch self {
        case .midi: return "MIDI"
        case .audio: return "Audio"
        case .sequencer: return "Sequencer"
        }
    }
    var icon: String {
        switch self {
        case .midi: return "music.note"
        case .audio: return "waveform"
        case .sequencer: return "square.grid.3x3.fill"
        }
    }
    /// What one of them is called in a flash or an undo label ("4 MIDI TRACKS").
    func counted(_ n: Int) -> String {
        let one: String
        switch self {
        case .midi: one = "MIDI TRACK"
        case .audio: one = "AUDIO TRACK"
        case .sequencer: one = "STEP SEQUENCER"
        }
        return "\(n) \(one)\(n == 1 ? "" : "S")"
    }
}

/// Number of Tracks: what the field takes and what it makes.
enum NewTrackCount {
    /// What the field shows after a keystroke: digits only, no leading zeros. Empty is allowed
    /// while typing (the count reads 1 until a digit is typed).
    static func sanitize(_ text: String) -> String {
        let digits = String(text.filter(\.isASCII).filter(\.isNumber))
        let trimmed = String(digits.drop { $0 == "0" })
        // Whatever an Int can hold; nothing smaller is imposed.
        return trimmed.isEmpty || Int(trimmed) != nil ? trimmed : String(Int.max)
    }

    /// The count the field's text makes: 1 and up, no upper limit.
    static func value(_ text: String) -> Int { max(1, Int(sanitize(text)) ?? 1) }

    /// The − / + keys beside the field: one step, never below 1.
    static func step(_ text: String, by delta: Int) -> String {
        let (sum, overflow) = value(text).addingReportingOverflow(delta)
        return String(overflow ? value(text) : max(1, sum))
    }
}

/// An audio track's input format on the options page.
enum NewTrackFormat: String, CaseIterable, Codable {
    case mono, stereo
    var title: String { self == .mono ? "Mono" : "Stereo" }

    /// The format an input reads as (Input 1-2 is Stereo, Input 1 or Input 2 Mono).
    static func of(_ input: InputChannels) -> NewTrackFormat { input == .stereo ? .stereo : .mono }
}

/// Each new audio track's input.
enum NewTrackInputs {
    /// The mono inputs a device offers, in order (Input 1 alone on a one-channel mic).
    /// `deviceChannels` 0 = not known yet (input off): Input 1 and Input 2.
    static func monoInputs(deviceChannels: Int) -> [InputChannels] {
        deviceChannels == 1 ? [.left] : [.left, .right]
    }

    /// Stereo: every track Input 1-2. Mono: every track `first` (Input 1 or 2), or with Ascending
    /// each next track one input higher, back to Input 1 after the device's last input
    /// (Input 1, Input 2, Input 1, …). A one-channel mic gives every track Input 1.
    static func plan(count: Int, format: NewTrackFormat, first: InputChannels, ascending: Bool, deviceChannels: Int) -> [InputChannels] {
        guard count > 0 else { return [] }
        if format == .stereo { return Array(repeating: .stereo, count: count) }
        let inputs = monoInputs(deviceChannels: deviceChannels)
        let start = inputs.firstIndex(of: first) ?? 0
        if !ascending || inputs.count == 1 { return Array(repeating: inputs[start], count: count) }
        return (0..<count).map { inputs[(start + $0) % inputs.count] }
    }

    /// Ascending changes anything only for two or more mono tracks on a device with two inputs.
    static func ascendingMatters(count: Int, format: NewTrackFormat, deviceChannels: Int) -> Bool {
        count > 1 && format == .mono && monoInputs(deviceChannels: deviceChannels).count > 1
    }
}

/// The new tracks' names.
enum NewTrackNames {
    /// `prefix` numbered from `first` ("MIDI 5", "MIDI 6", …).
    static func numbered(_ prefix: String, from first: Int, count: Int) -> [String] {
        (0..<max(0, count)).map { "\(prefix) \(first + $0)" }
    }
}
